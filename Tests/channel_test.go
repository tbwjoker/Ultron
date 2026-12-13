package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"github.com/coder/websocket"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"tailscale.com/net/netns"
	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"
	"testing"
	"time"
)

func fixture(t *testing.T) tls.Certificate {
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	x := &x509.Certificate{SerialNumber: big.NewInt(1), DNSNames: []string{"zhaoxi.internal"}, NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour), ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, err := x509.CreateCertificate(rand.Reader, x, x, &k.PublicKey, k)
	if err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{PrivateKey: k, Certificate: [][]byte{der}}
}
func TestPrivateChannel(t *testing.T) {
	netns.SetEnabled(false)
	defer netns.SetEnabled(true)
	ctrl := &testcontrol.Server{DERPMap: integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1")}
	ctrl.HTTPTestServer = httptest.NewUnstartedServer(ctrl)
	ctrl.HTTPTestServer.Start()
	defer ctrl.HTTPTestServer.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	node := func(name string) (*tsnet.Server, string) {
		s := &tsnet.Server{Dir: t.TempDir(), Hostname: name, ControlURL: ctrl.HTTPTestServer.URL, Logf: logger.Discard, UserLogf: logger.Discard}
		t.Cleanup(func() { s.Close() })
		st, err := s.Up(ctx)
		if err != nil {
			t.Fatal(err)
		}
		return s, fmt.Sprintf("%x", sha256.Sum256([]byte(st.Self.ID)))
	}
	server, pin := node("fixture")
	client, _ := node("phone")
	ln, err := server.Listen("tcp", ":8443")
	if err != nil {
		t.Fatal(err)
	}
	cert := fixture(t)
	mux := http.NewServeMux()
	for _, path := range []string{"/api/ultron-trash", "/api/sessions/id_12-a/mutation-snapshot"} {
		mux.HandleFunc(path, func(w http.ResponseWriter, r *http.Request) {
			if r.Method != "GET" || r.Header.Get("Authorization") != "Bearer demo" {
				w.WriteHeader(403)
				return
			}
			fmt.Fprint(w, `{"ok":true}`)
		})
	}
	mux.HandleFunc("/api/status", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, `{"auth_required":true,"auth_providers":["self-hosted"]}`)
	})
	mux.HandleFunc("/api/auth/ws-ticket", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer demo" {
			w.WriteHeader(401)
			return
		}
		fmt.Fprint(w, `{"ticket":"fixture"}`)
	})
	mux.HandleFunc("/api/ws", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("ticket") != "fixture" || r.Header.Get("Authorization") != "Bearer demo" {
			w.WriteHeader(401)
			return
		}
		c, e := websocket.Accept(w, r, nil)
		if e != nil {
			return
		}
		defer c.CloseNow()
		typ, b, e := c.Read(ctx)
		if e == nil {
			c.Write(ctx, typ, b)
		}
	})
	svc := &http.Server{Handler: mux}
	go svc.Serve(tls.NewListener(ln, &tls.Config{Certificates: []tls.Certificate{cert}}))
	defer svc.Close()
	cmd := command{Pin: pin, Cert: cert.Certificate[0], Path: "/api/status"}
	run := func(c command, want int) string {
		t.Helper()
		code, msg := execute(client, c)
		if code != want {
			t.Fatalf("%s got %d expected %d", c.Path, code, want)
		}
		return msg
	}
	run(cmd, 200)
	relay, rpin := node("relay")
	listener, e := relay.Listen("tcp", ":8443")
	if e != nil {
		t.Fatal(e)
	}
	defer listener.Close()
	var hits atomic.Int32
	var down atomic.Bool
	ip, _ := server.TailscaleIPs()
	go func() {
		for {
			c, e := listener.Accept()
			if e != nil {
				return
			}
			hits.Add(1)
			if down.Load() {
				c.Close()
				continue
			}
			go func(c net.Conn) {
				defer c.Close()
				dest, e := relay.Dial(ctx, "tcp", net.JoinHostPort(ip.String(), "8443"))
				if e != nil {
					return
				}
				defer dest.Close()
				go io.Copy(dest, c)
				io.Copy(c, dest)
			}(c)
		}
	}()
	cmd.RelayPin = rpin
	if !strings.Contains(run(cmd, 200), `"_viaRelay":true`) || hits.Load() != 1 {
		t.Fatal("did not prefer relay")
	}
	down.Store(true)
	if !strings.Contains(run(cmd, 200), `"_viaRelay":false`) || hits.Load() != 2 {
		t.Fatal("no fallback")
	}
	down.Store(false)
	mismatch := cmd
	mismatch.Pin = "unknown"
	run(mismatch, -1)
	mismatch = cmd
	mismatch.Cert = fixture(t).Certificate[0]
	run(mismatch, -1)
	cmd.Path = "/api/auth/ws-ticket"
	run(cmd, 401)
	cmd.Bearer = "demo"
	if run(cmd, 200) != `{"ticket":"fixture"}` {
		t.Fatal("bad ticket")
	}
	cmd.Path = "/api/ws"
	cmd.Ticket = "fixture"
	var id int32
	if _, err = fmt.Sscan(run(cmd, 101), &id); err != nil {
		t.Fatal(err)
	}
	defer ZhaoxiEnd(1)
	if hits.Load() != 6 {
		t.Fatalf("expected 6 relay connections, got %d", hits.Load())
	}
	read := cmd
	for _, path := range []string{"/api/ultron-trash", "/api/sessions/id_12-a/mutation-snapshot"} {
		read.Path = path
		run(read, 200)
	}
	for _, path := range []string{"/api/ultron-trash?full=1", "/api/sessions/../mutation-snapshot", "/api/sessions"} {
		read.Path = path
		run(read, -1)
	}
	cmd.Stream = id
	cmd.Path = "send"
	cmd.Body = `{"echo":23}`
	run(cmd, 200)
	cmd.Path = "read"
	if run(cmd, 200) != cmd.Body {
		t.Fatal("bad echo")
	}
}
