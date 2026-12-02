{ inputs, ... }:
{
  flake.homeModules.paneru =
    { config, ... }:
    {
      imports = [ inputs.paneru.homeModules.paneru ];

      services.paneru.enable = true;

      launchd.agents.paneru.config.EnvironmentVariables = {
        PANERU_LUA = "${config.home.homeDirectory}/dotfiles/paneru/init.lua";
        PATH = "${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/usr/bin:/bin";
      };
    };
}
