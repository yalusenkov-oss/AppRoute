package main

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"time"
)

// Cloudflare answers with the address and the country that websites see.
var traceURL = "https://www.cloudflare.com/cdn-cgi/trace"

// location asks from the VPN's own address, so it can never show the normal IP by mistake.
func location(vpn []netip.Addr) (ip, country string) {
	var from *net.TCPAddr
	for _, a := range vpn {
		if a.Is4() {
			from = net.TCPAddrFromAddrPort(netip.AddrPortFrom(a, 0))
			break
		}
	}
	if from == nil {
		return "", ""
	}
	client := http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{
		DisableKeepAlives: true, // an old connection would show the previous server
		DialContext: func(ctx context.Context, _, addr string) (net.Conn, error) {
			return (&net.Dialer{LocalAddr: from}).DialContext(ctx, "tcp4", addr)
		},
	}}
	r, err := client.Get(traceURL)
	if err != nil {
		return "", ""
	}
	defer r.Body.Close()
	text, _ := io.ReadAll(io.LimitReader(r.Body, 1<<14))
	return parseTrace(string(text))
}

func parseTrace(text string) (ip, country string) {
	for _, line := range strings.Split(text, "\n") {
		if v, ok := strings.CutPrefix(line, "ip="); ok {
			if a, err := netip.ParseAddr(strings.TrimSpace(v)); err == nil {
				ip = a.String()
			}
		} else if v, ok := strings.CutPrefix(line, "loc="); ok {
			country = strings.TrimSpace(v)
		}
	}
	return ip, country
}
