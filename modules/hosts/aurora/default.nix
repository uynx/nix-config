{ self, inputs, ... }:
{
  # Until the laptop has rebuilt under its new name, its plain `reb` still asks for this one.
  flake.nixosConfigurations.asahi = self.nixosConfigurations.aurora;

  flake.nixosConfigurations.aurora = inputs.nixpkgs.lib.nixosSystem {
    system = "aarch64-linux";
    specialArgs = { inherit inputs; };
    modules = with self.nixosModules; [
      standard
      siteBlock
      assistantSsh
      hardwareAsahi
      cpuBatteryCap
      predictionMarkets
      minecraftServer

      # `reb switch` flips ./desktop between niri and kde, then rebuilds and reboots.
      (
        if builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./desktop) == "kde" then
          desktopKde
        else
          desktopNiri
      )
      android

      hardwareAurora
      # `aurora sleep on|off` flips ./platform, then rebuilds and reboots.
      {
        imports = inputs.nixpkgs.lib.optional (
          builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./platform) == "aurora-sleep"
        ) hardwareAuroraSleep;
      }

      ./_hardware-configuration.nix

      {
        networking.hostName = "aurora";
        time.timeZone = inputs.nixpkgs.lib.mkForce "America/Chicago";
        obscura.exitCity = "us/dal";
        networking.firewall.extraCommands = inputs.nixpkgs.lib.mkAfter ''
          # SimpleX Link a mobile (5226 is used by the assistant bridge tunnel).
          iptables -A nixos-fw -p tcp -s 10.0.0.0/8 --dport 5227 -j nixos-fw-accept
          iptables -A nixos-fw -p tcp -s 172.16.0.0/12 --dport 5227 -j nixos-fw-accept
          iptables -A nixos-fw -p tcp -s 192.168.0.0/16 --dport 5227 -j nixos-fw-accept
        '';
      }
      # Grant the audio units SCHED_FIFO without the rtkit boot race.
      (
        let
          rtLimits = {
            LimitRTPRIO = 88;
            LimitNICE = -15;
          };
        in
        {
          # Hard cap on user@1000 lets the three audio units raise soft limits while other user processes stay at 0.
          systemd.services."user@1000" = {
            overrideStrategy = "asDropin";
            serviceConfig = {
              LimitRTPRIO = "0:88";
              LimitNICE = "+0:-15";
            };
          };
          systemd.user.services.pipewire.serviceConfig = rtLimits;
          systemd.user.services.wireplumber.serviceConfig = rtLimits;
          systemd.user.services.pipewire-pulse.serviceConfig = rtLimits;
        }
      )
      # SDDM's Weston runs the 3024x1890 panel at scale 1, so the stock 24 px cursor is tiny.
      { services.displayManager.sddm.settings.Theme.CursorSize = 48; }
      {
        boot.binfmt.emulatedSystems = [ "x86_64-linux" ];

        # Without this Aurora's kernel compiles here.
        nix.settings = {
          substituters = [ "https://pkgs.aurorasilicon.org/nixos-aurora/cache" ];
          trusted-public-keys = [ "aurora-nixos-1:ZxmPNEWsrzgXai+W+dlTE8cachb1xaatfXKK8X8go14=" ];
        };

        virtualisation.docker = {
          enable = true;
          enableOnBoot = false;
          daemon.settings.builder.gc = {
            enabled = true;
            defaultKeepStorage = "10GB";
          };
        };
      }
      {
        home-manager.users.${self.lib.user.name}.home.sessionVariables.GSK_RENDERER = "gl";
      }
      { home-manager.users.${self.lib.user.name}.imports = [ self.homeModules.braveVpnTz ]; }
      {
        home-manager.users.${self.lib.user.name} =
          { lib, ... }:
          {
            # Browsers refuse a profile whose leftover lock names another host. Drop after the first boot as aurora.
            home.activation.clearOldHostLocks = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              for lock in ~/.config/*/SingletonLock ~/.config/BraveSoftware/*/SingletonLock ~/.local/share/agent-browser/*/SingletonLock; do
                owner=$(readlink "$lock" || true)
                case $owner in
                  asahi-*) kill -0 "''${owner##*-}" 2>/dev/null || run rm "$lock" ;;
                esac
              done
            '';
          };
      }
      {
        home-manager.users.${self.lib.user.name} =
          { config, ... }:
          {
            # Noctalia merges its folder's *.toml alphabetically, so this must sort after config.toml.
            xdg.configFile."noctalia/host.toml".source =
              config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/nix-config/modules/apps/noctalia/aurora.toml";
          };
      }
      {
        # Inside the box root's files look unowned, and ssh then refuses these two includes.
        programs.ssh.systemd-ssh-proxy.enable = false;
        virtualisation.libvirtd.sshProxy = false;

        home-manager.users.${self.lib.user.name} =
          { config, ... }:
          {
            agentBox.hide = [
              (builtins.dirOf config.sops.age.keyFile)
              config.sops.defaultSecretsMountPoint
              "${config.xdg.configHome}/BraveSoftware"
              "${config.xdg.configHome}/chromium/Default/Cookies"
              "${config.xdg.configHome}/chromium/Default/Login Data"
              "${config.xdg.configHome}/Bitwarden"
              "${config.xdg.configHome}/Bitwarden CLI"
              "${config.home.homeDirectory}/.mozilla"
            ];
          };
      }
      {
        home-manager.users.${self.lib.user.name}.programs.fish.functions.aurora.body = ''
          set -l file ~/nix-config/modules/hosts/aurora/platform
          set -l now (string trim < $file)
          set -l want
          switch "$argv"
              case 'sleep on'
                  set want aurora-sleep
              case 'sleep off'
                  set want aurora
              case '*'
                  echo "aurora sleep on   sleep after 20 idle minutes on battery with the lid closed"
                  echo "aurora sleep off  never sleep"
                  echo "Each one rebuilds and restarts. This Mac is set to $now."
                  return
          end
          if test $now = $want
              echo "Already set to $want."
              return
          end
          echo $want > $file
          reb restart
          or begin
              echo $now > $file
              echo "The build failed, so this Mac stays on $now."
              return 1
          end
        '';
      }
      {
        home-manager.users.${self.lib.user.name} = {
          # Same as niri: this keyboard has no Print key.
          programs.plasma.shortcuts."services/org.kde.spectacle.desktop" = {
            RectangularRegionScreenShot = inputs.nixpkgs.lib.mkForce [
              "Meta+S"
              "Meta+Shift+S"
            ];
            FullScreenScreenShot = "Meta+Ctrl+S";
          };
        };
      }
    ];
  };
}
