{ moduleWithSystem, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      packages.archmap =
        pkgs.runCommand "archmap"
          {
            nativeBuildInputs = [
              pkgs.makeWrapper
              pkgs.python3
              pkgs.git
            ];
          }
          ''
            cp ${./archmap.py} archmap.py
            cp ${./archmap_test.py} archmap_test.py
            HOME=$TMPDIR python3 archmap_test.py
            makeWrapper ${pkgs.python3}/bin/python3 $out/bin/archmap \
              --add-flags ${./archmap.py} \
              --prefix PATH : ${pkgs.git}/bin
          '';
    };

  flake.homeModules.archmap = moduleWithSystem (
    { self', ... }:
    { ... }:
    {
      home.packages = [ self'.packages.archmap ];
    }
  );
}
