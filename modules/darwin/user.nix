{ self, ... }:
{
  flake.darwinModules.user =
    { pkgs, ... }:
    {
      users.users.${self.lib.user.name} = {
        home = self.lib.user.darwinHome;
        shell = pkgs.bashInteractive;
      };

      system.primaryUser = self.lib.user.name;

      programs.fish.enable = true;

      # nix-darwin sets the shell only for users it created itself.
      system.activationScripts.postActivation.text = ''
        if [ -x "$systemConfig/sw/bin/bash" ]; then
          dscl . -create /Users/${self.lib.user.name} UserShell /run/current-system/sw/bin/bash
        fi
      '';

      environment.shells = with pkgs; [
        fish
        dash
        bash
        bashInteractive
      ];
    };
}
