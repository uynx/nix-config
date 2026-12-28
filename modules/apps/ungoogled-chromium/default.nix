{
  flake.homeModules.ungoogledChromium =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      files = pkgs.callPackage ../agent-browser/_browser-files.nix { };
      # DuckDuckGo's extension claims the search box, which outranks the recommended Brave Search policy.
      extensions = map (
        e:
        e
        // {
          dir = pkgs.runCommand "${e.id}-${e.version}-no-search" { nativeBuildInputs = [ pkgs.jq ]; } ''
            cp -r ${e.dir} $out
            chmod -R u+w $out
            jq 'del(.chrome_settings_overrides)' ${e.dir}/manifest.json >$out/manifest.json
          '';
        }
      ) files.extensions;
      root = "${config.home.homeDirectory}/.local/share/chromium-extensions";
      chromium = pkgs.ungoogled-chromium.override {
        commandLineArgs = "--disable-features=DisableLoadExtensionCommandLineSwitch --load-extension=${
          lib.concatMapStringsSep "," (e: "${root}/${e.id}/${e.version}") extensions
        }";
      };
    in
    {
      home.packages = [ chromium ];
      home.sessionVariables.AGENT_BROWSER_EXECUTABLE_PATH = "${pkgs.ungoogled-chromium}/bin/chromium";
      home.activation.chromiumExtensions = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run ${pkgs.dash}/bin/dash ${../agent-browser/_install-extensions.sh} ${root} ${
          lib.concatMapStringsSep " " (e: "${e.id} ${e.version} ${e.dir}") extensions
        }
      '';
    };

  flake.nixosModules.braveSearch.environment.etc =
    let
      policy.text = builtins.toJSON {
        DefaultSearchProviderEnabled = true;
        DefaultSearchProviderName = "Brave";
        DefaultSearchProviderKeyword = "brave";
        DefaultSearchProviderSearchURL = "https://search.brave.com/search?q={searchTerms}";
        DefaultSearchProviderSuggestURL = "https://search.brave.com/api/suggest?q={searchTerms}";
      };
    in
    {
      # Managed, or the DuckDuckGo extension's own search setting wins.
      "brave/policies/managed/search.json" = policy;
      "chromium/policies/recommended/search.json" = policy;
    };
}
