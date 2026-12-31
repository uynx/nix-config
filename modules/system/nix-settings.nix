{ self, inputs, ... }:
{
  flake.nixosModules.nixSettings = {
    imports = [ inputs.determinate.nixosModules.default ];

    nixpkgs.overlays = [ self.lib.determinateNixOverlay ];

    # Builds at full weight starved x86's traders of memory until it dropped off the network.
    systemd.services.nix-daemon.serviceConfig = {
      Slice = "builds.slice";
      MemoryHigh = "50%";
    };
    # A weight counts only against siblings: inside system.slice builds could still take half the CPU from user.slice.
    systemd.slices.builds.sliceConfig = {
      CPUWeight = 20;
      IOWeight = 20;
    };

    nixpkgs.config.allowUnfree = true;
    nix = {
      channel.enable = false;
      nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];
      registry = self.lib.selfRegistry self.lib.user.home;

      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 7d";
      };
      settings = {
        auto-optimise-store = true;
        extra-experimental-features = [
          "wasm-builtin"
          "cnsa"
        ];
        trusted-users = [ "root" ];
        trust-tarballs-from-git-forges = false;
        substituters = self.lib.caches.substituters;
        trusted-public-keys = self.lib.caches.publicKeys;
      };
    };
  };
}
