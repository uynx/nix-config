# Reinstalling a machine

**Read this on GitHub from macOS or your phone
(<https://github.com/uynx/nix-config/blob/main/REINSTALL.md>): the MacBook's
Linux copy is erased in step 3.**

Steps 1 to 10 put NixOS back on the MacBook (`aurora`) through Aurora's installer
and keep macOS. Step 11 is macOS itself (`darwin`), needed only if macOS is
erased too. Step 12 is the desktop (`x86`).

The repo reproduces the *system*. The only secret it cannot hold is the age
identity that decrypts `secrets/`, kept in Bitwarden.

What is known and what is not:

* Aurora has no recorded install on this exact Mac, the 14-inch M1 Pro with the
  10-core CPU, and says a fresh NixOS install with its current boot loader is
  untested. The kernel and boot loader this repo pins do hold Aurora's M1 Pro
  fixes for macOS 27.2 firmware, which were tested on a 16-inch M1 Pro.
* The partition, format and boot-file commands in steps 5 and 6 were rehearsed
  in a virtual machine with this disk layout, using a small test system. Steps 2
  to 4 come from the source of installer 0.2.0 Beta 4.1 and were not run.
* This Mac moved to macOS 27.3.1 on 27 December 2026, after those tests. The
  installer accepts it and still lays down its 27.2 startup files, and the boot
  loader this repo pins only reports the newer version as unknown. An owner of
  another Mac on 27.3.1 installed Aurora's Debian. No 14-inch M1 Pro is reported.
* macOS is never erased or resized here, so it stays the way back in.

## 1. Last copies, in Linux

The backups of 27 December 2026 are in `/data/aurora-backup` on `agent`: the home
folder, the trading files and the Minecraft server, which is also in
`~/gdrive/minecraft-server`. If this Mac was used since then, run this right
before leaving Linux. It stops the trading scheduler and the server, so nothing
writes after the copy:

```bash
systemctl --user stop pm-sched minecraft-server
cd ~/prediction_markets
find . \( -name target -o -name .venv -o -name .devenv -o -name __pycache__ -o -path ./.git \) -prune \
  -o -type f -newerct '2026-12-24 11:41:00' -printf '%P\n' > /tmp/pm.list
rsync -az --files-from=/tmp/pm.list ./ agent:/data/aurora-backup/prediction_markets-since-1224/
rsync -anc --files-from=/tmp/pm.list --out-format='%n' ./ agent:/data/aurora-backup/prediction_markets-since-1224/ | grep -v '/$'
tar -C ~/.local/state -cf - minecraft-server | zstd -T0 | ssh agent 'cat > /data/aurora-backup/minecraft-server-final.tar.zst'
ssh agent 'zstd -t /data/aurora-backup/minecraft-server-final.tar.zst'
```

The second `rsync` lists files that differ, so it should print nothing. Then:

* Push `~/nix-config`, `~/dotfiles` and `~/ai_memory`.
* Open the Bitwarden note `sops age key` on the phone, and get a Bitwarden 2FA
  code there. Without both, nothing in `secrets/` opens again.

## 2. Prepare macOS

Hold the power button at startup and pick macOS.

1. **Update.** System Settings → General → Software Update. Install everything,
   to macOS 27.2 or later, and restart.
2. **Check FileVault**, which encrypts macOS. In Terminal:

   ```bash
   fdesetup status
   ```

   It can stay on. This route takes its space from the old Linux and never
   shrinks macOS, and the installer's source records the FileVault state without
   acting on it. The old advice to turn it off was for Asahi's script, which
   resized macOS.

   If it is off, turn it on now or after step 8:

   ```bash
   sudo fdesetup enable
   ```

   It asks for the macOS user name and password, then prints a recovery key
   once. Save that key in Bitwarden before closing the window. FileVault covers
   macOS only; step 5 encrypts NixOS separately.
3. **Plug in the charger** and leave it in until step 7.
4. **Download the installer and check it:**

   ```bash
   cd ~/Downloads
   curl -LO https://github.com/aurora-silicon/aurora-installer/releases/download/v0.2.0-beta.4.1/Aurora-Installer-0.2.0.dmg
   echo '779f7b70425622aa6b0bb738fb2a32bef5fc92c7b797439105b151bbaafd4f0e  Aurora-Installer-0.2.0.dmg' | shasum -a 256 -c
   ```

   It must print `OK`. If the
   [release page](https://github.com/aurora-silicon/aurora-installer/releases/latest)
   has a newer version, use that file and the SHA-256 on its page. Skip anything
   marked pre-release.

## 3. Erase the old Linux and install the small one

Open the `.dmg`, then Aurora Installer.

1. Choose **NixOS** and **Minimal (shell)**, then continue to
   **Where should … go?**
2. Find the old Linux row. It covers three partitions: a startup volume of about
   2.5 GB, an EFI partition of about 500 MB and a Linux partition of about
   861 GB.
3. Click **Erase…** on that row, not a button named **Erase Linux…**, which has a
   stricter check that this disk should fail. **Read the list before giving the
   password.** It must name only those three. Cancel if it names macOS or
   Recovery.
4. Pick the free space, about 864 GB. The app uses all of it and offers no size;
   step 5 shrinks it.
5. On **Choose space for Aurora NixOS**, leave encryption **off**, because step 5
   encrypts the real system. Tick the backup box, which also says support for
   this Mac is experimental, and click **Install**.
6. When it says to finish in Recovery, click **Shut Down**. If it keeps refusing
   the right macOS password instead, restart macOS once and open the app again;
   Aurora lists that for macOS 27.3 with FileVault.

If **Erase…** is greyed out or refuses, delete only the large partition by hand,
reopen the app and repeat. Find it with `diskutil list internal`: type
`Linux Filesystem`, about 861 GB. **This destroys it, and a wrong number destroys
something else:**

```bash
sudo diskutil eraseVolume free none disk0sN
```

## 4. Finish in Recovery and start the small system

1. With the Mac off, **hold** the power button until "Loading startup options"
   appears. If it says "macOS needs to be reinstalled", do not reinstall: hold
   the button until it turns off, then hold it again.
2. Pick the new Aurora entry, then **Finish Installation**, and sign in with the
   macOS account.
3. Follow it to the end, including the recovery account, then **Restart**. Do not
   pick Aurora in macOS's Startup Disk before this is done; Aurora lists that as
   a known way to lose the recovery account.
4. The small system asks in text for a user and password. These are temporary.
5. Get online. Wi-Fi networks saved in macOS may already be there; otherwise run
   `nmtui`. Keep a USB-C network adapter or a phone by USB at hand.

If it never starts, macOS is untouched: hold the power button and pick it.

## 5. Make room and encrypt

Open a root shell with the tools. Everything through step 6 runs in it:

```bash
sudo -i
nix shell nixpkgs#gh nixpkgs#git nixpkgs#gptfdisk nixpkgs#cryptsetup nixpkgs#dosfstools nixpkgs#e2fsprogs nixpkgs#btrfs-progs
lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTLABEL,MOUNTPOINTS /dev/nvme0n1
```

Claude Code is optional and needs its own command, because its license is not a
free one. Run it in the same shell, then start `claude`:

```bash
NIXPKGS_ALLOW_UNFREE=1 nix shell --impure nixpkgs#claude-code
```

`/` must be on the large `btrfs` partition. Partition numbers change between
installs, so the commands look them up. Never touch `iBootSystemContainer`,
`RecoveryOSContainer`, the other `apfs` partitions or the `vfat` one: that is the
EFI partition, and it holds the Wi-Fi firmware and the boot loader.

Shrink the small system to 40 GB while it runs. The file system goes first and
ends smaller than its partition, so no data is cut off:

```bash
root=$(findmnt -no SOURCE / | cut -d'[' -f1)
n=$(cat /sys/class/block/$(basename $root)/partition)
echo "$root is partition $n"
btrfs filesystem resize 38G / &&
  echo ',40G' | sfdisk --no-reread --force -N $n /dev/nvme0n1 &&
  partx -u /dev/nvme0n1
lsblk $root
```

`Re-reading the partition table failed` is expected, and `partx` handles it. Go
on only if `lsblk` says 40G. Then make the encrypted partition in the free space:

```bash
sgdisk -n 0:0:0 -t 0:8309 -c 0:nixos-luks /dev/nvme0n1
partx -u /dev/nvme0n1; udevadm settle
lsblk -o NAME,SIZE,PARTLABEL /dev/nvme0n1
```

`nixos-luks` must be about 757G. Format and mount; the passphrase set here is
asked at every start:

```bash
cryptsetup luksFormat /dev/disk/by-partlabel/nixos-luks
cryptsetup open /dev/disk/by-partlabel/nixos-luks cryptroot
mkfs.ext4 -L nixos /dev/mapper/cryptroot

esp=$(findmnt -no PARTUUID /boot/efi); echo "EFI partition: $esp"
mkdir -p /mnt && mount /dev/mapper/cryptroot /mnt
mkdir -p /mnt/boot && mount /dev/disk/by-partuuid/$esp /mnt/boot
cp /mnt/boot/m1n1/boot.bin /mnt/boot/m1n1/boot.bin.aurora
cp /mnt/boot/EFI/BOOT/BOOTAA64.EFI /mnt/boot/EFI/BOOT/BOOTAA64.EFI.aurora
df -h /mnt/boot
```

`esp` must not be empty. The two copies are for step 9. `df` must show at least
**200M available**: each kernel takes about 95 MB, the repo keeps two, and the
rest is Apple firmware. With less, stop before step 6 and move
`asahi/all_firmware.tar.gz` and `asahi/kernelcache.release.*` from there to
`/root`. Aurora says Linux starts without them.

## 6. Install

The repo is private and its SSH key is inside it, so clone over HTTPS:

```bash
gh auth login
mkdir -p /mnt/home/uynx
git clone https://github.com/uynx/nix-config.git /mnt/home/uynx/nix-config
cd /mnt/home/uynx/nix-config
```

Put the new disk layout in place. This is the only time that file is used:

```bash
sed -i "s/ESP-PARTUUID/$esp/" modules/hosts/aurora/_reinstall-hardware.nix
git mv -f modules/hosts/aurora/_reinstall-hardware.nix modules/hosts/aurora/_hardware-configuration.nix
grep by-part modules/hosts/aurora/_hardware-configuration.nix
```

It must show `nixos-luks` and the EFI partition's ID, not `ESP-PARTUUID`. Add
swap, since 16 GB of memory is too little for the Rust builds, then install:

```bash
fallocate -l 32G /mnt/.swapfile && chmod 600 /mnt/.swapfile
mkswap /mnt/.swapfile && swapon /mnt/.swapfile

nixos-install --flake .#aurora --impure --no-root-passwd --max-jobs 2 --cores 4 \
  --option extra-substituters 'https://nix-community.cachix.org https://install.determinate.systems' \
  --option extra-trusted-public-keys 'nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs= cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM='
```

The September 2026 install took about 75 minutes. `sops-install-secrets` saying
`cannot read keyfile` is expected, and step 7 fixes it. After
`installation finished!`:

```bash
nixos-enter --root /mnt -c 'passwd uynx'
chown -R 1000:100 /mnt/home/uynx
swapoff /mnt/.swapfile && rm /mnt/.swapfile
ls -l /mnt/boot/m1n1 /mnt/boot/loader/entries
reboot
```

* **Do not skip `passwd`.** The repo sets no password, so without it nothing gets
  past the login screen.
* `m1n1` must hold `boot.bin` and `boot.bin.aurora`, and `entries` one
  `nixos-….conf`.

## 7. First start: the age key

Unlock the disk with the step 5 passphrase and log in as `uynx`. Everything works
except secrets.

```fish
bw login
set -x BW_SESSION (bw unlock --raw)
bw get notes 'sops age key' | install -Dm600 /dev/stdin ~/.config/sops/age/keys.txt
test -s ~/.config/sops/age/keys.txt; and systemctl --user restart sops-nix.service
```

`bw unlock` alone only prints the session token, so `bw get` would find the vault
locked and write an empty key.

If `bw unlock` says `The decryption operation failed` with the right password,
run `bw logout && bw login`.

Verify:

```fish
systemctl --user status sops-nix.service    # active (exited)
ls -l ~/.ssh/id_ed25519                     # symlink into ~/.config/sops-nix/secrets
ssh -T git@github.com                       # GitHub greeting; exits 1 even on success
```

**The age key must be in place before the first `reb`.** A missing key fails the
user unit while the rebuild still exits 0: a working desktop with no SSH key, no
Drive mount, and only an inactive unit to show for it.

## 8. Converge and restore

```fish
git clone git@github.com:uynx/dotfiles ~/dotfiles
git clone git@github.com:uynx/ai_memory ~/ai_memory
cd ~/nix-config && reb
sudo systemctl restart tailscaled-autoconnect
```

The family repos: on `agent`, `for d in ~/family/*/*/; do echo "$d $(git -C $d remote get-url origin)"; done` lists
them, and each is cloned to the same path here.

The system secrets, the Tailscale auth key among them, are written only when NixOS
activates, so at the first boot Tailscale waits forever on a login link; the
restart after `reb` lets it use the key.

The new install is a new machine to the tailnet and to SSH:

* In the [Tailscale admin console](https://login.tailscale.com/admin/machines)
  (sign in with GitHub as `uynx`), remove the old offline entry, rename the new
  one with "Auto-generate from OS hostname" off, set its IPv4 to the old address
  in `modules/apps/tailscale/default.nix`, and disable key expiry.
* Put the new `/etc/ssh/ssh_host_ed25519_key.pub` in
  `modules/system/security.nix` and run `reb` on `agent` and `x86`, or they
  refuse to connect to this laptop.

`reb` also commits the new disk layout. Restart once. Then switch the speakers on once, or they stay
silent: `sudo aurora-speaker-upgrade`. The AI CLIs install
themselves, the Steam container rebuilds on first launch, and rclone mounts
`~/gdrive`.

Trading files, then the Minecraft server, from `agent`:

```bash
git clone git@github.com:uynx/prediction_markets.git ~/prediction_markets
ssh agent 'cat /data/aurora-backup/prediction_markets-aurora-only.tar.zst' | tar --zstd -xf - -C ~/prediction_markets
rsync -a agent:/data/aurora-backup/prediction_markets-since-1224/ ~/prediction_markets/

f=$(ssh agent 'ls -t /data/aurora-backup/minecraft-server-*.tar.zst | head -1')
mkdir ~/.local/state/mc-restore
ssh agent "cat $f" | tar --zstd -xf - -C ~/.local/state/mc-restore
systemctl --user stop minecraft-server
mv ~/.local/state/minecraft-server ~/.local/state/minecraft-server.fresh
mv ~/.local/state/mc-restore/minecraft-server ~/.local/state/
rsync -a agent:/data/aurora-backup/home/.local/state/minecraft-playit ~/.local/state/
systemctl --user start minecraft-server
```

Unpack the world beside the live folder as above, since a `reb` starts the server on whatever is
there. The router's port forwards follow the laptop's old Wi-Fi MAC: set the one recorded in the
memory vault's Minecraft note with
`nmcli connection modify <network> wifi.cloned-mac-address <mac>`, then reconnect.

The copies may hold older versions of tracked files, so run `git status` in
`~/prediction_markets` and `git restore` what should match GitHub. The archive also
brings back files deleted from the repo since it was made: remove an untracked one
only when `git log --all --find-object=$(git hash-object <file>)` finds it. Anything else
from the old home folder is in `/data/aurora-backup/home`; copy back at least
`school`, `projects`, `Pictures`, `Desktop`, `Documents` and `.t3` with `rsync -a agent:/data/aurora-backup/home/<dir> ~/`.
Run every copy as a `systemd-run --user` unit so it survives the terminal or agent session, and
leave the Tailscale address alone until they finish, since changing it cuts them.

## 9. If the new system does not start

Hold the power button, start macOS, and put the small system's boot files back:

```bash
diskutil list internal            # find the 500 MB EFI partition
sudo diskutil mount disk0sN
cd "/Volumes/EFI - AUROR"         # use the name diskutil printed
sudo cp m1n1/boot.bin.aurora m1n1/boot.bin
sudo cp EFI/BOOT/BOOTAA64.EFI.aurora EFI/BOOT/BOOTAA64.EFI
cd ~ && sudo diskutil unmount disk0sN
```

That should start the small system again, with the encrypted one untouched beside
it. From there, open and mount it as in step 5, without the `mkfs` and
`luksFormat` lines, fix the config and run `nixos-install` again.

To undo only a bad config change, pick the older generation in the boot menu. Only
one is kept, because the EFI partition has no room for more.

## 10. The small system afterwards

Keep it: this Mac has no rescue stick, and those 40 GB are one. They also sit in
front of the encrypted partition, which cannot grow in that direction.

## 11. macOS from scratch

Only when macOS itself is erased. Do it before steps 2 to 8, since it removes
NixOS too: Erase All Content and Settings, then the nix-darwin setup below, then
step 2.

Bootstrap nix-darwin.

```bash
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
# new terminal, so nix is on PATH
nix shell nixpkgs#bitwarden-cli nixpkgs#gh
bw login
export BW_SESSION="$(bw unlock --raw)"
bw get notes 'sops age key' | install -Dm600 /dev/stdin ~/.config/sops/age/keys.txt
gh auth login
git clone https://github.com/uynx/nix-config.git ~/nix-config
nix run nix-darwin -- switch --flake ~/nix-config#darwin --impure
```

The age key goes in before the first switch for the reason in step 7: a missing
key fails the sops launchd agent while `darwin-rebuild` still exits 0. Verify:

```fish
launchctl list | rg sops        # org.nix-community.home.sops-nix, status 0
ls -l ~/.ssh/id_ed25519         # symlink into ~/.config/sops-nix/secrets
ls ~/.config/sops-nix/secrets   # six files: the ssh key plus five rclone
ssh -T git@github.com           # GitHub greeting; exits 1 even on success
```

From here `reb` works normally.

eduroam is a configuration profile, which nix-darwin cannot install and Apple
makes a human approve; its credentials live in the login keychain, not sops:

```fish
open modules/system/umass-eduroam.mobileconfig
```

Then System Settings → General → Device Management → Install, join `eduroam`,
and enter `<netid>@umass.edu` with the NetID password.

### The macOS stick (fallback only)

Erase All Content and Settings needs no stick. This is for a Mac that boots but
will not erase; one that does not boot at all needs a DFU restore from a second
Mac instead.

The installer app's `Info.plist` does not say what it installs —
`DTPlatformVersion`, `CFBundleShortVersionString` and `DTSDKBuild` describe the
SDK it was built against (a 26.6.2 installer reports `26.6.1` / `21.6.01` /
`25G74`). Read the payload:

```bash
hdiutil attach -nobrowse -readonly -noverify \
  "/Volumes/Install macOS Tahoe/Install macOS Tahoe.app/Contents/SharedSupport/SharedSupport.dmg"
rg -o '<key>(OSVersion|Build)</key>\s*<string>[^<]*' -U \
  "/Volumes/Shared Support/com_apple_MobileAsset_MacSoftwareUpdate/com_apple_MobileAsset_MacSoftwareUpdate.xml"
hdiutil detach "/Volumes/Shared Support"
```

Rewrite the stick only if that build is older than what
`softwareupdate --list-full-installers` offers:

```bash
softwareupdate --fetch-full-installer --full-installer-version <version>
sudo "/Applications/Install macOS Tahoe.app/Contents/Resources/createinstallmedia" \
  --volume "/Volumes/Install macOS Tahoe"
```

`softwareupdate` exits 0 even when the download fails (`PKDownloadError Code=8`
at 90%), so check `/Applications/Install macOS Tahoe.app` exists. Re-read the
stick's disk identifier right before writing; it changes across replugs.

## 12. The x86 desktop

Steps 7 and 8 apply unchanged. Steps 1 to 6 are for the MacBook; this replaces them.

### 12.1 The stick

Build it on the desktop itself before wiping, or on the MacBook's NixOS, where
`boot.binfmt.emulatedSystems = [ "x86_64-linux" ]` makes it buildable. The Mac
has no `linux-builder`.

```bash
nix build .#nixosConfigurations.iso-x86.config.system.build.isoImage
sudo dd if=result/iso/*.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

About 35 minutes, nearly all of it the 3.1 GiB fetch; the image is 3.3 GiB.

It is graphical — GNOME, autologin as `nixos`, Brave — so the Bitwarden web
vault opens on the machine being installed and the age key is never retyped off
a phone. `bw`, `sops`, `rage`, `cryptsetup`, `gh` and `claude` are on it, and so
is this file. Keep a stock NixOS graphical ISO on a second stick: the 1070 runs
on nouveau in the live image and GDM may fall back to X11.

### 12.2 Partition

Read the disk first — it may hold a Windows ESP worth reusing or data worth
keeping:

```bash
lsblk -o NAME,SIZE,TYPE,FSTYPE,PARTLABEL
sgdisk -p /dev/nvme0n1
```

Wiping the whole disk:

```bash
sgdisk -Z /dev/nvme0n1
sgdisk -n 1:0:+1G -t 1:ef00 -c 1:ESP   /dev/nvme0n1
sgdisk -n 2:0:0   -t 2:8300 -c 2:NIXOS /dev/nvme0n1
partprobe /dev/nvme0n1

mkfs.fat -F32 -n BOOT /dev/nvme0n1p1
cryptsetup luksFormat /dev/nvme0n1p2
cryptsetup open /dev/nvme0n1p2 cryptroot
mkfs.ext4 -L nixos /dev/mapper/cryptroot

mount /dev/mapper/cryptroot /mnt
mkdir -p /mnt/boot && mount /dev/nvme0n1p1 /mnt/boot
```

The 1 GiB ESP has no Apple firmware in it, so `configurationLimit = 10` fits.
`cryptsetup` and `gh auth login` need a real terminal: from an agent's shell,
`cryptsetup` fails with `Nothing to read on input` and writes nothing.

### 12.3 Flake, hardware config, install

```bash
gh auth login
mkdir -p /mnt/home/uynx
git clone https://github.com/uynx/nix-config.git /mnt/home/uynx/nix-config

nixos-generate-config --root /mnt
cp /mnt/etc/nixos/hardware-configuration.nix \
   /mnt/home/uynx/nix-config/modules/hosts/x86/_hardware-configuration.nix
```

Before committing, check the new file:

* **Re-add** `boot.initrd.luks.devices."cryptroot".allowDiscards = true;` — the
  generated file drops it, and without it LUKS blocks the discards that
  `modules/hardware/x86.nix` turns on for `/`, the SSD runs out of blocks it
  knows are free, and writes stall for seconds. The cost is that
  someone holding the disk can see how much of it is in use.
* **`availableKernelModules` must include `xhci_pci` and `usbhid`.** Every
  keyboard here is USB; a passphrase prompt that cannot read one is
  unrecoverable.

```bash
cd /mnt/home/uynx/nix-config && git add -A && git commit -m "x86 hardware config"
nixos-install --flake /mnt/home/uynx/nix-config#x86 --no-root-passwd
```

No `--impure`: the x86 host evaluates purely. `--max-jobs`/`--cores` stay at
their defaults; if `free -g` shows 16 GB, clamp them and add the swapfile as in
step 6. The NVIDIA driver is unfree, so it is never in the binary cache — expect
a local kernel-module compile.

Then the cleanup:

```bash
chown -R 1000:100 /mnt/home/uynx
rm -f /mnt/etc/nixos/*.nix && rmdir /mnt/etc/nixos
nixos-enter --root /mnt -c 'passwd uynx'
reboot
```

After first boot there is no Steam container to rebuild: this host uses native
Steam (`gamingNative`).
