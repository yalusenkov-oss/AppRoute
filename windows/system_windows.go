package main

// Everything that touches Windows itself: adapters, firewall rules, processes, startup.

import (
	"encoding/base64"
	"errors"
	"io"
	"io/fs"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

// Absolute paths: this program runs as administrator, so it must not pick tools up from PATH.
func systemTool(parts ...string) string {
	dir, err := windows.GetSystemDirectory()
	if err != nil {
		dir = `C:\Windows\System32`
	}
	return filepath.Join(append([]string{dir}, parts...)...)
}

func command(tool string, env []string, args ...string) *exec.Cmd {
	c := exec.Command(tool, args...)
	c.Env = append(os.Environ(), env...)
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
	return c
}

// Values go through the environment, never into the script text.
func powershell(script string, env ...string) (string, error) {
	out, err := command(systemTool("WindowsPowerShell", "v1.0", "powershell.exe"), env,
		"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script).Output()
	return strings.TrimSpace(string(out)), err
}

// MARK: adapters

type network struct {
	vpnName  string       // "" when no VPN carries the traffic
	vpn      []netip.Addr // its addresses
	physical []netip.Addr // addresses that would expose the normal IP
}

func currentNetwork() (network, error) {
	var n network
	size := uint32(32 << 10)
	var buf []byte
	for {
		buf = make([]byte, size)
		const skipAnycastMulticastDNS = 0x2 | 0x4 | 0x8
		err := windows.GetAdaptersAddresses(windows.AF_UNSPEC, skipAnycastMulticastDNS, 0, (*windows.IpAdapterAddresses)(unsafe.Pointer(&buf[0])), &size)
		if err == nil {
			break
		}
		if err != windows.ERROR_BUFFER_OVERFLOW {
			return n, err
		}
	}
	var best uint32
	_ = windows.GetBestInterfaceEx(&windows.SockaddrInet4{Addr: [4]byte{8, 8, 8, 8}}, &best)
	for a := (*windows.IpAdapterAddresses)(unsafe.Pointer(&buf[0])); a != nil; a = a.Next {
		if a.OperStatus != windows.IfOperStatusUp || a.IfType == windows.IF_TYPE_SOFTWARE_LOOPBACK {
			continue
		}
		name := windows.UTF16PtrToString(a.FriendlyName)
		var addrs []netip.Addr
		for u := a.FirstUnicastAddress; u != nil; u = u.Next {
			if ip, ok := netip.AddrFromSlice(u.Address.IP()); ok {
				addrs = append(addrs, ip.Unmap())
			}
		}
		if !isVPN(a.IfType, name, windows.UTF16PtrToString(a.Description)) {
			n.physical = append(n.physical, addrs...)
		} else if a.IfIndex == best {
			n.vpnName, n.vpn = name, addrs
		}
	}
	return n, nil
}

// MARK: firewall

func netsh(args ...string) error {
	return command(systemTool("netsh.exe"), nil, append([]string{"advfirewall", "firewall"}, args...)...).Run()
}

func addRule(name, exe, ranges string) error {
	return netsh("add", "rule", "name="+name, "dir=out", "action=block", "program="+exe, "localip="+ranges, "profile=any", "enable=yes")
}

func firewallOn() bool {
	for _, profile := range []string{"StandardProfile", "PublicProfile", "DomainProfile"} {
		k, err := registry.OpenKey(registry.LOCAL_MACHINE, `SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\`+profile, registry.QUERY_VALUE)
		if err != nil {
			continue
		}
		v, _, err := k.GetIntegerValue("EnableFirewall")
		k.Close()
		if err == nil && v == 0 {
			return false
		}
	}
	return true
}

// leaks tries to get out past the VPN from this very program, which is under the same rule as the listed ones.
func leaks(physical []netip.Addr) bool {
	for _, ip := range physical {
		if !ip.Is4() || ip.IsLinkLocalUnicast() {
			continue
		}
		d := net.Dialer{Timeout: 2 * time.Second, LocalAddr: &net.TCPAddr{IP: ip.AsSlice()}}
		c, err := d.Dial("tcp4", "1.1.1.1:443")
		if err == nil {
			c.Close()
			return true
		}
		if errors.Is(err, windows.WSAEACCES) {
			return false
		}
	}
	return false
}

// MARK: processes

type process struct {
	pid  uint32
	path string
}

func processes() []process {
	snap, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return nil
	}
	defer windows.CloseHandle(snap)
	var list []process
	e := windows.ProcessEntry32{Size: uint32(unsafe.Sizeof(windows.ProcessEntry32{}))}
	for err = windows.Process32First(snap, &e); err == nil; err = windows.Process32Next(snap, &e) {
		h, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, e.ProcessID)
		if err != nil {
			continue
		}
		buf := make([]uint16, 1024)
		n := uint32(len(buf))
		if windows.QueryFullProcessImageName(h, 0, &buf[0], &n) == nil {
			list = append(list, process{e.ProcessID, windows.UTF16ToString(buf[:n])})
		}
		windows.CloseHandle(h)
	}
	return list
}

func closeProcess(pid uint32, force bool) {
	args := []string{"/PID", itoa(int(pid))}
	if force {
		args = append(args, "/F", "/T")
	}
	_ = command(systemTool("taskkill.exe"), nil, args...).Run()
}

// executables lists a program's files, so that rules exist before they are first started.
func (s scope) executables() []string {
	found := []string{s.exe}
	roots := []string{s.root}
	if s.root == "" {
		return found
	}
	if s.pkg != nil {
		roots = nil
		entries, _ := os.ReadDir(s.root)
		for _, e := range entries {
			if dir := s.root + `\` + strings.ToLower(e.Name()); s.pkg.MatchString(dir + `\`) {
				roots = append(roots, dir)
			}
		}
	}
	for _, root := range roots {
		_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
			if err == nil && !d.IsDir() && strings.HasSuffix(strings.ToLower(path), ".exe") {
				found = append(found, strings.ToLower(path))
			}
			return nil
		})
	}
	return found
}

func iconOf(exe string) string {
	png, err := powershell(`Add-Type -AssemblyName System.Drawing
$m = New-Object IO.MemoryStream
[Drawing.Icon]::ExtractAssociatedIcon($env:APPROUTE_EXE).ToBitmap().Save($m, [Drawing.Imaging.ImageFormat]::Png)
[Convert]::ToBase64String($m.ToArray())`, "APPROUTE_EXE="+exe)
	if _, bad := base64.StdEncoding.DecodeString(png); err != nil || bad != nil {
		return ""
	}
	return png
}

// openAsUser starts a program without passing on administrator rights.
func openAsUser(exe string) {
	_ = exec.Command(filepath.Join(filepath.Dir(systemTool()), "explorer.exe"), exe).Start()
}

// MARK: startup

func autostartOn() bool {
	return command(systemTool("schtasks.exe"), nil, "/Query", "/TN", "AppRoute").Run() == nil
}

// The task runs as administrator, so it starts the copy in Program Files, which other programs cannot replace.
func setAutostart(on bool) error {
	if !on {
		return command(systemTool("schtasks.exe"), nil, "/Delete", "/TN", "AppRoute", "/F").Run()
	}
	_, err := powershell(`$ErrorActionPreference = 'Stop'
$me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
Register-ScheduledTask -Force -TaskName AppRoute -Action (New-ScheduledTaskAction -Execute ('"' + $env:APPROUTE_EXE + '"') -Argument '--hidden') `+
		`-Trigger (New-ScheduledTaskTrigger -AtLogOn -User $me) -Principal (New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest) `+
		`-Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)) | Out-Null`,
		"APPROUTE_EXE="+installedPath())
	return err
}

func copyFile(from, to string) error {
	in, err := os.Open(from)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(to)
	if err != nil {
		return err
	}
	if _, err = io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	return out.Close()
}
