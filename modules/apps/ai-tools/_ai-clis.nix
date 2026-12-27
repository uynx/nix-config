{
  lib,
  stdenvNoCC,
  fetchurl,
  unzip,
}:

let
  pins = builtins.fromJSON (builtins.readFile ./pins.json);

  inherit (stdenvNoCC.hostPlatform) system isDarwin;
  os = if isDarwin then "darwin" else "linux";
  cpu = stdenvNoCC.hostPlatform.parsed.cpu.name;
  short = if cpu == "aarch64" then "arm64" else "x64";

  mkPin =
    {
      pname,
      url,
      homepage,
      desc,
      bin ? pname,
      sourceRoot ? null,
      install ? ''install -Dm755 "$src" "$out/bin/${bin}"'',
    }:
    stdenvNoCC.mkDerivation (
      {
        inherit pname;
        inherit (pins.${pname}) version;
        src = fetchurl {
          url = url pins.${pname}.version;
          hash = pins.${pname}.hash.${system};
        };
        installPhase = ''
          runHook preInstall
          ${lib.removeSuffix "\n" install}
          runHook postInstall
        '';
        meta = {
          inherit homepage;
          description = desc;
          mainProgram = bin;
          platforms = lib.attrNames pins.${pname}.hash;
          sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
        };
      }
      // (if sourceRoot == null then { dontUnpack = true; } else { inherit sourceRoot; })
      // lib.optionalAttrs isDarwin {
        nativeBuildInputs = [ unzip ];
        # Fixup rewrites files that the vendors' code signatures cover.
        dontFixup = true;
      }
    );
in
{
  # Do NOT autoPatchelf these: it shifts Bun's appended payload out of reach.
  claude-code = mkPin {
    pname = "claude-code";
    bin = "claude";
    url = v: "https://downloads.claude.ai/claude-code-releases/${v}/${os}-${short}/claude";
    homepage = "https://code.claude.com";
    desc = "Anthropic's Claude Code CLI";
  };

  codex = mkPin {
    pname = "codex";
    url = v: "https://registry.npmjs.org/@openai/codex/-/codex-${v}-${os}-${short}.tgz";
    sourceRoot = "package/vendor/${cpu}-${if isDarwin then "apple-darwin" else "unknown-linux-musl"}";
    install =
      if isDarwin then
        # Voice looks for codex-resources beside bin.
        ''
          mkdir -p "$out/bin" "$out/libexec/codex"
          cp -R . "$out/libexec/codex"
          ln -s ../libexec/codex/bin/codex ../libexec/codex/bin/codex-code-mode-host "$out/bin"
        ''
      else
        ''install -Dm755 bin/codex bin/codex-code-mode-host -t "$out/bin"'';
    homepage = "https://github.com/openai/codex";
    desc = "OpenAI's Codex CLI";
  };

  grok = mkPin {
    pname = "grok";
    url = v: "https://x.ai/cli/grok-${v}-${if isDarwin then "macos" else os}-${cpu}";
    homepage = "https://x.ai/cli";
    desc = "x.ai's official Grok CLI";
  };

  # Pinned on macOS only; update-ai-clis rolls these on Linux.
  antigravity-cli = mkPin {
    pname = "antigravity-cli";
    bin = "agy";
    url =
      v:
      "https://storage.googleapis.com/antigravity-public/antigravity-cli/${v}/darwin-arm/cli_mac_arm64.tar.gz";
    sourceRoot = ".";
    install = ''install -Dm755 antigravity "$out/bin/agy"'';
    homepage = "https://antigravity.google";
    desc = "Google's Antigravity CLI";
  };

  opencode = mkPin {
    pname = "opencode";
    url = v: "https://github.com/anomalyco/opencode/releases/download/v${v}/opencode-darwin-arm64.zip";
    sourceRoot = ".";
    install = ''install -Dm755 opencode "$out/bin/opencode"'';
    homepage = "https://opencode.ai";
    desc = "OpenCode CLI";
  };

  t3-code = mkPin {
    pname = "t3-code";
    url = v: "https://github.com/pingdotgg/t3code/releases/download/v${v}/T3-Code-${v}-arm64.zip";
    sourceRoot = ".";
    install = ''
      mkdir -p "$out/Applications"
      cp -R ./*.app "$out/Applications"
    '';
    homepage = "https://t3.codes";
    desc = "T3 Code desktop app";
  };
}
