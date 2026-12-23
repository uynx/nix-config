{ inputs, ... }:
{
  flake.nixosModules.hardwareAurora =
    { lib, ... }:
    let
      aurora = inputs.nixos-aurora;
    in
    {
      imports = [ aurora.nixosModules.hardware ];

      hardware.asahi.enable = lib.mkForce false;

      # This toggle also makes wheel a trusted Nix user, which is root without a password.
      aurora.hardware.substituter.enable = false;

      boot = {
        loader.systemd-boot.extraFiles."m1n1/boot.bin" =
          let
            # At the full panel height the greeter's login box never draws.
            minimal = aurora.nixosConfigurations.aurora-minimal.extendModules {
              modules = [ { boot.m1n1ExtraOptions = "chosen.aurora,show-notch=0"; } ];
            };
          in
          "${minimal.config.system.build.auroraStage2}/boot.bin";

        # Without keystore_only this driver rewrites Secure Enclave records macOS also uses.
        extraModprobeConfig = "options apple_sep keystore_only=1 xart_guard=2";
        blacklistedKernelModules = [ "apple_sep" ];
      };

      # Aurora waits for the GPU itself, and its display node has another path.
      systemd.services.display-manager.preStart = lib.mkForce "";

      programs.steam = {
        enable = true;
        package = aurora.packages.aarch64-linux.steam;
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
