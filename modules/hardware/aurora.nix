{ inputs, self, ... }:
{
  flake.nixosModules.hardwareAurora =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      aurora = inputs.nixos-aurora;
      minimal = aurora.nixosConfigurations.aurora-minimal.extendModules {
        # At the full panel height the greeter's login box never draws.
        modules = [ { boot.m1n1ExtraOptions = "chosen.aurora,show-notch=0"; } ];
      };
      stage2 = "${minimal.config.system.build.auroraStage2}/boot.bin";
      splitBoot = config.boot.loader.systemd-boot.xbootldrMountPoint != null;
      speakers = minimal.pkgs;
      autoBrightness = "${config.users.users.${self.lib.user.name}.home}/.config/aurora-display-lightrc";
      off = lib.genAttrs' [ "" "-provision" "-seat" "-selfcheck" "-sleep" "-switchtest" ] (
        n: lib.nameValuePair "speakerguardd-v2${n}" { enable = false; }
      );
    in
    {
      imports = [ aurora.nixosModules.hardware ];

      aurora.hardware.substituter.enable = false;
      environment.systemPackages = [ minimal.pkgs.aurora-diag ];

      boot = {
        loader.systemd-boot = {
          extraFiles = lib.optionalAttrs (!splitBoot) { "m1n1/boot.bin" = stage2; };
          # extraFiles land beside the kernels, and Stage 1 reads only the EFI partition.
          extraInstallCommands = lib.optionalString splitBoot ''
            (
              cd ${config.boot.loader.efi.efiSysMountPoint}/m1n1
              export PATH=${
                lib.makeBinPath [
                  pkgs.coreutils
                  pkgs.diffutils
                ]
              }
              [ -e boot.bin.aurora ] || { cp boot.bin boot.bin.tmp && mv boot.bin.tmp boot.bin.aurora; }
              if ! cmp -s ${stage2} boot.bin; then
                cp ${stage2} boot.bin.tmp
                sync boot.bin.tmp
                mv boot.bin.tmp boot.bin
                sync -f .
              fi
            )
          '';
        };

        # Without keystore_only this driver rewrites Secure Enclave records macOS also uses.
        extraModprobeConfig = "options apple_sep keystore_only=1 xart_guard=2";
        blacklistedKernelModules = [ "apple_sep" ];
      };

      # Aurora's speakerguardd refuses this Mac and holds the speakers at their floor, so use Asahi's protection.
      # Never drop interlock-apply: it keeps them locked unless the whole Asahi speaker chain is installed.
      services.udev.packages = [ speakers.speakersafetyd-nixpkgs ];
      services.pipewire.wireplumber = {
        configPackages = [ speakers.aurora-audio-legacy-speakers ];
        extraLv2Packages = [
          speakers.bankstown-lv2
          speakers.lsp-plugins
        ];
      };
      environment.etc = {
        "aurora/speaker-stack.conf".text = "stack=speakersafetyd\n";
        "aurora/wireplumber-data-dirs".text = "${
          config.systemd.user.services.wireplumber.environment.XDG_DATA_DIRS or ""
        }\n";
      };

      systemd = {
        packages = [ speakers.speakersafetyd-nixpkgs ];
        paths = {
          speakerguardd-v2-seat.enable = false;
          aurora-kbd-light-follow = {
            wantedBy = [ "multi-user.target" ];
            pathConfig.PathChanged = autoBrightness;
          };
        };
        user.services = {
          speakerguardd-v2-graph.enable = false;
          speakerguardd-v2-session.enable = false;
        };
        services = off // {
          aurora-speaker-upgrade.enable = false;
          # It makes every lid close sleep, on the charger too, over the logind settings in asahi.nix.
          aurora-m5-sleep-policy.enable = false;
          speakersafetyd = {
            enable = true;
            overrideStrategy = "asDropin";
            serviceConfig = {
              TimeoutStartSec = "infinity";
              ExecStartPre = [
                # Before login interlock-apply opens a session as the user, which starts the keyring locked.
                (pkgs.writeShellScript "wait-for-wireplumber" ''
                  until ${pkgs.procps}/bin/pgrep -u ${self.lib.user.name} -x wireplumber >/dev/null; do
                    ${pkgs.coreutils}/bin/sleep 1
                  done
                '')
                "+${speakers.aurora-speaker-stack}/bin/aurora-speaker-stack interlock-apply"
              ];
            };
          };
          # The keyboard light has no off setting of its own, so it follows the screen's.
          aurora-kbd-light = {
            overrideStrategy = "asDropin";
            serviceConfig.ExecCondition = "+${pkgs.writeShellScript "auto-brightness-on" ''
              ! ${lib.getExe pkgs.ripgrep} -q '^Enabled=false' ${autoBrightness}
            ''}";
          };
          aurora-kbd-light-follow = {
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "${pkgs.systemd}/bin/systemctl restart aurora-kbd-light.service";
            };
          };
        };
      };

      # The hwmon number changes between boots, and noctalia needs one exact path.
      services.udev.extraRules = ''
        ACTION=="add|change", SUBSYSTEM=="hwmon", ATTR{name}=="macsmc_hwmon", RUN+="${pkgs.coreutils}/bin/ln -sfn /sys%p /run/macsmc-hwmon"
      '';

      home-manager.users.${self.lib.user.name} = {
        home.packages = [
          (pkgs.writeShellApplication {
            name = "auto-brightness";
            runtimeInputs = [
              pkgs.libnotify
              pkgs.ripgrep
            ];
            text = ''
              if rg -q '^Enabled=false' ${autoBrightness}; then
                state=true text=on
              else
                state=false text=off
              fi
              printf '[General]\nEnabled=%s\n' "$state" > ${autoBrightness}
              notify-send "Automatic brightness is $text"
            '';
          })
        ];
        programs.chromium.package = lib.mkForce (
          pkgs.callPackage "${self}/modules/apps/brave-origin/_brave-origin.nix" { auroraVideo = true; }
        );
        xdg.desktopEntries."org.aurorasilicon.Play" = {
          name = "Aurora Play";
          noDisplay = true;
        };
      };

      programs.steam = {
        enable = true;
        package = aurora.packages.aarch64-linux.steam.override {
          extraPreBwrapCmds = builtins.readFile ./_steam-box.sh;
          extraBwrapArgs = [ "\"\${steam_box[@]}\"" ];
        };
      };
      hardware.graphics.enable32Bit = lib.mkForce false;
      services.pipewire.alsa.support32Bit = lib.mkForce false;
    };

  flake.nixosModules.hardwareAuroraSleep =
    { lib, pkgs, ... }:
    {
      systemd = {
        sleep.settings.Sleep = {
          AllowSuspend = lib.mkForce true;
          SuspendState = "mem";
          MemorySleepMode = "";
        };

        # The kernel refuses deep sleep until this driver is bound.
        services.apple-sep = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${pkgs.kmod}/bin/modprobe apple_sep";
          };
        };

        services.lid-sleep = {
          description = "Sleep after 20 idle minutes on battery with the lid closed";
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            ExecStart = lib.getExe (
              pkgs.writeShellApplication {
                name = "lid-sleep";
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.systemd
                ];
                text = builtins.readFile ./_lid-sleep.sh;
              }
            );
            Restart = "on-failure";
          };
        };
      };
    };
}
