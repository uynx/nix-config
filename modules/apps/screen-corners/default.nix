{
  flake.homeModules.screenCorners =
    { lib, pkgs, ... }:
    let
      screen-corners = pkgs.runCommandCC "screen-corners" { meta.mainProgram = "screen-corners"; } ''
        mkdir -p $out/bin
        $CC -O2 -fobjc-arc -Wall -Werror -framework AppKit ${./screen-corners.m} -o $out/bin/screen-corners
      '';
    in
    {
      launchd.agents.screen-corners = {
        enable = true;
        config = {
          ProgramArguments = [ (lib.getExe screen-corners) ];
          KeepAlive = true;
          RunAtLoad = true;
          ProcessType = "Interactive";
        };
      };
    };
}
