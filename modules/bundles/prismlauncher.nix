{ self, ... }:
let
  bundle = self.lib.mkBundle {
    home = [ self.homeModules.prismlauncher ];
  };
in
{
  flake.nixosModules.prismlauncher = bundle.nixos;
  flake.darwinModules.prismlauncher = bundle.darwin;
}
