#!/bin/bash
# Installs the root routing service. Runs as root: install.sh <mihomo binary> <user data dir>
set -euo pipefail
SRC="$1"; DATA="$2"
BASE="/Library/Application Support/AppRoute"
LABEL="local.approute.daemon"
PLIST="/Library/LaunchDaemons/$LABEL.plist"

launchctl bootout "system/$LABEL" 2>/dev/null || true
mkdir -p "$BASE"
chown root:wheel "$BASE"; chmod 755 "$BASE"
# A plain copy: "install" would also copy the mark of a downloaded file, and macOS may refuse to run the service.
cat "$SRC" > "$BASE/mihomo.new"; chown root:wheel "$BASE/mihomo.new"; chmod 755 "$BASE/mihomo.new"
mv -f "$BASE/mihomo.new" "$BASE/mihomo"

# The config is fixed and root-owned. Only the rule lists are read from the user's folder.
{
  cat <<Y
mode: rule
log-level: warning
ipv6: __IPV6__
interface-name: __PHYS__
find-process-mode: always
dns: {enable: false, fake-ip-range: 198.19.243.1/24}  # the tunnel's own address; many VPN apps use the default one
tun:
  enable: true
  stack: mixed
  auto-route: true
  device: utun99
  disable-icmp-forwarding: true
proxies:
  - {name: PHYS, type: direct, interface-name: __PHYS__}
  - __VPN__
Y
  echo "rule-providers:"
  for f in vpn bypass block; do echo "  $f: {type: file, behavior: classical, format: text, path: \"$DATA/rules/$f.txt\"}"; done
  echo "rules:"
  echo "  - PROCESS-PATH,$BASE/mihomo,PHYS"
  echo "  - RULE-SET,bypass,PHYS"   # the VPN apps' own tunnels
  echo "  - RULE-SET,block,REJECT"  # the same apps while the VPN is in a country that is not allowed
  echo "  - RULE-SET,vpn,VPN"       # apps tied to whichever VPN is connected on this Mac
  # Traffic whose app cannot be identified is blocked: it might belong to a protected app.
  echo "  - PROCESS-PATH-REGEX,/mDNSResponder$,__DNS__"
  echo "  - PROCESS-PATH-REGEX,.+,__REST__"
  echo "  - MATCH,REJECT"
} > "$BASE/config.template.yaml"

cat > "$BASE/pf.conf" <<'F'
pass out quick on lo0 all no state
pass out quick on utun99 all no state
pass out quick inet to { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 } no state
pass out quick inet6 to { fe80::/10, fc00::/7, ff00::/8 } no state
pass out quick proto tcp all user root flags any keep state
pass out quick proto udp all user root keep state
block return out quick all
F

cat > "$BASE/run.sh" <<'R'
#!/bin/bash
# Keeps the routing tunnel (utun99) up while the flag file exists.
# The firewall blocks everything that bypasses the tunnel whenever the tunnel is not ready. While another VPN is in
# use it opens once the tunnel is ready, because that VPN's own connection has to get out.
# Status for the app: off | locked (tunnel not ready, network closed) | on | nofirewall
BASE="/Library/Application Support/AppRoute"
DATA="$1"; CHILD=""; KEY=""; LAST=""
ANCHOR="com.apple/approute"; TOKEN="/var/run/approute.pf"
export SAFE_PATHS="$DATA/rules"
umask 077
status() { if [ "$1" != "$LAST" ]; then echo "$1" > "$BASE/status"; chmod 644 "$BASE/status"; LAST="$1"; fi; }
stop() { if [ -n "$CHILD" ]; then kill "$CHILD" 2>/dev/null; wait "$CHILD" 2>/dev/null; CHILD=""; fi; }
closed() { pfctl -a "$ANCHOR" -sr 2>/dev/null | grep -q "^block"; }
close_net() { closed || pfctl -a "$ANCHOR" -f "$BASE/pf.conf" 2>/dev/null; }
open_net() { closed && pfctl -a "$ANCHOR" -F rules 2>/dev/null; }
firewall() {
  pfctl -s info 2>/dev/null | grep -q "Status: Enabled" && [ -f "$TOKEN" ] || pfctl -E 2>&1 | awk '/Token/ {print $NF}' > "$TOKEN"
  pfctl -s info 2>/dev/null | grep -q "Status: Enabled" && pfctl -sr 2>/dev/null | grep -q 'anchor "com.apple/\*"'
}
release() {
  pfctl -a "$ANCHOR" -F rules 2>/dev/null
  if [ -s "$TOKEN" ]; then pfctl -X "$(cat "$TOKEN")" 2>/dev/null; fi
  rm -f "$TOKEN"
}
core() {   # the firewall closes the moment the core exits, without waiting for the next check
  trap 'kill "$m" 2>/dev/null' TERM
  "$BASE/mihomo" -d "$BASE/work" > "$BASE/work/core.log" 2>&1 & m=$!
  wait "$m"; wait "$m" 2>/dev/null
  close_net
}
trap 'stop; exit 0' TERM INT   # leaves the firewall closed on purpose
while :; do
  if [ -f "$DATA/enabled" ]; then
    vpn=$(netstat -rn -f inet | awk '($1=="default" || $1=="0/1") && $4 ~ /^utun/ && $4 != "utun99" {print $4; exit}')
    phys=$(netstat -rn -f inet | awk '$1=="default" && $4 !~ /^utun/ {print $4; exit}')
    v6=$(netstat -rn -f inet6 | awk '$1=="default" && $4 !~ /^utun/ {f=1} END {print f ? "true" : "false"}')
    rest=$(head -c 6 "$DATA/enabled" 2>/dev/null)   # "direct": unlisted apps skip the VPN
    # The app rewrites the flag to drop all open connections after its list changes.
    now="$vpn $phys $v6 $rest $(stat -f %Fm "$DATA/enabled" 2>/dev/null)"
    if firewall; then state=locked; else state=nofirewall; fi
    if [ "$now" != "$KEY" ] || [ -z "$CHILD" ] || ! kill -0 "$CHILD" 2>/dev/null; then
      close_net
      status "$state"
      stop; KEY="$now"
      if [ -n "$vpn" ]; then proxy="{name: VPN, type: direct, interface-name: $vpn}"; dns=VPN; else proxy="{name: VPN, type: reject}"; dns=PHYS; fi
      if [ "$rest" = direct ]; then rest=PHYS; else rest=$dns; fi
      mkdir -p "$BASE/work"
      sed -e "s/__IPV6__/$v6/" -e "s/__PHYS__/${phys:-en0}/" -e "s/__VPN__/$proxy/" -e "s/__DNS__/$dns/" -e "s/__REST__/$rest/" \
        "$BASE/config.template.yaml" > "$BASE/work/config.yaml"
      core &
      CHILD=$!
    elif [ "$state" = locked ] && route -n get 8.8.8.8 2>/dev/null | grep -q "interface: utun99"; then
      state=on
      if [ -n "$vpn" ] || grep -qv nonexistent "$DATA/rules/vpn.txt" 2>/dev/null; then open_net; else close_net; fi
    else
      close_net
    fi
    status "$state"
  elif [ "$LAST" != off ]; then
    stop; release; KEY=""; status off
  fi
  sleep 1 & wait $!
done
R
echo 4 > "$BASE/version"; chmod 644 "$BASE/version"
chown root:wheel "$BASE/run.sh" "$BASE/config.template.yaml" "$BASE/pf.conf"
chmod 755 "$BASE/run.sh"; chmod 644 "$BASE/config.template.yaml" "$BASE/pf.conf"

cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$BASE/run.sh</string><string>$DATA</string></array>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
</dict></plist>
P
chown root:wheel "$PLIST"; chmod 644 "$PLIST"
launchctl bootstrap system "$PLIST"
