{ self, ... }:
{
  flake.nixosModules.core = { pkgs, ... }: {
    imports = with self.nixosModules; [
      nixSettings
      locale
      networking
      dnscrypt
      security
      audio
      bluetooth
      fonts
      user
      nixLd
      fish
    ];

    environment.etc.nixos.source = "${self.lib.user.home}/nix-config";

    environment.systemPackages = with pkgs; [
      git
      vim
      wget
      curl
      brightnessctl
    ];

    systemd.tmpfiles.rules = [ "L+ /bin/dash - - - - ${pkgs.dash}/bin/dash" ];
    # nixpkgs turns /bin into a link, and activation fails while our dash link is still in the old folder.
    system.activationScripts = {
      emptyBin = ''
        [ -L /bin ] || rm -f /bin/dash
        if [ -d /.bin.tmp ] && [ ! -L /.bin.tmp ]; then
          rm -f /.bin.tmp/dash /.bin.tmp/bin
          rmdir /.bin.tmp
        fi
      '';
      binsh.deps = [ "emptyBin" ];
    };

    documentation.nixos.enable = false;

    system.stateVersion = "26.05";
  };
}
