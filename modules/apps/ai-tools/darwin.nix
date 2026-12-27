{
  # An app started from the Dock does not see the shell's variables.
  flake.darwinModules.aiTools.launchd.user.envVariables.T3CODE_DISABLE_AUTO_UPDATE = "true";

  flake.homeModules.aiToolsDarwin =
    { pkgs, ... }:
    let
      aiClis = pkgs.callPackage ./_ai-clis.nix { };
    in
    {
      home.packages = with aiClis; [
        claude-code
        codex
        grok
        antigravity-cli
        opencode
        t3-code
      ];
    };
}
