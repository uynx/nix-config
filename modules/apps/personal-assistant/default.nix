{ self, ... }:
{
  flake.nixosModules.personalAssistant =
    { pkgs, lib, ... }:
    let
      assistantRoot = self.lib.pm.assistant;
      stateRoot = "${self.lib.user.home}/.local/state/personal-assistant";
      engine = import ./_engine.nix { root = assistantRoot; };
      browserFiles = pkgs.callPackage ./_browser-files.nix { };
      extensionsRoot = "${self.lib.user.home}/.local/share/assistant-extensions";
      installExtensions = "${pkgs.coreutils}/bin/env PATH=${pkgs.coreutils}/bin ${pkgs.dash}/bin/dash ${./_install-extensions.sh} ${extensionsRoot} ${
        lib.concatMapStringsSep " " (e: "${e.id} ${e.version} ${e.dir}") browserFiles.extensions
      }";
      extensionDirs = lib.concatMapStringsSep "," (
        e: "${extensionsRoot}/${e.id}/${e.version}"
      ) browserFiles.extensions;
      simplex = pkgs.callPackage ./_simplex-cli.nix { };
      # Sites flag the HeadlessChrome token with harder challenges, so the browser reports a stock desktop Chrome.
      userAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${lib.versions.major pkgs.ungoogled-chromium.version}.0.0.0 Safari/537.36";
      environment = [
        "AGENT_OWNS_MACHINE=1"
        "ASSISTANT_ROOT=${assistantRoot}"
        "ASSISTANT_RUN_STATE=${stateRoot}"
        "AI_MEMORY=${self.lib.pm.memory}"
        "ASSISTANT_ENABLE_IMAGES=1"
        "PATH=/run/wrappers/bin:/etc/profiles/per-user/uynx/bin:/run/current-system/sw/bin"
      ];
      scriptEnvironment = environment ++ [
        "PM_ROOT=${self.lib.pm.root}"
        "ASSISTANT_DIR=${assistantRoot}"
      ];
      paused = "!${stateRoot}/AUTOMATIONS_PAUSED";
      bridge = "${pkgs.bun}/bin/bun ${engine}/bridge.ts";
      browserPython = pkgs.python3.withPackages (p: [ p.playwright ]);
      browser = pkgs.writeShellScriptBin "assistant-browser" ''
        export ASSISTANT_EXTENSIONS_DIR="${extensionsRoot}"
        ab="${assistantRoot}/browser/ab.py"
        hs=$(/run/wrappers/bin/sudo ${pkgs.iproute2}/bin/ip netns exec assistant-browser ${pkgs.wireguard-tools}/bin/wg show wg-assistant latest-handshakes 2>/dev/null | ${pkgs.coreutils}/bin/cut -f2)
        # The browser tunnel is used only while the host VPN is down and the tunnel handshook in the last 3 minutes.
        if ${pkgs.iproute2}/bin/ip link show obscuravpn >/dev/null 2>&1 || [ $(( $(${pkgs.coreutils}/bin/date +%s) - ''${hs:-0} )) -gt 180 ]; then
          ${pkgs.systemd}/bin/systemctl --user stop personal-assistant-browser
          ${pkgs.systemd}/bin/systemctl --user start personal-assistant-browser-direct
          exec ${browserPython}/bin/python3 "$ab" "$@"
        fi
        ${pkgs.systemd}/bin/systemctl --user stop personal-assistant-browser-direct
        ${pkgs.systemd}/bin/systemctl --user start personal-assistant-browser
        exec /run/wrappers/bin/sudo -E ${pkgs.iproute2}/bin/ip netns exec assistant-browser ${pkgs.util-linux}/bin/runuser --preserve-environment -u uynx -- ${browserPython}/bin/python3 "$ab" "$@"
      '';
      browserDirect = pkgs.writeShellScriptBin "assistant-browser-direct" ''
        export ASSISTANT_EXTENSIONS_DIR="${extensionsRoot}"
        exec ${browserPython}/bin/python3 "${assistantRoot}/browser/ab.py" "$@"
      '';
      chatSearch = pkgs.writeShellScriptBin "chat-search" ''
        export CHAT_INDEX_DIR="$HOME/.local/state/chat-index"
        export PATH="${
          lib.makeBinPath [
            pkgs.rsync
            pkgs.openssh
          ]
        }:$PATH"
        exec ${pkgs.python3}/bin/python3 "${assistantRoot}/chatsearch.py" "$@"
      '';
      browserService = prefix: {
        Unit.Description = "Dedicated assistant Chromium browser, headless";
        Service = {
          ExecStartPre = [
            "${pkgs.coreutils}/bin/mkdir -p %h/.local/state %h/.local/share/agent-browser/profile"
            installExtensions
          ];
          ExecStart = "${prefix}${pkgs.util-linux}/bin/flock -n -E 0 %h/.local/state/agent-browser.lock ${pkgs.ungoogled-chromium}/bin/chromium --user-data-dir=%h/.local/share/agent-browser/profile --remote-debugging-port=9333 --headless=new --window-size=1280,900 --user-agent='${userAgent}' --no-first-run --no-default-browser-check --password-store=basic --extension-mime-request-handling=always-prompt-for-install --disable-features=DisableLoadExtensionCommandLineSwitch --load-extension=${extensionDirs}";
          Environment = environment;
          UMask = "0077";
          Restart = "on-failure";
          RestartSec = 10;
          MemoryHigh = "3G";
          MemorySwapMax = "2G";
        };
      };
    in
    {
      imports = [ ./_vpn.nix ];
      environment.systemPackages = [
        simplex
        pkgs.protonmail-bridge
        browser
        browserDirect
        chatSearch
      ];
      home-manager.users.uynx = {
        shellHooks.rebSnapshot = ''
          if test -f ${assistantRoot}/bun.lock
            ${pkgs.bun}/bin/bun install --cwd ${assistantRoot} --frozen-lockfile --omit=optional; or return
          end
        '';
        home.file."${lib.removePrefix "${self.lib.user.home}/" stateRoot}/engine".source = engine;
        home.file.".local/share/agent-browser/profile/Dictionaries/en-US-10-2.bdic".source =
          browserFiles.dictionary;
        systemd.user.services = {
          personal-assistant-browser = browserService "/run/wrappers/bin/sudo -E ${pkgs.iproute2}/bin/ip netns exec assistant-browser ${pkgs.util-linux}/bin/runuser --preserve-environment -u uynx -- ";
          personal-assistant-browser-direct = browserService "";
          personal-assistant-simplex = {
            Unit.Description = "Personal assistant SimpleX daemon";
            Service = {
              ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p %h/.local/share/personal-assistant/simplex";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-simplex.lock ${simplex}/bin/simplex-chat -d %h/.local/share/personal-assistant/simplex/chat -p 5225 --create-bot-display-name BrandonAssistant";
              Restart = "on-failure";
              RestartSec = 5;
              UMask = "0077";
            };
            Install.WantedBy = [ "default.target" ];
          };
          personal-assistant-bridge = {
            Unit = {
              Description = "Durable SimpleX queue for the personal assistant";
              After = [ "personal-assistant-simplex.service" ];
              Wants = [ "personal-assistant-simplex.service" ];
            };
            Service = {
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-bridge.lock ${bridge} daemon";
              Environment = environment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              Restart = "on-failure";
              RestartSec = 5;
              UMask = "0077";
            };
            Install.WantedBy = [ "default.target" ];
          };
          personal-assistant-session = {
            Unit = {
              Description = "Personal assistant Claude session in its own tmux server";
              X-SwitchMethod = "keep-old";
              After = [ "personal-assistant-bridge.service" ];
              Wants = [ "personal-assistant-bridge.service" ];
            };
            Service = {
              ExecStart = "${pkgs.dash}/bin/dash ${engine}/engine-session.sh";
              ExecStop = "${pkgs.tmux}/bin/tmux -L personal-assistant kill-server";
              Environment = environment;
              Restart = "always";
              RestartSec = 5;
              UMask = "0077";
            };
            Install.WantedBy = [ "default.target" ];
          };
          personal-assistant-heartbeat = {
            Unit.Description = "Wake the personal assistant for inbox and calendar checks";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              ExecStart = "${bridge} heartbeat";
            };
          };
          personal-assistant-mailclean = {
            Unit.Description = "Move mail with no remaining use to Trash";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              WorkingDirectory = "${assistantRoot}";
              Environment = environment ++ [ "ONCE_WAIT_HOURS=7" ];
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-mailclean.lock ${pkgs.dash}/bin/dash -c 'mkdir -p %h/applications && exec ${pkgs.bun}/bin/bun ${assistantRoot}/once.ts --dangerously-skip-permissions --model opus \"$(cat ${assistantRoot}/mail-cleanup.md)\" >> %h/applications/mailclean.log 2>&1'";
            };
          };
          personal-assistant-skillscout = {
            Unit.Description = "Test newly praised agent skills and read how others run always-on agents";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              WorkingDirectory = "${assistantRoot}";
              Environment = environment ++ [ "ONCE_WAIT_HOURS=7" ];
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "10h";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-skillscout.lock ${pkgs.dash}/bin/dash -c 'mkdir -p ${self.lib.pm.root}/state/tmp/skillscout && exec ${pkgs.bun}/bin/bun ${assistantRoot}/once.ts --dangerously-skip-permissions --model opus \"$(cat ${assistantRoot}/skill-scout.md)\" >> ${self.lib.pm.root}/state/tmp/skillscout/run.log 2>&1'";
            };
          };
          personal-assistant-chatindex = {
            Unit.Description = "Copy agent chat transcripts from asahi and x86 and index new messages for chat-search";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = environment;
              Nice = 10;
              TimeoutStartSec = "50min";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-chatindex.lock ${chatSearch}/bin/chat-search refresh asahi.lan x86.lan";
            };
          };
          personal-assistant-weeklyreview = {
            Unit.Description = "Find requests Brandon repeated this week and text him at most three automations to approve";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              WorkingDirectory = "${assistantRoot}";
              Environment = environment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "60min";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-weeklyreview.lock ${pkgs.dash}/bin/dash -c 'exec ${pkgs.bun}/bin/bun ${assistantRoot}/once.ts --dangerously-skip-permissions --model opus \"$(cat ${assistantRoot}/weekly-review.md)\" >> %h/.local/state/personal-assistant/weekly-review.log 2>&1'";
            };
          };
          personal-assistant-rundown = {
            Unit.Description = "Text Brandon the morning rundown: money, overnight queue, Rust port, downloads, what is due";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = scriptEnvironment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "5min";
              ExecStart = "${pkgs.bun}/bin/bun ${assistantRoot}/rundown.ts";
            };
          };
          personal-assistant-wallets = {
            Unit.Description = "Text Brandon every paper wallet row and the real money line";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = scriptEnvironment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "5min";
              ExecStart = "${pkgs.bun}/bin/bun ${assistantRoot}/wallets-daily.ts";
            };
          };
          personal-assistant-settled = {
            Unit.Description = "Text Brandon each real Kalshi market that settled, with the running net";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = scriptEnvironment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "3min";
              ExecStart = "${pkgs.bun}/bin/bun ${assistantRoot}/settled.ts";
            };
          };
          personal-assistant-clem = {
            Unit.Description = "Clem's daily lab applications and read-only mail check";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              WorkingDirectory = "%h/applications";
              Environment = environment ++ [ "ONCE_ALARM=personal-assistant-clem" ];
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "4h";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-clem.lock ${pkgs.dash}/bin/dash -c 'exec ${pkgs.bun}/bin/bun ${assistantRoot}/once.ts --dangerously-skip-permissions --model opus \"$(cat ${assistantRoot}/clem-daily.md)\" >> %h/applications/apply.log 2>&1'";
            };
          };
          personal-assistant-finishwatch = {
            Unit = {
              Description = "Text Brandon when a hist, training or fit job or a reb on any host ends";
              ConditionPathExists = paused;
              After = [ "personal-assistant-simplex.service" ];
            };
            Service = {
              Environment = scriptEnvironment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              ExecStart = "${pkgs.bun}/bin/bun ${assistantRoot}/watch.ts";
              Restart = "always";
              RestartSec = 30;
              UMask = "0077";
            };
            Install.WantedBy = [ "default.target" ];
          };
          personal-assistant-idle = {
            Unit.Description = "Alarm the assistant when a host idles beside queued work";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = scriptEnvironment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              WorkingDirectory = self.lib.pm.root;
              TimeoutStartSec = "2min";
              ExecStart = "${pkgs.python3}/bin/python3 ${self.lib.pm.root}/ops/idlealarm.py";
            };
          };
          personal-assistant-calsync = {
            Unit.Description = "Import Proton calendar events and set each one's color from its answer";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = scriptEnvironment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "20min";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-calsync.lock ${pkgs.python3}/bin/python3 ${assistantRoot}/calsync.py";
            };
          };
          personal-assistant-nag = {
            Unit.Description = "Wake the assistant for calendar entries Brandon has not answered";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = scriptEnvironment ++ [ "ASSISTANT_PORT=5226" ];
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "1min";
              ExecStart = "${pkgs.python3}/bin/python3 ${assistantRoot}/nag.py";
            };
          };
          personal-assistant-rotate = {
            Unit.Description = "Request a fresh personal assistant session and handoff";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              ExecStart = "${bridge} rotate";
            };
          };
        };
        systemd.user.timers = {
          personal-assistant-heartbeat = {
            Unit.ConditionPathExists = "!${stateRoot}/AUTOMATIONS_PAUSED";
            Unit.Description = "Personal assistant heartbeat every twenty minutes";
            Timer = {
              OnBootSec = "5min";
              OnUnitActiveSec = "20min";
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-mailclean = {
            Unit.ConditionPathExists = "!${stateRoot}/AUTOMATIONS_PAUSED";
            Unit.Description = "Daily mail cleanup at 6 AM Eastern";
            Timer = {
              OnCalendar = "*-*-* 06:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-skillscout = {
            Unit.ConditionPathExists = "!${stateRoot}/AUTOMATIONS_PAUSED";
            Unit.Description = "Daily skill and agent scout at 5 AM Eastern";
            Timer = {
              OnCalendar = "*-*-* 05:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-chatindex = {
            Unit.Description = "Refresh the chat-search index hourly";
            Timer = {
              OnCalendar = "hourly";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-weeklyreview = {
            Unit.ConditionPathExists = "!${stateRoot}/AUTOMATIONS_PAUSED";
            Unit.Description = "Weekly repeated-request review, Sunday 6 PM Eastern";
            Timer = {
              OnCalendar = "Sun *-*-* 18:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-rundown = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Morning rundown at 8 AM Eastern";
            Timer = {
              OnCalendar = "*-*-* 08:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-wallets = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Paper wallets table at 9 AM Eastern";
            Timer = {
              OnCalendar = "*-*-* 09:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-clem = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Clem's applications at 10 AM Eastern";
            Timer = {
              OnCalendar = "*-*-* 10:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-settled = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Real Kalshi settlement check every ten minutes, clear of the heartbeat scans";
            Timer = {
              OnCalendar = "*:06/10";
              AccuracySec = "10s";
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-idle = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Idle-host check every minute";
            Timer = {
              OnCalendar = "minutely";
              AccuracySec = "10s";
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-calsync = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Calendar color sync every ten minutes, clear of the heartbeat scans";
            Timer = {
              OnCalendar = "*:08/10";
              AccuracySec = "10s";
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-nag = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Unanswered calendar entry check every five minutes";
            Timer = {
              OnCalendar = "*:0/5";
              AccuracySec = "10s";
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-rotate = {
            Unit.ConditionPathExists = "!${stateRoot}/AUTOMATIONS_PAUSED";
            Unit.Description = "Fresh personal assistant session at 4 AM Eastern";
            Timer = {
              OnCalendar = "*-*-* 04:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
        };
      };
    };
}
