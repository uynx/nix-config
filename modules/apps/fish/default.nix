{ moduleWithSystem, ... }:
let
  fishOverlay = moduleWithSystem (
    { self', ... }:
    {
      nixpkgs.overlays = [
        (_: prev: {
          fish = self'.packages.fish;
          # direnv tests against fish, so our wrapped one would make it compile.
          direnv = prev.direnv.override { inherit (prev) fish; };
        })
      ];
    }
  );
in
{
  flake = {
    wrappers.fish =
      {
        wlib,
        pkgs,
        lib,
        ...
      }:
      let
        inherit (pkgs.stdenv.hostPlatform) isDarwin;
      in
      {
        imports = [ wlib.wrapperModules.fish ];

        flags."--no-config" = false;

        plugins = [ { src = pkgs.fishPlugins.plugin-sudope; } ];

        shellAliases = {
          gen = "nix-env --list-generations";
          claude = "python3 ~/dotfiles/scripts/claude-trust.py && command claude --dangerously-skip-permissions";
          agy = "command agy --dangerously-skip-permissions";
          grok = "command grok --always-approve";
          opencode = "command opencode --auto";
          codex = "command codex ${lib.optionalString (!isDarwin) "--no-daemon "}--dangerously-bypass-approvals-and-sandbox";
        }
        // lib.optionalAttrs isDarwin {
          unb = "xattr -d com.apple.quarantine";
        };

        configFile.content = ''
          set -g fish_greeting ""
          fish_vi_key_bindings
          # tmux forces TERM_PROGRAM=tmux, which makes Claude Code drop its Ghostty keybinds
          if string match -q '*/term,*' -- "$TMUX"
              set -gx TERM_PROGRAM ghostty
              set -e TERM_PROGRAM_VERSION
          end
          ${lib.optionalString isDarwin ''
            fish_add_path /opt/homebrew/bin
          ''}
        '';
      };

    nixosModules.fish = fishOverlay;
    darwinModules.fish = fishOverlay;

    homeModules = {
      shellHooks =
        { lib, ... }:
        {
          options.shellHooks = {
            update = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              example = [ "update-ai-clis" ];
              description = ''
                Pin updaters `update` runs concurrently before relocking. They must
                write disjoint files; any failure aborts before relocking.
              '';
            };
            rebSnapshot = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = ''
                Fish run by `reb` before it commits. Copies live GUI settings back
                into the repo. `$hostname` names this machine's file.
              '';
            };
            rebPreBoot = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = ''
                Fish run by `reb restart` and `reb switch` after the rebuild and
                push, right before the reboot. A failure does not stop the reboot.
              '';
            };
            rebPostSwitch = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = ''
                Fish run by `reb` after a successful switch and before the
                checkpoint commit. For units a switch cannot restart itself.
              '';
            };
          };
        };

      fish = moduleWithSystem (
        { self', ... }:
        {
          pkgs,
          lib,
          config,
          ...
        }:
        let
          inherit (pkgs.stdenv.hostPlatform) isDarwin;

          rebSync = pkgs.writeShellApplication {
            name = "reb-sync";
            runtimeInputs = with pkgs; [
              git
              openssh
              coreutils
            ];
            text = builtins.readFile ./reb-sync.sh;
          };

          repoSync = pkgs.writeShellApplication {
            name = "reposync";
            runtimeInputs = with pkgs; [
              git
              openssh
              coreutils
            ];
            text = builtins.readFile ./reposync.sh;
          };

          updateTools = lib.optionalString (config.shellHooks.update != [ ]) ''
            if test (count $argv) -eq 0
                sh -c 'd=$(mktemp -d); n=0
                  for c; do
                    n=$((n + 1))
                    { { sh -c "$c"; echo $? >"$d/$n"; } 2>&1 | while IFS= read -r l; do printf "[%s] %s\n" "$c" "$l"; done; } &
                  done
                  wait; ! grep -qvx 0 "$d"/*; r=$?; rm -rf "$d"; exit $r' _ ${lib.escapeShellArgs config.shellHooks.update}
                or return 1
            end
          '';
        in
        {
          programs.bash = {
            enable = true;
            # ssh commands run a non-login shell, which would miss these.
            bashrcExtra = ". ${config.home.sessionVariablesPackage}/etc/profile.d/hm-session-vars.sh";
            # Only a terminal's first shell: `nix develop`, `$SHELL -ilc` and a typed `bash` must stay bash.
            initExtra = lib.mkBefore ''
              if shopt -q login_shell && [[ -t 0 && -z ''${BASH_EXECUTION_STRING-} ]]; then
                exec ${lib.getExe config.programs.fish.package} --login
              fi
            '';
          };

          home.packages = map (
            name:
            pkgs.writeShellScriptBin name ''
              exec ${lib.getExe config.programs.fish.package} -c '${name} $argv' -- "$@"
            ''
          ) (lib.attrNames (removeAttrs config.programs.fish.functions [
            "bg"
            "lg"
            "y"
          ]));

          programs.fish = {
            enable = true;
            package = self'.packages.fish;

            functions = {
              update.body = ''
                ${updateTools}
                nix flake update --flake ~/nix-config --commit-lock-file $argv
              '';

              reb.body = ''
                if not test -s ${config.xdg.configHome}/sops/age/keys.txt
                    echo "${config.xdg.configHome}/sops/age/keys.txt is empty or missing, so secrets, SSH and commit signing would fail. Put the age key in first (REINSTALL.md step 7)."
                    return 1
                end
                ${repoSync}/bin/reposync ~/dotfiles ~/ai_memory ~/nix-config
                or return 1

                set -l target ${if isDarwin then "darwin" else "$hostname"}
                set -l platform ${if isDarwin then "darwin" else "os"}
                set -l repo ~/nix-config
                set -l verb switch
                # A live switch that changes the desktop ends the session, killing nh before it records the generation.
                set -l flip
                switch "$argv[1]"
                    case restart
                        set verb boot; set -e argv[1]
                    case switch
                        set verb boot; set flip 1; set -e argv[1]
                end
                if test (count $argv) -gt 0; set target $argv[1]; end

                ${config.shellHooks.rebSnapshot}

                ${rebSync}/bin/reb-sync pull $repo
                if test $status -eq 3
                    ${rebSync}/bin/reb-sync push $repo $target 3
                    echo "Your settings are saved, but they clash with a newer change. Nothing was changed on this computer."
                    echo "Tell your LLM: fix the conflict-$target branch in nix-config."
                    return 1
                end

                ${self'.packages.archmap}/bin/archmap gen $repo
                and ${self'.packages.archmap}/bin/archmap check $repo
                or begin
                    echo "The code and the Design in ARCHITECTURE.md disagree. Fix the code, or change the Design with approval and run archmap approve. Nothing was changed on this computer."
                    return 1
                end

                set -l desktopFile $repo/modules/hosts/$target/desktop
                set -l oldDesktop
                if set -q flip[1]
                    if not test -f $desktopFile
                        echo "$target has no desktop to switch"
                        return 1
                    end
                    set oldDesktop (string trim < $desktopFile)
                    test "$oldDesktop" = kde; and echo niri > $desktopFile; or echo kde > $desktopFile
                    echo "Switching $target from $oldDesktop to "(string trim < $desktopFile)", then rebooting."
                end

                git -C $repo add -A
                ${lib.optionalString isDarwin ''
                  if test -f /opt/homebrew/bin/agy -a ! -L /opt/homebrew/bin/agy
                      rm -f /opt/homebrew/bin/agy
                  end
                ''}
                if nh $platform $verb $repo -H $target -- --impure
                    test $verb = switch; and begin
                        ${config.shellHooks.rebPostSwitch}
                    end
                    if not git -C $repo diff --cached --quiet
                        git -C $repo commit -q -m "rebuild "(date '+%Y-%m-%d %H:%M:%S')
                        echo "Committed as "(git -C $repo rev-parse --short HEAD)
                    end
                    ${rebSync}/bin/reb-sync push $repo $target 0
                    test $verb = boot; and begin
                        ${config.shellHooks.rebPreBoot}
                    end
                    if test $verb = boot
                        systemctl reboot
                    end
                else
                    set -q flip[1]; and echo $oldDesktop > $desktopFile
                    echo "Rebuild failed. Nothing was pushed."
                    return 1
                end
              '';
              reposync.body = ''
                ${repoSync}/bin/reposync ~/dotfiles ~/ai_memory ~/nix-config
              '';
              bg.body = ''
                if test (count $argv) -eq 0
                    builtin bg
                    return
                end
                xdg-open $argv &>/dev/null &
                disown
              '';
            };
          };

          # fish registers `complete --exclusive bg` for the builtin, which kills path completion.
          xdg.configFile."fish/completions/bg.fish".text = ''
            complete -c bg -e
            complete -c bg -F
          '';
        }
      );
    };
  };
}
