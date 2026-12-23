prop() {
  busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager "$1" | cut -d' ' -f2
}

# A job counts as running while the 5 minute load is 1 or more.
idle() {
  [ "$(prop LidClosed)" = true ] && [ "$(prop OnExternalPower)" = false ] && [ "$(prop Docked)" = false ] &&
    [ "$(cut -d' ' -f2 /proc/loadavg | cut -d. -f1)" = 0 ]
}

minutes=0
while sleep 60; do
  if idle; then minutes=$((minutes + 1)); else minutes=0; fi
  if [ "$minutes" -ge 20 ]; then
    minutes=0
    systemctl suspend --check-inhibitors=yes || true
  fi
done
