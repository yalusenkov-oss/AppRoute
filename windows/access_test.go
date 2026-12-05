package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/binary"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"net/http"
	"net/http/httptest"
)

// Uses the real signing tool, so the two sides cannot drift apart.
func TestAccessKeys(t *testing.T) {
	secret := filepath.Join(t.TempDir(), "key")
	run := func(args ...string) string {
		out, err := exec.Command("go", append([]string{"run", "./tools/release"}, args...)...).Output()
		if err != nil {
			t.Fatal(args, err)
		}
		return strings.TrimSpace(string(out))
	}
	updateKey = run("key", secret)
	forever, week := strings.Fields(run("issue", secret, "0")), strings.Fields(run("issue", secret, "7"))
	now := time.Now()
	used := map[string]int64{week[0]: today(now)}
	old := "AR-" // a key with a fixed last day, as issued before version 1.4
	{
		data := binary.BigEndian.AppendUint32([]byte{1, 2, 3, 4}, uint32(today(now)+7))
		seed, _ := os.ReadFile(secret)
		raw, _ := base64.StdEncoding.DecodeString(string(seed))
		data = append(data, ed25519.Sign(ed25519.NewKeyFromSeed(raw), append([]byte(keyLabel), data...))...)
		old += base64.RawURLEncoding.EncodeToString(data)
	}
	for name, c := range map[string]struct {
		key     string
		revoked []string
		now     time.Time
		ok      bool
	}{
		"valid":        {forever[1], nil, now.AddDate(20, 0, 0), true},
		"broken lines": {" " + forever[1][:40] + "\n" + forever[1][40:] + " ", nil, now, true},
		"in time":      {week[1], nil, now.AddDate(0, 0, 7), true},
		"expired":      {week[1], nil, now.AddDate(0, 0, 8), false},
		"old in time":  {old, nil, now.AddDate(0, 0, 7), true},
		"old expired":  {old, nil, now.AddDate(0, 0, 8), false},
		"revoked":      {forever[1], []string{forever[0]}, now, false},
		"changed":      {"AR-B" + forever[1][4:], nil, now, forever[1][3] == 'B'},
		"empty":        {"", nil, now, false},
		"short":        {"AR-abc", nil, now, false},
	} {
		if got := keyProblem(c.key, c.revoked, used, c.now); (got == "") != c.ok {
			t.Errorf("%s: %q", name, got)
		}
	}
	if got := keyProblem(week[1], nil, nil, now.AddDate(1, 0, 0)); got != "" {
		t.Error("the term started before activation:", got)
	}
	list := run("revoke", secret, forever[0], week[0])
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte(list)) }))
	defer server.Close()
	updates = server.URL
	if got := findRevoked(); len(got) != 2 || got[0] != forever[0] {
		t.Error("revoked:", got)
	}
	list += "\n00000000"
	if got := findRevoked(); got != nil {
		t.Error("a changed list was accepted")
	}
	_ = os.Remove(secret)
}
