package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"github.com/coder/websocket"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"syscall"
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

type fakeTimeoutErr struct{}

func (fakeTimeoutErr) Error() string   { return "i/o timeout" }
func (fakeTimeoutErr) Timeout() bool   { return true }
func (fakeTimeoutErr) Temporary() bool { return true }

func verifyFallbackErrorPolicy(t *testing.T) {
	t.Helper()
	failClosed := []struct {
		name string
		err  error
	}{
		{"nil", nil},
		{"context.Canceled", context.Canceled},
		{"wrapped context.Canceled", fmt.Errorf("dial aborted: %w", context.Canceled)},
		{"opError wrapping context.Canceled", &net.OpError{Op: "connect", Net: "tcp", Err: context.Canceled}},
		{"tls.CertificateVerificationError", &tls.CertificateVerificationError{Err: errors.New("verify failed")}},
		{"x509.UnknownAuthorityError", x509.UnknownAuthorityError{}},
		{"x509.HostnameError", x509.HostnameError{Host: "zhaoxi.internal"}},
		{"x509.CertificateInvalidError", x509.CertificateInvalidError{Reason: x509.Expired}},
		{"tls.AlertError", tls.AlertError(40)},
		{"tls.RecordHeaderError", tls.RecordHeaderError{Msg: "first record does not look like a TLS handshake"}},
		{"plain tls version error", errors.New("tls: server selected unsupported protocol version 303")},
	}
	for _, tc := range failClosed {
		if isFallbackError(tc.err) {
			t.Fatalf("expected fail-closed (false) for %s, got true", tc.name)
		}
	}

	fallbackable := []struct {
		name string
		err  error
	}{
		{"gonet connect refused", &net.OpError{Op: "connect", Net: "tcp", Err: errors.New("connection refused")}},
		{"dial opError", &net.OpError{Op: "dial", Net: "tcp", Err: errors.New("no route to host")}},
		{"gonet handshake read RST", &net.OpError{Op: "read", Net: "tcp", Err: errors.New("connection reset by peer")}},
		{"gonet handshake write broken pipe", &net.OpError{Op: "write", Net: "tcp", Err: errors.New("broken pipe")}},
		{"context.DeadlineExceeded", context.DeadlineExceeded},
		{"io.EOF", io.EOF},
		{"io.ErrUnexpectedEOF", io.ErrUnexpectedEOF},
		{"syscall.ECONNRESET", syscall.ECONNRESET},
		{"syscall.EPIPE", syscall.EPIPE},
		{"syscall.ECONNABORTED", syscall.ECONNABORTED},
		{"syscall.ECONNREFUSED", syscall.ECONNREFUSED},
		{"net.Error timeout", fakeTimeoutErr{}},
	}
	for _, tc := range fallbackable {
		if !isFallbackError(tc.err) {
			t.Fatalf("expected fallbackable (true) for %s, got false", tc.name)
		}
	}
}

func TestFallbackErrorPolicy(t *testing.T) {
	verifyFallbackErrorPolicy(t)
}

func TestPrivateChannel(t *testing.T) {
	verifyFallbackErrorPolicy(t)
	netns.SetEnabled(false)
	defer netns.SetEnabled(true)
	ctrl := &testcontrol.Server{DERPMap: integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1")}
	ctrl.HTTPTestServer = httptest.NewUnstartedServer(ctrl)
	ctrl.HTTPTestServer.Start()
	defer ctrl.HTTPTestServer.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Second)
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
	keepalivePingDone := make(chan error, 1)
	keepaliveClose := make(chan struct{})
	mux.HandleFunc("/api/ws", func(w http.ResponseWriter, r *http.Request) {
		ticket := r.URL.Query().Get("ticket")
		if (ticket != "fixture" && ticket != "keepalive") || r.Header.Get("Authorization") != "Bearer demo" {
			w.WriteHeader(401)
			return
		}
		c, e := websocket.Accept(w, r, nil)
		if e != nil {
			return
		}
		defer c.CloseNow()
		if ticket == "keepalive" {
			readCtx := c.CloseRead(ctx)
			pingCtx, pingCancel := context.WithTimeout(readCtx, 5*time.Second)
			err := c.Ping(pingCtx)
			pingCancel()
			keepalivePingDone <- err
			if err != nil {
				return
			}
			_ = c.Write(readCtx, websocket.MessageText, []byte(`{"ping_ok":true}`))
			select {
			case <-keepaliveClose:
				_ = c.Close(websocket.StatusNormalClosure, "idle closed")
			case <-readCtx.Done():
			}
			return
		}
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
	var stall atomic.Bool
	var rst atomic.Bool
	var rogueHTTP atomic.Bool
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
			if rst.Load() {
				go func(c net.Conn) {
					// Let client TLS ClientHello land in unread TCP buffer so Close triggers TCP RST.
					select {
					case <-time.After(40 * time.Millisecond):
					case <-ctx.Done():
					}
					c.Close()
				}(c)
				continue
			}
			if rogueHTTP.Load() {
				go func(c net.Conn) {
					defer c.Close()
					_, _ = c.Write([]byte("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK"))
				}(c)
				continue
			}
			if stall.Load() {
				go func(c net.Conn) {
					defer c.Close()
					select {
					case <-time.After(2 * time.Second):
					case <-ctx.Done():
					}
				}(c)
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

	// Relay transport failure triggers immediate fallback and activates relay cooldown.
	down.Store(true)
	if !strings.Contains(run(cmd, 200), `"_viaRelay":false`) || hits.Load() != 2 {
		t.Fatal("no fallback")
	}
	down.Store(false)

	// During cooldown, business requests skip relay and go straight to origin.
	cooldownTicket := cmd
	cooldownTicket.Path = "/api/auth/ws-ticket"
	cooldownTicket.Bearer = "demo"
	if run(cooldownTicket, 200) != `{"ticket":"fixture"}` {
		t.Fatal("bad ticket during cooldown")
	}
	if hits.Load() != 2 {
		t.Fatalf("expected cooldown to skip relay (hits=2), got %d", hits.Load())
	}

	// /api/status probe bypasses cooldown and clears it once relay recovers.
	if !strings.Contains(run(cmd, 200), `"_viaRelay":true`) || hits.Load() != 3 {
		t.Fatalf("status probe did not recover relay, hits=%d", hits.Load())
	}

	// Fail closed on unknown pin or certificate mismatch without falling back or poisoning valid pool.
	mismatch := cmd
	mismatch.Pin = "unknown"
	run(mismatch, -1)
	mismatch = cmd
	mismatch.Cert = fixture(t).Certificate[0]
	run(mismatch, -1)
	if hits.Load() != 4 {
		t.Fatalf("expected cert mismatch to hit relay once and fail closed, hits=%d", hits.Load())
	}

	// Verify HTTP/1.1 Keep-Alive + handoff reuse: 401 ws-ticket -> 200 ws-ticket -> 101 /api/ws share ONE relay TCP+TLS connection.
	// Note: earlier /api/status recovery automatically purged stale origin idle/handoff connections!
	beforeReuse := hits.Load()
	cmd.Path = "/api/auth/ws-ticket"
	run(cmd, 401)
	cmd.Bearer = "demo"
	if run(cmd, 200) != `{"ticket":"fixture"}` {
		t.Fatal("bad ticket")
	}
	cmd.Path = "/api/ws"
	cmd.Ticket = "fixture"
	var id int32
	if _, err = fmt.Sscan(run(cmd, 101), &id); err != nil || id != 1 {
		t.Fatalf("bad stream id %d err=%v", id, err)
	}
	defer ZhaoxiEnd(1)
	if got := hits.Load() - beforeReuse; got != 1 {
		t.Fatalf("expected 401 + ws-ticket + /api/ws upgrade to reuse 1 relay connection, got %d", got)
	}

	// Consecutive private GET reads also reuse 1 pooled connection through relay.
	beforeReads := hits.Load()
	read := cmd
	for _, path := range []string{"/api/ultron-trash", "/api/sessions/id_12-a/mutation-snapshot"} {
		read.Path = path
		run(read, 200)
	}
	if got := hits.Load() - beforeReads; got != 1 {
		t.Fatalf("expected consecutive GET reads to reuse 1 relay connection, got %d", got)
	}
	for _, path := range []string{"/api/ultron-trash?full=1", "/api/sessions/../mutation-snapshot", "/api/sessions"} {
		read.Path = path
		run(read, -1)
	}

	// WebSocket echo over upgraded pooled connection.
	cmd.Stream = id
	cmd.Path = "send"
	cmd.Body = `{"echo":23}`
	run(cmd, 200)
	cmd.Path = "read"
	if run(cmd, 200) != cmd.Body {
		t.Fatal("bad echo")
	}

	// Staggered race (Happy-Eyeballs): hung relay starts origin after relayRaceDelay without waiting full relayDialTimeout.
	origRace, origDial := relayRaceDelay, relayDialTimeout
	relayRaceDelay = 120 * time.Millisecond
	relayDialTimeout = 1500 * time.Millisecond
	defer func() {
		relayRaceDelay = origRace
		relayDialTimeout = origDial
	}()
	if p, err := getPool(client, command{Pin: pin, RelayPin: rpin, Cert: cert.Certificate[0]}); err == nil {
		p.closeIdle()
	}
	stall.Store(true)
	statusCmd := command{Pin: pin, RelayPin: rpin, Cert: cert.Certificate[0], Path: "/api/status"}
	start := time.Now()
	statusOut := run(statusCmd, 200)
	elapsed := time.Since(start)
	if !strings.Contains(statusOut, `"_viaRelay":false`) {
		t.Fatalf("expected origin to win staggered race, got %s", statusOut)
	}
	if elapsed >= 1000*time.Millisecond {
		t.Fatalf("expected staggered race to beat relayDialTimeout (1500ms), took %v", elapsed)
	}
	hitsAfterStall := hits.Load()
	// Cooldown should prevent the very next business call from hitting the stalled relay again.
	start2 := time.Now()
	if run(cooldownTicket, 200) != `{"ticket":"fixture"}` {
		t.Fatal("bad ticket after stalled relay")
	}
	if hits.Load() != hitsAfterStall || time.Since(start2) >= 500*time.Millisecond {
		t.Fatalf("expected stalled-relay cooldown to bypass relay immediately, hits %d->%d in %v", hitsAfterStall, hits.Load(), time.Since(start2))
	}
	stall.Store(false)

	// ZhaoxiReset (resetPoolsForServer) clears relay cooldown, idle handoff, and peer cache immediately.
	resetPoolsForServer(client)
	hitsBeforeReset := hits.Load()
	if run(cooldownTicket, 200) != `{"ticket":"fixture"}` {
		t.Fatal("bad ticket after pool reset")
	}
	if hits.Load() != hitsBeforeReset+1 {
		t.Fatalf("expected pool reset to clear relay cooldown and hit relay again, hits %d->%d", hitsBeforeReset, hits.Load())
	}

	// Handshake-phase RST during TLS handshake must fall back to origin.
	rst.Store(true)
	if !strings.Contains(run(statusCmd, 200), `"_viaRelay":false`) {
		t.Fatal("expected handshake-phase RST to fall back to origin")
	}
	rst.Store(false)

	// Non-TLS response on relay (tls.RecordHeaderError) must fail closed without falling back.
	resetPoolsForServer(client)
	rogueHTTP.Store(true)
	run(statusCmd, -1)
	rogueHTTP.Store(false)

	// Real TCP connect refused on closed relay port (gvisor gonet Op:"connect") must fall back to origin.
	refusedRelay, refusedPin := node("relay-refused")
	_ = refusedRelay
	refusedCmd := command{Pin: pin, RelayPin: refusedPin, Cert: cert.Certificate[0], Path: "/api/status"}
	if !strings.Contains(run(refusedCmd, 200), `"_viaRelay":false`) {
		t.Fatal("expected TCP connect refused on relay to fall back to origin")
	}

	// WebSocket background reader responds to idle server Ping and detects server Close via ZhaoxiAlive.
	resetPoolsForServer(client)
	kaCmd := command{Pin: pin, RelayPin: rpin, Cert: cert.Certificate[0], Path: "/api/ws", Bearer: "demo", Ticket: "keepalive"}
	var kaID int32
	if _, err = fmt.Sscan(run(kaCmd, 101), &kaID); err != nil || kaID <= 0 {
		t.Fatalf("bad keepalive stream id %d err=%v", kaID, err)
	}
	defer endStream(kaID)
	if ZhaoxiAlive(0) != 0 {
		t.Fatal("expected ZhaoxiAlive(0) == 0")
	}
	if !streamAlive(kaID) {
		t.Fatal("expected new WebSocket stream to report alive")
	}
	select {
	case pingErr := <-keepalivePingDone:
		if pingErr != nil {
			t.Fatalf("expected background reader to answer server Ping while idle, got %v", pingErr)
		}
	case <-time.After(6 * time.Second):
		t.Fatal("timed out waiting for server Ping to succeed")
	}
	if !streamAlive(kaID) {
		t.Fatal("expected stream alive after Ping/Pong")
	}
	kaRead := command{Stream: kaID, Path: "read"}
	if run(kaRead, 200) != `{"ping_ok":true}` {
		t.Fatal("expected ping_ok message from background reader")
	}
	close(keepaliveClose)
	aliveDeadline := time.Now().Add(3 * time.Second)
	for streamAlive(kaID) && time.Now().Before(aliveDeadline) {
		time.Sleep(15 * time.Millisecond)
	}
	if streamAlive(kaID) {
		t.Fatal("expected streamAlive to flip to false promptly after server Close without client read")
	}
	endStream(kaID)
	if streamAlive(kaID) {
		t.Fatal("expected streamAlive == false after endStream")
	}
}
