_: {
  flake.nixosModules.hardwareAuroraLaptop = { lib, ... }: {
    boot = {
      loader.systemd-boot = {
        enable = true;
        configurationLimit = 10;
      };
      initrd.luks.devices.cryptroot.allowDiscards = true;

      kernelParams = [
        "zswap.enabled=1"
        "zswap.max_pool_percent=25"
        "zswap.shrinker_enabled=1"
      ];
      kernel.sysctl = {
        "vm.swappiness" = 100;
        "vm.page-cluster" = 0;
        "vm.vfs_cache_pressure" = 50;
      };

      extraModprobeConfig = ''
        options hid_apple iso_layout=0
        options uvcvideo quirks=0x80
      '';
    };

    systemd = {
      # zstd is a module in Aurora's kernel, so the boot parameter comes too early and falls back to lzo.
      tmpfiles.rules = [ "w /sys/module/zswap/parameters/compressor - - - - zstd" ];

      services.display-manager.serviceConfig.TimeoutStartSec = "60s";

      # Without the apple_sep driver that hardwareAuroraSleep loads, deep sleep resets the Mac.
      sleep.settings.Sleep.AllowSuspend = false;

      # The Mac's watchdog cannot count past 178 s, so the 10 minute default never fires on a stuck reboot.
      settings.Manager = {
        RuntimeWatchdogSec = "2min";
        RebootWatchdogSec = "2min";
        KExecWatchdogSec = "2min";
      };
    };

    services.logind.settings.Login = {
      HandleLidSwitch = "lock";
      HandleLidSwitchExternalPower = "lock";
      HandlePowerKey = "lock";
    };

    environment.etc."libinput/local-overrides.quirks".text = ''
      [Apple Laptop Touchpad (SPI) palm]
      MatchUdevType=touchpad
      MatchBus=spi
      MatchVendor=0x05AC
      AttrPalmSizeThreshold=1000
    '';

    swapDevices = [
      {
        device = "/swapfile";
        size = 16384;
      }
      # A second file, because resizing /swapfile needs swapoff while heavy jobs have it in use.
      {
        device = "/swapfile2";
        size = 16384;
      }
    ];
  };
}
