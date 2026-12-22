{
  flake.homeModules.dev = { pkgs, lib, ... }: {
    home.packages = with pkgs; [
      nodejs
      rustc
      (python3.withPackages (
        ps: with ps; [
          pip
          setuptools
        ]
      ))
      gnumake
      lua5_1
      luarocks
      julia-bin
      php
      php.packages.composer
      ruby
      uv
      swi-prolog
      mermaid-cli

      devenv

      nixfmt
      statix
      shellcheck
      ruff
      py-spy
      tcl
    ];

    xdg.dataFile = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      "icons/hicolor/scalable/apps/julia.svg".source =
        "${pkgs.papirus-icon-theme}/share/icons/Papirus/64x64/apps/julia.svg";
    };

    programs = {
      go.enable = true;
      cargo.enable = true;
      java = {
        enable = true;
        package = pkgs.jdk27;
      };
      bun.enable = true;
      vscodium.enable = true;
      lazydocker.enable = true;
    };
  };
}
