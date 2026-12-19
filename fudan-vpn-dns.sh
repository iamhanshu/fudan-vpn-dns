#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/bin
export LC_ALL=C
case "${1:-install}" in install|uninstall) ;; *) printf 'Usage: %s [install|uninstall]\n' "$0" >&2; exit 1;; esac
[[ $# -le 1 ]] || exit 1
if [[ $(id -u) != 0 ]]; then exec sudo /bin/bash "$0" "$@"; fi
macos_main() {
 local label=com.iamhanshu.fudan-vpn-dns base='/Library/Application Support/com.iamhanshu.fudan-vpn-dns' plist=/Library/LaunchDaemons/com.iamhanshu.fudan-vpn-dns.plist res=/etc/resolver/fudan.edu.cn
 local marker='# managed by com.iamhanshu.fudan-vpn-dns'
 own_resolver() { [[ -f "$res" && ! -L "$res" ]] && cmp -s "$res" <(printf '%s\nnameserver 202.120.224.6\nnameserver 202.120.224.26\n' "$marker"); }
 if [[ ${1:-install} == uninstall ]]; then
  launchctl bootout system "$plist" 2>/dev/null || true
  if own_resolver; then rm -f "$res"; dscacheutil -flushcache; killall -HUP mDNSResponder || true; fi
  rm -f "$plist" "$base/watch.sh" "$base/probe.state"
  rmdir "$base" 2>/dev/null || true
  echo 'Uninstalled.'; return
 fi
 [[ ! -e "$res" && ! -L "$res" ]] || own_resolver || { echo 'Existing DNS configuration preserved; installation stopped.' >&2; exit 1; }
 for p in "$base" /etc/resolver "$plist"; do [[ ! -L "$p" ]] || { echo "Unsafe path: $p" >&2; exit 1; }; done
 launchctl bootout system "$plist" 2>/dev/null || true
 install -d -o root -g wheel -m 755 "$base" /etc/resolver
 tmp=$(mktemp "$base/.watch.XXXXXX")
 cat > "$tmp" <<'WATCH'
#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C
RES=/etc/resolver/fudan.edu.cn
STATE='/Library/Application Support/com.iamhanshu.fudan-vpn-dns/probe.state'
MARK='# managed by com.iamhanshu.fudan-vpn-dns'
DNS1=202.120.224.6
DNS2=202.120.224.26
config() { printf '%s\nnameserver %s\nnameserver %s\n' "$MARK" "$DNS1" "$DNS2"; }
owned() { [[ -f "$RES" && ! -L "$RES" ]] && cmp -s "$RES" <(config); }
flush() { dscacheutil -flushcache; killall -HUP mDNSResponder || true; }
clear() { if owned; then rm -f "$RES"; flush; fi; }
route_info() { route -n get "$1" 2>/dev/null | awk '/interface:/{i=$2} /gateway:/{g=$2} END{if(i!="")print i "|" g}'; }
probe() { dig "@$1" icourse.fudan.edu.cn A +time=2 +tries=1 +short 2>/dev/null | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' >/dev/null; }
r1=$(route_info "$DNS1" || true)
r2=$(route_info "$DNS2" || true)
iface=${r1%%|*}
if [[ -z "$iface" || "$iface" != "${r2%%|*}" || ! "$iface" =~ ^(utun|tun|tap|ppp|ipsec)[0-9]+$ ]]; then rm -f "$STATE"; clear; exit 0; fi
addr=$(ifconfig "$iface" 2>/dev/null | awk '/^[[:space:]]*inet /{printf "%s,",$2}' || true)
if [[ -z "$addr" ]]; then rm -f "$STATE"; clear; exit 0; fi
key="$r1;$r2;$addr"
now=$(date +%s)
last=0; result=0; previous=''
if [[ -f "$STATE" ]]; then read -r last result previous < "$STATE" || true; fi
if [[ ! "$last" =~ ^[0-9]+$ || ! "$result" =~ ^[01]$ ]]; then last=0; result=0; fi
if [[ "$key" != "$previous" || $now -lt $last || $((now-last)) -ge 60 || ( "$result" == 0 && $((now-last)) -ge 10 ) ]]; then
 result=0
 if probe "$DNS1" || probe "$DNS2"; then result=1; fi
 printf '%s %s %s\n' "$now" "$result" "$key" > "$STATE"
fi
if [[ "$result" != 1 ]]; then clear; exit 0; fi
if [[ ! -e "$RES" && ! -L "$RES" ]]; then
 tmp=$(mktemp /etc/resolver/.fudan.XXXXXX)
 trap 'rm -f "$tmp"' EXIT
 config > "$tmp"
 chmod 644 "$tmp"
 mv -n "$tmp" "$RES"
 if owned; then flush; fi
fi
WATCH
 chown root:wheel "$tmp"; chmod 755 "$tmp"; mv -f "$tmp" "$base/watch.sh"
 rm -f "$base/probe.state"
 tmp=$(mktemp /Library/LaunchDaemons/.fudan.XXXXXX)
 cat > "$tmp" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.iamhanshu.fudan-vpn-dns</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>/Library/Application Support/com.iamhanshu.fudan-vpn-dns/watch.sh</string></array>
<key>RunAtLoad</key><true/>
<key>StartInterval</key><integer>5</integer>
</dict></plist>
PLIST
 plutil -lint "$tmp" >/dev/null
 chown root:wheel "$tmp"; chmod 644 "$tmp"; mv -f "$tmp" "$plist"
 launchctl enable "system/$label"
 launchctl bootstrap system "$plist"
 echo 'Installed.'
}
linux_main() {
 local label=fudan-vpn-dns base=/usr/local/lib/fudan-vpn-dns unit=/etc/systemd/system
 if [[ ${1:-install} == uninstall ]]; then
  systemctl disable --now "$label.timer" 2>/dev/null || true
  systemctl stop "$label.service" 2>/dev/null || true
  if [[ -x "$base/watch.sh" ]]; then "$base/watch.sh" cleanup; fi
  rm -f "$unit/$label.timer" "$unit/$label.service" "$base/watch.sh"
  rmdir "$base" 2>/dev/null || true
  systemctl daemon-reload
  echo 'Uninstalled.'; return
 fi
 for cmd in systemctl resolvectl ip flock dig; do command -v "$cmd" >/dev/null || { echo "Missing: $cmd" >&2; exit 1; }; done
 systemctl is-active --quiet systemd-resolved || { echo 'systemd-resolved must be active.' >&2; exit 1; }
 [[ $(readlink -f /etc/resolv.conf) == /run/systemd/resolve/stub-resolv.conf ]] || { echo 'Requires the systemd-resolved DNS stub.' >&2; exit 1; }
 [[ ! -L "$base" ]] || exit 1
 systemctl stop "$label.timer" "$label.service" 2>/dev/null || true
 install -d -o root -g root -m 755 "$base"
 tmp=$(mktemp "$base/.watch.XXXXXX")
 cat > "$tmp" <<'WATCH'
#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/bin
export LC_ALL=C
RUN=/run/fudan-vpn-dns
STATE=$RUN/link
PROBE=$RUN/probe
DNS1=202.120.224.6
DNS2=202.120.224.26
DNS="$DNS1 $DNS2"
DOMAIN='~fudan.edu.cn'
[[ ! -L "$RUN" ]] || exit 1
install -d -o root -g root -m 700 "$RUN"
exec 9>"$RUN/lock"
flock -x 9
if [[ -f /run/fudan-vpn-dns.state && ! -L /run/fudan-vpn-dns.state && ! -e "$STATE" ]]; then mv /run/fudan-vpn-dns.state "$STATE"; fi
get_value() { resolvectl "$1" "$2" | cut -d: -f2- | xargs; }
link_id() { cat "/sys/class/net/$1/ifindex" 2>/dev/null; }
valid_dev() { [[ "$1" =~ ^[a-zA-Z0-9_.:-]+$ && "$1" != '.' && "$1" != '..' ]]; }
cleanup() {
 [[ -f "$STATE" ]] || return 0
 local old idx cur d
 read -r old idx < "$STATE" || return 1
 if valid_dev "$old" && [[ $(link_id "$old" || true) == "$idx" ]]; then
  cur=$(get_value domain "$old") || return 1
  d=$(get_value dns "$old") || return 1
  if [[ "$cur" == "$DOMAIN" ]]; then resolvectl domain "$old" '' || return 1; fi
  if [[ "$d" == "$DNS" ]]; then resolvectl dns "$old" '' || return 1; fi
  resolvectl flush-caches || true
 fi
 rm -f "$STATE"
}
if [[ ${1:-} == cleanup ]]; then cleanup; rm -f "$PROBE"; exit 0; fi
route_info() { ip -4 route get "$1" 2>/dev/null | awk 'NR==1{for(i=1;i<NF;i++){if($i=="dev")d=$(i+1);if($i=="via")g=$(i+1);if($i=="src")s=$(i+1)} if(d!="")print d "|" g "|" s}'; }
probe() { dig "@$1" icourse.fudan.edu.cn A +time=2 +tries=1 +short 2>/dev/null | grep -E '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' >/dev/null; }
r1=$(route_info "$DNS1" || true); r2=$(route_info "$DNS2" || true); dev=${r1%%|*}
if ! valid_dev "$dev" || [[ "$dev" != "${r2%%|*}" ]] || { [[ ! -e /sys/class/net/$dev/tun_flags ]] && ! ip -d link show dev "$dev" 2>/dev/null | grep -Eqi 'POINTOPOINT|^[[:space:]]+(wireguard|xfrm|vti|ipip|gre|gretap|sit)([[:space:]]|$)'; }; then cleanup; rm -f "$PROBE"; exit 0; fi
idx=$(link_id "$dev")
key="$r1;$r2;$idx"
now=$(date +%s); last=0; result=0; previous=''
if [[ -f "$PROBE" ]]; then read -r last result previous < "$PROBE" || true; fi
if [[ ! "$last" =~ ^[0-9]+$ || ! "$result" =~ ^[01]$ ]]; then last=0; result=0; fi
if [[ "$key" != "$previous" || $now -lt $last || $((now-last)) -ge 60 || ( "$result" == 0 && $((now-last)) -ge 10 ) ]]; then
 result=0; if probe "$DNS1" || probe "$DNS2"; then result=1; fi
 printf '%s %s %s\n' "$now" "$result" "$key" > "$PROBE"
fi
if [[ "$result" != 1 ]]; then cleanup; exit 0; fi
if [[ -f "$STATE" && $(cat "$STATE") != "$dev $idx" ]]; then cleanup; fi
curdns=$(get_value dns "$dev"); curdomain=$(get_value domain "$dev")
if [[ -f "$STATE" ]]; then
 if [[ "$curdns" == "$DNS" && "$curdomain" == "$DOMAIN" && $(get_value default-route "$dev") == no ]]; then exit 0; fi
 cleanup
 curdns=$(get_value dns "$dev"); curdomain=$(get_value domain "$dev")
fi
[[ -z "$curdns" && -z "$curdomain" ]] || exit 0
printf '%s %s\n' "$dev" "$idx" > "$STATE"
if ! resolvectl domain "$dev" "$DOMAIN" || [[ $(get_value default-route "$dev") != no ]] || ! resolvectl dns "$dev" "$DNS1" "$DNS2"; then cleanup; exit 1; fi
resolvectl flush-caches
WATCH
 chmod 755 "$tmp"; mv -f "$tmp" "$base/watch.sh"
 cat > "$unit/$label.service" <<UNIT
[Unit]
Description=Fudan VPN split DNS
After=systemd-resolved.service
[Service]
Type=oneshot
ExecStart=$base/watch.sh
UNIT
 cat > "$unit/$label.timer" <<UNIT
[Unit]
Description=Check Fudan VPN DNS every 5 seconds
[Timer]
OnBootSec=5s
OnUnitInactiveSec=5s
AccuracySec=1s
[Install]
WantedBy=timers.target
UNIT
 systemctl daemon-reload
 systemctl enable --now "$label.timer"
 systemctl start "$label.service"
 echo 'Installed.'
}
case "$(uname -s)" in Darwin) macos_main "$@";; Linux) linux_main "$@";; *) echo 'Unsupported OS.' >&2; exit 1;; esac
