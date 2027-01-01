{ self, ... }:
{
  flake.homeModules.dictate =
    { pkgs, ... }:
    let
      pin = builtins.fromJSON (builtins.readFile ./pins.json);
      py = pkgs.python3Packages;
      fermion = py.buildPythonPackage {
        pname = "fermion-research";
        inherit (pin.wheel) version;
        format = "wheel";
        src = pkgs.fetchurl { inherit (pin.wheel) url hash; };
        dependencies = with py; [
          torch
          transformers
          numpy
          huggingface-hub
          soundfile
          scipy
          zstandard
          safetensors
        ];
        pythonRemoveDeps = [ "nvidia-cublas-cu12" ];
        # The loader checks its prebuilt .so files against pinned SHA-256s, so nothing may rewrite them.
        dontStrip = true;
        dontPatchELF = true;
      };
      phononArchive = pkgs.fetchurl { inherit (pin.model) url hash; };
      update-phonon = self.lib.mkUpdater pkgs {
        name = "update-phonon";
        text = ''
          file=$HOME/nix-config/modules/apps/dictate/pins.json
          to_sri() { nix hash convert --hash-algo sha256 --to sri "$1"; }

          meta=$(fetch https://pypi.org/pypi/fermion-research/json)
          wheel=$(printf '%s' "$meta" | jq -e '[.urls[] | select(.filename | endswith("-py3-none-any.whl"))][0]')
          rev=$(fetch https://huggingface.co/api/models/FermionResearch/Phonon-2 | jq -er .sha)
          archive=$(fetch "https://huggingface.co/FermionResearch/Phonon-2/raw/$rev/config.json" | jq -er .artifact.sha256)

          current=$(jq -r .wheel.version "$file" 2>/dev/null || echo none)
          latest=$(printf '%s' "$meta" | jq -er .info.version)
          jq_write "$file" -n \
            --arg v "$latest" --argjson w "$wheel" --arg wh "$(to_sri "$(printf '%s' "$wheel" | jq -r .digests.sha256)")" \
            --arg r "$rev" --arg mh "$(to_sri "$archive")" \
            '{ wheel: { version: $v, url: $w.url, hash: $wh },
               model: { rev: $r, url: "https://huggingface.co/FermionResearch/Phonon-2/resolve/\($r)/phonon-2.bps.tar.zst", hash: $mh } }'
          report phonon "$current" "$latest"
        '';
      };
      phononModel = pkgs.runCommand "phonon-2" { nativeBuildInputs = [ pkgs.zstd ]; } ''
        mkdir -p $out/model_phonon2_c4c_int6
        tar --zstd -xf ${phononArchive} -C $out/model_phonon2_c4c_int6
      '';
      imtype = pkgs.stdenv.mkDerivation {
        name = "imtype";
        src = ./imtype.c;
        dontUnpack = true;
        nativeBuildInputs = [ pkgs.wayland-scanner ];
        buildInputs = [ pkgs.wayland ];
        buildPhase = ''
          xml=${pkgs.wlroots.src}/protocol/input-method-unstable-v2.xml
          wayland-scanner client-header $xml im.h
          wayland-scanner private-code $xml im.c
          $CC -std=c17 -O2 -Wall -Werror -I. -o imtype $src im.c -lwayland-client
        '';
        installPhase = "install -Dm755 imtype $out/bin/imtype";
      };
      port = "8765";
      modelPort = "8766";
      desktopItem = pkgs.makeDesktopItem {
        name = "dictate";
        desktopName = "Dictation";
        exec = "dictate";
        icon = "dictate-mic";
        noDisplay = true;
        extraConfig."X-KDE-Shortcuts" = "Meta+D";
      };
    in
    {
      systemd.user = {
        sockets.phonon-proxy = {
          Unit.Description = "Port dictate sends speech to";
          Socket.ListenStream = "127.0.0.1:${port}";
          Install.WantedBy = [ "sockets.target" ];
        };

        services = {
          phonon-proxy = {
            Unit = {
              Description = "Runs Phonon-2 while dictate is in use";
              Requires = [ "phonon.service" ];
              After = [ "phonon.service" ];
            };
            Service = {
              Type = "notify";
              ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=10min 127.0.0.1:${modelPort}";
            };
          };

          phonon = {
            Unit = {
              Description = "Phonon-2 speech server for dictate";
              StopWhenUnneeded = true;
            };
            Service = {
              ExecStart = "${
                pkgs.python3.withPackages (_: [ fermion ])
              }/bin/fermion serve ${phononModel}/model_phonon2_c4c_int6 --host 127.0.0.1 --port ${modelPort} --served-model-name phonon-2";
              # The proxy drops speech that reaches it before the model listens.
              ExecStartPost = "${pkgs.curl}/bin/curl -s -o /dev/null --retry 120 --retry-connrefused --retry-delay 1 http://127.0.0.1:${modelPort}/";
              Environment = "HF_HUB_OFFLINE=1";
              MemoryMax = "2G";
            };
          };
        };
      };

      shellHooks.update = [ "update-phonon" ];

      xdg.dataFile."icons/hicolor/scalable/apps/dictate-mic.svg".source =
        "${pkgs.papirus-icon-theme}/share/icons/Papirus/64x64/devices/audio-input-microphone.svg";

      programs.plasma.shortcuts."services/dictate.desktop"._launch = "Meta+D";

      home.packages = [
        update-phonon
        desktopItem
        (pkgs.writeShellApplication {
          name = "dictate";
          runtimeInputs = with pkgs; [
            curl
            wl-clipboard
            imtype
            ydotool
            libnotify
            pipewire
            python3
            util-linux
            coreutils
            systemd
          ];
          text = ''
            pidfile=/tmp/whisper-dictate.pid
            if [ -f "$pidfile" ]; then
              pid=$(cat "$pidfile" || true)
              if [ -n "''${pid:-}" ] && [ -d "/proc/$pid" ]; then
                case $(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null || true) in
                  *dictate_stream*)
                    notify-send "Dictation" "Stopped. Typing the last words..." -i dictate-mic || true
                    kill -TERM "$pid"
                    exit 0
                    ;;
                esac
              fi
              rm -f "$pidfile"
            fi
            systemctl --user start --no-block phonon-proxy.service
            setsid flock -n /tmp/whisper-dictate.lock python3 ${./dictate_stream.py} </dev/null >/dev/null 2>&1 &
          '';
        })
        # kglobalaccel binds shortcuts only to desktop files it finds under share/kglobalaccel.
        (pkgs.runCommand "dictate-kglobalaccel" { } ''
          mkdir -p $out/share/kglobalaccel
          ln -s ${desktopItem}/share/applications/dictate.desktop $out/share/kglobalaccel/dictate.desktop
        '')
      ];
    };
}
