package main

import (
	"net/netip"
	"strings"
	"testing"
)

func blocked(list, ip string) bool {
	a := netip.MustParseAddr(ip)
	for _, r := range strings.Split(list, ",") {
		p := strings.Split(r, "-")
		from, to := netip.MustParseAddr(p[0]), netip.MustParseAddr(p[1])
		if a.BitLen() == from.BitLen() && !a.Less(from) && !to.Less(a) {
			return true
		}
	}
	return false
}

func TestOnlyVPNAddressIsAllowed(t *testing.T) {
	on := blockedRanges([]netip.Addr{netip.MustParseAddr("172.19.0.1"), netip.MustParseAddr("fdfe:dcba:9876::1")})
	for ip, want := range map[string]bool{
		"172.19.0.1": false, "fdfe:dcba:9876::1": false, "127.0.0.1": false,
		"172.19.0.0": true, "172.19.0.2": true, "192.168.0.5": true, "10.0.0.2": true, "85.1.2.3": true,
		"2a00:1450::1": true, "fe80::1": true, "fdfe:dcba:9876::2": true,
	} {
		if blocked(on, ip) != want {
			t.Errorf("VPN on: blocked(%s) = %v", ip, !want)
		}
	}
	if off := blockedRanges(nil); !blocked(off, "172.19.0.1") || !blocked(off, "192.168.0.5") || blocked(off, "127.0.0.1") {
		t.Error("VPN off: everything except loopback must be blocked: " + off)
	}
	// An address at the very edge of a range must not produce an invalid range.
	if e := blockedRanges([]netip.Addr{netip.MustParseAddr("1.0.0.0"), netip.MustParseAddr("223.255.255.255")}); blocked(e, "1.0.0.0") || !blocked(e, "1.0.0.1") || blocked(e, "223.255.255.255") {
		t.Error(e)
	}
}

func TestAdapters(t *testing.T) {
	for _, c := range []struct {
		typ        uint32
		name, desc string
		want       bool
	}{
		{53, "sota", "sing-tun Tunnel", true}, {53, "wg0", "WireGuard Tunnel", true}, {6, "Ethernet 2", "TAP-Windows Adapter V9", true},
		{6, "Ethernet", "Realtek PCIe GbE", false}, {71, "Wi-Fi", "Intel Wi-Fi 6", false}, {243, "Cellular", "Mobile Broadband", false},
		{23, "PPPoE", "PPPoE provider", false}, {131, "Teredo Tunneling Pseudo-Interface", "Microsoft Teredo Tunneling Adapter", false},
		{6, "vEthernet (WSL)", "Hyper-V Virtual Ethernet Adapter", false},
	} {
		if isVPN(c.typ, c.name, c.desc) != c.want {
			t.Errorf("%s: want %v", c.name, c.want)
		}
	}
}

func TestScope(t *testing.T) {
	for _, c := range []struct {
		app, other string
		want       bool
	}{
		{`C:\Users\D\AppData\Local\AnthropicClaude\app-1.0.1\claude.exe`, `c:\users\d\appdata\local\anthropicclaude\app-1.0.2\Claude.exe`, true},
		{`C:\Program Files\WindowsApps\OpenAI.ChatGPT-Desktop_1.2_x64__2p2nqsd0c76g0\app\ChatGPT.exe`, `C:\Program Files\WindowsApps\OpenAI.ChatGPT-Desktop_1.3_x64__2p2nqsd0c76g0\app\ChatGPT.exe`, true},
		{`C:\Program Files\WindowsApps\OpenAI.ChatGPT-Desktop_1.2_x64__2p2nqsd0c76g0\app\ChatGPT.exe`, `C:\Program Files\WindowsApps\Other.App_1.3_x64__2p2nqsd0c76g0\a.exe`, false},
		{`C:\Program Files\Google\Chrome\Application\chrome.exe`, `C:\Program Files\Google\Chrome\Application\140.0.1\helper.exe`, true},
		{`C:\Users\D\Downloads\tool.exe`, `C:\Users\D\Downloads\other.exe`, false},
		{`C:\Users\D\AppData\Local\Programs\tool.exe`, `C:\Users\D\AppData\Local\Programs\Other\other.exe`, false},
		{`C:\Program Files\tool.exe`, `C:\Program Files\Other\other.exe`, false},
		{`C:\Windows\System32\curl.exe`, `C:\Windows\System32\svchost.exe`, false},
		{`D:\Telegram\Telegram.exe`, `d:\telegram\telegram.exe`, true},
	} {
		if got := scopeOf(c.app).covers(c.other); got != c.want {
			t.Errorf("%s covers %s = %v", c.app, c.other, got)
		}
	}
}
