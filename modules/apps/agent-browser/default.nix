{ self, ... }:
{
  flake.homeModules.agentBrowser =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      home = config.home.homeDirectory;
      user = config.home.username;
      assistantRoot = self.lib.pm.assistant;
      files = pkgs.callPackage ./_browser-files.nix { };
      extensionsRoot = "${home}/.local/share/assistant-extensions";
      profile = "${home}/.local/share/agent-browser/profile";
      lock = "${home}/.local/state/agent-browser.lock";
      python = pkgs.python3.withPackages (p: [ p.playwright ]);
      systemctl = "${pkgs.systemd}/bin/systemctl";
      prepare = pkgs.writeShellScript "agent-browser-prepare" ''
        ${pkgs.coreutils}/bin/mkdir -p ${home}/.local/state ${profile}
        exec ${pkgs.coreutils}/bin/env PATH=${pkgs.coreutils}/bin ${pkgs.dash}/bin/dash ${./_install-extensions.sh} ${extensionsRoot} ${
          lib.concatMapStringsSep " " (e: "${e.id} ${e.version} ${e.dir}") files.extensions
        }
      '';
      chromium = "${pkgs.ungoogled-chromium}/bin/chromium --user-data-dir=${profile} --remote-debugging-port=9333 --window-size=1280,900 --no-first-run --no-default-browser-check --password-store=basic --extension-mime-request-handling=always-prompt-for-install --disable-features=DisableLoadExtensionCommandLineSwitch --load-extension=${
        lib.concatMapStringsSep "," (e: "${extensionsRoot}/${e.id}/${e.version}") files.extensions
      }";
      policy = config.agentBrowser.headlessPolicy;
      headless = lib.optionalString (policy != null)
        "${pkgs.bubblewrap}/bin/bwrap --dev-bind / / --ro-bind ${policy.replacement} ${policy.original} -- ";
      # Sites flag the HeadlessChrome token with harder challenges, so the browser reports a stock desktop Chrome.
      userAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${lib.versions.major pkgs.ungoogled-chromium.version}.0.0.0 Safari/537.36";
      netns = "/run/wrappers/bin/sudo -E ${pkgs.iproute2}/bin/ip netns exec assistant-browser ${pkgs.util-linux}/bin/runuser --preserve-environment -u ${user} -- ";
      service = prefix: {
        Unit.Description = "Dedicated assistant Chromium browser, headless";
        Service = {
          ExecStartPre = "${prepare}";
          # A stopped Chromium outlives its unit by up to 45 s and a closing window by 12 s, still holding the lock, so a start waits for it.
          ExecStart = "${prefix}${pkgs.util-linux}/bin/flock -w 60 -E 0 ${lock} ${headless}${chromium} --headless=new --user-agent='${userAgent}'";
          Environment = "PATH=/run/wrappers/bin:/etc/profiles/per-user/${user}/bin:/run/current-system/sw/bin";
          UMask = "0077";
          Restart = "on-failure";
          RestartSec = 10;
          MemoryHigh = "3G";
          MemorySwapMax = "2G";
        };
      };
      direct = pkgs.writeShellScriptBin "assistant-browser-direct" ''
        export ASSISTANT_EXTENSIONS_DIR="${extensionsRoot}"
        ${pkgs.systemd}/bin/systemctl --user start personal-assistant-browser-direct
        exec ${python}/bin/python3 "${assistantRoot}/browser/ab.py" "$@"
      '';
      tunnelled = pkgs.writeShellScriptBin "assistant-browser" ''
        export ASSISTANT_EXTENSIONS_DIR="${extensionsRoot}"
        ab="${assistantRoot}/browser/ab.py"
        hs=$(/run/wrappers/bin/sudo ${pkgs.iproute2}/bin/ip netns exec assistant-browser ${pkgs.wireguard-tools}/bin/wg show wg-assistant latest-handshakes 2>/dev/null | ${pkgs.coreutils}/bin/cut -f2)
        # The browser tunnel is used only while the host VPN is down and the tunnel handshook in the last 3 minutes.
        if ${pkgs.iproute2}/bin/ip link show obscuravpn >/dev/null 2>&1 || [ $(( $(${pkgs.coreutils}/bin/date +%s) - ''${hs:-0} )) -gt 180 ]; then
          ${pkgs.systemd}/bin/systemctl --user stop personal-assistant-browser
          # A running target holds the lock itself, so waiting on it would only burn the minute.
          ${pkgs.systemd}/bin/systemctl --user is-active -q personal-assistant-browser-direct || ${pkgs.util-linux}/bin/flock -w 60 ${lock} ${pkgs.coreutils}/bin/true
          ${pkgs.systemd}/bin/systemctl --user start personal-assistant-browser-direct
          exec ${python}/bin/python3 "$ab" "$@"
        fi
        ${pkgs.systemd}/bin/systemctl --user stop personal-assistant-browser-direct
        ${pkgs.systemd}/bin/systemctl --user is-active -q personal-assistant-browser || ${pkgs.util-linux}/bin/flock -w 60 ${lock} ${pkgs.coreutils}/bin/true
        ${pkgs.systemd}/bin/systemctl --user start personal-assistant-browser
        exec /run/wrappers/bin/sudo -E ${pkgs.iproute2}/bin/ip netns exec assistant-browser ${pkgs.util-linux}/bin/runuser --preserve-environment -u ${user} -- ${python}/bin/python3 "$ab" "$@"
      '';
      plain = pkgs.writeShellScriptBin "assistant-browser" ''exec ${direct}/bin/assistant-browser-direct "$@"'';
      units = [ "personal-assistant-browser-direct" ] ++ lib.optional config.agentBrowser.vpn "personal-assistant-browser";
      headed = "${chromium} --ozone-platform-hint=auto";
      openWindow = pkgs.writeShellScript "agent-browser-open-window" ''
        ${systemctl} --user stop ${toString units}
        # Chromium moves itself into its own scope, so stopping the unit leaves the headless browser holding the profile.
        ${pkgs.procps}/bin/pkill -f -- "--user-data-dir=${profile} .*--headless" || true
        ${prepare}
        exec ${pkgs.util-linux}/bin/flock -w 60 ${lock} ${headed} "$@"
      '';
      window = pkgs.writeShellScriptBin "assistant-browser-window" ''
        ${pkgs.util-linux}/bin/flock -n -E 9 ${lock}.window ${openWindow} "$@"
        # A held window lock means the window is already open, and Chromium hands this start to it.
        [ $? -ne 9 ] || exec ${headed} "$@"
      '';
    in
    {
      options.agentBrowser.vpn = lib.mkEnableOption "routing the agent browser through the assistant-browser network namespace while its tunnel is live";
      options.agentBrowser.headlessPolicy = lib.mkOption {
        type = lib.types.nullOr (lib.types.submodule {
          options = {
            original = lib.mkOption { type = lib.types.path; };
            replacement = lib.mkOption { type = lib.types.path; };
          };
        });
        default = null;
        description = "Managed Chromium policy substituted inside the headless services' mount namespace.";
      };

      config = {
        home.packages = [
          direct
          window
          (if config.agentBrowser.vpn then tunnelled else plain)
        ];
        home.file.".local/share/agent-browser/profile/Dictionaries/en-US-10-2.bdic".source = files.dictionary;
        xdg.desktopEntries.agent-browser = {
          name = "Agent Browser";
          comment = "The AI's browser profile in a window, for signing in";
          exec = "${window}/bin/assistant-browser-window";
          icon = "chromium";
          categories = [ "Network" ];
        };
        systemd.user.services = {
          personal-assistant-browser-direct = service "";
        }
        // lib.optionalAttrs config.agentBrowser.vpn {
          personal-assistant-browser = service netns;
        };
      };
    };

  flake.homeModules.agentBrowserMac =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      profile = "${config.home.homeDirectory}/Library/Application Support/agent-browser/profile";
      python = pkgs.python3.withPackages (p: [ p.playwright ]);
      direct = pkgs.writeShellScriptBin "assistant-browser-direct" ''
        if ! /usr/bin/nc -z 127.0.0.1 9333 2>/dev/null; then
          /usr/bin/nohup ${pkgs.brave}/bin/brave --user-data-dir="${profile}" --remote-debugging-port=9333 --headless=new --window-size=1280,900 --no-first-run --no-default-browser-check >/dev/null 2>&1 &
        fi
        exec ${python}/bin/python3 "${config.home.homeDirectory}${lib.removePrefix self.lib.user.home self.lib.pm.assistant}/browser/ab.py" "$@"
      '';
    in
    {
      home.packages = [
        direct
        (pkgs.writeShellScriptBin "assistant-browser" ''exec ${direct}/bin/assistant-browser-direct "$@"'')
        (pkgs.writeShellScriptBin "assistant-browser-window" ''
          /usr/bin/pkill -f -- "--user-data-dir=${profile}"
          exec ${pkgs.brave}/bin/brave --user-data-dir="${profile}" --remote-debugging-port=9333 --no-first-run --no-default-browser-check "$@"
        '')
      ];
    };
}
