{
  flake.homeModules.x86Emu =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      key = "x86Emu";

      options.x86Apps = lib.mkOption {
        default = { };
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              name = lib.mkOption { type = lib.types.str; };
              exec = lib.mkOption { type = lib.types.str; };
              icon = lib.mkOption { type = lib.types.str; };
            };
          }
        );
      };

      config = {
        home.packages = lib.mapAttrsToList (
          bin: app:
          pkgs.writers.writeDashBin bin ''
            home=${config.xdg.dataHome}/x86-apps/${bin}
            mkdir -p "$home"
            # steam-arm-stop greps for x86-apps/ on this command line to keep the container up
            exec ${pkgs.distrobox}/bin/distrobox enter --no-tty --no-workdir steam-arm -- \
              env HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share" \
              XDG_CACHE_HOME="$home/.cache" XDG_STATE_HOME="$home/.local/state" \
              /usr/bin/FEX ${app.exec} "$@" </dev/null
          ''
        ) config.x86Apps;

        xdg.desktopEntries = lib.mapAttrs (bin: app: {
          inherit (app) name icon;
          exec = "${bin} %U";
          terminal = false;
        }) config.x86Apps;
      };
    };
}
