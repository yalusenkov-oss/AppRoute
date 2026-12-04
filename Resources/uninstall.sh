#!/bin/bash
# Removes the root routing service and its firewall rules. Run: sudo bash uninstall.sh
launchctl bootout system/local.approute.daemon 2>/dev/null
pfctl -a com.apple/approute -F rules 2>/dev/null
[ -s /var/run/approute.pf ] && pfctl -X "$(cat /var/run/approute.pf)" 2>/dev/null
rm -f /var/run/approute.pf /Library/LaunchDaemons/local.approute.daemon.plist
rm -rf "/Library/Application Support/AppRoute"
