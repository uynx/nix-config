{ self, ... }:
let
  wm = "paneru";
in
{
  flake.darwinModules.desktopMacos =
    (self.lib.mkBundle {
      darwin = [ self.darwinModules.sketchybar ];
      home = with self.homeModules; [
        self.homeModules.${wm}
        launchersMacos
        sketchybar
        jankyborders
        screenCorners
        desktoppr
        duti
      ];
    }).darwin;
}
