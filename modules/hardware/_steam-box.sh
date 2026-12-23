box="$HOME/.local/share/steam-box"
mkdir -p "$box" "$HOME/.local/share/aurora-proton"

exec 9>"$XDG_RUNTIME_DIR/steam-box.lock"
if ! flock -n 9; then
  [ $# -gt 0 ] || set -- steam://open/main
  printf 'steam %s\n' "$*" | timeout 5 dd of="$box/.steam/steam.pipe" oflag=nonblock conv=notrunc status=none
  exit 0
fi

# The session bus, Wayland, uinput, ydotool and libvirt each let a game act outside the box.
steam_box=(
  --unshare-pid
  --bind "$box" "$HOME"
  --bind "$HOME/.local/share/aurora-proton" "$HOME/.local/share/aurora-proton"
  --tmpfs /mnt
  --tmpfs /run
  --perms 0700 --dir "$XDG_RUNTIME_DIR"
  --bind-try "$XDG_RUNTIME_DIR/pipewire-0" "$XDG_RUNTIME_DIR/pipewire-0"
  --bind-try "$XDG_RUNTIME_DIR/pulse" "$XDG_RUNTIME_DIR/pulse"
  --bind /dev/null /dev/uinput
  --bind /dev/null /dev/kvm
  --chdir "$HOME"
  --unsetenv DBUS_SESSION_BUS_ADDRESS
  --unsetenv WAYLAND_DISPLAY
  --unsetenv NIRI_SOCKET
  --unsetenv SSH_AUTH_SOCK
)
for path in opengl-driver current-system udev nscd systemd/resolve; do
  steam_box+=(--ro-bind-try "/run/$path" "/run/$path")
done
