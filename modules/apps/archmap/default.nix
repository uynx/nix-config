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
            cp ${./process.py} process.py
            cp ${./archmap_test.py} archmap_test.py
            cp ${./process_test.py} process_test.py
            HOME=$TMPDIR python3 archmap_test.py
            HOME=$TMPDIR python3 process_test.py
            install -Dm644 archmap.py process.py -t $out/lib/archmap
            makeWrapper ${pkgs.python3}/bin/python3 $out/bin/archmap \
              --add-flags $out/lib/archmap/archmap.py \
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
