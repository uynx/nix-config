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
      autoBrightness = "${config.users.users.${self.lib.user.name}.home}/.config/aurora-display-lightrc";
      # speakerguardd builds with the AID8 row, for aurora-silicon/speakerguardd#519. Remove after the tests.
      speakerRow = pkgs.fetchpatch2 {
        url = "https://github.com/uynx/speakerguardd/commit/e119622b7179dea95348bbefbe55eb21d7dcd53f.patch?full_index=1";
        hash = "sha256-85N3CEvwzEtOI7MlCpYiOCihIdikGIeqanAy4cX2Myg=";
      };
      speakerMain = pkgs.fetchFromGitHub {
        owner = "aurora-silicon";
        repo = "speakerguardd";
        rev = "93d299809411edda74c76d540610239d934529fc";
        hash = "sha256-Fuu+7JOOSfcr7oNHj/vNEfNoiI8RAf7VRpWQbd/ajxA=";
      };
      speakerFixes = pkgs.applyPatches {
        src = speakerMain;
        patches = [
          speakerRow
          ./speaker-mic.patch
          ./speaker-guard.patch
        ];
      };
      testPipewire = lib.optionalAttrs config.speakerTest {
        aurora-pipewire =
          inputs.nixos-aurora-781.nixosConfigurations.aurora-minimal.config.services.pipewire.package;
      };
      speakerPkgs = minimal.pkgs.extend (
        final: prev:
        {
          alsa-utils = final.aurora-alsa-utils;
        }
        // testPipewire
        // lib.optionalAttrs config.speakerTest {
          speakerguardd-v2 = prev.speakerguardd-v2.overrideAttrs (old: {
            src = speakerFixes;
            # Main has no wait-for-desktop unit and no real-time limit files.
            postInstall =
              lib.concatMapStringsSep "\n"
                (
                  l: if lib.hasInfix "50-speakerguardd-rt.conf" l || lib.hasInfix "v2-ready.service" l then ":" else l
                )
                (
                  lib.splitString "\n" (lib.replaceStrings [ " speakerguardd-ready.service" ] [ "" ] old.postInstall)
                );
          });
          aurora-speaker-upgrade = prev.aurora-speaker-upgrade.overrideAttrs {
            src = speakerFixes;
          };
        }
      );
      auroraTrackpad = pkgs.fetchFromGitHub {
        owner = "aurora-silicon";
        repo = "alarm-aurora";
        rev = "4f738f47b8650a5190abbae5cb19d1e780a419cb";
        hash = "sha256-4nsbdZ3B/n0UoSFi3/Bxes1cSd0ubYUvQzC+6fGlwbM=";
      };
      upowerFix =
        rev: hash:
        pkgs.fetchpatch2 {
          url = "https://github.com/aurora-silicon/upower/commit/${rev}.patch?full_index=1";
          excludes = [ "src/linux/integration-test.py" ];
          inherit hash;
        };
    in
    {
      imports = [
        (import "${aurora}/modules/hardware.nix" {
          auroraPkgs = minimal.pkgs // testPipewire;
          auroraSpeakerPkgs = speakerPkgs;
        })
        { options.speakerTest = lib.mkOption { default = false; }; }
      ];

      specialisation.speaker-fixes.configuration = {
        speakerTest = true;
        boot.loader.systemd-boot.sortKey = "a-speaker-fixes";
        systemd.user.services.speakerguardd-v2-ready.enable = false;
      };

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

      systemd = {
        paths = {
          aurora-kbd-light-follow = {
            wantedBy = [ "multi-user.target" ];
            pathConfig.PathChanged = autoBrightness;
          };
        };
        services = {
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
        };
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
                    pkgs.libinput.overrideAttrs (old: rec {
                      # 1.33.0 aborts niri when a palm lifts to a hover. Drop version and src once nixpkgs has 1.33.1.
                      version = "1.33.1";
                      src = pkgs.fetchFromGitLab {
                        domain = "gitlab.freedesktop.org";
                        owner = "libinput";
                        repo = "libinput";
                        rev = version;
                        hash = "sha256-LwAxnx+/nnWavsEXnmYxHkxHukm/wvupmS5enK2ShaA=";
                      };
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
