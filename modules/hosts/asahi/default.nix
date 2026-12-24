{ self, inputs, ... }:
{
  flake.nixosConfigurations.asahi = inputs.nixpkgs.lib.nixosSystem {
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

      # The `aurora` command flips ./platform between asahi, aurora and aurora-sleep, then rebuilds and reboots.
      {
        imports =
          {
            asahi = [ ];
            aurora = [ hardwareAurora ];
            aurora-sleep = [
              hardwareAurora
              hardwareAuroraSleep
            ];
          }
          .${builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./platform)};
      }

      ./_hardware-configuration.nix
      inputs.nixos-apple-silicon.nixosModules.apple-silicon-support

      {
        networking.hostName = "asahi";
        time.timeZone = inputs.nixpkgs.lib.mkForce "America/Chicago";
        obscura.exitCity = "us/dal";
        networking.firewall.extraCommands = inputs.nixpkgs.lib.mkAfter ''
          # SimpleX Link a mobile (5226 is used by the assistant bridge tunnel).
          iptables -A nixos-fw -p tcp -s 10.0.0.0/8 --dport 5227 -j nixos-fw-accept
          iptables -A nixos-fw -p tcp -s 172.16.0.0/12 --dport 5227 -j nixos-fw-accept
          iptables -A nixos-fw -p tcp -s 192.168.0.0/16 --dport 5227 -j nixos-fw-accept
        '';
      }
      # Drop j314 lookahead latency, remove uclamp=128/duplicate module-rt, and grant SCHED_FIFO without rtkit boot race.
      (
        let
          rtLimits = {
            LimitRTPRIO = 88;
            LimitNICE = -15;
          };
          oldRtBlock = ''
            # Clamp util to keep Pipewire on ecores
            context.modules = [
            	{ name = libpipewire-module-rt
                    args = {
                        nice.level    = -11
                        #rt.prio      = 88
                        #rt.time.soft = -1
                        #rt.time.hard = -1
                        uclamp.min = 0
                        uclamp.max = 128
                    }
                    flags = [ ifexists nofail ]
                }
            ]'';
          pwRtArgs = ''
            module.rt.args = {
                rt.time.soft = 2000000
                rt.time.hard = 2000000
            }'';
          wpRtArgs = ''
            module.rt.args = {
                nice.level   = -11
                rt.prio      = 88
                rt.time.soft = 2000000
                rt.time.hard = 2000000
            }'';
        in
        {
          nixpkgs.overlays = [
            (final: prev: {
              asahi-audio = prev.asahi-audio.overrideAttrs (old: {
                postInstall = (old.postInstall or "") + ''
                  substituteInPlace "$out/share/asahi-audio/j314/graph.json" \
                    --replace-fail '"sla_0": 5.0,' '"sla_0": 0.0,' \
                    --replace-fail '"sla": 5.0,' '"sla": 0.250,'
                  for f in \
                    "$out/share/pipewire/pipewire.conf.d/99-asahi.conf" \
                    "$out/share/pipewire/pipewire-pulse.conf.d/99-asahi.conf"; do
                    substituteInPlace "$f" \
                      --replace-fail 'default.clock.rate = 48000' $'default.clock.rate = 48000\n\tdefault.clock.max-quantum = 1024' \
                      --replace-fail ${final.lib.escapeShellArg oldRtBlock} ${final.lib.escapeShellArg pwRtArgs}
                  done
                  substituteInPlace "$out/share/wireplumber/wireplumber.conf.d/99-asahi.conf" \
                    --replace-fail ${final.lib.escapeShellArg oldRtBlock} ${final.lib.escapeShellArg wpRtArgs}
                '';
              });
            })
          ];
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
          { config, ... }:
          {
            # Noctalia merges its folder's *.toml alphabetically, so this must sort after config.toml.
            xdg.configFile."noctalia/host.toml".source =
              config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/nix-config/modules/apps/noctalia/asahi.toml";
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
          set -l file ~/nix-config/modules/hosts/asahi/platform
          set -l now (string trim < $file)
          set -l want
          switch "$argv"
              case on
                  set want aurora
              case off
                  set want asahi
              case 'sleep on' 'sleep off'
                  if test $now = asahi
                      echo "Sleep needs Aurora. Run aurora on first."
                      return 1
                  end
                  set want (test "$argv" = 'sleep on'; and echo aurora-sleep; or echo aurora)
              case '*'
                  echo "aurora on         use Aurora's kernel and boot file"
                  echo "aurora off        go back to Asahi"
                  echo "aurora sleep on   also sleep after 20 idle minutes on battery with the lid closed"
                  echo "aurora sleep off  stay on Aurora without sleep"
                  echo "Each one rebuilds and restarts. This Mac is set to $now."
                  return
          end
          if test $now = $want
              echo "Already set to $want."
              return
          end
          if test $now = asahi
              sudo cp /boot/m1n1/boot.bin /boot/m1n1/boot.bin.asahi
              and sudo cmp /boot/m1n1/boot.bin /boot/m1n1/boot.bin.asahi
              and sync
              or begin
                  echo "Could not back up the boot file. Nothing was changed."
                  return 1
              end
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
