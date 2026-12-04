package main

import (
	"net/http"
	"net/http/httptest"
	"net/netip"
	"testing"
)

func TestLocation(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("fl=1\nip=203.0.113.7\nts=1\nloc=AT\n"))
	}))
	defer server.Close()
	old := traceURL
	defer func() { traceURL = old }()
	traceURL = server.URL
	if ip, country := location([]netip.Addr{netip.MustParseAddr("fd00::1"), netip.MustParseAddr("127.0.0.1")}); ip != "203.0.113.7" || country != "AT" {
		t.Error(ip, country)
	}
	if ip, _ := location(nil); ip != "" {
		t.Error("asked without a VPN")
	}
	if ip, _ := location([]netip.Addr{netip.MustParseAddr("203.0.113.9")}); ip != "" {
		t.Error("left from another address")
	}
	if ip, _ := parseTrace("<html>ip=oops"); ip != "" {
		t.Error(ip)
	}
}
