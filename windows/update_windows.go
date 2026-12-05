package main

import (
	"errors"
	"io"
	"os"
	"os/exec"
	"slices"
	"time"

	"golang.org/x/sys/windows"
)

// watchUpdates looks once a day. The firewall lets this program out only through the VPN, so it retries until that works.
func (e *Engine) watchUpdates() {
	for updates != "" {
		e.syncKey()
		if e.checkUpdate() {
			time.Sleep(24 * time.Hour)
		} else {
			time.Sleep(10 * time.Minute)
		}
	}
}

// syncKey counts a new key once and gets the list of revoked keys.
func (e *Engine) syncKey() {
	e.mu.Lock()
	id, valid := keyID(e.s.Key), keyProblem(e.s.Key, e.s.Revoked, e.s.Activated, time.Now()) == ""
	count := valid && !slices.Contains(e.s.Counted, id)
	e.mu.Unlock()
	if count && countKey(id) {
		e.mu.Lock()
		e.s.Counted = append(slices.Clone(e.s.Counted), id)
		e.save()
		e.changed(e.state())
		e.mu.Unlock()
	}
	list := findRevoked()
	e.mu.Lock()
	defer e.mu.Unlock()
	if len(list) > 0 && !slices.Equal(list, e.s.Revoked) {
		e.s.Revoked = list
		e.save()
		e.changed(e.state())
	}
}

func (e *Engine) checkUpdate() bool {
	u, err := findUpdate()
	e.mu.Lock()
	defer e.mu.Unlock()
	switch {
	case err != nil:
		e.updateText = "Не получилось проверить обновления. Подключи VPN и попробуй снова."
	case u == nil:
		e.update, e.updateText = nil, "Установлена последняя версия."
	default:
		e.update, e.updateText = u, "Вышла версия "+u.Version+"."
	}
	e.changed(e.state())
	return err == nil
}

// installUpdate leaves the engine unlocked while downloading: the protection keeps working meanwhile.
func (e *Engine) installUpdate() {
	e.mu.Lock()
	u := e.update
	if u == nil || e.updating {
		e.mu.Unlock()
		return
	}
	e.updating = true
	e.changed(e.state())
	e.mu.Unlock()

	data, err := u.download()
	if err == nil {
		err = replaceSelf(u, data)
	}
	if err == nil {
		e.leave()
		return
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.updating, e.message = false, "Обновление не установилось: "+err.Error()
	e.changed(e.state())
}

// replaceSelf puts the new version in place of this one and starts it. Windows allows renaming a running program.
func replaceSelf(u *Update, data []byte) error {
	self, err := os.Executable()
	if err != nil {
		return err
	}
	if err := os.WriteFile(self+".new", data, 0o755); err != nil {
		return err
	}
	_ = os.Remove(self + ".old")
	if err := os.Rename(self, self+".old"); err != nil {
		return err
	}
	err = os.Rename(self+".new", self)
	if err == nil {
		err = startChecked(u, self)
	}
	if err != nil {
		_ = os.Remove(self)
		_ = os.Rename(self+".old", self)
	}
	return err
}

// startChecked keeps the file locked from the last check to the start: it gets administrator rights,
// and other programs may be able to write to its folder.
func startChecked(u *Update, exe string) error {
	h, err := windows.CreateFile(utf16(exe), windows.GENERIC_READ, windows.FILE_SHARE_READ, nil, windows.OPEN_EXISTING, 0, 0)
	if err != nil {
		return err
	}
	f := os.NewFile(uintptr(h), exe)
	defer f.Close()
	data, err := io.ReadAll(f)
	if err != nil {
		return err
	}
	if !u.matches(data) {
		return errors.New("файл подменён")
	}
	return exec.Command(exe, "--updated").Start()
}

// leave quits between two changes of the firewall rules, never in the middle of one.
func (e *Engine) leave() {
	e.mu.Lock()
	onUI(quit)
}

// finishUpdate removes the previous version and shows the new one in the list of installed apps.
func finishUpdate() {
	self, _ := os.Executable()
	for i := 0; i < 10; i++ {
		if err := os.Remove(self + ".old"); err == nil || os.IsNotExist(err) {
			break
		}
		time.Sleep(time.Second)
	}
	if slices.Contains(os.Args, "--updated") {
		_ = register() // the new version number
	}
}
