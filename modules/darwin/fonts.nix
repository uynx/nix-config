{ self, ... }:
{
  flake.darwinModules.fonts =
    { pkgs, ... }:
    {
      fonts.packages = self.lib.fonts pkgs ++ [ pkgs.sketchybar-app-font ];
    };
}
