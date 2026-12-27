{ self, ... }:
{
  flake.homeModules.aiTools =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      home = config.home.homeDirectory;
      dotfiles = "${home}/dotfiles";
      inherit (pkgs.stdenv.hostPlatform) isLinux;
      inherit (self.lib) shellFns;

      sharedSkills =
        let
          dir = "${dotfiles}/skills";
        in
        if builtins.pathExists dir then
          builtins.attrNames (
            lib.filterAttrs (n: t: t == "directory" && builtins.pathExists "${dir}/${n}/SKILL.md") (
              builtins.readDir dir
            )
          )
        else
          [ ];

      link = path: { source = config.lib.file.mkOutOfStoreSymlink "${dotfiles}/${path}"; };

      update-ai-clis = pkgs.writeShellApplication {
        name = "update-ai-clis";
        excludeShellChecks = [ "SC2016" ];
        runtimeInputs = with pkgs; [
          coreutils
          curl
          gnused
          jq
          nix
          nodejs
          util-linux
        ];
        text = ''
          missingOnly=
          if [ "''${1:-}" = --missing-only ]; then
            missingOnly=1
          fi

          exec 9>"/tmp/update-ai-clis.$(id -u).lock"
          if ! flock -n 9; then
            echo "update-ai-clis: another run is already installing, skipping" >&2
            exit 0
          fi
          # First, or the boxed agy and opencode stand in for the binaries this updates.
          export PATH="${home}/.local/bin:$PATH"
          export CI=1

          skipped=0
          sk=$(mktemp)
          file=${home}/nix-config/modules/apps/ai-tools/pins.json

          ${shellFns.fetch}
          ${shellFns.sri}
          ${shellFns.jqWrite}
          ${shellFns.report}

          github_asset() {
            fetch "https://api.github.com/repos/$1/releases/tags/v$2" \
              | jq --arg f "$3" '{ "aarch64-darwin": (.assets[] | select(.name == $f) | .digest) }'
          }

          # Prints { "<system>": "<hash>" }. Grok publishes no checksums, so it alone is downloaded.
          hashes() {
            case "$1" in
              claude-code)
                fetch "https://downloads.claude.ai/claude-code-releases/$2/manifest.json" | jq '.platforms | {
                  "aarch64-linux": ."linux-arm64", "x86_64-linux": ."linux-x64", "aarch64-darwin": ."darwin-arm64"
                } | map_values("sha256:" + .checksum)'
                ;;
              codex)
                for p in linux-arm64 linux-x64 darwin-arm64; do
                  fetch "https://registry.npmjs.org/@openai/codex/$2-$p"
                done | jq -s '{
                  "aarch64-linux": .[0], "x86_64-linux": .[1], "aarch64-darwin": .[2]
                } | map_values(.dist.integrity)'
                ;;
              grok)
                for p in linux-aarch64 linux-x86_64 macos-aarch64; do
                  sri "https://x.ai/cli/grok-$2-$p" || return 1
                done | jq -Rn '[inputs] | {
                  "aarch64-linux": .[0], "x86_64-linux": .[1], "aarch64-darwin": .[2]
                }'
                ;;
              antigravity-cli) jq '{ "aarch64-darwin": ("sha512:" + .sha512) }' <<<"$agy" ;;
              opencode) github_asset anomalyco/opencode "$2" opencode-darwin-arm64.zip ;;
              t3-code) github_asset pingdotgg/t3code "$2" "T3-Code-$2-arm64.zip" ;;
            esac
          }

          bump() {
            name=$1 latest=$2

            if [ -z "$latest" ] || [ "$latest" = null ]; then
              printf '%-16s SKIPPED (lookup failed)\n' "$name"
              return 1
            fi

            current=$(jq -r --arg n "$name" '.[$n].version // ""' "$file")
            if [ -z "$current" ]; then
              echo "$name: no such pin in $file" >&2
              return 1
            fi

            if [ "$current" != "$latest" ]; then
              if ! new=$(hashes "$name" "$latest") || ! jq -e 'length > 0 and all(.[];
                test("^sha(256:[0-9a-f]{64}|512:[0-9a-f]{128}|256-.{43}=|512-.{86}==)$"))' <<<"$new" >/dev/null; then
                printf '%-16s SKIPPED (no usable hash)\n' "$name"
                return 1
              fi
              jq_write "$file" --arg n "$name" --arg v "$latest" --argjson h "$new" \
                '.[$n] = { version: $v, hash: $h }' "$file"
            fi
            report "$name" "$current" "$latest"
          }

          try_bump() {
            bump "$@" || skipped=$((skipped + 1))
          }

          github_latest() {
            fetch "https://api.github.com/repos/$1/releases/latest" | jq -r '.tag_name | ltrimstr("v")' || true
          }

          if [ -z "$missingOnly" ]; then
            try_bump claude-code "$(fetch https://downloads.claude.ai/claude-code-releases/latest | tr -d '[:space:]' || true)"
            try_bump codex "$(fetch https://registry.npmjs.org/@openai/codex/latest | jq -r '.version' || true)"
            try_bump grok "$(fetch https://x.ai/cli/stable | tr -d '[:space:]' || true)"
            agy=$(fetch https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/darwin_arm64.json || true)
            try_bump antigravity-cli "$(jq -r '.url | split("/")[5]' <<<"$agy" || true)"
            try_bump opencode "$(github_latest anomalyco/opencode)"
            try_bump t3-code "$(github_latest pingdotgg/t3code)"

            if [ "$(uname)" = Darwin ]; then
              rm -f "$sk"
              [ "$skipped" -eq 0 ] || echo "$skipped not updated this run — rerun to retry."
              exit 0
            fi

            echo
            echo 'rolling (takes effect now, no rebuild):'
          fi

          get_ver() {
            case "$1" in
              agy) timeout 10 agy --version 2>/dev/null | head -1 ;;
              opencode) timeout 10 opencode --version 2>/dev/null | head -1 ;;
              # t3 --version downloads the whole runtime first; never call it here.
              t3) jq -r .version "${home}/.local/lib/node_modules/t3/package.json" 2>/dev/null ;;
            esac
          }

          spin() {
            name=$1
            pid=$2
            out=$3
            [ -t 1 ] || return 0
            chars='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
            i=0
            last=""
            start=$(date +%s)
            while kill -0 "$pid" 2>/dev/null; do
              c=''${chars:i++%10:1}
              elapsed=$(( $(date +%s) - start ))
              if [ "$elapsed" -ge 60 ]; then
                t="$((elapsed / 60))m $((elapsed % 60))s"
              else
                t="''${elapsed}s"
              fi
              if [ $((i % 10)) -eq 1 ]; then
                last=$(tr '\r' '\n' <"$out" 2>/dev/null \
                  | sed -e 's/\x1b\[[0-9;]*[a-zA-Z]//g' -e '/^[[:space:]]*$/d' \
                  | tail -1 || true)
              fi
              printf '  %-12s %s %-8s %.40s\r' \
                "$name" "$c" "$t" "$last"
              sleep 0.1
            done
            printf '\r\033[K'
          }

          roll() {
            name=$1
            shift
            if [ -n "$missingOnly" ] && command -v "$name" >/dev/null 2>&1; then
              return
            fi
            before=$(get_ver "$name" || true)
            tmp=$(mktemp)
            "$@" >"$tmp" 2>&1 &
            pid=$!
            spin "$name" "$pid" "$tmp"
            if wait "$pid"; then
              after=$(get_ver "$name" || true)
              if [ -n "$before" ] && [ -n "$after" ] && [ "$before" = "$after" ]; then
                printf '  %-12s %s (up to date)\n' "$name" "$after"
              elif [ -n "$before" ] && [ -n "$after" ]; then
                printf '  %-12s %s -> %s\n' "$name" "$before" "$after"
              elif [ -n "$after" ]; then
                printf '  %-12s %s\n' "$name" "$after"
              else
                printf '  %-12s ok\n' "$name"
              fi
            else
              printf '  %-12s FAILED\n' "$name"
              tail -3 "$tmp" | sed 's/^/               /'
              echo >>"$sk"
            fi
            rm -f "$tmp"
          }

          install_agy() {
            fetch https://antigravity.google/cli/install.sh | bash
          }

          install_opencode() {
            arch=$(uname -m)
            case "$arch" in
              aarch64|arm64) short="arm64" ;;
              x86_64|amd64) short="x64" ;;
              *) return 1 ;;
            esac
            latest=$(fetch https://api.github.com/repos/anomalyco/opencode/releases/latest | jq -r '.tag_name' || true)
            [ -n "$latest" ] || return 1
            tmp=$(mktemp -d)
            fetch --max-time 0 --speed-limit 1024 --speed-time 60 -o "$tmp/o.tgz" \
              "https://github.com/anomalyco/opencode/releases/download/$latest/opencode-linux-$short.tar.gz"
            tar -xzf "$tmp/o.tgz" -C "$tmp"
            install -Dm755 "$tmp/opencode" "${home}/.local/bin/opencode"
            rm -rf "$tmp"
          }

          if command -v agy >/dev/null 2>&1; then
            roll agy agy update &
          else
            roll agy install_agy &
          fi
          roll opencode install_opencode &
          roll t3 npm install -g --prefix "${home}/.local" t3 &
          wait

          skipped=$((skipped + $(wc -l <"$sk")))
          rm -f "$sk"
          if [ "$skipped" -gt 0 ]; then
            echo
            echo "$skipped not updated this run — rerun to retry."
          fi
        '';
      };
    in
    {
      home = {
        packages = [ update-ai-clis ];

        sessionVariables = {
          DISABLE_AUTOUPDATER = "1";
          GROK_DISABLE_AUTOUPDATER = "1";
          AGY_CLI_DISABLE_AUTO_UPDATE = "1";
          OPENCODE_DISABLE_AUTOUPDATE = "1";
          PATH = "$PATH:${home}/.local/bin";
        };

        file =
          lib.genAttrs [
            ".agents/AGENTS.md"
            ".claude/CLAUDE.md"
            ".codex/AGENTS.md"
            ".gemini/AGENTS.md"
            ".grok/AGENTS.md"
            ".config/opencode/AGENTS.md"
          ] (_: link "AGENTS.md")
          // lib.genAttrs [
            ".agents/skills"
            ".claude/skills"
            ".gemini/skills"
            ".grok/skills"
          ] (_: link "skills")
          // lib.listToAttrs (
            map (skill: lib.nameValuePair ".codex/skills/${skill}" (link "skills/${skill}")) sharedSkills
          )
          // lib.optionalAttrs isLinux {
            ".local/share/applications/t3.desktop".text = ''
              [Desktop Entry]
              Type=Application
              Name=T3 Code
              GenericName=AI coding workspace
              Exec=${home}/.local/bin/t3
              Icon=t3-code
              Terminal=false
              Categories=Development;
            '';
            ".local/share/icons/hicolor/512x512/apps/t3-code.png".source =
              pkgs.runCommand "t3-code.png" { nativeBuildInputs = [ pkgs.imagemagick ]; }
                "magick ${
                  pkgs.fetchurl {
                    url = "https://raw.githubusercontent.com/pingdotgg/t3code/283c7ac4baafd96711872d4fe49e3851a8ecaa65/assets/prod/black-universal-1024.png";
                    hash = "sha256-QD6HRVb/vs7o0bK11hKodDA/rHkSEqJhuzvRtx2D540=";
                  }
                } -resize 512x512 $out";
          };

        activation = {
          aiSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] (
            lib.concatStrings (
              lib.mapAttrsToList
                (target: source: ''
                  mkdir -p "$(dirname ${home}/${target})"
                  # Apps save by renaming over the link; adopt that file so the relink keeps their edits.
                  if [ -f ${home}/${target} ] && [ ! -L ${home}/${target} ]; then
                    cp ${home}/${target} ${dotfiles}/${source}
                  fi
                  ln -sfn ${dotfiles}/${source} ${home}/${target}
                '')
                {
                  ".claude/settings.json" = "claude-settings.json";
                  ".codex/config.toml" = "codex-config.toml";
                  ".codex/hooks.json" = "codex-hooks.json";
                  ".gemini/antigravity-cli/settings.json" = "antigravity-cli-settings.json";
                  ".gemini/config/hooks.json" = "agy-hooks.json";
                }
            )
          );
          codexHookTrust = lib.hm.dag.entryAfter [ "aiSettings" ] ''
            PATH="$PATH:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin"
            if command -v codex >/dev/null && [ -x "${dotfiles}/hooks/codex-hook-trust" ]; then
              # At boot Codex can take 20 s to not answer, and the login screen waits for this script.
              "${dotfiles}/hooks/codex-hook-trust" >/dev/null 2>&1 &
            fi
          '';
        }
        // lib.optionalAttrs isLinux {
          installRollingAiClis = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            ${update-ai-clis}/bin/update-ai-clis --missing-only || true
          '';
        };
      };

      shellHooks.update = [ "update-ai-clis" ];
    };
}
