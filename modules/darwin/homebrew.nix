{ self, ... }:
{
  flake.darwinModules.homebrew = {
    homebrew = {
      enable = true;
      greedyCasks = true;
      onActivation = {
        autoUpdate = true;
        upgrade = true;
        # Not "zap": it also deletes the settings and logins of any app dropped from the list.
        cleanup = "uninstall";
      };
    };

    home-manager.users.${self.lib.user.name}.shellHooks.update = [ "brew update && brew upgrade" ];
  };
}
