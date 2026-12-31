# REINSTALL.md moves this over _hardware-configuration.nix on the new disk. Imported any earlier, this Mac cannot boot.
{ lib, modulesPath, ... }:

let
  # While this file exists, anyone holding the Mac boots into the desktop with no password.
  key = "/etc/cryptroot.key";
  unattended = builtins.pathExists key;
in
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot = {
    initrd = {
      availableKernelModules = [
        "usb_storage"
        "sdhci_pci"
      ];
      luks.devices."cryptroot" = {
        device = "/dev/disk/by-partlabel/nixos-luks";
        keyFile = lib.mkIf unattended "/cryptroot.key";
      };
      secrets = lib.mkIf unattended { "/cryptroot.key" = key; };
    };
    # Firmware leaves this partition room for two kernels, and U-Boot's systemd-boot finds none on another partition.
    loader.systemd-boot.configurationLimit = lib.mkForce 2;
  };

  services.displayManager.autoLogin = lib.mkIf unattended {
    enable = true;
    user = "uynx";
  };

  fileSystems = {
    "/" = {
      device = "/dev/mapper/cryptroot";
      fsType = "ext4";
    };

    "/boot" = {
      device = "/dev/disk/by-partuuid/04375b94-b391-4b53-8362-70b183b99cb0";
      fsType = "vfat";
      options = [
        "fmask=0022"
        "dmask=0022"
      ];
    };
  };

  nixpkgs.hostPlatform = "aarch64-linux";
}
