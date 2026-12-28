{ self, ... }:
let
  bundle = self.lib.mkBundle {
    nixos = [ self.nixosModules.ungoogledChromium ];
    home = [ self.homeModules.firefox ];
    homeLinux = with self.homeModules; [
      braveOrigin
      launchers
      ungoogledChromium
      agentBrowser
    ];
    homeDarwin = with self.homeModules; [
      braveShortcuts
      agentBrowserMac
    ];
    darwin = [ self.darwinModules.brave ];
  };
in
{
  flake.nixosModules.web = bundle.nixos;
  flake.darwinModules.web = bundle.darwin;
}
