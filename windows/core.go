package main

// Platform-independent logic, so that it can be tested anywhere (go test).

import (
	"net/netip"
	"regexp"
	"sort"
	"strings"
)

// Every local address a program could connect from, except loopback.
var allRanges = [][2]string{
	{"1.0.0.0", "126.255.255.255"},
	{"128.0.0.0", "223.255.255.255"},
	{"2000::", "3fff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"},
	{"fc00::", "fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"},
	{"fe80::", "febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff"},
}

// blockedRanges lists all local addresses except the VPN's own, in netsh syntax. A firewall rule that blocks these
// lets a program out only through the VPN, and needs no update when the VPN disappears.
func blockedRanges(vpn []netip.Addr) string {
	vpn = append([]netip.Addr(nil), vpn...)
	sort.Slice(vpn, func(i, j int) bool { return vpn[i].Less(vpn[j]) })
	var out []string
	add := func(from, to netip.Addr) {
		if from.IsValid() && to.IsValid() && from.Compare(to) <= 0 {
			out = append(out, from.String()+"-"+to.String())
		}
	}
	for _, r := range allRanges {
		from, to := netip.MustParseAddr(r[0]), netip.MustParseAddr(r[1])
		for _, a := range vpn {
			a = a.Unmap().WithZone("")
			if a.BitLen() != from.BitLen() || a.Less(from) || to.Less(a) {
				continue
			}
			add(from, a.Prev())
			from = a.Next()
		}
		add(from, to)
	}
	return strings.Join(out, ",")
}

var notVPN = []string{"teredo", "isatap", "6to4", "hyper-v", "virtualbox", "vmware", "wsl", "loopback", "bluetooth", "wi-fi direct"}
var vpnNames = []string{"wintun", "wireguard", "tap-", "tun", "vpn", "sing-box", "xray", "openvpn"}

// isVPN recognizes tunnel adapters. Anything unknown counts as a normal network, so programs stay blocked on it.
func isVPN(ifType uint32, name, description string) bool {
	s := strings.ToLower(name + " " + description)
	for _, k := range notVPN {
		if strings.Contains(s, k) {
			return false
		}
	}
	const propVirtual = 53 // Wintun and WireGuard adapters
	if ifType == propVirtual {
		return true
	}
	for _, k := range vpnNames {
		if strings.Contains(s, k) {
			return true
		}
	}
	return false
}

// A scope says which executables belong to a listed program, including helpers and future versions.
type scope struct {
	exe  string // always covered
	root string // folder whose programs are covered, or ""
	pkg  *regexp.Regexp
}

var (
	versionDir = regexp.MustCompile(`^(app-)?\d+(\.\d+)+`)
	storeApp   = regexp.MustCompile(`^(.*\\windowsapps\\)([^\\_]+)_[^\\]*__([^\\_]+)\\`)
	ownFolder  = regexp.MustCompile(`^[a-z]:\\(program files( \(x86\))?|users\\[^\\]+\\appdata\\(local|roaming)(\\programs)?)\\[^\\]+`)
)

func scopeOf(exe string) scope {
	exe = strings.ToLower(exe)
	s := scope{exe: exe}
	if m := storeApp.FindStringSubmatch(exe); m != nil {
		// Store programs move to a new folder with every update: Name_1.2.3_x64__publisher
		s.root = strings.TrimSuffix(m[1], `\`)
		s.pkg = regexp.MustCompile(`^` + regexp.QuoteMeta(m[1]+m[2]+"_") + `[^\\]*` + regexp.QuoteMeta("__"+m[3]+`\`))
		return s
	}
	dir := exe[:max(strings.LastIndex(exe, `\`), 0)]
	if i := strings.LastIndex(dir, `\`); i > 0 && versionDir.MatchString(dir[i+1:]) {
		dir = dir[:i]
	}
	// Only a program's own folder: never Downloads, the desktop, Windows or "Programs" itself.
	if m := ownFolder.FindString(dir); m != "" && !strings.HasSuffix(dir, `\appdata\local\programs`) && !strings.HasSuffix(dir, `\appdata\local\temp`) {
		s.root = dir
	}
	return s
}

func (s scope) covers(path string) bool {
	path = strings.ToLower(path)
	if path == s.exe {
		return true
	}
	if s.pkg != nil {
		return s.pkg.MatchString(path)
	}
	return s.root != "" && strings.HasPrefix(path, s.root+`\`)
}
