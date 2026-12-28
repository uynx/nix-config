{ self, ... }:
{
  flake.darwinModules.roblox =
    (self.lib.mkBundle { darwin = [ self.darwinModules.robloxCasks ]; }).darwin;
}
