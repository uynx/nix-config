{ self, ... }:
{
  flake.nixosModules.user =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      assertions =
        map
          (g: {
            assertion =
              config.users.groups.${g}.members or [ ] == [ ]
              && lib.all (u: u.group != g && !lib.elem g u.extraGroups) (lib.attrValues config.users.users);
            message = "No user may be in the ${g} group: it is root without a password. Use sudo.";
          })
          [
            "docker"
            "libvirtd"
          ];

      programs.fish.enable = true;
      users.users.${self.lib.user.name} = {
        isNormalUser = true;
        extraGroups = [
          "wheel"
          "networkmanager"
          "video"
          "audio"
          "kvm"
        ];
        shell = pkgs.fish;
      };
    };
}
