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
      phone-link = pkgs.writeShellApplication {
        name = "phone-link";
        runtimeInputs = [ pkgs.android-tools ];
        text = ''
          echo "Waiting for the phone: plug it in, unlock it and allow USB debugging."
          timeout 60 adb wait-for-usb-device || { echo "No phone found over USB." >&2; exit 1; }
          adb -d reverse tcp:5227 tcp:5227 >/dev/null
          echo "Ready. In SimpleX's Link a mobile, pick 127.0.0.1 (lo) and port 5227."
        '';
      };
    in
    {
      home.packages = [
        pkgs.simplex-chat-desktop
        phone-link
      ];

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
