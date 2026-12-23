{ self, ... }:
{
  flake.nixosModules.steamMuvm = {
    virtualisation.docker = {
      enable = true;
      daemon.settings.builder.gc = {
        enabled = true;
        defaultKeepStorage = "10GB";
      };
    };
    users.users.${self.lib.user.name}.extraGroups = [ "docker" ];
  };
}
