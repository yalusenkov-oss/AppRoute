package main

// Keeps the firewall rules in step with the list of programs and the current VPN.

import (
	"encoding/json"
	"maps"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.org/x/sys/windows"
)

func itoa(n int) string { return strconv.Itoa(n) }

type App struct {
	Name string `json:"name"`
	Path string `json:"path"`
	Icon string `json:"icon"`
}

type Settings struct {
	Apps      []App            `json:"apps"`
	Enabled   bool             `json:"enabled"`
	WebViews  bool             `json:"webViews"`
	VPNApp    *App             `json:"vpnApp"`
	Key       string           `json:"key"`
	Revoked   []string         `json:"revoked"`
	Activated map[string]int64 `json:"activated"` // the day each key was first used here, by id
	Counted   []string         `json:"counted"`   // keys already counted, by id
	Countries []string         `json:"countries"` // where the VPN may come out, empty for anywhere
	Rule      string           `json:"rule"`      // name of the current firewall rules
}

// State is what the window shows.
type State struct {
	Settings
	VPN        string  `json:"vpn"`
	Working    bool    `json:"working"` // the firewall really blocks
	Busy       bool    `json:"busy"`
	Message    string  `json:"message"`
	Autostart  bool    `json:"autostart"`
	Running    []App   `json:"running"`
	IP         string  `json:"ip"` // what websites see through the VPN
	Country    string  `json:"country"`
	CountryOK  bool    `json:"countryOK"`
	IPCheck    string  `json:"ipCheck"` // asked for by the user: "busy", "failed" or ""
	Access     string  `json:"access"`  // what is wrong with the access key
	Version    string  `json:"version"`
	Update     *Update `json:"update"`
	UpdateText string  `json:"updateText"`
	Updating   bool    `json:"updating"`
}

type Engine struct {
	mu                 sync.Mutex
	s                  Settings
	net                network
	netKey             string // which VPN the country belongs to
	ranges, selfRanges string
	covered            map[string]bool // programs that have a rule
	working            bool
	failed             bool // some rule could not be created
	busy               bool
	stopping           bool
	message            string
	autostart          bool
	reopened           bool // the VPN program was opened for the current outage
	down               int  // seconds without a VPN
	ipCheck            string
	update             *Update
	updateText         string
	updating           bool
	ip, country        string
	changed            func(State)
}

func settingsFile() string {
	dir, _ := os.UserConfigDir()
	return filepath.Join(dir, "AppRoute", "settings.json")
}

func newEngine(changed func(State)) *Engine {
	e := &Engine{s: Settings{WebViews: true}, covered: map[string]bool{}, working: true, changed: changed}
	if data, err := os.ReadFile(settingsFile()); err == nil {
		_ = json.Unmarshal(data, &e.s)
	}
	e.autostart = autostartOn()
	return e
}

func (e *Engine) save() {
	data, _ := json.MarshalIndent(e.s, "", "  ")
	_ = os.MkdirAll(filepath.Dir(settingsFile()), 0o700)
	if err := os.WriteFile(settingsFile(), data, 0o600); err != nil {
		e.message = "Настройки не сохранились: " + err.Error()
	}
}

func (e *Engine) scopes() []scope {
	var list []scope
	for _, a := range e.s.Apps {
		list = append(list, scopeOf(a.Path))
	}
	if e.s.WebViews && len(list) > 0 {
		// Windows shows web pages inside programs with this shared component.
		for _, base := range []string{os.Getenv("ProgramFiles(x86)"), os.Getenv("ProgramFiles")} {
			if base != "" {
				dir := strings.ToLower(filepath.Join(base, `Microsoft\EdgeWebView\Application`))
				list = append(list, scope{exe: dir + `\msedgewebview2.exe`, root: dir})
			}
		}
	}
	return list
}

func coveredBy(list []scope, path string) bool {
	for _, s := range list {
		if s.covers(path) {
			return true
		}
	}
	return false
}

// cover adds missing rules. The program's own exe comes first in executables().
func (e *Engine) cover(paths []string) {
	for _, p := range paths {
		p = strings.ToLower(p)
		if e.covered[p] {
			continue
		}
		if err := addRule(e.s.Rule, p, e.ranges); err != nil {
			e.failed = true
			e.message = "Windows не приняла правило брандмауэра."
			continue
		}
		e.covered[p] = true
	}
}

// rebuild creates a fresh set of rules and only then removes the old one, so there is no gap.
func (e *Engine) rebuild() {
	old := e.s.Rule
	e.s.Rule = "AppRoute " + strconv.FormatInt(time.Now().UnixNano(), 36)
	e.covered, e.failed = map[string]bool{}, false
	e.ranges, e.selfRanges = e.wanted()
	if e.s.Enabled {
		e.save() // the name must be known even if the program stops halfway
		self, _ := os.Executable()
		if addRule(selfRule(e.s.Rule), self, e.selfRanges) != nil { // lets leaks() test the rules on this program
			e.failed = true
		}
		var paths []string
		for _, s := range e.scopes() {
			paths = append(paths, s.exe)
		}
		for _, s := range e.scopes() {
			paths = append(paths, s.executables()...)
		}
		e.cover(paths)
	}
	if old != "" {
		_ = netsh("delete", "rule", "name="+old)
		_ = netsh("delete", "rule", "name="+selfRule(old))
	}
	e.save()
}

func (e *Engine) run() {
	e.mu.Lock()
	n, _ := currentNetwork()
	e.setNetwork(n)
	e.rebuild()
	e.push()
	e.mu.Unlock()
	for tick := 0; ; tick++ {
		e.step(tick)
		time.Sleep(time.Second)
	}
}

func (e *Engine) step(tick int) {
	e.mu.Lock()
	defer e.mu.Unlock()
	before := e.state()
	if n, err := currentNetwork(); err == nil {
		e.setNetwork(n)
	}
	// With the VPN gone its address is gone too, so the old rules already block everything.
	e.applyRanges()
	scopes, running := e.scopes(), false
	var fresh []string
	for _, p := range processes() {
		if coveredBy(scopes, p.path) {
			running = running || !strings.HasSuffix(strings.ToLower(p.path), `\msedgewebview2.exe`)
			fresh = append(fresh, p.path)
		}
	}
	if running && !e.s.Enabled && !e.stopping {
		e.s.Enabled = true // a listed program never runs unprotected
		e.rebuild()
	}
	if e.s.Enabled {
		e.cover(fresh)
		if tick%60 == 59 { // updates install new files
			if e.failed {
				e.failed, e.message = false, ""
			}
			for _, s := range scopes {
				e.cover(s.executables())
			}
		}
		if tick%10 == 1 {
			physical := e.net.physical
			e.mu.Unlock()
			ok := firewallOn() && !leaks(physical)
			e.mu.Lock()
			e.working = ok
		}
	}
	if e.net.vpnName != "" {
		e.reopened, e.down = false, 0
	} else if e.down++; e.down > 10 && running && e.s.Enabled && e.s.VPNApp != nil && !e.reopened { // not while it changes the server
		e.reopened = true
		openAsUser(e.s.VPNApp.Path)
	}
	if after := e.state(); !sameState(before, after) {
		e.changed(after)
	}
}

// watchLocation looks when the VPN changes and then again and again: its server can change without a new adapter.
func (e *Engine) watchLocation() {
	var last string
	var next, seen time.Time
	for ; ; time.Sleep(time.Second) {
		e.mu.Lock()
		n, key, limited := e.net, e.netKey, len(e.s.Countries) > 0
		if n.vpnName == "" {
			e.ipCheck = ""
		}
		forced := e.ipCheck == "busy"
		e.mu.Unlock()
		if key != last {
			last, next, seen = key, time.Time{}, time.Now()
		}
		if soon := time.Now().Add(10 * time.Second); limited && next.After(soon) {
			next = soon
		}
		if n.vpnName == "" || !forced && time.Now().Before(next) {
			continue
		}
		asked := time.Now()
		ip, country := location(n.vpn)
		next = time.Now().Add(time.Minute) // sooner when limited, see above
		if ip == "" {
			next = time.Now().Add(5 * time.Second)
		}
		e.mu.Lock()
		// One failed answer proves nothing, but after half a minute the country counts as unknown.
		if e.netKey == key && (ip != "" || time.Since(seen) > 30*time.Second) {
			e.setLocation(ip, country)
		}
		if forced || ip != "" && e.ipCheck == "failed" {
			e.ipCheck = ""
			if ip == "" {
				e.ipCheck = "failed"
			}
			e.changed(e.state())
		}
		e.mu.Unlock()
		if ip != "" {
			seen = asked
		}
	}
}

func (e *Engine) setLocation(ip, country string) {
	if ip != e.ip || country != e.country {
		e.ip, e.country = ip, country
		e.applyRanges()
		e.changed(e.state())
	}
}

// setNetwork forgets the country together with the VPN it belonged to.
func (e *Engine) setNetwork(n network) {
	e.net = n
	key := n.vpnName
	for _, a := range n.vpn {
		if a.Is4() && !a.IsLinkLocalUnicast() { // Windows adds the others seconds after the VPN connects
			key += " " + a.String()
		}
	}
	if key != e.netKey {
		e.netKey, e.ip, e.country = key, "", ""
	}
}

// countryOK: until the country is known, a limited program stays blocked.
func (e *Engine) countryOK() bool {
	return len(e.s.Countries) == 0 || slices.Contains(e.s.Countries, e.country)
}

// wanted returns what to block for the listed programs and for this one, which must always be able to ask for the country.
func (e *Engine) wanted() (listed, self string) {
	self = blockedRanges(e.net.vpn)
	if e.countryOK() {
		return self, self
	}
	return blockedRanges(nil), self
}

func selfRule(rule string) string { return rule + " self" }

func (e *Engine) applyRanges() {
	if !e.s.Enabled {
		return
	}
	listed, self := e.wanted()
	if listed != e.ranges && netsh("set", "rule", "name="+e.s.Rule, "new", "localip="+listed) == nil {
		e.ranges = listed
	}
	if self != e.selfRanges && netsh("set", "rule", "name="+selfRule(e.s.Rule), "new", "localip="+self) == nil {
		e.selfRanges = self
	}
}

func sameState(a, b State) bool {
	x, _ := json.Marshal(a)
	y, _ := json.Marshal(b)
	return string(x) == string(y)
}

func (e *Engine) state() State {
	return State{Settings: e.s, VPN: e.net.vpnName, Working: e.working && !e.failed, Busy: e.busy, Message: e.message, Autostart: e.autostart,
		IP: e.ip, Country: e.country, CountryOK: e.countryOK(), IPCheck: e.ipCheck,
		Access: keyProblem(e.s.Key, e.s.Revoked, e.s.Activated, time.Now()), Version: version, Update: e.update, UpdateText: e.updateText, Updating: e.updating}
}

func (e *Engine) push() {
	st := e.state()
	st.Running = runningApps()
	e.changed(st)
}

// runningApps offers programs that have a folder of their own, which leaves out Windows components.
func runningApps() []App {
	seen := map[string]bool{}
	var list []App
	for _, p := range processes() {
		s := scopeOf(p.path)
		key := s.root
		if s.pkg != nil {
			key = s.pkg.String()
		}
		name := strings.TrimSuffix(filepath.Base(p.path), filepath.Ext(p.path))
		if key == "" || seen[key] || strings.EqualFold(name, "AppRoute") || strings.EqualFold(name, "msedgewebview2") {
			continue
		}
		seen[key] = true
		list = append(list, App{Name: name, Path: p.path})
	}
	sort.Slice(list, func(i, j int) bool { return strings.ToLower(list[i].Name) < strings.ToLower(list[j].Name) })
	return list
}

func appFrom(path string) App {
	return App{Name: strings.TrimSuffix(filepath.Base(path), filepath.Ext(path)), Path: path, Icon: iconOf(path)}
}

// do handles one command from the window.
func (e *Engine) do(cmd, arg string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.message = ""
	// Without a key nothing new can be protected, but existing protection never switches off by itself.
	if problem := keyProblem(e.s.Key, e.s.Revoked, e.s.Activated, time.Now()); problem != "" && (cmd == "enable" || cmd == "add") {
		e.message = problem
		e.push()
		return
	}
	switch cmd {
	case "key":
		if e.message = keyProblem(arg, e.s.Revoked, e.s.Activated, time.Now()); e.message == "" {
			e.s.Key = strings.Join(strings.Fields(arg), "")
			// A new map, because the window may still be reading the old one.
			activated := map[string]int64{keyID(arg): today(time.Now())}
			maps.Copy(activated, e.s.Activated) // entering a key again does not restart its term
			e.s.Activated = activated
			e.save()
			go e.syncKey()
		}
	case "enable":
		e.s.Enabled = true
		e.rebuild()
	case "disable":
		e.disable()
	case "add":
		app := appFrom(arg)
		if e.s.VPNApp != nil && scopeOf(e.s.VPNApp.Path).covers(arg) {
			e.message = "Это твой VPN. Если добавить его в список, он сам не подключится."
			break
		}
		if !coveredBy(e.scopes(), arg) {
			e.s.Apps = append(e.s.Apps, app)
			e.rebuild()
		}
	case "remove":
		for i, a := range e.s.Apps {
			if a.Path == arg {
				e.s.Apps = append(e.s.Apps[:i:i], e.s.Apps[i+1:]...)
				break
			}
		}
		e.rebuild()
	case "vpn":
		if coveredBy(e.scopes(), arg) {
			e.message = "Эта программа в списке защищённых. Сначала убери её оттуда."
			break
		}
		app := appFrom(arg)
		e.s.VPNApp = &app
		e.save()
	case "openvpn":
		if e.s.VPNApp != nil {
			openAsUser(e.s.VPNApp.Path)
		}
	case "webviews":
		e.s.WebViews = arg == "true"
		e.rebuild()
	case "countries":
		e.s.Countries = nil
		for _, c := range strings.Split(arg, ",") {
			if len(c) == 2 {
				e.s.Countries = append(e.s.Countries, c)
			}
		}
		e.save()
		e.applyRanges()
	case "checkip":
		e.ipCheck = "busy" // watchLocation does it
	case "checkupdate":
		go e.checkUpdate()
	case "update":
		go e.installUpdate()
	case "autostart":
		if err := setAutostart(arg == "true"); err != nil {
			e.message = "Автозапуск не изменился: " + err.Error()
		}
		e.autostart = autostartOn()
	}
	e.push()
}

// Without the rules listed programs would use the normal IP, so they are closed first. The window has already asked.
func (e *Engine) disable() {
	e.stopping, e.busy = true, true
	e.push()
	defer func() { e.stopping, e.busy = false, false }()
	var apps []scope
	for _, a := range e.s.Apps {
		apps = append(apps, scopeOf(a.Path))
	}
	for i := 0; i < 12; i++ {
		left := 0
		for _, p := range processes() {
			if coveredBy(apps, p.path) {
				left++
				if i == 0 || i >= 8 {
					closeProcess(p.pid, i >= 8) // many programs only hide in the tray when asked nicely
				}
			}
		}
		if left == 0 {
			e.s.Enabled = false
			e.rebuild()
			return
		}
		time.Sleep(500 * time.Millisecond)
	}
	e.message = "Не все программы закрылись. Защита остаётся включённой."
}

func elevated() bool { return windows.GetCurrentProcessToken().IsElevated() }
