{ self, ... }:
{
  # `(self.lib.gaming "<runner>")` in a host: fex (4 KiB ARM), native (x86).
  flake.lib.gaming =
    runner:
    (self.lib.mkBundle
      {
        fex = {
          nixos = [ self.nixosModules.steamFex ];
          home = [
            self.homeModules.x86Emu
            self.homeModules.steamFex
          ];
        };
        native = {
          nixos = [
            self.nixosModules.steamNative
            self.nixosModules.lact
          ];
          home = [
            self.homeModules.wine
            self.homeModules.mangohud
          ];
        };
      }
      .${runner}
    ).nixos;
}
