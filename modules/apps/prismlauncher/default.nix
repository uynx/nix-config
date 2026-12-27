{
  flake.homeModules.prismlauncher =
    {
      pkgs,
      lib,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isLinux;
    in
    {
      home.packages = [
        (pkgs.prismlauncher.overrideAttrs (
          old:
          lib.optionalAttrs isLinux {
            # SDL3 picks XWayland under niri (no fifo-v1), and SDL 3.4.14's XWayland relative mouse is broken (SDL#16163).
            qtWrapperArgs = old.qtWrapperArgs ++ [ "--set SDL_VIDEO_DRIVER wayland" ];
            # The game's Java heap stutters when idle pages go to swap, and only a scope around the launcher can forbid it.
            buildCommand = old.buildCommand + ''
              entry=$out/share/applications/org.prismlauncher.PrismLauncher.desktop
              upstream=$(readlink -f "$entry")
              rm "$entry"
              substitute "$upstream" "$entry" --replace-fail "Exec=prismlauncher" \
                "Exec=systemd-run --user --scope --collect -p MemorySwapMax=0 -p CPUWeight=1000 prismlauncher"
            '';
          }
        ))
      ];
    };
}
