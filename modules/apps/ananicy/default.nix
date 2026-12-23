{
  flake.nixosModules.ananicy =
    { pkgs, ... }:
    {
      services.ananicy = {
        enable = true;
        package = pkgs.ananicy-cpp;
        # Everything started from the terminal inherits its priority, builds included.
        rulesProvider = pkgs.ananicy-rules-cachyos.overrideAttrs {
          postPatch = ''
            substituteInPlace "00-default/Terminals & Shells/terminal.rules" \
              --replace-fail '{ "name": "ghostty", "type": "Doc-View" }' ""
          '';
        };
      };
    };
}
