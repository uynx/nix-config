# nix-config

This is the configuration for all of my computers, NixOS and macOS alike, in one flake. It's a dendritic flake built on `flake-parts` and `import-tree`, which means every `.nix` file under `modules/` gets imported automatically and modules find each other by their output name instead of by path. Because of this, files can be moved around freely and the directories are only there to make things easier to find. Anything prefixed with `_` is skipped by import-tree.

## Hosts

| Attribute | Machine | `hostName` |
|---|---|---|
| `aurora` | MacBook Pro, NixOS on Aurora Silicon, the primary machine | `aurora` |
| `x86` | the x86_64 desktop, GTX 1070 | `x86` |
| `agent` | unattended assistant and trading laptop, GTX 1060 | `agent` |
| `darwin` | the same MacBook under macOS | `MacBook-Pro` |
| `arm` | generic 4 KiB-page aarch64 desktop (Danush's Snapdragon layout), niri, `self.lib.gaming "fex"` | `arm` |
| `waydroid` | Android-in-a-VM guest | `waydroid` |
| `iso-x86` | x86_64 installer image (embeds `REINSTALL.md`) | none |

`aurora`, `x86` and `agent` all start from the `standard` bundle, so anything added to a shared module lands on all of them at once, which is why it's worth checking what else uses a module before editing it.

## Layout

| Path | Role |
|------|------|
| `ARCHITECTURE.md` | The Mermaid design diagram of which folder may depend on which, and the as-built map `archmap gen` writes from the code; `archmap check` fails when they differ |
| `modules/parts.nix` | flake-parts plumbing, declaring the flake outputs that need to merge |
| `modules/lib/` | `flake.lib`, holding `user`, `mkBundle`, `flexoki`, `nix`, `pm` and `updater` helpers |
| `modules/hosts/` | One directory per machine |
| `modules/hardware/` | Per-architecture hardware, with no software choices |
| `modules/system/` | Base NixOS that every host wants, with no desktop and no hardware |
| `modules/darwin/` | The same for macOS, since nix-darwin has its own module system |
| `modules/apps/` | One directory per program, holding every tier it needs |
| `modules/apps/prediction-markets/` | User units for the weather trading project on `agent` and `x86`, and only its paths on `aurora` (`pm-up`, feed recorders, timers and nightly tests) |
| `modules/apps/personal-assistant/` | Agent-only assistant stack: SimpleX CLI, engine runner (`bridge.ts`), WireGuard browser netns, `chat-search` and timers |
| `modules/apps/agent-browser/` | The AI's own headless Chromium on every host (`assistant-browser run`, `assistant-browser-direct run`, the Agent Browser window for sign-ins), started on first use; Brave on `darwin` |
| `modules/apps/archmap/` | `archmap`, the one tool that writes each repo's as-built section of `ARCHITECTURE.md` from its code (`gen`) and fails when code and the hand-written Mermaid design disagree (`check`); `archmap --help` holds the design syntax |
| `modules/apps/assistant-ssh/` | Key-only SSH access to aurora through the trusted Tailscale interface |
| `modules/apps/minecraft-server/` | Aurora-only Fabric server for the 26.4.1 world: pinned mods, user unit started at boot, its playit.gg tunnel, and the open port |
| `modules/apps/brave-vpn-tz/` | Aurora-only user service that keeps Brave's time zone on the Obscura exit's and relaunches Brave when it moves |
| `modules/apps/site-block/` | Managed Brave policy, DNS filter and build assertion blocking unfiltered browsers on `aurora`, `x86` and `darwin` |
| `modules/bundles/` | The switches a host flips, one line each covering both tiers, plus the Home Manager base wiring |
| `modules/wallpapers/` | The wallpaper image, referenced by the desktop bundles |

`modules/apps/<name>/` is the unit of implementation. niri's NixOS module and its KDL config live in the same directory, and a directory can export any mix of `nixosModules`, `darwinModules`, `homeModules` and wrapped `packages`. When a program needs a different delivery on macOS, like a cask instead of a nixpkgs build, that goes in `<name>/darwin.nix` right beside the shared half instead of in a separate macOS tree.

`modules/bundles/<name>.nix` is the unit of choice. A bundle pulls every tier of a component together so a host only has to list it once. Without bundles, a host would have two separate lists and dropping a component would mean editing both of them.

## The two platforms

`mkBundle` returns both a NixOS module and a darwin module from one definition, because the Home Manager half is usually identical and only the system half differs. This makes `modules/hosts/darwin/` read just like `modules/hosts/aurora/`, with the same bundle names on one line each, so moving a component between machines is just moving a line. When the home tier differs by an entry or two, `homeLinux` and `homeDarwin` add to the shared `home` list instead of restating it, so a bundle is always one `mkBundle` call and never two.

Everything portable is shared as it is. When a package only exists on one platform, the app module absorbs that difference with a `lib.optional stdenv.hostPlatform.isLinux` beside the package and a cask in `darwin.nix`, so the hosts never have to branch. An app only splits into two files when the platforms share no structure at all, the way `apps/launchers/` does with a different browser binary and different window handling, and whatever text the two halves still have in common goes in an `_`-prefixed file beside them instead of in both. A single package name that differs stays a ternary.

Three rules keep this working. First, a module should never branch on `pkgs`, because putting `if isDarwin then ... else ...` around a module body makes the import depend on config, which is an infinite recursion inside Home Manager. Using `lib.mkIf` on the values works instead, and `modules/apps/ghostty/default.nix` shows how. Second, a darwin module can't share a name with the bundle that imports it, since `flake.darwinModules.office` defined in terms of `self.darwinModules.office` is the same recursion by another route. Otherwise a darwin module is named after its own directory to match the home module beside it, and `mediaCasks`, `prismlauncherCasks` and `robloxCasks` use the `Casks` suffix because their app directories and bundles are spelled the same. Third, the shell can't name a component. `apps/fish/` holds no command that drives another program, so `vpn` lives in `apps/obscura/` and `android` lives in `apps/waydroid/`. A component that needs to run something at `update` or `reb` time registers it through `shellHooks`, which is declared in `apps/fish/default.nix` and loaded for every Home Manager user by `homeManagerBase`, so a host that drops the component drops the command with it instead of keeping one that fails.

## Adding or removing a component

Adding or removing a component is one line in `modules/hosts/<host>/default.nix`. If I delete `ai`, every AI CLI, its skills wiring and dictation are gone. `reb switch` flips the host's `desktop` file (on `aurora`, `x86` and `agent`) between `niri` and `kde`, so the compositor, greeter, bar and GTK theme all change together, and then it rebuilds and reboots.

| Bundle | Contents | macOS |
|---|---|---|
| `standard` | Base set of bundles shared by `aurora`, `x86` and `agent` | no |
| `desktopNiri` | niri, sddm-astronaut greeter, noctalia, GTK theme, screen utils, Wayscriber (`apps/wayscriber/`), `ananicy` | no |
| `desktopKde` | Plasma 6, sddm, spectacle | no |
| `desktopMacos` | Paneru or AeroSpace (the `wm` line in the bundle picks one), SketchyBar, JankyBorders, rounded screen corners, wallpaper, file associations | only |
| `shell` | fish, ghostty, tmux, starship, yazi, btop, CLI tooling | yes |
| `programming` | language toolchains, git, nvim, wireshark (+ colima on macOS) | yes |
| `office` | obsidian, libreoffice | yes (`libreoffice-bin`) |
| `latex` | texlive scheme-full (stable pin) | yes |
| `media` | obs, mpv, qbittorrent, image tooling | casks OBS/Streamlabs/BlackHole |
| `comms` | vesktop, whatsapp, rustdesk, SimpleX Chat (`apps/simplex/`, nixpkgs) | whatsapp, rustdesk cask |
| `web` | brave-origin and its profile launchers, ungoogled-chromium, the agent browser, stripped Firefox | cask Brave + menu shortcuts, stripped Firefox |
| `secrets` | sops (age), rage, Bitwarden, Ente Auth | Bitwarden, Ente Auth, sops/passwords (needs its own key in `.sops.yaml`) |
| `cloud` | rclone gdrive + crypt mount (pulls `sops` itself) | needs its own secrets |
| `privacy` | obscura VPN + egress lockdown + `vpn` | `obscura-vpn` cask, no `vpn` |
| `ai` | every AI CLI, shared skills/AGENTS.md, dictation | yes, plus the T3 Code desktop app; no dictation |
| `prismlauncher` | Prism Launcher (Minecraft) | yes |
| `roblox` | Roblox client | cask roblox |
| `android` | Waydroid launcher and image updater; the VM itself is `apps/waydroid/vm.nix` (aarch64 only, gated inside the module) | no |

`self.lib.gaming` (`modules/bundles/gaming.nix`) configures Steam and gaming tools per runner mode (`"fex"` on `arm`, `"native"` with `lact`, `wine` and `mangohud` on `x86` and `agent`).

A few host lines are single modules instead of bundles, because a bundle around one name would only restate it: `virt` (`apps/virt/`), `campus-wifi` (`system/campus-wifi.nix`, the UMass eduroam profile), `tailscale` (`apps/tailscale/`, joins the tailnet with the sops auth key; in `standard`), `unattended` (on `agent`) and `cpuBatteryCap` (`hardware/cpu-battery-cap.nix`).

On aarch64, apps with no stable ARM build run their official x86_64 release under FEX. They get registered in `x86Apps` (`apps/x86-emu/`), which emits a launcher into the Steam runner's FEX container with a per-app home under `~/.local/share/x86-apps/`, so this needs the `fex` runner on that host.

`aurora` runs Aurora Silicon's kernel, drivers and both boot stages. `update` moves them along Aurora's `channel-testing`, the only channel it publishes. The first stage belongs to Aurora's installer and is never rewritten. When a rebuild changes the second stage (`/boot/m1n1/boot.bin`), the next boot tries the new file once: a good boot keeps it and saves the old one as `boot.bin.prev`, and a boot that fails or is not confirmed within 12 minutes goes back to the old one. Unlock the disk on that boot so it can be confirmed. Results are in `journalctl -u aurora-stage2-commit -u aurora-stage2-guard`. `aurora sleep on` and `aurora sleep off` flip `modules/hosts/aurora/platform`, rebuild and reboot: on adds deep sleep after 20 idle minutes on battery with the lid closed.

If the laptop still does not start after a boot file change:

1. Hold the power button until the startup options appear and pick macOS.
2. In Terminal: `diskutil list internal`, find the small `EFI` partition that is not Apple's, then `sudo diskutil mount <that identifier, such as disk0s4>`.
3. In its `m1n1` folder, copy `boot.bin.prev` over `boot.bin`, or `boot.bin.aurora` (the installer's own) when there is no `.prev`. Delete `aura-try` at the top of the partition if it is there, then unmount it.
4. Restart. The boot menu keeps 2 entries, so the previous system is there too.

Docker on `aurora` starts on demand and needs `sudo`. A build assertion in `system/user.nix` refuses any user in the `docker` or `libvirtd` group.

Every bundle needs `homeManagerBase` on either platform, since it carries the Home Manager wiring and the `shellHooks` option declarations.

On `aurora`, Claude Code, Codex, Grok, Antigravity and OpenCode run in a box (`agentBox.hide`) that hides the sops key, the SSH key file, the browser profiles and Bitwarden from them and everything they start. Git and SSH work through the SSH agent, `secretspec` runs outside the box, and `outside-box <command>` runs any other command outside. The box stops programs that read files looking for keys; it does not stop an agent that asks for `outside-box`. `sudo` does not work inside. `AGENT_BOX=off claude` (or any of the others) starts without it.

The AI tools are pinned by hash in `modules/apps/ai-tools/pins.json`: `claude-code`, `codex` and `grok` for every machine, plus `antigravity-cli`, `opencode` and the T3 Code desktop app for the Mac. `update-ai-clis` runs as part of `update` and moves every pin to the vendor's newest release on either platform, and the next `reb` installs it. On Linux it also rolls `agy`, `opencode` and `t3` into `~/.local/bin`, which takes effect at once.

Homebrew on the Mac keeps only what nixpkgs cannot provide there: Ente Auth, RustDesk, Streamlabs, Roblox, Obscura, BlackHole (a system audio driver) and OBS (the nixpkgs build has no virtual camera). `onActivation.cleanup` is `zap`, which also deletes the settings and logins of an app that leaves the list. To move an app to nixpkgs and keep its data, set it to `uninstall` for that one rebuild.

## The family configs

Two more trees share this layout and most of these modules: `treyalex333/NixConfiguration` (x86_64 NixOS, two machines, Plasma) and `azalexander/nix-config` (macOS only). Each one has its own README describing its own tree. The ways they differ from this one are deliberate and listed there, so a difference shouldn't be resolved by copying this repo over either of them.

## Commands

```bash
reb              # rebuild live (stages first, since a flake build can't see untracked files)
reb restart      # rebuild, commit and reboot on the same desktop
reb switch       # flip desktop between niri and kde, rebuild and reboot
update && reb    # relock every input + bump pinned tools, then rebuild
update nvf       # relock one input only
reposync         # pull/sync ~/dotfiles, ~/ai_memory and ~/nix-config
```

`reb` targets the machine's own hostname on Linux and `darwin` on macOS, and drives `nh os` or `nh darwin` to match, though passing a host name overrides it. The hostname doubles as the flake attribute on every NixOS host here, which is why that needs no per-host branch. Both commands are assembled per host, so `update` runs the pin updaters this host installed and `reb` runs its post-switch hooks, and neither one names a component this host might not have. `nix fmt` formats the tree with nixfmt, and `statix check .` should report nothing.

Rebuilds need `--impure`, which `reb` passes, because the AI skills are read out of a working copy.

## Fresh install

Everything except one file is in this repo. That file is the age identity that decrypts `secrets/`, and it has to be in place before the first `reb`. Without it, `sops-nix.service` fails while the rebuild still succeeds, so you get a working desktop with no SSH key, no Drive mount and nothing but an inactive unit to tell you why.

```bash
bw login && bw unlock
bw get notes 'sops age key' | install -Dm600 /dev/stdin ~/.config/sops/age/keys.txt
gh auth login
git clone https://github.com/uynx/nix-config.git ~/nix-config
cd ~/nix-config && reb
```

The HTTPS clone URL is on purpose. `git` rewrites GitHub HTTPS to SSH at connect time, which can't work until the SSH key comes out of sops.

## First rebuild on a Mac

Homebrew itself isn't declarative, so it has to be installed once by hand or the activation fails with `command not found`:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
nix run nix-darwin -- switch --flake ~/nix-config#darwin --impure
```

After that first switch, `reb` works the same way it does on Linux.

## Snapshots and sync

Every `reb` runs in this order: `reposync` across `~/dotfiles`, `~/ai_memory` and `~/nix-config`, snapshot, pre-pull commit and rebase onto `origin/main`, `archmap gen` and `archmap check` (a rebuild stops here when the code and the Design in `ARCHITECTURE.md` disagree), optional desktop flip (on `reb switch`), `git add -A`, `nh` build and activation, post-switch hooks, final commit if anything changed, push `main`, and reboot when running `reb restart` or `reb switch`. Offline, it skips the pull and the push. On a conflict it builds nothing, leaves the tree as it was, pushes the commits to `conflict-<host>` and tells you to ask an LLM to fix that branch, and the next successful `reb` deletes the branch.

For KDE, `rc2nix`'s dump of the current settings goes to `kde-snapshots/<hostname>.nix`. It's a record and not live config, so moving a setting between machines or into the declared config means having an LLM port it from the snapshot diff. For Noctalia on niri, `~/.config/noctalia/config.toml` is a symlink to `modules/apps/noctalia/config.toml` (with `x86` adding a host override at `~/.config/noctalia/host.toml` pointing to `modules/apps/noctalia/x86.toml`), so a change in the panel lands in the repo right away and the next `reb` commits it. `reb` restarts Noctalia after a switch.
