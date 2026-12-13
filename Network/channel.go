package main

import "C"
import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"github.com/coder/websocket"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"tailscale.com/tsnet"
	"time"
)

type command struct {
	Path, Body, Bearer, Ticket, Pin string
	Cert                            []byte
	Stream                          int32
}

var streams sync.Map
var sequence atomic.Int32

const endpoint = "https://zhaoxi.internal"
const maxBytes = 4 << 20

// No DNS, ambient proxies, system roots, redirects or public transport.
func privateHTTP(ctx context.Context, s *tsnet.Server, c command) (*http.Client, error) {
	leaf, err := x509.ParseCertificate(c.Cert)
	if err != nil {
		return nil, err
	}
	roots := x509.NewCertPool()
	roots.AddCert(leaf)
	lc, err := s.LocalClient()
	if err != nil {
		return nil, err
	}
	st, err := lc.Status(ctx)
	if err != nil || st.BackendState != "Running" {
		return nil, fmt.Errorf("offline")
	}
	target := ""
	for _, p := range st.Peer {
		if p == nil || p.ID == "" || fmt.Sprintf("%x", sha256.Sum256([]byte(p.ID))) != c.Pin {
			continue
		}
		for _, ip := range p.TailscaleIPs {
			if ip.Is4() {
				target = net.JoinHostPort(ip.String(), "8443")
				break
			}
		}
	}
	if target == "" {
		return nil, fmt.Errorf("peer unavailable")
	}
	t := &http.Transport{
		DisableKeepAlives: true,
		TLSClientConfig:   &tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS13, ServerName: "zhaoxi.internal"},
		DialContext:       func(ctx context.Context, _, _ string) (net.Conn, error) { return s.Dial(ctx, "tcp", target) },
	}
	return &http.Client{Transport: t, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}, nil
}

func execute(s *tsnet.Server, c command) (int, string) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if c.Stream > 0 {
		val, ok := streams.Load(c.Stream)
		if !ok {
			return -1, ""
		}
		ws := val.(*websocket.Conn)
		switch c.Path {
		case "send":
			if ws.Write(ctx, websocket.MessageText, []byte(c.Body)) == nil {
				return 200, ""
			}
		case "read":
			read, stop := context.WithTimeout(context.Background(), 120*time.Second)
			defer stop()
			_, data, err := ws.Read(read)
			if err == nil && json.Valid(data) {
				return 200, string(data)
			}
		}
		return -1, ""
	}
	client, err := privateHTTP(ctx, s, c)
	if err != nil {
		return -1, ""
	}
	h := http.Header{}
	if c.Bearer != "" {
		h.Set("Authorization", "Bearer "+c.Bearer)
	}
	method := "POST"
	switch c.Path {
	case "/api/ws":
		if c.Bearer == "" || c.Ticket == "" {
			return -1, ""
		}
		ws, resp, e := websocket.Dial(ctx, "wss://zhaoxi.internal/api/ws?ticket="+url.QueryEscape(c.Ticket), &websocket.DialOptions{HTTPClient: client, HTTPHeader: h})
		if e != nil {
			if resp != nil && resp.StatusCode == 401 {
				return 401, ""
			}
			return -1, ""
		}
		ws.SetReadLimit(maxBytes)
		id := sequence.Add(1)
		streams.Store(id, ws)
		return 101, fmt.Sprint(id)
	case "/api/status":
		method = "GET"
	case "/auth/native/refresh", "/auth/native/token", "/api/auth/ws-ticket":
	default:
		return -1, ""
	}
	req, err := http.NewRequestWithContext(ctx, method, endpoint+c.Path, strings.NewReader(c.Body))
	if err != nil {
		return -1, ""
	}
	req.Header = h
	h.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return -1, ""
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return resp.StatusCode, ""
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil || len(data) > maxBytes || !json.Valid(data) {
		return -1, ""
	}
	return 200, string(data)
}

//export ZhaoxiRequest
func ZhaoxiRequest(sd C.int, input *C.char, output **C.char) C.int {
	s := getServer(sd)
	if s == nil || input == nil || output == nil {
		return -1
	}
	var c command
	if json.Unmarshal([]byte(C.GoString(input)), &c) != nil {
		return -1
	}
	code, out := execute(s.s, c)
	*output = C.CString(out)
	return C.int(code)
}

//export ZhaoxiEnd
func ZhaoxiEnd(stream C.int) {
	if val, ok := streams.LoadAndDelete(int32(stream)); ok {
		val.(*websocket.Conn).CloseNow()
	}
}
