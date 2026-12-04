#!/bin/bash
# Installs, protects and uninstalls for real. Only for a throwaway Mac: it changes the network of the whole machine.
[ "${CI:-}" = true ] || { echo "Только для проверочного Mac"; exit 1; }
DATA="$HOME/Library/Application Support/AppRoute"; BASE="/Library/Application Support/AppRoute"
APP=/Applications/AppRoute.app; PROBE=$HOME/probe/probe; SHOTS=$PWD/shots; FAILED=0
mkdir -p "$SHOTS" "$HOME/probe"; cp /usr/bin/curl "$PROBE"; codesign -f -s - "$PROBE" 2>/dev/null
online() { "$1" -4 -s -m 6 -o /dev/null https://1.1.1.1/cdn-cgi/trace; }
blocked() { for _ in 1 2 3; do online "$PROBE" && return 1; done; return 0; }
until_ok() { local n=$1; shift; for _ in $(seq "$n"); do "$@" && return 0; sleep 1; done; return 1; }
status_is() { [ "$(cat "$BASE/status" 2>/dev/null)" = "$1" ]; }
check() { local name=$1; shift; if "$@"; then echo "ok    $name"; else echo "FAIL  $name"; FAILED=$((FAILED + 1)); fi; }
rule() { echo "PROCESS-PATH-REGEX,$2" > "$DATA/rules/$1.tmp"; mv "$DATA/rules/$1.tmp" "$DATA/rules/$1.txt"; }

sw_vers -productVersion; uname -m
hdiutil attach -quiet dist/AppRoute-Mac.dmg && ditto /Volumes/AppRoute/AppRoute.app "$APP" && hdiutil detach -quiet /Volumes/AppRoute
check "copied from the disk image" codesign --verify --strict "$APP"
check "probe has network before the test" online "$PROBE"

open "$APP"; sleep 8
check "app runs" pgrep -x AppRoute
check "app writes its rules" test -s "$DATA/rules/vpn.txt"
screencapture -x "$SHOTS/first-run.png" 2>/dev/null
pkill -x AppRoute; sleep 1

# The mark that a browser puts on downloads: the service must start in spite of it.
TUNNEL="$APP/Contents/Resources/mihomo-$(uname -m)"
xattr -w com.apple.quarantine "0083;00000000;Safari;" "$TUNNEL"
check "service installs" sudo bash "$APP/Contents/Resources/install.sh" "$TUNNEL" "$DATA"
check "service file has no download mark" bash -c "! xattr '$BASE/mihomo' | grep -q quarantine"
rule vpn "^$PROBE\$"; printf direct > "$DATA/enabled"
check "protection starts" until_ok 40 status_is on
check "without VPN the listed program has no network" blocked
check "others do" until_ok 10 online /usr/bin/curl

# A second tunnel stands in for the VPN. It leaves through the real network card.
PHYS=$(netstat -rn -f inet | awk '$1=="default" && $4 !~ /^utun/ {print $4; exit}')
mkdir -p "$HOME/vpn"
cat > "$HOME/vpn/config.yaml" <<Y
mode: rule
ipv6: false
interface-name: $PHYS
tun: {enable: true, stack: gvisor, device: utun50, auto-route: false, inet4-address: [198.51.100.1/30]}
rules: ["MATCH,DIRECT"]
Y
cp "$BASE/mihomo" "$HOME/vpn/tunnel" 2>/dev/null || sudo cp "$BASE/mihomo" "$HOME/vpn/tunnel"
sudo "$HOME/vpn/tunnel" -d "$HOME/vpn" > "$HOME/vpn/log" 2>&1 &
sleep 4; sudo route -q -n add -net 0.0.0.0/1 -interface utun50
check "with VPN it is online" until_ok 30 online "$PROBE"
rule block "^$PROBE\$"; sleep 3
check "wrong country cuts the network" blocked
check "others still have it" online /usr/bin/curl
rule block '^/nonexistent$'
check "right country opens it again" until_ok 10 online "$PROBE"
sudo pkill -f "$HOME/vpn/tunnel"; sleep 1
check "VPN drops: no network" blocked

check "uninstalls" sudo bash "$APP/Contents/Resources/uninstall.sh"
check "nothing is left" bash -c "! test -e '$BASE' && ! test -e /Library/LaunchDaemons/local.approute.daemon.plist && ! pgrep -f '$BASE'"
check "network is back" until_ok 15 online "$PROBE"
if [ $FAILED = 0 ]; then echo "all passed"; else
  echo "$FAILED failed"; tail -20 "$HOME/vpn/log"; netstat -rn -f inet | head -30; exit 1
fi
