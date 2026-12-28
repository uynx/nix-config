{ self, ... }:
{
  flake.homeModules.braveOrigin =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      bravePrefs = pkgs.writeShellApplication {
        name = "brave-prefs";
        runtimeInputs = [
          pkgs.jq
          pkgs.coreutils
        ];
        text = builtins.readFile ./prefs/apply.sh;
      };
      update-brave-origin = self.lib.mkUpdater pkgs {
        name = "update-brave-origin";
        inputs = [ pkgs.ripgrep ];
        text = ''
          base=https://brave-browser-apt-release.s3.brave.com
          chrome_base=https://dl.google.com/linux/chrome/deb
          file=$HOME/nix-config/modules/apps/brave-origin/pins.json

          current=$(jq -r .version "$file")
          arm64=$(jq -r .arm64 "$file")
          amd64=$(jq -r .amd64 "$file")
          latest=$(fetch "$base/dists/stable/main/binary-arm64/Packages" \
            | rg -A20 '^Package: brave-origin$' \
            | rg -o -r '$1' '^Version: ([0-9.]+)' \
            | sort -V \
            | tail -n1 || true)

          if [ -z "$latest" ]; then
            echo "brave-origin: no version in the package index" >&2
            exit 1
          fi

          if [ "$current" != "$latest" ]; then
            deb() { sri "$base/pool/main/b/brave-origin/brave-origin_''${latest}_$1.deb"; }
            arm64=$(deb arm64)
            amd64=$(deb amd64)
          fi

          wv_current=$(jq -r .widevine.version "$file")
          wv_arm64=$(jq -r .widevine.arm64 "$file")
          chrome_pkg=$(fetch "$chrome_base/dists/stable/main/binary-arm64/Packages" \
            | rg -A25 '^Package: google-chrome-stable$' || true)
          wv_latest=$(printf '%s\n' "$chrome_pkg" | rg -o -r '$1' '^Version: ([0-9.-]+)' | head -n1 || true)
          wv_hex=$(printf '%s\n' "$chrome_pkg" | rg -o -r '$1' '^SHA256: ([0-9a-f]{64})' | head -n1 || true)

          if [ -z "$wv_latest" ] || [ -z "$wv_hex" ]; then
            echo "widevine: no google-chrome-stable arm64 entry in the package index" >&2
            exit 1
          fi

          if [ "$wv_current" != "$wv_latest" ]; then
            wv_arm64=$(nix hash convert --hash-algo sha256 --from base16 --to sri "$wv_hex")
          fi

          if [ "$current" != "$latest" ] || [ "$wv_current" != "$wv_latest" ]; then
            jq_write "$file" -n \
              --arg v "$latest" --arg a "$arm64" --arg x "$amd64" \
              --arg wv "$wv_latest" --arg wa "$wv_arm64" \
              '{ version: $v, arm64: $a, amd64: $x, widevine: { version: $wv, arm64: $wa } }'
          fi
          report brave-origin "$current" "$latest"
          report widevine "$wv_current" "$wv_latest"
        '';
      };
    in
    {
      home.packages = [ update-brave-origin ];

      shellHooks.update = [ "update-brave-origin" ];

      # Settings pages are blocked by policy, so these snapshots are the only way settings reach a machine.
      home.activation.bravePrefs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run ${bravePrefs}/bin/brave-prefs "${config.home.homeDirectory}/.config/BraveSoftware/Brave-Browser" \
          "${./prefs/personal.json}:Default/Preferences" \
          "${./prefs/school.json}:Profile 1/Preferences" \
          "${./prefs/local-state.json}:Local State"
      '';

      # Brave builds with BUNDLE_WIDEVINE_CDM=false and ignores WidevineCdm beside the binary.
      home.activation.braveWidevine = lib.mkIf pkgs.stdenv.hostPlatform.isAarch64 (
        lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          wvDir="${config.home.homeDirectory}/.config/BraveSoftware/Brave-Browser/WidevineCdm"
          run mkdir -p "$wvDir"
          run install -m 644 ${
            pkgs.writeText "latest-component-updated-widevine-cdm" (
              builtins.toJSON {
                Path = "${config.programs.chromium.package}/opt/brave.com/brave-origin/WidevineCdm";
              }
            )
          } "$wvDir/latest-component-updated-widevine-cdm.tmp"
          run mv "$wvDir/latest-component-updated-widevine-cdm.tmp" "$wvDir/latest-component-updated-widevine-cdm"
        ''
      );

      programs.chromium = {
        enable = true;
        package = pkgs.callPackage ./_brave-origin.nix { };
      };

      xdg = {
        configFile."mimeapps.list".force = true;
        configFile."yt-dlp/config".text = "--cookies-from-browser brave+gnomekeyring\n";
        dataFile."applications/mimeapps.list".force = true;

        mimeApps = {
          enable = true;
          defaultApplications = lib.genAttrs [
            "text/html"
            "x-scheme-handler/http"
            "x-scheme-handler/https"
            "x-scheme-handler/about"
            "x-scheme-handler/unknown"
          ] (_: "brave-origin.desktop");
        };
      };
    };
}
