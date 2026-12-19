macos_main() {
set -euo pipefail
LABEL=com.iamhanshu.fudan-vpn-dns
BASE=/Library/Application\ Support/$LABEL
PLIST=/Library/LaunchDaemons/$LABEL.plist
RES=/etc/resolver/fudan.edu.cn
if [[ $(id -u) != 0 ]]; then exec sudo /bin/bash "$0" "$@"; fi
case "${1:-install}" in
uninstall)
  launchctl bootout system "$PLIST" 2>/dev/null || true
  if [[ -f "$RES" ]] && grep -qx '# managed by com.iamhanshu.fudan-vpn-dns' "$RES"; then rm -f "$RES"; fi
  rm -f "$PLIST" "$BASE/watch.sh"
  rmdir "$BASE" 2>/dev/null || true
  dscacheutil -flushcache; killall -HUP mDNSResponder || true
  echo '已卸载自动分流 DNS。'; exit 0;;
install) ;;
*) echo '用法: bash fudan-vpn-dns.sh [install|uninstall]'; exit 1;;
esac
if [[ -e "$RES" ]] && ! grep -qx '# managed by com.iamhanshu.fudan-vpn-dns' "$RES"; then
  echo "安装未完成：检测到非本脚本管理的 $RES，原配置已保留。"; exit 1
fi
install -d -o root -g wheel -m 755 "$BASE" /etc/resolver
cat > "$BASE/watch.sh" <<'WATCH'
#!/bin/bash
set -u
RES=/etc/resolver/fudan.edu.cn
MARK='# managed by com.iamhanshu.fudan-vpn-dns'
active=0
# Identify a tunnel by the route to the campus DNS and its observed 10.230/16 address.
iface=$(/sbin/route -n get 202.120.224.6 2>/dev/null | /usr/bin/awk '/interface:/{print $2; exit}')
case "$iface" in
utun[0-9]*)
  if /sbin/ifconfig "$iface" 2>/dev/null | /usr/bin/grep -Eq '^[[:space:]]*inet 10\.230\.[0-9]+\.[0-9]+ '; then active=1; fi;;
esac
changed=0
if [[ "$active" == 1 ]]; then
  if [[ ! -e "$RES" ]]; then
    tmp=$(/usr/bin/mktemp /etc/resolver/.fudan.XXXXXX) || exit 1
    printf '%s\nnameserver 202.120.224.6\nnameserver 202.120.224.26\n' "$MARK" > "$tmp"
    /bin/chmod 644 "$tmp"
    /bin/mv -n "$tmp" "$RES"
    /bin/rm -f "$tmp"
    changed=1
  fi
else
  if [[ -f "$RES" ]] && /usr/bin/grep -qx "$MARK" "$RES"; then /bin/rm -f "$RES"; changed=1; fi
fi
if [[ "$changed" == 1 ]]; then /usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder || true; fi
WATCH
chown root:wheel "$BASE/watch.sh"
chmod 755 "$BASE/watch.sh"
launchctl bootout system "$PLIST" 2>/dev/null || true
cat > "$PLIST" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.iamhanshu.fudan-vpn-dns</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>/Library/Application Support/com.iamhanshu.fudan-vpn-dns/watch.sh</string></array>
<key>RunAtLoad</key><true/>
<key>StartInterval</key><integer>5</integer>
</dict></plist>
PLIST
chown root:wheel "$PLIST"
chmod 644 "$PLIST"
launchctl enable "system/$LABEL"
launchctl bootstrap system "$PLIST"
echo '安装完成。每 5 秒检查 VPN 路由。'

}
linux_main() {
set -euo pipefail
LABEL=fudan-vpn-dns
BASE=/usr/local/lib/$LABEL
UNIT=/etc/systemd/system
if [[ $EUID != 0 ]]; then exec sudo bash "$0" "$@"; fi
case ${1:-install} in
uninstall)
 systemctl disable --now "$LABEL.timer" 2>/dev/null || true
 systemctl stop "$LABEL.service" 2>/dev/null || true
 if [[ -x $BASE/watch.sh ]]; then "$BASE/watch.sh" cleanup; fi
 rm -f "$UNIT/$LABEL.timer" "$UNIT/$LABEL.service" "$BASE/watch.sh"
 rmdir "$BASE" 2>/dev/null || true
 systemctl daemon-reload
 echo 'Uninstalled.'; exit;;
install) ;;
*) echo 'Usage: fudan-vpn-dns.sh [install|uninstall]'; exit 1;;
esac
for cmd in systemctl resolvectl ip flock; do command -v "$cmd" >/dev/null || { echo "Missing: $cmd"; exit 1; }; done
systemctl is-active --quiet systemd-resolved || { echo 'systemd-resolved must be active.'; exit 1; }
case $(readlink -f /etc/resolv.conf) in /run/systemd/resolve/stub-resolv.conf) ;; *) echo 'Requires /etc/resolv.conf pointing to the systemd-resolved stub.'; exit 1;; esac
systemctl stop "$LABEL.timer" "$LABEL.service" 2>/dev/null || true
install -d -m 755 "$BASE"
cat > "$BASE/watch.sh" <<'WATCH'
#!/bin/bash
set -euo pipefail
exec 9>/run/fudan-vpn-dns.lock
flock -x 9
STATE=/run/fudan-vpn-dns.state
DNS='202.120.224.6 202.120.224.26'
DOMAIN='~fudan.edu.cn'
cleanup() {
 [[ -f $STATE ]] || return 0
 read -r dev idx < "$STATE"
 if [[ -r /sys/class/net/$dev/ifindex ]] && [[ $(cat "/sys/class/net/$dev/ifindex") == "$idx" ]]; then
  # Only revert settings if they still match our configuration.
  if [[ $(resolvectl dns "$dev" | cut -d: -f2- | xargs) == "$DNS" ]] && [[ $(resolvectl domain "$dev" | cut -d: -f2- | xargs) == "$DOMAIN" ]]; then
   resolvectl revert "$dev"
  fi
 fi
 rm -f "$STATE"
 resolvectl flush-caches
}
if [[ ${1:-} == cleanup ]]; then cleanup; exit; fi
route=$(ip -4 route get 202.120.224.6 2>/dev/null || true)
dev=$(awk '{for(i=1;i<NF;i++)if($i=="dev"){print $(i+1);exit}}' <<< "$route")
if [[ -z $dev ]] || ! ip -o -4 addr show dev "$dev" | grep -Eq ' inet 10\.230\.[0-9]+\.[0-9]+/'; then cleanup; exit; fi
idx=$(cat "/sys/class/net/$dev/ifindex")
if [[ -f $STATE ]]; then
 if [[ $(cat "$STATE") == "$dev $idx" ]]; then exit; fi
 cleanup
fi
# Do not replace DNS or routing domains already configured on the VPN link.
[[ -z $(resolvectl dns "$dev" | cut -d: -f2- | xargs) ]] || exit 0
[[ -z $(resolvectl domain "$dev" | cut -d: -f2- | xargs) ]] || exit 0
resolvectl dns "$dev" $DNS
if ! resolvectl domain "$dev" "$DOMAIN"; then resolvectl revert "$dev"; exit 1; fi
if ! resolvectl default-route "$dev" no; then resolvectl revert "$dev"; exit 1; fi
printf '%s %s\n' "$dev" "$idx" > "$STATE"
resolvectl flush-caches
WATCH
chmod 755 "$BASE/watch.sh"
cat > "$UNIT/$LABEL.service" <<UNITFILE
[Unit]
Description=Fudan VPN split DNS
After=systemd-resolved.service
[Service]
Type=oneshot
ExecStart=$BASE/watch.sh
UNITFILE
cat > "$UNIT/$LABEL.timer" <<UNITFILE
[Unit]
Description=Check Fudan VPN DNS every 5 seconds
[Timer]
OnBootSec=5s
OnUnitInactiveSec=5s
AccuracySec=1s
[Install]
WantedBy=timers.target
UNITFILE
systemctl daemon-reload
systemctl enable --now "$LABEL.timer"
systemctl start "$LABEL.service"
echo 'Installed.'

}
case "$(uname -s)" in
  Darwin) macos_main "$@" ;;
  Linux) linux_main "$@" ;;
  *) echo "Unsupported OS. On Windows, use fudan-vpn-dns.ps1." >&2; exit 1 ;;
esac
