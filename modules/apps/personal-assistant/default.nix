{ self, ... }:
{
  flake.nixosModules.personalAssistant =
    { config, pkgs, lib, ... }:
    let
      assistantRoot = self.lib.pm.assistant;
      stateRoot = "${self.lib.user.home}/.local/state/personal-assistant";
      engineFiles = import ./_engine.nix { root = assistantRoot; };
      # Bundling fails the rebuild on code that could not start.
      engine = pkgs.runCommand "assistant-engine-checked" { nativeBuildInputs = [ pkgs.bun ]; } ''
        HOME="$TMPDIR" bun build --target=bun --outdir="$TMPDIR/out" ${engineFiles}/*.ts
        ln -s ${engineFiles} "$out"
      '';
      simplex = pkgs.callPackage ./_simplex-cli.nix { };
      chromiumPolicy = config.environment.etc."chromium/policies/managed/site-block.json".source;
      subletPolicy = pkgs.runCommand "assistant-sublet-chromium-policy.json" { nativeBuildInputs = [ pkgs.jq ]; } ''
        jq '.URLAllowlist |= ((. // []) + ["https://.facebook.com", "https://.www.facebook.com"] | unique)' ${chromiumPolicy} > "$out"
      '';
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
      promptJob =
        {
          name,
          prompt,
          description,
          timeout,
          extra ? [ ],
        }:
        {
          Unit.Description = description;
          Unit.X-SwitchMethod = "keep-old";
          Service = {
            Type = "oneshot";
            WorkingDirectory = "${assistantRoot}";
            Environment = environment ++ extra;
            EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
            TimeoutStartSec = timeout;
            ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-${name}.lock ${pkgs.dash}/bin/dash -c 'exec ${pkgs.bun}/bin/bun ${assistantRoot}/once.ts --dangerously-skip-permissions --model opus \"$(cat ${assistantRoot}/${prompt}.md)\" >> %h/.local/state/personal-assistant/${prompt}.log 2>&1'";
          };
        };
    in
    {
      imports = [ ./_vpn.nix ];
      environment.systemPackages = [
        simplex
        pkgs.protonmail-bridge
        chatSearch
      ];
      home-manager.users.uynx = {
        agentBrowser.vpn = true;
        agentBrowser.headlessPolicy = {
          original = chromiumPolicy;
          replacement = subletPolicy;
        };
        shellHooks.rebSnapshot = ''
          if test -f ${assistantRoot}/bun.lock
            ${pkgs.bun}/bin/bun install --cwd ${assistantRoot} --frozen-lockfile --omit=optional; or return
          end
        '';
        home.file."${lib.removePrefix "${self.lib.user.home}/" stateRoot}/engine".source = engine;
        systemd.user.services = {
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
            Unit.Description = "Copy agent chat transcripts from aurora and x86 and index new messages for chat-search";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = environment;
              Nice = 10;
              TimeoutStartSec = "50min";
              ExecStart = "${pkgs.util-linux}/bin/flock -n -E 0 %t/assistant-chatindex.lock ${chatSearch}/bin/chat-search refresh aurora.lan x86.lan";
            };
          };
          personal-assistant-weeklyreview = promptJob {
            name = "weeklyreview";
            prompt = "weekly-review";
            description = "Find requests Brandon repeated this week and text him at most three automations to approve";
            timeout = "60min";
          };
          personal-assistant-familyparity = promptJob {
            name = "familyparity";
            prompt = "family-parity";
            description = "Move the week's useful setup changes to the family repos";
            timeout = "10h";
            extra = [
              "ONCE_WAIT_HOURS=7"
              "ONCE_ALARM=personal-assistant-familyparity"
            ];
          };
          personal-assistant-tradingreview = promptJob {
            name = "tradingreview";
            prompt = "trading-review";
            description = "Check whether the real Kalshi money should trade anything new";
            timeout = "10h";
            extra = [
              "ONCE_WAIT_HOURS=7"
              "ONCE_ALARM=personal-assistant-tradingreview"
            ];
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
          personal-assistant-prwatch = {
            Unit = {
              Description = "Alarm the assistant on each reply to an open pull request";
              ConditionPathExists = paused;
            };
            Service = {
              Environment = scriptEnvironment;
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              ExecStart = "${pkgs.bun}/bin/bun ${assistantRoot}/prwatch.ts";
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
          personal-assistant-valkeywatch = {
            Unit.Description = "Start a review agent when the Valkey team repo changes";
            Unit.X-SwitchMethod = "keep-old";
            Service = {
              Type = "oneshot";
              Environment = scriptEnvironment ++ [
                "ASSISTANT_PORT=5226"
                "VALKEY_WATCH_REPO=namdavid2904/valkey-disk-catchup"
                "VALKEY_WATCH_STATE=${stateRoot}/valkey-watch.json"
              ];
              EnvironmentFile = "-%h/.config/personal-assistant/runtime.env";
              TimeoutStartSec = "2min";
              ExecStart = "${pkgs.python3}/bin/python3 ${assistantRoot}/valkeywatch.py";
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
          personal-assistant-familyparity = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Weekly family parity pass, Saturday 9 AM Eastern";
            Timer = {
              OnCalendar = "Sat *-*-* 09:00:00 America/New_York";
              Persistent = true;
            };
            Install.WantedBy = [ "timers.target" ];
          };
          personal-assistant-tradingreview = {
            Unit.ConditionPathExists = paused;
            Unit.Description = "Weekly real-money trading review, Monday 9 AM Eastern";
            Timer = {
              OnCalendar = "Mon *-*-* 09:00:00 America/New_York";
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
