{ inputs, ... }:
{
  flake.homeModules.paneru =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [ inputs.paneru.homeModules.paneru ];

      services.paneru = {
        enable = true;
        package = inputs.paneru.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ./spring.patch ];
        });
      };

      launchd.agents.paneru.config = {
        AbandonProcessGroup = true;
        EnvironmentVariables = lib.mkForce {
          PANERU_LUA = "${config.home.homeDirectory}/dotfiles/paneru/init.lua";
          PATH = "${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/usr/bin:/bin";
          XDG_CONFIG_HOME =
            if config.xdg.enable then config.xdg.configHome else "${config.home.homeDirectory}/.config";
        };
      };
    };
}
