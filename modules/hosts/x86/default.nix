{ self, inputs, ... }:
{
  flake.nixosConfigurations.x86 = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = { inherit inputs; };
    modules = with self.nixosModules; [
      standard
      siteBlock
      predictionMarkets
      hardwareX86
      unattended

      # `reb switch` flips ./desktop between niri and kde, then rebuilds and reboots.
      (
        if builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./desktop) == "kde" then
          desktopKde
        else
          desktopNiri
      )
      (self.lib.gaming "native")

      inputs.lanzaboote.nixosModules.lanzaboote
      ./_hardware-configuration.nix

      {
        networking.hostName = "x86";
        security.sudo.wheelNeedsPassword = false;
      }
      # The login keyring's password is blank, or autologin leaves it locked and Brave prompts.
      {
        services.displayManager.autoLogin = {
          enable = true;
          user = self.lib.user.name;
        };
      }
      {
        home-manager.users.${self.lib.user.name} =
          { config, pkgs, ... }:
          {
            # Noctalia merges its folder's *.toml alphabetically, so this must sort after config.toml.
            xdg.configFile."noctalia/host.toml".source =
              config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/nix-config/modules/apps/noctalia/x86.toml";
            systemd.user.services.mic-gain = {
              Unit = {
                Description = "Set mic gain to avoid int16 clipping";
                After = [ "wireplumber.service" ];
              };
              Service = {
                Type = "oneshot";
                ExecStart = "${pkgs.writeShellScript "mic-gain" ''
                  for _ in 1 2 3 4 5; do
                    id=$(${pkgs.pipewire}/bin/pw-dump | ${pkgs.jq}/bin/jq -r '.[] | select(.info.props."node.name" == "alsa_input.usb-BLUE_MICROPHONE_Blue_Snowball_201305-00.analog-stereo") | .id' | head -n1)
                    if [ -n "$id" ]; then
                      ${pkgs.wireplumber}/bin/wpctl set-mute "$id" 0
                      ${pkgs.wireplumber}/bin/wpctl set-volume "$id" 0.30
                      exit 0
                    fi
                    sleep 1
                  done
                  exit 1
                ''}";
              };
              Install.WantedBy = [ "default.target" ];
            };
          };
      }
      {
        boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
      }
      {
        # Uncapped turbo hit 93°C within 3 min at full load (reset unclean twice at 95-98°C); 89% held 84°C in the test but spiked to 92°C under jobs; 84% (L7-54, 2026-11-11).
        systemd.tmpfiles.rules = [
          "w /sys/devices/system/cpu/intel_pstate/no_turbo - - - - 0"
          "w /sys/devices/system/cpu/intel_pstate/max_perf_pct - - - - 84"
        ];
      }
      {
        # memory_recursiveprot caps pm-live.slice's MemoryLow (prediction_markets ops/run.sh, 30% of RAM) at every ancestor's; with none here the live arms got no protection from the jobs.
        systemd.slices = {
          user = {
            overrideStrategy = "asDropin";
            sliceConfig.MemoryLow = "12G";
          };
          "user-1000" = {
            overrideStrategy = "asDropin";
            sliceConfig.MemoryLow = "12G";
          };
        };
        systemd.services."user@1000" = {
          overrideStrategy = "asDropin";
          restartIfChanged = false;
          serviceConfig.MemoryLow = "12G";
        };
        # Uncapped batch reads stalled the order loop's ext4 writes 20 s and tripped its watchdog (prediction_markets ALARMS-1130).
        systemd.user.slices."pm-heavy" = {
          overrideStrategy = "asDropin";
          sliceConfig.IOReadBandwidthMax = "/ 100M";
        };
      }
      {
        services.udev.extraRules = ''
          SUBSYSTEM=="leds", KERNEL=="phy0-led", ATTR{trigger}="none", ATTR{brightness}="0"
        '';
      }
      (
        let
          key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEUYRYdgXB3O1EvWT1v9pohkK5ylBjpw2aBDViQTia7c";
        in
        {
          services.openssh = {
            enable = true;
            openFirewall = false;
            settings.PasswordAuthentication = false;
            settings.KbdInteractiveAuthentication = false;
            settings.PermitRootLogin = "no";
          };
          users.users.${self.lib.user.name}.openssh.authorizedKeys.keys = [ key ];
        }
      )
    ];
  };
}
