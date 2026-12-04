package main

// The tray icon and the window next to it.

import (
	_ "embed"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unsafe"

	"github.com/jchv/go-webview2/pkg/edge"
	"github.com/jchv/go-webview2/webviewloader"
	"golang.org/x/sys/windows"
)

//go:embed ui.html
var page string

//go:embed icons/awake.png
var awakePNG []byte

//go:embed icons/asleep.png
var asleepPNG []byte

//go:embed icons/scared.png
var scaredPNG []byte

var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	shell32  = windows.NewLazySystemDLL("shell32.dll")
	dwmapi   = windows.NewLazySystemDLL("dwmapi.dll")
	comdlg32 = windows.NewLazySystemDLL("comdlg32.dll")
	gdi32    = windows.NewLazySystemDLL("gdi32.dll")
)

// The directive keeps the memory behind pointer arguments alive and in place during the call.
//
//go:uintptrescapes
func call(dll *windows.LazyDLL, name string, args ...uintptr) uintptr {
	r, _, _ := dll.NewProc(name).Call(args...)
	return r
}

func utf16(s string) *uint16 { p, _ := windows.UTF16PtrFromString(s); return p }

const (
	wmDestroy    = 0x0002
	wmActivate   = 0x0006
	wmNCCalcSize = 0x0083
	wmNCHitTest  = 0x0084
	wmLButtonUp  = 0x0202
	wmRButtonUp  = 0x0205
	wmTray       = 0x8001
	wmRun        = 0x8002
	wmShow       = 0x8003
	wmLeave      = 0x8004
	width        = 340
)

type wndClass struct {
	size, style                        uint32
	proc                               uintptr
	clsExtra, wndExtra                 int32
	instance, icon, cursor, background uintptr
	menu, name                         *uint16
	iconSm                             uintptr
}

type point struct{ x, y int32 }
type rect struct{ left, top, right, bottom int32 }
type message struct {
	hwnd           uintptr
	message        uint32
	wparam, lparam uintptr
	time           uint32
	pt             point
	private        uint32
}

type trayData struct {
	size             uint32
	hwnd             uintptr
	id, flags, msg   uint32
	icon             uintptr
	tip              [128]uint16
	state, stateMask uint32
	info             [256]uint16
	version          uint32
	infoTitle        [64]uint16
	infoFlags        uint32
	guid             windows.GUID
	balloonIcon      uintptr
}

type openFile struct {
	size                   uint32
	owner, instance        uintptr
	filter, customFilter   *uint16
	maxCustom, filterIndex uint32
	file                   *uint16
	maxFile                uint32
	fileTitle              *uint16
	maxTitle               uint32
	initialDir, title      *uint16
	flags                  uint32
	fileOffset, extension  uint16
	defExt                 *uint16
	custData, hook         uintptr
	template               *uint16
	reserved               uintptr
	reserved2, flagsEx     uint32
}

// The sizes Windows expects on 64-bit systems; the build fails if a field is off.
var _ = [1]struct{}{}[unsafe.Sizeof(trayData{})-976]
var _ = [1]struct{}{}[unsafe.Sizeof(openFile{})-152]
var _ = [1]struct{}{}[unsafe.Sizeof(wndClass{})-80]

var (
	setup       bool // this is the installer's window
	hwnd        uintptr
	browser     *edge.Chromium
	engine      *Engine
	taskbarMade uint32
	icons       = map[string]uintptr{}
	mood        = "asleep"
	height      = 560
	keepOpen    bool // a file dialog is in front
	ready       bool
	hiddenAt    time.Time
	queueLock   sync.Mutex
	queue       []func()
)

func onUI(f func()) {
	queueLock.Lock()
	queue = append(queue, f)
	queueLock.Unlock()
	call(user32, "PostMessageW", hwnd, wmRun, 0, 0)
}

func loadIcon(png []byte) uintptr {
	return call(user32, "CreateIconFromResourceEx", uintptr(unsafe.Pointer(&png[0])), uintptr(len(png)), 1, 0x00030000, 0, 0, 0)
}

func tray(action uintptr) {
	if setup {
		return
	}
	d := trayData{hwnd: hwnd, id: 1, flags: 1 | 2 | 4, msg: wmTray, icon: icons[mood]}
	d.size = uint32(unsafe.Sizeof(d))
	copy(d.tip[:], windows.StringToUTF16(map[string]string{"awake": "AppRoute: защита включена", "asleep": "AppRoute: защита выключена", "scared": "AppRoute: сеть для программ закрыта"}[mood]))
	call(shell32, "Shell_NotifyIconW", action, uintptr(unsafe.Pointer(&d)))
}

func place() {
	dpi := int(call(user32, "GetDpiForWindow", hwnd))
	if dpi == 0 {
		dpi = 96
	}
	var area rect
	call(user32, "SystemParametersInfoW", 0x0030, 0, uintptr(unsafe.Pointer(&area)), 0)
	w, h, gap := width*dpi/96, height*dpi/96, 12*dpi/96
	h = min(h, int(area.bottom-area.top)-2*gap)
	x, y := int(area.right)-w-gap, int(area.bottom)-h-gap
	if setup {
		x, y = (int(area.left+area.right)-w)/2, (int(area.top+area.bottom)-h)/2
	}
	const noActivate, noZOrder = 0x10, 0x4
	call(user32, "SetWindowPos", hwnd, 0, uintptr(x), uintptr(y), uintptr(w), uintptr(h), noActivate|noZOrder)
	if browser != nil {
		browser.Resize()
	}
}

func show() {
	if !ready {
		return
	}
	place()
	_ = browser.Show()
	call(user32, "ShowWindow", hwnd, 5)
	call(user32, "SetForegroundWindow", hwnd)
	browser.Focus()
}

func hide() {
	call(user32, "ShowWindow", hwnd, 0)
	_ = browser.Hide()
}

func wndProc(h, msg, wp, lp uintptr) uintptr {
	switch uint32(msg) {
	case wmNCCalcSize:
		if wp != 0 {
			return 0 // no title bar or borders
		}
	case wmNCHitTest:
		return 1 // and no resizing
	case wmActivate:
		if wp&0xffff == 0 && !keepOpen && !setup && ready {
			hide()
			hiddenAt = time.Now()
		}
		return 0
	case wmTray:
		// A click on the icon of an open window has just hidden it.
		if (lp&0xffff == wmLButtonUp || lp&0xffff == wmRButtonUp) && time.Since(hiddenAt) > 300*time.Millisecond {
			show()
		}
		return 0
	case wmShow:
		show()
		return 0
	case wmLeave:
		if engine != nil {
			go engine.leave()
		}
		return 0
	case wmRun:
		queueLock.Lock()
		q := queue
		queue = nil
		queueLock.Unlock()
		for _, f := range q {
			f()
		}
		return 0
	case wmDestroy:
		call(user32, "PostQuitMessage", 0)
		return 0
	}
	if taskbarMade != 0 && uint32(msg) == taskbarMade { // Explorer restarted
		tray(0)
	}
	return call(user32, "DefWindowProcW", h, msg, wp, lp)
}

func pickFile() string {
	buf := make([]uint16, 4096)
	filter := windows.StringToUTF16("Программы (*.exe)")
	filter = append(filter, windows.StringToUTF16("*.exe")...)
	filter = append(filter, 0)
	o := openFile{owner: hwnd, filter: &filter[0], file: &buf[0], maxFile: uint32(len(buf)), flags: 0x1000 | 0x800 | 0x8}
	o.size = uint32(unsafe.Sizeof(o))
	keepOpen = true
	defer func() { keepOpen = false }()
	if call(comdlg32, "GetOpenFileNameW", uintptr(unsafe.Pointer(&o))) == 0 {
		return ""
	}
	return windows.UTF16ToString(buf)
}

// received runs on the window's thread, so anything slow goes to the background.
func received(text string) {
	var m struct{ Cmd, Arg string }
	if json.Unmarshal([]byte(text), &m) != nil {
		return
	}
	switch m.Cmd {
	case "size":
		if n, err := strconv.Atoi(m.Arg); err == nil && n > 50 && n != height {
			height = n
			onUI(place)
		}
		return
	}
	if setup {
		setupReceived(m.Cmd)
		return
	}
	switch m.Cmd {
	case "hide":
		onUI(hide)
	case "quit": // the firewall rules stay
		go engine.leave()
	case "pick":
		onUI(func() {
			if path := pickFile(); path != "" {
				go engine.do(m.Arg, path)
			}
		})
	default:
		go engine.do(m.Cmd, m.Arg)
	}
}

func quit() {
	tray(2)
	call(user32, "DestroyWindow", hwnd)
}

func changed(s State) {
	data, _ := json.Marshal(s) // escapes <, > and line separators, so it is safe inside a script
	onUI(func() {
		now := "awake"
		if !s.Enabled {
			now = "asleep"
		} else if !s.Working || (len(s.Apps) > 0 && (s.VPN == "" || !s.CountryOK)) {
			now = "scared"
		}
		if now != mood {
			mood = now
			tray(1)
		}
		browser.Eval("update(" + string(data) + ")")
	})
}

func showSetup(busy bool, message string) {
	data, _ := json.Marshal(map[string]any{"setup": version, "old": installedVersion(), "busy": busy, "message": message})
	onUI(func() { browser.Eval("update(" + string(data) + ")") })
}

func confirm(text string) bool {
	const yesNo, warning, secondButton, yes = 0x4, 0x30, 0x100, 6
	return call(user32, "MessageBoxW", 0, uintptr(unsafe.Pointer(utf16(text))), uintptr(unsafe.Pointer(utf16("AppRoute"))), yesNo|warning|secondButton) == yes
}

func notice(text string) {
	call(user32, "MessageBoxW", 0, uintptr(unsafe.Pointer(utf16(text))), uintptr(unsafe.Pointer(utf16("AppRoute"))), 0x40)
}

func main() {
	runtime.LockOSThread()
	self, _ := os.Executable()
	if !elevated() { // firewall rules need administrator rights
		if slices.Contains(os.Args, "--elevated") {
			notice("AppRoute нужны права администратора, чтобы закрывать сеть программам.")
			return
		}
		_ = windows.ShellExecute(0, utf16("runas"), utf16(self), utf16(strings.Join(append(os.Args[1:], "--elevated"), " ")), nil, 1)
		return
	}
	if slices.Contains(os.Args, "--uninstall") {
		uninstall()
		return
	}
	setup = !isInstalled()
	class := utf16("AppRouteWindow")
	if setup {
		class = utf16("AppRouteSetup")
	}
	for i := 0; !setup; i++ {
		m, err := windows.CreateMutex(nil, false, utf16("AppRouteSingleInstance"))
		if err != windows.ERROR_ALREADY_EXISTS {
			break
		}
		_ = windows.CloseHandle(m)
		if i < 100 && slices.Contains(os.Args, "--updated") { // the previous version is still closing
			time.Sleep(200 * time.Millisecond)
			continue
		}
		if other := call(user32, "FindWindowW", uintptr(unsafe.Pointer(class)), 0); other != 0 {
			call(user32, "PostMessageW", other, wmShow, 0, 0)
		}
		return
	}
	if v, err := webviewloader.GetInstalledVersion(); err != nil || v == "" {
		notice("Нужен компонент Microsoft Edge WebView2 Runtime. Скачай его с сайта Microsoft и запусти AppRoute снова.")
		return
	}
	call(user32, "SetProcessDpiAwarenessContext", ^uintptr(3)) // per-monitor v2

	_ = windows.CoInitializeEx(0, windows.COINIT_APARTMENTTHREADED) // WebView2 needs it

	var instance windows.Handle
	_ = windows.GetModuleHandleEx(0, nil, &instance)
	icons["awake"], icons["asleep"], icons["scared"] = loadIcon(awakePNG), loadIcon(asleepPNG), loadIcon(scaredPNG)
	wc := wndClass{proc: windows.NewCallback(wndProc), instance: uintptr(instance), name: class,
		cursor: call(user32, "LoadCursorW", 0, 32512), background: call(gdi32, "GetStockObject", 4),
		icon: call(user32, "LoadIconW", uintptr(instance), 1)}
	wc.size = uint32(unsafe.Sizeof(wc))
	call(user32, "RegisterClassExW", uintptr(unsafe.Pointer(&wc)))
	const topmost, toolWindow, popup, caption, thickFrame = 0x8, 0x80, 0x80000000, 0xC00000, 0x40000
	style := uintptr(topmost | toolWindow)
	if setup {
		style = 0
	}
	hwnd = call(user32, "CreateWindowExW", style, uintptr(unsafe.Pointer(class)), uintptr(unsafe.Pointer(utf16("AppRoute"))),
		popup|caption|thickFrame, 0, 0, width, uintptr(height), 0, 0, uintptr(instance), 0)

	// Frosted glass and round corners on Windows 11; a plain light background elsewhere.
	attr := func(id uintptr, v int32) bool {
		return call(dwmapi, "DwmSetWindowAttribute", hwnd, id, uintptr(unsafe.Pointer(&v)), 4) == 0
	}
	attr(20, 0) // light even in dark mode
	attr(33, 2)
	glass := attr(38, 3)
	if glass {
		margins := [4]int32{-1, -1, -1, -1}
		call(dwmapi, "DwmExtendFrameIntoClientArea", hwnd, uintptr(unsafe.Pointer(&margins)))
	}

	taskbarMade = uint32(call(user32, "RegisterWindowMessageW", uintptr(unsafe.Pointer(utf16("TaskbarCreated")))))
	tray(0)
	browser = edge.NewChromium()
	browser.DataPath = filepath.Join(filepath.Dir(settingsFile()), "window")
	browser.MessageCallback = received
	if !browser.Embed(hwnd) {
		notice("Окно AppRoute не открылось: WebView2 не запустился.")
		return
	}
	if s, err := browser.GetSettings(); err == nil {
		_ = s.PutAreDefaultContextMenusEnabled(false)
		_ = s.PutAreDevToolsEnabled(false)
	}
	if glass {
		if c := browser.GetController().GetICoreWebView2Controller2(); c != nil {
			_ = c.PutDefaultBackgroundColor(edge.COREWEBVIEW2_COLOR{})
		}
	} else {
		page = strings.Replace(page, `<html lang="ru">`, `<html lang="ru" class="solid">`, 1)
	}
	if !setup {
		engine = newEngine(changed)
	}
	browser.NavigateToString(page)
	ready = true
	place()
	if !setup {
		go engine.run()
		go engine.watchUpdates()
		go engine.watchLocation()
		go finishUpdate()
	}
	if !slices.Contains(os.Args, "--hidden") {
		show()
	}

	var m message
	for int32(call(user32, "GetMessageW", uintptr(unsafe.Pointer(&m)), 0, 0, 0)) > 0 {
		call(user32, "TranslateMessage", uintptr(unsafe.Pointer(&m)))
		call(user32, "DispatchMessageW", uintptr(unsafe.Pointer(&m)))
	}
}
