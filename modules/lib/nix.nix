{ self, inputs, ... }:
{
  flake.lib = {
    determinateNixOverlay = final: prev: {
      nix = inputs.determinate.inputs.nix.packages.${final.stdenv.hostPlatform.system}.default;
      # Built against our nix it would compile.
      comma = prev.comma.override { inherit (prev) nix; };
    };

    caches = {
      substituters = [
        "https://nix-community.cachix.org"
        "https://install.determinate.systems"
      ];
      publicKeys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM="
      ];
    };

    selfRegistry = home: {
      ${self.lib.user.name}.to = {
        type = "git";
        url = "file://${home}/nix-config";
      };
    };
  };
}
