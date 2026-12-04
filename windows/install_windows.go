package main

// The same exe is the installer: opened from anywhere but its own folder in Program Files, it offers to install itself.

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

const uninstallKey = `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\AppRoute`

func installedPath() string {
	dir, err := windows.KnownFolderPath(windows.FOLDERID_ProgramFiles, 0)
	if err != nil {
		dir = `C:\Program Files`
	}
	return filepath.Join(dir, "AppRoute", "AppRoute.exe")
}

func isInstalled() bool {
	self, _ := os.Executable()
	return strings.EqualFold(self, installedPath())
}

func installedVersion() string {
	k, err := registry.OpenKey(registry.LOCAL_MACHINE, uninstallKey, registry.QUERY_VALUE)
	if err != nil {
		return ""
	}
	defer k.Close()
	v, _, _ := k.GetStringValue("DisplayVersion")
	return v
}

// register shows the program in the list of installed apps.
func register() error {
	k, _, err := registry.CreateKey(registry.LOCAL_MACHINE, uninstallKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer k.Close()
	exe := installedPath()
	for name, value := range map[string]string{"DisplayName": "AppRoute", "DisplayVersion": version, "DisplayIcon": exe,
		"InstallLocation": filepath.Dir(exe), "UninstallString": `"` + exe + `" --uninstall`} {
		if err := k.SetStringValue(name, value); err != nil {
			return err
		}
	}
	_ = k.SetDWordValue("NoModify", 1)
	return k.SetDWordValue("NoRepair", 1)
}

func shortcut() string {
	dir, err := windows.KnownFolderPath(windows.FOLDERID_CommonPrograms, 0)
	if err != nil {
		dir = `C:\ProgramData\Microsoft\Windows\Start Menu\Programs`
	}
	return filepath.Join(dir, "AppRoute.lnk")
}

// closeRunning asks the installed program to quit. Its firewall rules stay.
func closeRunning() error {
	for i := 0; i < 100; i++ {
		m, err := windows.OpenMutex(windows.SYNCHRONIZE, false, utf16("AppRouteSingleInstance"))
		if err != nil {
			return nil
		}
		_ = windows.CloseHandle(m)
		if w := call(user32, "FindWindowW", uintptr(unsafe.Pointer(utf16("AppRouteWindow"))), 0); w != 0 && i%10 == 0 {
			call(user32, "PostMessageW", w, wmLeave, 0, 0)
		}
		time.Sleep(200 * time.Millisecond)
	}
	return errors.New("AppRoute уже открыт и не закрывается")
}

func install() error {
	if newer(installedVersion(), version) {
		return errors.New("на компьютере уже стоит более новая версия")
	}
	if err := closeRunning(); err != nil {
		return err
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	exe := installedPath()
	if err := os.MkdirAll(filepath.Dir(exe), 0o755); err != nil {
		return err
	}
	if err := copyFile(self, exe+".new"); err != nil {
		return err
	}
	if err := os.Rename(exe+".new", exe); err != nil {
		return err
	}
	if err := register(); err != nil {
		return err
	}
	if _, err := powershell(`$ErrorActionPreference = 'Stop'
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($env:APPROUTE_LINK)
$s.TargetPath = $env:APPROUTE_EXE
$s.Save()`, "APPROUTE_LINK="+shortcut(), "APPROUTE_EXE="+exe); err != nil {
		return errors.New("ярлык в меню «Пуск» не создался")
	}
	if err := setAutostart(true); err != nil {
		return errors.New("автозапуск не включился")
	}
	return exec.Command(exe).Start()
}

// uninstall lifts the protection, so it first closes the listed programs like switching the protection off does.
func uninstall() {
	if !confirm("Удалить AppRoute?\n\nБлокировка снимется. Программы из списка закроются, чтобы не выйти в сеть с обычным IP: несохранённое в них может пропасть. Настройки и ключ доступа удалятся.") {
		return
	}
	fail := func(text string) {
		notice(text + "\n\nAppRoute не удалён.")
		_ = exec.Command(installedPath()).Start()
	}
	if err := closeRunning(); err != nil {
		fail(err.Error())
		return
	}
	e := newEngine(func(State) {})
	e.mu.Lock()
	if e.s.Enabled {
		if e.disable(); e.s.Enabled {
			fail(e.message)
			return
		}
	}
	if _, err := powershell(`Get-NetFirewallRule -DisplayName 'AppRoute *' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
if (Get-NetFirewallRule -DisplayName 'AppRoute *' -ErrorAction SilentlyContinue) { exit 1 }
exit 0`); err != nil {
		fail("Правила брандмауэра не удалились.")
		return
	}
	if autostartOn() {
		_ = setAutostart(false)
	}
	_ = os.Remove(shortcut())
	_ = registry.DeleteKey(registry.LOCAL_MACHINE, uninstallKey)
	// A running program cannot delete its own file, so that happens right after it quits.
	c := command(systemTool("WindowsPowerShell", "v1.0", "powershell.exe"),
		[]string{"APPROUTE_A=" + filepath.Dir(installedPath()), "APPROUTE_B=" + filepath.Dir(settingsFile())},
		"-NoProfile", "-NonInteractive", "-Command", "Start-Sleep 3; Remove-Item -LiteralPath $env:APPROUTE_A, $env:APPROUTE_B -Recurse -Force")
	c.Dir = systemTool()
	notice("AppRoute удалён.")
	_ = c.Start()
}

// setupReceived handles the installer's window.
func setupReceived(cmd string) {
	switch cmd {
	case "refresh":
		showSetup(false, "")
	case "quit", "hide":
		onUI(quit)
	case "install":
		go func() {
			showSetup(true, "")
			if err := install(); err != nil {
				showSetup(false, "Не получилось установить: "+err.Error()+".")
				return
			}
			onUI(quit)
		}()
	}
}
