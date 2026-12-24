apk=${PHONE_SYNC_APK:?}
policy=${PHONE_SYNC_POLICY:?}
pkg=dev.uynx.siteblock
profile=$(jq -r '.updateProfile // empty' "$policy")
updater=$(adb shell pm list users | awk -F '[:{]' -v name="$profile" '$3 == name { print $2 }')

has() { rg -qF -- "$2" <<<"$1"; }

vpn=$(jq -r '.vpn.app // empty' "$policy")
vpn_exempt=$(jq -r '.vpn.exempt // [] | join(",")' "$policy")

vpn_blocks() {
  local uid
  uid=$(adb shell pm list packages -U --user 0 "$1" </dev/null | awk -F '[: ,]' -v p="$1" '$2 == p { print $4 }')
  [ -n "$uid" ] || return 2
  adb shell ip rule </dev/null | awk -v u="$uid" '/ prohibit/ { for (i = 1; i < NF; i++) if ($i == "uidrange") { split($(i + 1), r, "-"); if (u >= r[1] + 0 && u <= r[2] + 0) hit = 1 } } END { exit !hit }'
}

vpn_lets_out() {
  local rc=0
  vpn_blocks "$1" || rc=$?
  [ $rc = 1 ]
}

set_vpn() {
  local old new="$vpn 1 $vpn_exempt"
  old=$(adb shell "echo \$(settings get secure always_on_vpn_app) \$(settings get secure always_on_vpn_lockdown) \$(settings get secure always_on_vpn_lockdown_whitelist)")
  [ "$old" != "$new" ] || return 0
  adb shell "settings put secure always_on_vpn_app $vpn; settings put secure always_on_vpn_lockdown 1; settings put secure always_on_vpn_lockdown_whitelist $vpn_exempt"
  # Android reads these only at boot, and either VPN switch in Settings clears the list.
  echo "VPN block written. Restart the phone, then run: phone-sync --check"
}

check() {
  local bad=0 dp eff p
  t() {
    local n=$1
    shift
    if "$@"; then echo "ok    $n"; else
      echo "FAIL  $n"
      bad=1
    fi
  }
  dp=$(adb shell dumpsys device_policy)
  eff=$(adb shell dumpsys user | awk '/Effective restrictions:/ && !d { f = 1; next } f && /:$/ { f = 0; d = 1 } f { print $1 }')

  t "device owner is $pkg" has "$dp" "ComponentInfo{$pkg/"
  t "private DNS mode is hostname" [ "$(adb shell settings get global private_dns_mode)" = hostname ]
  t "private DNS host is $(jq -r .privateDns "$policy")" [ "$(adb shell settings get global private_dns_specifier)" = "$(jq -r .privateDns "$policy")" ]
  for p in $(jq -r '.userRestrictions[]' "$policy"); do
    t "restriction $p" has "$eff" "$p"
  done
  if [ -n "$updater" ]; then
    t "$profile runs unlocked" has "$(adb shell am get-started-user-state "$updater")" RUNNING_UNLOCKED
  fi
  if [ -n "$vpn" ]; then
    t "VPN block covers com.brave.browser" vpn_blocks com.brave.browser
    for p in ${vpn_exempt//,/ }; do
      t "VPN block lets $p out" vpn_lets_out "$p"
    done
  fi
  for p in $(jq -r '.hidden[]? // empty' "$policy"); do
    t "$p unavailable" rg -q '^(Unable to find package:| +User 0: .*(installed=false|hidden=true))' <<<"$(adb shell dumpsys package "$p")"
  done
  for p in $(jq -r '.unhide[]? // empty' "$policy"); do
    t "$p unhidden" has "$(adb shell dumpsys package "$p" | rg -m1 'User 0:')" hidden=false
  done

  # Without the policy this would open a blocked site on the phone.
  [ $bad = 0 ] || return 1
  adb shell am start -W -a android.intent.action.VIEW -d https://9gag.com -p com.brave.browser >/dev/null
  sleep 4
  t "Brave refuses 9gag.com" has "$(adb shell 'uiautomator dump /sdcard/sb.xml >/dev/null && cat /sdcard/sb.xml; rm -f /sdcard/sb.xml')" "This page is blocked"
  adb shell input keyevent KEYCODE_HOME

  return $bad
}

if [ "${1:-}" != --check ]; then
  tmp=$(mktemp -d)
  install_args=(-r)
  if [ -n "$updater" ]; then install_args+=(--user "$updater"); fi
  trap 'rm -rf "$tmp"' EXIT
  base64 -d "${PHONE_SYNC_KEYSTORE:-$HOME/.config/site-block/keystore.p12.b64}" >"$tmp/ks.p12"
  apksigner sign --ks "$tmp/ks.p12" --ks-pass pass:siteblock --key-pass pass:siteblock --out "$tmp/a.apk" "$apk"
  adb install "${install_args[@]}" "$tmp/a.apk"
  # GrapheneOS can leave the Network permission off, and the Private DNS probe runs in this app.
  adb shell pm grant "$pkg" android.permission.INTERNET
  # Android refuses a device owner while any account exists on the phone.
  has "$(adb shell dumpsys device_policy)" "ComponentInfo{$pkg/" || adb shell dpm set-device-owner "$pkg/.Admin"
  if [ -n "$vpn" ]; then set_vpn; fi
fi
check
