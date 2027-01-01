{ self, ... }:
{
  flake.nixosModules.minecraftServer =
    { pkgs, ... }:
    let
      launcher = pkgs.fetchurl {
        name = "fabric-server-26.4.1.jar";
        url = "https://meta.fabricmc.net/v2/versions/loader/26.4.1/0.20.1/2.0.1/server/jar";
        hash = "sha256-SRWlr4rx7mGLen78fYy5+xI/oWdeXMd/rqKHbTYpA+0=";
      };
      mod = path: hash: {
        name = baseNameOf path;
        path = pkgs.fetchurl {
          name = builtins.replaceStrings [ "%2B" ] [ "-" ] (baseNameOf path);
          url = "https://cdn.modrinth.com/data/${path}";
          inherit hash;
        };
      };
      mods = pkgs.linkFarm "minecraft-server-mods" [
        (mod "P7dR8mSH/versions/PBs6hru1/fabric-api-0.170.1%2B26.4.1.jar" "sha512-N2tW5nzR+6bQdYC1/pBeeorptiSqGepQFM7gXgd8chU/UKA7bCPcjz8oBpyGQYJgFJIBp4frIaeu1MB4UtD19A==")
        (mod "gvQqBUqZ/versions/8yeb3Imo/lithium-fabric-0.27.1%2Bmc26.4.jar" "sha512-+kj4smJvcYbrh2TdKelG9IngsVhpbmnhYmogSwA20dlZZPUPd0qxgJftS3H/6v1rnRsfuMoQ6qHuwQ0corJZmg==")
        (mod "uXXizFIs/versions/d5ddUdiB/ferritecore-9.0.0-fabric.jar" "sha512-2B+pfhF4TBnUL4nC9DODHQB2A91xk87kX6F35KapxSs4SxmFhuBKD39jzZlv7XEzIleL3pqNtX4RiIVK5cvlhA==")
        (mod "4WWQxlQP/versions/GTrHASiT/servercore-fabric-1.6.1%2B26.4.1.jar" "sha512-9GVS8UeogQ42hSGNPx/hba9nd+2g8q7EkNc4I9chZeqTH1fAToltIfh5eU/j9P+v4FjeKpA8sfSWi8mYwBqMhg==")
        (mod "fALzjamp/versions/bxJB76HB/Chunky-Fabric-1.5.123.jar" "sha512-rbCdRWnJINooS5BVJOoEsJNNRu9/JMviz4ps8N2brxBNLsviDx89H2kam/H9N+ktIpS5WqlkTEBClr+9Lh70cA==")
      ];
      playitd = pkgs.fetchurl {
        name = "playitd-2.1.1";
        url = "https://github.com/playit-cloud/playit-agent/releases/download/v2.1.1/playit-linux-aarch64";
        hash = "sha256-To96vrryZxxFxFtqKrg9fBcbKvrTXLmvSJQRhzFRclI=";
        downloadToTemp = true;
        recursiveHash = true;
        postFetch = "install -Dm755 $downloadedFile $out/bin/playitd";
      };
      serverPort = "25564";
      # PrivateUsers also blocks reading the home folder through /proc/<pid>/root of other processes.
      isolated = {
        ProtectHome = "tmpfs";
        ProtectSystem = "strict";
        PrivateUsers = true;
        PrivateTmp = true;
        PrivateDevices = true;
        InaccessiblePaths = [ "-/run/docker.sock" ];
        NoNewPrivileges = true;
        RestrictNamespaces = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];
        SystemCallFilter = [ "@system-service" ];
        SystemCallArchitectures = "native";
        LockPersonality = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
      };
    in
    {
      networking.firewall.allowedTCPPorts = [ 25565 ];

      systemd.services.minecraft-direct = {
        description = "Answer direct Minecraft joins outside the VPN";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.nftables}/bin/nft -f ${./_direct.nft}";
          ExecStop = "${pkgs.nftables}/bin/nft destroy table inet minecraft-direct";
        };
      };

      home-manager.users.${self.lib.user.name}.systemd.user = {
        sockets.minecraft-server = {
          Socket = {
            ListenFIFO = "%t/minecraft-server.stdin";
            SocketMode = "0600";
            RemoveOnStop = true;
          };
          Install.WantedBy = [ "sockets.target" ];
        };
        services.minecraft-doorman = {
          Unit = {
            Description = "Wakes the Minecraft server for a player and stops it once empty";
            BindsTo = [ "minecraft-server.socket" ];
            After = [ "minecraft-server.socket" ];
          };
          Service = isolated // {
            BindPaths = [ "%t/minecraft-server.stdin" ];
            # The folder, since the server replaces whitelist.json on every change.
            BindReadOnlyPaths = [ "%S/minecraft-server" ];
            ExecStart = "${pkgs.python3}/bin/python3 ${./doorman.py} 25565 ${serverPort} %t/minecraft-server.stdin %S/minecraft-server/whitelist.json 600";
            Restart = "always";
            RestartSec = 2;
          };
          Install.WantedBy = [ "default.target" ];
        };
        services.minecraft-server = {
          Unit = {
            Description = "Minecraft 26.4.1 Fabric server";
            Requires = [ "minecraft-server.socket" ];
            After = [ "minecraft-server.socket" ];
          };
          Service = isolated // {
            StateDirectory = "minecraft-server";
            BindPaths = [ "%S/minecraft-server" ];
            WorkingDirectory = "%S/minecraft-server";
            ExecStart = "${pkgs.jdk27}/bin/java -Xms1G -Xmx2G -XX:MaxGCPauseMillis=50 -Dfabric.addMods=${mods} -jar ${launcher} nogui --port ${serverPort}";
            Sockets = "minecraft-server.socket";
            StandardInput = "socket";
            StandardOutput = "journal";
            StandardError = "journal";
            # The JVM exits 143 on the SIGTERM that saves the world.
            SuccessExitStatus = 143;
            TimeoutStopSec = 90;
            Restart = "on-failure";
            CPUWeight = 1000;
            MemorySwapMax = 0;
          };
        };
        services.minecraft-playit = {
          Unit = {
            Description = "playit.gg tunnel to the Minecraft server";
            PartOf = [ "minecraft-doorman.service" ];
            After = [ "minecraft-doorman.service" ];
            ConditionPathExists = "%S/minecraft-playit/playit.toml";
          };
          Service = isolated // {
            StateDirectory = "minecraft-playit";
            BindPaths = [ "%S/minecraft-playit" ];
            RestrictAddressFamilies = isolated.RestrictAddressFamilies ++ [ "AF_UNIX" ];
            StateDirectoryMode = "0700";
            ExecStart = "${playitd}/bin/playitd --secret-path %S/minecraft-playit/playit.toml --socket-path /tmp/minecraft-playit.sock";
            Restart = "always";
            RestartSec = 5;
          };
          Install.WantedBy = [ "minecraft-doorman.service" ];
        };
      };
    };
}
