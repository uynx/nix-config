{ self, inputs, ... }:
let
  key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEUYRYdgXB3O1EvWT1v9pohkK5ylBjpw2aBDViQTia7c";
  user = self.lib.user.name;
in
{
  flake.nixosConfigurations.agent = inputs.nixpkgs.lib.nixosSystem {
    specialArgs = { inherit inputs; };
    modules = with self.nixosModules; [
      standard
      predictionMarkets
      unattended
      personalAssistant
      siteBlock
      # `reb switch` flips ./desktop between niri and kde; kde because RustDesk needs KWin's RemoteDesktop portal.
      (
        if builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./desktop) == "kde" then
          desktopKde
        else
          desktopNiri
      )
      (self.lib.gaming "native")

      inputs.disko.nixosModules.disko
      inputs.lanzaboote.nixosModules.lanzaboote
      ./_disko.nix
      ./_hardware-configuration.nix

      (
        {
          config,
          lib,
          pkgs,
          ...
        }:
        {
          networking.hostName = "agent";
          nixpkgs.hostPlatform = "x86_64-linux";

          boot = {
            loader.efi.canTouchEfiVariables = true;
            # Keys enroll on the first boot with the firmware in Secure Boot setup mode.
            lanzaboote = {
              enable = true;
              pkiBundle = "/var/lib/sbctl";
              configurationLimit = 10;
              autoGenerateKeys.enable = true;
              autoEnrollKeys.enable = true;
            };
            # TPM slot is enrolled by hand against PCR 7 once Secure Boot is on; the passphrase stays as fallback.
            initrd.luks.devices.cryptroot.crypttabExtraOpts = [ "tpm2-device=auto" ];
            kernelPackages = pkgs.linuxPackages_latest;
            # MSI's DSDT throws harmless ACPI errors that print over the passphrase prompt.
            consoleLogLevel = 3;
            # zram in front of a lower-priority swapfile fills with cold pages and spills hot ones to disk (LRU inversion).
            kernelParams = [
              "zswap.enabled=1"
              "zswap.compressor=zstd"
              "zswap.max_pool_percent=25"
              "zswap.shrinker_enabled=1"
              # The ACPI reset and reboot=pci both hang this MSI after systemd-shutdown; do not go back to either.
              "reboot=efi"
            ];
            # The battery covers power cuts; unattended's 3 s flush kept the /data hard drive seeking nonstop.
            kernel.sysctl = {
              "vm.dirty_expire_centisecs" = lib.mkForce 3000;
              "vm.dirty_writeback_centisecs" = lib.mkForce 1500;
            };
          };
          environment.systemPackages = [
            pkgs.sbctl
            # systemd's own reboot has left this laptop powered on but dead, so this sends what KDE's Restart button sends; never fall back to systemd's.
            (lib.hiPrio (
              pkgs.writeShellScriptBin "reboot" ''
                [ "$(id -u)" = 0 ] && set -- -M ${user}@ || set --
                exec ${pkgs.systemd}/bin/busctl --user "$@" call org.kde.Shutdown /Shutdown org.kde.Shutdown logoutAndReboot
              ''
            ))
          ];
          systemd.services.status-leds = {
            description = "Hold the disk and battery LEDs dark and the fans off, with the CPU as fast as its heat allows";
            wantedBy = [ "multi-user.target" ];
            serviceConfig = {
              ExecStart = "${pkgs.python3}/bin/python3 -I ${./status-leds.py}";
              Restart = "on-failure";
              RestartSec = 30;
            };
          };
          security.sudo.wheelNeedsPassword = false;
          environment.variables.AGENT_OWNS_MACHINE = "1";

          hardware = {
            enableRedistributableFirmware = true;
            graphics.enable = true;
            nvidia = {
              package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
              open = false;
              modesetting.enable = true;
            };
          };
          services.xserver = {
            enable = true;
            videoDrivers = [ "nvidia" ];
            # No monitor is ever attached; without this nvidia creates no display at all.
            deviceSection = ''
              Option "AllowEmptyInitialConfiguration" "true"
            '';
          };

          # Unattended box: RustDesk needs a logged-in session, and it must never sleep.
          services.displayManager.autoLogin = {
            enable = true;
            inherit user;
          };
          # memory_recursiveprot caps pm-live.slice's MemoryLow (prediction_markets ops/run.sh) at every ancestor's.
          systemd.slices = {
            user = {
              overrideStrategy = "asDropin";
              sliceConfig.MemoryLow = "5G";
            };
            "user-1000" = {
              overrideStrategy = "asDropin";
              sliceConfig.MemoryLow = "5G";
            };
          };
          systemd.services."user@1000" = {
            overrideStrategy = "asDropin";
            restartIfChanged = false;
            serviceConfig.MemoryLow = "5G";
          };
          # With turbo on the CPU sat at 95 to 97 C under the lanes' load, 3 C below its shutdown trip; off, it holds near 72 C.
          systemd.tmpfiles.rules = [
            "w /sys/devices/system/cpu/intel_pstate/no_turbo - - - - 1"
          ];
          systemd.sleep.settings.Sleep.AllowSuspend = false;
          services.logind.settings.Login.HandleLidSwitch = "ignore";

          # Autologin types no password, so an encrypted login keyring would prompt on every boot.
          home-manager.users.${user} =
            {
              config,
              lib,
              pkgs,
              ...
            }:
            let
              kalshiDesktop = ''
                [Desktop Entry]
                Type=Application
                Name=Kalshi Dashboard
                Icon=chromium
                Exec=${pkgs.ungoogled-chromium}/bin/chromium --user-data-dir=${config.home.homeDirectory}/.local/share/agent-browser-venues/profile --no-first-run --no-default-browser-check --password-store=basic --ozone-platform=wayland https://kalshi.com/portfolio
                Terminal=false
                StartupNotify=true
                Categories=Network;Finance;
              '';
            in
            {
              shellHooks.rebPreBoot = lib.mkAfter ''
                reboot; and return 0
                echo "The desktop did not accept the restart. Click Restart in its menu; do not run systemctl reboot, which hangs this laptop."
                return 1
              '';

              home = {
                file = {
                  "Desktop/Kalshi Dashboard.desktop" = {
                    text = kalshiDesktop;
                    executable = true;
                  };
                  ".local/share/applications/kalshi-dashboard.desktop".text = kalshiDesktop;
                  # Under worker load the mail scan outlasts its 300 s limit without this.
                  ".config/systemd/user/app-org.chromium.Chromium-.scope.d/cpu.conf".text = ''
                    [Scope]
                    CPUWeight=2000
                  '';
                };

                activation.plainLoginKeyring = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                  k=${config.home.homeDirectory}/.local/share/keyrings/login.keyring
                  [ -e "$k" ] || run install -Dm600 ${pkgs.writeText "login.keyring" ''
                    [keyring]
                    display-name=login
                    ctime=0
                    mtime=0
                    lock-on-idle=false
                    lock-after=false
                  ''} "$k"
                '';
              };

              programs.plasma.kscreenlocker = {
                autoLock = false;
                lockOnResume = false;
              };

              # RustDesk raises KDE's "Remote Control Requested" box on every connect and nobody sits at this machine; the key is sent only once the box is the active window.
              programs.plasma.configFile.kwinrc.Plugins.rdallowEnabled = true;
              xdg.dataFile."kwin/scripts/rdallow/metadata.json".text = builtins.toJSON {
                KPackageStructure = "KWin/Script";
                KPlugin = {
                  Id = "rdallow";
                  Name = "rdallow";
                };
              };
              xdg.dataFile."kwin/scripts/rdallow/contents/code/main.js".text = ''
                function allow(w) {
                  if (w.rdDone || w.resourceClass !== "org.freedesktop.impl.portal.desktop.kde" || w.caption !== "Remote Control Requested") return;
                  workspace.activeWindow = w;
                  if (workspace.activeWindow !== w) return;
                  w.rdDone = true;
                  callDBus("org.freedesktop.systemd1", "/org/freedesktop/systemd1", "org.freedesktop.systemd1.Manager", "StartUnit", "rdallow.service", "replace");
                }
                function watch(w) {
                  allow(w);
                  w.captionChanged.connect(function () { allow(w); });
                }
                workspace.windowAdded.connect(watch);
                workspace.windowList().forEach(watch);
              '';
              home.activation.rdallowLoad = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
                q=${pkgs.kdePackages.qttools}/bin/qdbus
                if $q org.kde.KWin /Scripting >/dev/null 2>&1; then
                  $q org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript rdallow >/dev/null || true
                  id=$($q org.kde.KWin /Scripting org.kde.kwin.Scripting.loadScript ${config.home.homeDirectory}/.local/share/kwin/scripts/rdallow/contents/code/main.js rdallow)
                  $q org.kde.KWin /Scripting/Script$id org.kde.kwin.Script.run >/dev/null
                fi
              '';
              systemd.user.services.rdallow = {
                Unit.Description = "Press Enter on the focused RustDesk remote-control box";
                Service = {
                  Type = "oneshot";
                  Environment = "YDOTOOL_SOCKET=/run/ydotoold/socket";
                  ExecStart = "${pkgs.runtimeShell} -c 'sleep 0.7; exec ${pkgs.ydotool}/bin/ydotool key 28:1 28:0'";
                };
              };

              systemd.user.services.claude-agent = {
                Unit.Description = "Claude Code agent in tmux session 'agent'";
                Service = {
                  Type = "forking";
                  Environment = [
                    "AGENT_OWNS_MACHINE=1"
                    "PATH=/run/wrappers/bin:/etc/profiles/per-user/${user}/bin:/run/current-system/sw/bin"
                  ];
                  ExecStart = "/etc/profiles/per-user/${user}/bin/tmux new-session -d -s agent -c ${self.lib.pm.root} 'claude --continue; exec fish'";
                  ExecStop = "/etc/profiles/per-user/${user}/bin/tmux kill-session -t agent";
                };
                Install.WantedBy = [ "default.target" ];
              };
            };

          sops.secrets.agent-data-key = { };
          environment.etc.crypttab.text = ''
            cryptdata /dev/disk/by-partlabel/disk-data-luks ${config.sops.secrets.agent-data-key.path} nofail
          '';

          services.openssh = {
            enable = true;
            openFirewall = false;
            settings.PasswordAuthentication = false;
            settings.KbdInteractiveAuthentication = false;
            settings.PermitRootLogin = "no";
          };
          users.users.${user} = {
            openssh.authorizedKeys.keys = [ key ];
            linger = true;
          };

          swapDevices = [
            {
              device = "/swapfile";
              size = 32768;
            }
          ];
        }
      )
    ];
  };
}
