{
  flake.homeModules.simplex =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      launch = pkgs.writeShellScript "simplex-launch" ''
        # Java reads no scale from XWayland, so the window draws at half size on a HiDPI screen.
        scale=$(niri msg --json focused-output 2>/dev/null | ${lib.getExe pkgs.jq} '.logical.scale | round' 2>/dev/null)
        [ -z "$scale" ] || export GDK_SCALE="$scale"
        exec ${lib.getExe pkgs.simplex-chat-desktop} >${config.xdg.cacheHome}/simplex-launch.log 2>&1
      '';
    in
    {
      home.packages = [ pkgs.simplex-chat-desktop ];

      xdg.desktopEntries."chat.simplex.app" = {
        name = "SimpleX Chat";
        genericName = "Private messenger";
        exec = "${launch}";
        icon = "${pkgs.simplex-chat-desktop}/share/icons/simplex.png";
        terminal = false;
        categories = [
          "Network"
          "Chat"
        ];
      };
    };
}
