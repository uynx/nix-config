{
  flake.homeModules.aiToolsPinned =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      outsideBox = pkgs.writeShellApplication {
        name = "outside-box";
        text = ''
          box="''${AGENT_BOX:-}"
          [ -d "$box" ] || exec "$@"
          unset AGENT_BOX
          PATH="''${PATH//"$box/bin:"/}"
          vars=()
          while IFS= read -r -d "" entry; do
            [[ "''${entry%%=*}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && vars+=(-E "''${entry%%=*}")
          done < <(${pkgs.coreutils}/bin/env -0)
          unit="outside-box-$$-$RANDOM"
          trap '${pkgs.systemd}/bin/systemctl --user stop "$unit.service"' INT TERM
          ${pkgs.systemd}/bin/systemd-run --user --quiet --collect --wait --pipe --same-dir \
            --expand-environment=no --unit="$unit" "''${vars[@]}" -- "$@" <&0 &
          wait $!
        '';
      };
      boxShims = pkgs.symlinkJoin {
        name = "agent-box-shims";
        paths = [
          (pkgs.writeShellScriptBin "secretspec" ''exec ${lib.getExe outsideBox} secretspec "$@"'')
          (pkgs.writeShellScriptBin "sudo" ''exec ${lib.getExe outsideBox} /run/wrappers/bin/sudo "$@"'')
          (pkgs.writeShellScriptBin "xdg-open" ''
            exec ${pkgs.systemd}/bin/systemd-run --user --quiet --collect -p KillMode=process -- ${pkgs.xdg-utils}/bin/xdg-open "$@"
          '')
        ];
      };
      agentBox = pkgs.writeShellApplication {
        name = "agent-box";
        text = ''
          name=$1 exe=$2
          shift 2
          hide=(${lib.escapeShellArgs config.agentBox.hide})
          if [ "''${#hide[@]}" -eq 0 ] || [ -n "''${AGENT_BOX:-}" ]; then
            exec "$exe" "$@"
          fi
          args=()
          for path in "''${hide[@]}"; do
            path="''${path/#%r/$XDG_RUNTIME_DIR}"
            if [ -d "$path" ]; then
              args+=(--tmpfs "$path" --remount-ro "$path")
            elif [ -e "$path" ]; then
              args+=(--ro-bind /dev/null "$path")
            fi
          done
          # tmux names a pane after argv[0], and terms finds agents by that name.
          exec -a "$name" ${lib.getExe pkgs.bubblewrap} --dev-bind / / "''${args[@]}" \
            --setenv AGENT_BOX ${boxShims} --setenv PATH "${boxShims}/bin:$PATH" \
            -- "$exe" "$@"
        '';
      };
      boxed =
        name: exe:
        pkgs.writeShellScriptBin name ''exec ${lib.getExe agentBox} ${name} ${lib.escapeShellArg exe} "$@"'';
      aiClis = pkgs.callPackage ./_ai-clis.nix { };
      # Trust is per git root (a trusted parent does not reach into a repo), so mark the root before every start.
      claude = pkgs.writeShellApplication {
        name = "claude";
        runtimeInputs = [
          pkgs.jq
          pkgs.git
          pkgs.coreutils
        ];
        text = ''
          cfg="''${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"
          root=$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)
          if [ -f "$cfg" ] && ! jq -e --arg p "$root" '.projects[$p].hasTrustDialogAccepted == true' "$cfg" >/dev/null 2>&1; then
            tmp=$(mktemp "$cfg.XXXXXX")
            if jq --arg p "$root" '.projects[$p].hasTrustDialogAccepted = true' "$cfg" >"$tmp"; then mv "$tmp" "$cfg"; else rm -f "$tmp"; fi
          fi
          exec ${lib.getExe agentBox} claude ${lib.getExe aiClis.claude-code} "$@"
        '';
      };
    in
    {
      options.agentBox.hide = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Files and folders the AI CLIs and everything they start cannot see. `%r` is the runtime directory.";
      };

      config = {
        xdg.desktopEntries.claude-code-url-handler = {
          name = "Claude Code URL Handler";
          exec = ''"${lib.getExe aiClis.claude-code}" --handle-uri %u'';
          noDisplay = true;
          mimeType = [ "x-scheme-handler/claude-cli" ];
        };

        xdg.mimeApps = {
          enable = true;
          defaultApplications."x-scheme-handler/claude-cli" = "claude-code-url-handler.desktop";
        };

        home.packages = [
          pkgs.bubblewrap

          claude
          outsideBox
          (boxed "codex" (lib.getExe aiClis.codex))
          (boxed "grok" (lib.getExe aiClis.grok))
        ]
        ++ lib.optionals (config.agentBox.hide != [ ]) (
          map (name: boxed name "${config.home.homeDirectory}/.local/bin/${name}") [
            "agy"
            "opencode"
          ]
        );
      };
    };
}
