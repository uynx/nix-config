{ self, ... }:
{
  flake.darwinModules.fonts =
    { pkgs, ... }:
    {
      fonts.packages = self.lib.fonts pkgs ++ [
        (pkgs.runCommand "noctalia-tabler-icons-${pkgs.noctalia.version}" { } ''
          install -Dm444 ${pkgs.noctalia.src}/lib/assets/fonts/noctalia-tabler.ttf $out/share/fonts/truetype/noctalia-tabler.ttf
        '')
      ];
    };
}
