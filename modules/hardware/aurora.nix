{ inputs, ... }:
{
  flake.nixosModules.hardwareAurora =
    { lib, pkgs, ... }:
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
          "${aurora.nixosConfigurations.aurora-minimal.config.system.build.auroraStage2}/boot.bin";

        # On an M1 Pro this driver rewrites a Secure Enclave record macOS also uses.
        extraModprobeConfig = "install apple_sep ${pkgs.coreutils}/bin/false";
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
}
