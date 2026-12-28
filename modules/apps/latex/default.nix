{
  flake.homeModules.latex =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.texliveFull ];
    };
}
