# REINSTALL.md moves this over _hardware-configuration.nix on the new disk. Imported any earlier, this Mac cannot boot.
{ modulesPath, ... }:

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
    loader = {
      efi.efiSysMountPoint = "/efi";
      systemd-boot.xbootldrMountPoint = "/boot";
    };
  };

  fileSystems = {
    "/" = {
      device = "/dev/mapper/cryptroot";
      fsType = "ext4";
    };

    "/boot" = {
      device = "/dev/disk/by-partlabel/nixos-boot";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };

    "/efi" = {
      device = "/dev/disk/by-partuuid/ESP-PARTUUID";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };
  };

  nixpkgs.hostPlatform = "aarch64-linux";
}
