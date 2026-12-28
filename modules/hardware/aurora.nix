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
        modules = [
          {
            boot = {
              # At the full panel height the greeter's login box never draws.
              m1n1ExtraOptions = "chosen.aurora,show-notch=0";
              loader = {
                grub.enable = lib.mkForce false;
                efi.efiSysMountPoint = lib.mkForce esp;
                systemd-boot = {
                  enable = lib.mkForce true;
                  configurationLimit = lib.mkForce config.boot.loader.systemd-boot.configurationLimit;
                };
              };
            };
          }
        ];
      };
      esp = config.boot.loader.efi.efiSysMountPoint;
      speakers = minimal.pkgs;
      autoBrightness = "${config.users.users.${self.lib.user.name}.home}/.config/aurora-display-lightrc";
      off = lib.genAttrs' [ "" "-provision" "-seat" "-selfcheck" "-sleep" "-switchtest" ] (
        n: lib.nameValuePair "speakerguardd-v2${n}" { enable = false; }
      );
      auroraTrackpad = pkgs.fetchFromGitHub {
        owner = "aurora-silicon";
        repo = "alarm-aurora";
        rev = "be012da2ee6d1a734b73100db87d07a0ed69a33e";
        hash = "sha256-fZ4on7AnoIPKFKhpFVBuJPvs3Mp7Drryyy+6LRgUrbk=";
      };
      upowerFix =
        rev: hash:
        pkgs.fetchpatch2 {
          url = "https://github.com/aurora-silicon/upower/commit/${rev}.patch?full_index=1";
          excludes = [ "src/linux/integration-test.py" ];
          inherit hash;
        };
      # The speaker-test boot entry runs Aurora's own protection instead.
      legacySpeakers = lib.mkIf (config.specialisation != { });
    in
    {
      imports = [ aurora.nixosModules.hardware ];

      aurora.hardware.substituter.enable = false;

      system.preSwitchChecks = {
        inherit (minimal.config.system.preSwitchChecks) aurora-stage2-dt-abi;
        # Generations that shipped boot.bin as an extra file marked it, and the boot loader install deletes marked files.
        keep-boot-bin = ''
          case "$2" in
            switch | boot) ${pkgs.coreutils}/bin/rm -f ${lib.escapeShellArg esp}/EFI/nixos/.extra-files/m1n1/boot.bin ;;
          esac
        '';
      };
      environment.systemPackages = [ minimal.pkgs.aurora-diag ];

      boot = {
        loader.systemd-boot.extraInstallCommands = lib.getExe (
          pkgs.writeShellApplication {
            name = "install-boot-bin";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.diffutils
            ];
            text = ''
              new=${minimal.config.system.build.auroraStage2}/boot.bin
              live=${lib.escapeShellArg esp}/m1n1/boot.bin
              cmp -s "$new" "$live" && exit
              cp "$live" "$live.prev"
              cp "$new" "$live.tmp"
              sync "$live.prev" "$live.tmp"
              cmp "$new" "$live.tmp"
              mv "$live.tmp" "$live"
              sync -f "$live"
              echo "Installed a new Aurora boot file; the old one is $live.prev"
            '';
          }
        );

        # The default GPU driver renders several times slower on 27.2 GPU firmware. Set both or neither.
        kernelParams = [
          "aurora.g13_g14_support=0"
          "drm_aurora.g13_g14_support=1"
        ];

        # Without keystore_only this driver rewrites Secure Enclave records macOS also uses.
        extraModprobeConfig = "options apple_sep keystore_only=1 xart_guard=2";
        blacklistedKernelModules = [ "apple_sep" ];
      };

      # Nobody has reported Aurora's speakerguardd on this model yet, so use Asahi's protection.
      # Never drop interlock-apply: it keeps them locked unless the whole Asahi speaker chain is installed.
      services.udev.packages = legacySpeakers [ speakers.speakersafetyd-nixpkgs ];
      services.pipewire.wireplumber = legacySpeakers {
        configPackages = [ speakers.aurora-audio-legacy-speakers ];
        extraLv2Packages = [
          speakers.bankstown-lv2
          speakers.lsp-plugins
        ];
      };
      environment.etc = legacySpeakers {
        "aurora/speaker-stack.conf".text = "stack=speakersafetyd\n";
        "aurora/wireplumber-data-dirs".text = "${
          config.systemd.user.services.wireplumber.environment.XDG_DATA_DIRS or ""
        }\n";
      };

      # The speaker self-check reads the amplifiers through debugfs. Remove once AID8 has a playback row upstream.
      specialisation.speaker-test.configuration.boot = {
        kernelParams = lib.mkAfter [ "debugfs=on" ];
        # Sorts above the "nixos" entries in the boot menu.
        loader.systemd-boot.sortKey = "a-speaker-test";
      };

      systemd = {
        packages = legacySpeakers [ speakers.speakersafetyd-nixpkgs ];
        paths = {
          speakerguardd-v2-seat = legacySpeakers { enable = false; };
          aurora-kbd-light-follow = {
            wantedBy = [ "multi-user.target" ];
            pathConfig.PathChanged = autoBrightness;
          };
        };
        user.services = legacySpeakers {
          speakerguardd-v2-graph.enable = false;
          speakerguardd-v2-session.enable = false;
        };
        services = lib.mkMerge [
          (legacySpeakers (
            off
            // {
              aurora-speaker-upgrade.enable = false;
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
            }
          ))
          {
            # It makes every lid close sleep, on the charger too, over the logind settings in aurora-laptop.nix.
            aurora-m5-sleep-policy.enable = false;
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
          }
        ];
      };

      # Swapped into the finished niri, so niri itself does not compile here.
      programs.niri.package = lib.mkForce (
        self.packages.aarch64-linux.niri.wrap {
          package = lib.mkForce (
            pkgs.replaceDirectDependencies {
              drv = pkgs.niri;
              replacements = [
                {
                  oldDependency = lib.getLib pkgs.libinput;
                  newDependency = lib.getLib (
                    pkgs.libinput.overrideAttrs (old: {
                      postPatch = ''
                        ${old.postPatch or ""}
                        for p in ${auroraTrackpad}/packages/libinput/0*.patch; do
                          patch -p1 --fuzz=0 < "$p"
                        done
                      '';
                    })
                  );
                }
              ];
            }
            // {
              inherit (pkgs.niri) meta version;
            }
          );
        }
      );

      # Aurora's build lets Firefox use the video decoder; the wrapper keeps our policies.
      nixpkgs.overlays = [
        (_: prev: { firefox = prev.wrapFirefox aurora.packages.aarch64-linux.firefox { }; })
      ];

      # Without these the battery reads several points below the Mac's own gauge.
      services.upower.package = pkgs.upower.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          (upowerFix "1f174f0388f3144f9c0f082e0db97389f82f3d2f" "sha256-nx+8UHUky+agmKtuTwGfJ2dmfPcZLJ0p+9TZ8eV0pPk=")
          (upowerFix "cb58ebb75f251f21fc6f2771db9d96a770a9a106" "sha256-uUByHGT8H2XNwCLTwZ7VV4MqotobPDU9nbm0TnkQ5e0=")
        ];
      });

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
