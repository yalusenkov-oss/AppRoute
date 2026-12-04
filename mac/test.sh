#!/bin/bash
# Installs, protects and uninstalls for real. Only for a throwaway Mac: it changes the network of the whole machine.
[ "${CI:-}" = true ] || { echo "Только для проверочного Mac"; exit 1; }
DATA="$HOME/Library/Application Support/AppRoute"; BASE="/Library/Application Support/AppRoute"
APP=/Applications/AppRoute.app; PROBE=$HOME/probe/probe; SHOTS=$PWD/shots; FAILED=0
mkdir -p "$SHOTS" "$HOME/probe"; cp /usr/bin/curl "$PROBE"; codesign -f -s - "$PROBE" 2>/dev/null
online() { "$1" -4 -s -m 4 -o /dev/null https://1.1.1.1/cdn-cgi/trace; }
blocked() { for _ in 1 2 3; do online "$PROBE" && return 1; done; return 0; }
until_ok() { local n=$1; shift; for _ in $(seq "$n"); do "$@" && return 0; sleep 1; done; return 1; }
status_is() { [ "$(cat "$BASE/status" 2>/dev/null)" = "$1" ]; }
check() { local name=$1; shift; if "$@"; then echo "ok    $name"; else echo "FAIL  $name"; FAILED=$((FAILED + 1)); fi; }
rule() { echo "PROCESS-PATH-REGEX,$2" > "$DATA/rules/$1.tmp"; mv "$DATA/rules/$1.tmp" "$DATA/rules/$1.txt"; }

sw_vers -productVersion; uname -m
hdiutil attach -quiet dist/AppRoute-Mac.dmg && ditto /Volumes/AppRoute/AppRoute.app "$APP" && hdiutil detach -quiet /Volumes/AppRoute
check "copied from the disk image" codesign --verify --strict "$APP"
check "probe has network before the test" online "$PROBE"

open "$APP"
check "app writes its rules" until_ok 60 test -s "$DATA/rules/vpn.txt"; sleep 3
check "app runs" pgrep -x AppRoute
screencapture -x "$SHOTS/first-run.png" 2>/dev/null
pkill -x AppRoute; sleep 1

# The mark that a browser puts on downloads: the service must start in spite of it.
TUNNEL="$APP/Contents/Resources/mihomo-$(uname -m)"
xattr -w com.apple.quarantine "0083;00000000;Safari;" "$TUNNEL"
check "service installs" sudo bash "$APP/Contents/Resources/install.sh" "$TUNNEL" "$DATA"
check "service file has no download mark" bash -c "! xattr '$BASE/mihomo' | grep -q quarantine"
rule vpn "^$PROBE\$"; printf direct > "$DATA/enabled"
check "protection starts" until_ok 40 status_is on
[ $FAILED = 0 ] || exit 1   # the rest would prove nothing
check "without VPN the listed program has no network" blocked
check "others do" until_ok 10 online /usr/bin/curl

# A second tunnel stands in for the VPN. Like a real one it takes the default route and leaves through the network card.
PHYS=$(netstat -rn -f inet | awk '$1=="default" && $4 !~ /^utun/ {print $4; exit}')
GATE=$(netstat -rn -f inet | awk '$1=="default" && $4 !~ /^utun/ {print $2; exit}')
mkdir -p "$HOME/vpn"; sudo cp "$BASE/mihomo" "$HOME/vpn/tunnel"
vpn_on() {   # with its own address
  cat > "$HOME/vpn/config.yaml" <<Y
mode: rule
ipv6: false
interface-name: $PHYS
dns: {enable: false, fake-ip-range: ${1:-100.99.0.1/16}}
tun: {enable: true, stack: gvisor, device: utun50, auto-route: false}
rules: ["MATCH,DIRECT"]
Y
  sudo "$HOME/vpn/tunnel" -d "$HOME/vpn" > "$HOME/vpn/log" 2>&1 &
  until_ok 10 ifconfig utun50 > /dev/null 2>&1; sleep 1
  sudo route -q -n delete default > /dev/null; sudo route -q -n add default -interface utun50 > /dev/null
  sudo route -q -n add -ifscope "$PHYS" default "$GATE" > /dev/null
}
vpn_off() {   # returns once the tunnel is really gone, so any connection after that is a leak
  sudo pkill -9 -f "^$HOME/vpn/tunnel"; while pgrep -f "^$HOME/vpn/tunnel" > /dev/null; do :; done
}
route_back() {   # macOS puts the normal default route back when a real VPN ends
  sudo route -q -n delete -ifscope "$PHYS" default > /dev/null; sudo route -q -n delete default > /dev/null 2>&1
  sudo route -q -n add default "$GATE" > /dev/null
}
trap 'sudo pkill -9 -f "^$HOME/vpn/tunnel"; route_back' EXIT   # without it the machine cannot even report
leaks() { # quick attempts for 8 seconds, prints when one got through
  local end=$((SECONDS + 8)) start n=0; start=$(perl -MTime::HiRes=time -e 'print time')
  while [ $SECONDS -lt $end ]; do
    if "$PROBE" -4 -s -m 1 -o /dev/null https://1.1.1.1/cdn-cgi/trace; then
      n=$((n + 1)); [ $n -le 5 ] && perl -MTime::HiRes=time -e "printf \"      LEAK %.2f s after the VPN ended\n\", time - $start"
    fi
  done
  [ $n = 0 ]
}
vpn_on
check "with VPN it is online" until_ok 12 online "$PROBE"
rule block "^$PROBE\$"; sleep 3
check "wrong country cuts the network" blocked
check "others still have it" online /usr/bin/curl
rule block '^/nonexistent$'
check "right country opens it again" until_ok 8 online "$PROBE"
[ $FAILED = 0 ] || { netstat -rn -f inet | head -24; ifconfig utun50; sudo tail -15 "$BASE/work/core.log"; tail -5 "$HOME/vpn/log"; }
for i in 1 2; do
  vpn_off; check "VPN drops ($i): no network at all" leaks
  route_back
  check "VPN drops ($i): still none after the route returns" leaks
  [ $i = 2 ] || { vpn_on; check "VPN returns ($i): online" until_ok 12 online "$PROBE"; }
done

# Many VPN apps use this address.
vpn_on 198.18.0.1/16
check "VPN at 198.18.0.1: online" until_ok 12 online "$PROBE"
check "VPN at 198.18.0.1: others online" online /usr/bin/curl
vpn_off; check "VPN at 198.18.0.1 drops: no network at all" leaks; route_back

check "uninstalls" sudo bash "$APP/Contents/Resources/uninstall.sh"
check "nothing is left" bash -c "! test -e '$BASE' && ! test -e /Library/LaunchDaemons/local.approute.daemon.plist && ! pgrep -f '$BASE'"
check "network is back" until_ok 15 online "$PROBE"
if [ $FAILED = 0 ]; then echo "all passed"; else
  echo "$FAILED failed"; exit 1
fi
