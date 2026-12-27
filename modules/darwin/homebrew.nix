{ self, ... }:
{
  flake.darwinModules.homebrew = {
    homebrew = {
      enable = true;
      greedyCasks = true;
      onActivation = {
        autoUpdate = true;
        upgrade = true;
        # Deletes a dropped app's settings and logins too: rebuild once with "uninstall" when moving an app to nixpkgs.
        cleanup = "zap";
      };
    };

    home-manager.users.${self.lib.user.name}.shellHooks.update = [ "brew update && brew upgrade" ];
  };
}
