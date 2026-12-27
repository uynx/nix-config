# REINSTALL.md moves this over _hardware-configuration.nix on the new disk. Imported any earlier, this Mac cannot boot.
{ lib, modulesPath, ... }:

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
      luks.devices."cryptroot".device = "/dev/disk/by-partlabel/nixos-luks";
    };
    # Firmware leaves this partition room for two kernels, and U-Boot's systemd-boot finds none on another partition.
    loader.systemd-boot.configurationLimit = lib.mkForce 2;
  };

  fileSystems = {
    "/" = {
      device = "/dev/mapper/cryptroot";
      fsType = "ext4";
    };

    "/boot" = {
      device = "/dev/disk/by-partuuid/ESP-PARTUUID";
      fsType = "vfat";
      options = [
        "fmask=0022"
        "dmask=0022"
      ];
    };
  };

  nixpkgs.hostPlatform = "aarch64-linux";
}
