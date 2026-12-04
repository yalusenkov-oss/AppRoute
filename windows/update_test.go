package main

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestNewer(t *testing.T) {
	for _, c := range []struct {
		a, b string
		want bool
	}{{"1.10", "1.9", true}, {"1.1", "1.1", false}, {"1.1", "1.1.0", false}, {"1.0.1", "1.0", true}, {"1.9", "2.0", false}} {
		if newer(c.a, c.b) != c.want {
			t.Error(c)
		}
	}
}

func TestUpdate(t *testing.T) {
	public, private, _ := ed25519.GenerateKey(nil)
	exe := []byte("new program")
	body := fmt.Sprintf(`{"version":"1.1","notes":"Новое","windows":{"file":"AppRoute.exe","sha256":"%x"}}`, sha256.Sum256(exe))
	list := base64.StdEncoding.EncodeToString(ed25519.Sign(private, []byte(body))) + "\n" + body
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest/download/update.json":
			fmt.Fprint(w, list)
		case "/download/v1.1/AppRoute.exe":
			w.Write(exe)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	version, updates, updateKey = "1.0", server.URL, base64.StdEncoding.EncodeToString(public)

	u, err := findUpdate()
	if err != nil || u == nil || u.Notes != "Новое" {
		t.Fatal(u, err)
	}
	if data, err := u.download(); err != nil || string(data) != string(exe) {
		t.Error(err)
	}
	exe = []byte("swapped program")
	if _, err := u.download(); err == nil {
		t.Error("a swapped file was accepted")
	}
	version = "1.1"
	if u, err := findUpdate(); u != nil || err != nil {
		t.Error("the same version was offered", err)
	}
	version, list = "1.0", list[:len(list)-1]+" }"
	if _, err := findUpdate(); err == nil {
		t.Error("a changed list was accepted")
	}
}
