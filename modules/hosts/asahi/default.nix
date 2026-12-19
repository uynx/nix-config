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

      # `reb switch` flips ./desktop between niri and kde, then rebuilds and reboots.
      (
        if builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./desktop) == "kde" then
          desktopKde
        else
          desktopNiri
      )
      android
      (self.lib.gaming "muvm")

      ./_hardware-configuration.nix
      inputs.nixos-apple-silicon.nixosModules.apple-silicon-support

      {
        networking.hostName = "asahi";
        networking.firewall.extraCommands = inputs.nixpkgs.lib.mkAfter ''
          iptables -A nixos-fw -p tcp -s 10.0.0.0/24 --dport 25565 -j nixos-fw-accept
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
      }
      {
        home-manager.users.${self.lib.user.name}.home.sessionVariables.GSK_RENDERER = "gl";
      }
      { home-manager.users.${self.lib.user.name}.imports = [ self.homeModules.braveVpnTz ]; }
      {
        home-manager.users.${self.lib.user.name} =
          { pkgs, ... }:
          {
            # Same as niri: this keyboard has no Print key.
            programs.plasma.shortcuts."services/org.kde.spectacle.desktop" = {
              RectangularRegionScreenShot = inputs.nixpkgs.lib.mkForce [
                "Meta+S"
                "Meta+Shift+S"
              ];
              FullScreenScreenShot = "Meta+Ctrl+S";
            };
            systemd.user.services.mic-gain = {
              Unit = {
                Description = "Set mic gain to avoid int16 clipping";
                After = [ "wireplumber.service" ];
              };
              Service = {
                Type = "oneshot";
                ExecStart = "${pkgs.writeShellScript "mic-gain" ''
                  for _ in 1 2 3 4 5; do
                    id=$(${pkgs.pipewire}/bin/pw-dump | ${pkgs.jq}/bin/jq -r '.[] | select(.info.props."node.name" == "effect_output.j314-mic") | .id' | head -n1)
                    if [ -n "$id" ]; then
                      ${pkgs.wireplumber}/bin/wpctl set-mute "$id" 0
                      ${pkgs.wireplumber}/bin/wpctl set-volume "$id" 0.10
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
    ];
  };
}
