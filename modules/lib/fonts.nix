{
  flake.lib.fonts =
    pkgs: with pkgs; [
      nerd-fonts.hack
      julia-mono
      cantarell-fonts
      dejavu_fonts
      liberation_ttf
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
    ];
}
