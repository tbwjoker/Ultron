package main

import "C"
import (
	"bufio"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/coder/websocket"
	"io"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"tailscale.com/tsnet"
	"time"
)

type command struct {
	Path, Body, Bearer, Ticket, Pin, RelayPin string
	viaRelay                                  *atomic.Bool
	Cert                                      []byte
	Stream                                    int32
}

type streamEntry struct {
	ws     *websocket.Conn
	ctx    context.Context
	cancel context.CancelFunc
	msgs   chan []byte
	alive  atomic.Bool
}

func newStreamEntry(ws *websocket.Conn) *streamEntry {
	ctx, cancel := context.WithCancel(context.Background())
	e := &streamEntry{
		ws:     ws,
		ctx:    ctx,
		cancel: cancel,
		msgs:   make(chan []byte, 256),
	}
	e.alive.Store(true)
	go e.readLoop()
	return e
}

func (e *streamEntry) readLoop() {
	defer func() {
		e.alive.Store(false)
		close(e.msgs)
		_ = e.ws.CloseNow()
	}()
	for {
		_, data, err := e.ws.Read(e.ctx)
		if err != nil {
			return
		}
		select {
		case e.msgs <- data:
		case <-e.ctx.Done():
			return
		}
	}
}

func (e *streamEntry) stop() {
	e.alive.Store(false)
	e.cancel()
	_ = e.ws.CloseNow()
}

var streams sync.Map
var sequence atomic.Int32
var snapshotPath = regexp.MustCompile(`^/api/sessions/[a-zA-Z0-9_-]{1,192}/mutation-snapshot$`)

const endpoint = "https://zhaoxi.internal"
const maxBytes = 4 << 20

var (
	relayDialTimeout = 2500 * time.Millisecond
	relayRaceDelay   = 900 * time.Millisecond
	relayCooldown    = 30 * time.Second
	peerCacheTTL     = 8 * time.Second
	idleConnTimeout  = 20 * time.Second
	handoffTTL       = 5 * time.Second
)

type bufferedConn struct {
	net.Conn
	r *bufio.Reader
}

func (c *bufferedConn) Read(p []byte) (int, error) {
	return c.r.Read(p)
}

type poolKey struct {
	server   *tsnet.Server
	pin      string
	relayPin string
	certHash [32]byte
}

type routePool struct {
	server   *tsnet.Server
	pin      string
	relayPin string
	tlsCfg   *tls.Config

	peerMu      sync.Mutex
	targetAddr  string
	relayAddr   string
	peerUpdated time.Time

	relaySkipUntil atomic.Int64

	handoffMu    sync.Mutex
	handoffConn  net.Conn
	handoffBR    *bufio.Reader
	handoffTimer *time.Timer

	pooledTransport *http.Transport
	pooledClient    *http.Client
}

var (
	poolsMu sync.Mutex
	pools   = map[poolKey]*routePool{}
)

func noRedirect(*http.Request, []*http.Request) error {
	return http.ErrUseLastResponse
}

// No DNS, ambient proxies, system roots, redirects or public transport.
func getPool(s *tsnet.Server, c command) (*routePool, error) {
	key := poolKey{
		server:   s,
		pin:      c.Pin,
		relayPin: c.RelayPin,
		certHash: sha256.Sum256(c.Cert),
	}
	poolsMu.Lock()
	if existing, ok := pools[key]; ok {
		poolsMu.Unlock()
		return existing, nil
	}
	poolsMu.Unlock()

	leaf, err := x509.ParseCertificate(c.Cert)
	if err != nil {
		return nil, err
	}
	roots := x509.NewCertPool()
	roots.AddCert(leaf)
	tlsCfg := &tls.Config{
		RootCAs:            roots,
		MinVersion:         tls.VersionTLS13,
		ServerName:         "zhaoxi.internal",
		ClientSessionCache: tls.NewLRUClientSessionCache(8),
	}
	p := &routePool{
		server:   s,
		pin:      c.Pin,
		relayPin: c.RelayPin,
		tlsCfg:   tlsCfg,
	}
	// Keep HTTP/1.1 so /api/ws Upgrade can reuse the warm TLS 1.3 connection from /api/auth/ws-ticket.
	p.pooledTransport = &http.Transport{
		DisableKeepAlives:   false,
		ForceAttemptHTTP2:   false,
		MaxIdleConns:        4,
		MaxIdleConnsPerHost: 2,
		IdleConnTimeout:     idleConnTimeout,
		DialTLSContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return p.dialTLS(ctx, nil, false)
		},
	}
	p.pooledClient = &http.Client{
		Transport:     p.pooledTransport,
		CheckRedirect: noRedirect,
	}

	poolsMu.Lock()
	if existing, ok := pools[key]; ok {
		poolsMu.Unlock()
		return existing, nil
	}
	pools[key] = p
	poolsMu.Unlock()
	return p, nil
}

func (p *routePool) probeClient(viaRelay *atomic.Bool) *http.Client {
	// /api/status must dial a fresh connection so _viaRelay reports the live active path.
	t := &http.Transport{
		DisableKeepAlives: true,
		ForceAttemptHTTP2: false,
		DialTLSContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return p.dialTLS(ctx, viaRelay, true)
		},
	}
	return &http.Client{
		Transport:     t,
		CheckRedirect: noRedirect,
	}
}

func (p *routePool) invalidatePeers() {
	p.peerMu.Lock()
	p.targetAddr = ""
	p.relayAddr = ""
	p.peerUpdated = time.Time{}
	p.peerMu.Unlock()
}

func (p *routePool) takeHandoff() (net.Conn, *bufio.Reader) {
	p.handoffMu.Lock()
	defer p.handoffMu.Unlock()
	conn := p.handoffConn
	br := p.handoffBR
	if p.handoffTimer != nil {
		p.handoffTimer.Stop()
		p.handoffTimer = nil
	}
	p.handoffConn = nil
	p.handoffBR = nil
	return conn, br
}

func (p *routePool) putHandoff(conn net.Conn, br *bufio.Reader) {
	if conn == nil {
		return
	}
	p.handoffMu.Lock()
	old := p.handoffConn
	if p.handoffTimer != nil {
		p.handoffTimer.Stop()
	}
	p.handoffConn = conn
	p.handoffBR = br
	p.handoffTimer = time.AfterFunc(handoffTTL, func() {
		p.handoffMu.Lock()
		if p.handoffConn != conn {
			p.handoffMu.Unlock()
			return
		}
		p.handoffConn = nil
		p.handoffBR = nil
		p.handoffTimer = nil
		p.handoffMu.Unlock()
		conn.Close()
	})
	p.handoffMu.Unlock()
	if old != nil && old != conn {
		old.Close()
	}
}

func (p *routePool) closeIdle() {
	if conn, _ := p.takeHandoff(); conn != nil {
		conn.Close()
	}
	p.pooledTransport.CloseIdleConnections()
}

func (p *routePool) reset() {
	p.closeIdle()
	p.invalidatePeers()
	p.relaySkipUntil.Store(0)
}

func resetPoolsForServer(ts *tsnet.Server) {
	if ts == nil {
		return
	}
	poolsMu.Lock()
	var matched []*routePool
	for k, p := range pools {
		if k.server == ts {
			matched = append(matched, p)
		}
	}
	poolsMu.Unlock()
	for _, p := range matched {
		p.reset()
	}
}

// Execute an HTTP/1.1 request over a handoff-capable pinned TLS 1.3 connection so
// /api/auth/ws-ticket immediately hands its warm socket to /api/ws Upgrade (zero 2nd TCP/TLS RTT).
func (p *routePool) doHandoffHTTP(ctx context.Context, method, path, body string, h http.Header) (int, []byte, error) {
	runOnce := func(conn net.Conn, br *bufio.Reader) (int, []byte, bool, error) {
		if dl, ok := ctx.Deadline(); ok {
			_ = conn.SetDeadline(dl)
		}
		req, err := http.NewRequestWithContext(ctx, method, endpoint+path, strings.NewReader(body))
		if err != nil {
			conn.Close()
			return -1, nil, false, err
		}
		req.Header = h.Clone()
		req.Header.Set("Content-Type", "application/json")
		if err = req.Write(conn); err != nil {
			conn.Close()
			return -1, nil, false, err
		}
		if br == nil {
			br = bufio.NewReader(conn)
		}
		resp, err := http.ReadResponse(br, req)
		if err != nil {
			conn.Close()
			return -1, nil, false, err
		}
		if resp.StatusCode != 200 {
			n, copyErr := io.Copy(io.Discard, io.LimitReader(resp.Body, 4097))
			closeErr := resp.Body.Close()
			reusable := !resp.Close && copyErr == nil && closeErr == nil && n <= 4096
			if reusable {
				_ = conn.SetDeadline(time.Time{})
				p.putHandoff(conn, br)
			} else {
				conn.Close()
			}
			return resp.StatusCode, nil, true, nil
		}
		data, readErr := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
		closeErr := resp.Body.Close()
		if readErr != nil || closeErr != nil || len(data) > maxBytes || !json.Valid(data) {
			conn.Close()
			return -1, nil, true, fmt.Errorf("invalid body")
		}
		if !resp.Close {
			_ = conn.SetDeadline(time.Time{})
			p.putHandoff(conn, br)
		} else {
			conn.Close()
		}
		return 200, data, true, nil
	}

	if conn, br := p.takeHandoff(); conn != nil {
		code, data, gotResp, err := runOnce(conn, br)
		if err == nil || gotResp {
			if err != nil {
				p.closeIdle()
			}
			return code, data, err
		}
	}
	conn, err := p.dialTLS(ctx, nil, false)
	if err != nil {
		p.closeIdle()
		return -1, nil, err
	}
	code, data, _, err := runOnce(conn, nil)
	if err != nil {
		p.closeIdle()
	}
	return code, data, err
}

func (p *routePool) dialWebSocket(ctx context.Context, ticket string, h http.Header) (*websocket.Conn, *http.Response, error) {
	wsURL := "wss://zhaoxi.internal/api/ws?ticket=" + url.QueryEscape(ticket)
	if conn, br := p.takeHandoff(); conn != nil {
		used := false
		var handoff net.Conn = conn
		if br != nil && br.Buffered() > 0 {
			handoff = &bufferedConn{Conn: conn, r: br}
		}
		oneShot := &http.Client{
			Transport: &http.Transport{
				DisableKeepAlives: true,
				ForceAttemptHTTP2: false,
				DialTLSContext: func(context.Context, string, string) (net.Conn, error) {
					if used {
						return nil, fmt.Errorf("handoff consumed")
					}
					used = true
					return handoff, nil
				},
			},
			CheckRedirect: noRedirect,
		}
		ws, resp, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPClient: oneShot, HTTPHeader: h})
		if err == nil || resp != nil {
			return ws, resp, err
		}
		if !used {
			conn.Close()
		}
	}
	fresh := &http.Client{
		Transport: &http.Transport{
			DisableKeepAlives: true,
			ForceAttemptHTTP2: false,
			DialTLSContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
				return p.dialTLS(ctx, nil, false)
			},
		},
		CheckRedirect: noRedirect,
	}
	return websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPClient: fresh, HTTPHeader: h})
}

func (p *routePool) resolvePeers(ctx context.Context, forceRefresh bool) (string, string, error) {
	if !forceRefresh {
		p.peerMu.Lock()
		if p.targetAddr != "" && time.Since(p.peerUpdated) < peerCacheTTL && (p.relayPin == "" || p.relayAddr != "") {
			target, relay := p.targetAddr, p.relayAddr
			p.peerMu.Unlock()
			return target, relay, nil
		}
		p.peerMu.Unlock()
	}

	lc, err := p.server.LocalClient()
	if err != nil {
		return "", "", err
	}
	st, err := lc.Status(ctx)
	if err != nil || st.BackendState != "Running" {
		p.invalidatePeers()
		return "", "", fmt.Errorf("offline")
	}
	target, relay := "", ""
	for _, peer := range st.Peer {
		if peer == nil || peer.ID == "" {
			continue
		}
		for _, ip := range peer.TailscaleIPs {
			if ip.Is4() {
				addr := net.JoinHostPort(ip.String(), "8443")
				switch fmt.Sprintf("%x", sha256.Sum256([]byte(peer.ID))) {
				case p.pin:
					target = addr
				case p.relayPin:
					relay = addr
				}
				break
			}
		}
	}
	if target == "" {
		p.invalidatePeers()
		return "", "", fmt.Errorf("peer unavailable")
	}
	p.peerMu.Lock()
	p.targetAddr = target
	p.relayAddr = relay
	p.peerUpdated = time.Now()
	p.peerMu.Unlock()
	return target, relay, nil
}

func (p *routePool) dialOne(ctx context.Context, addr string) (net.Conn, error) {
	raw, err := p.server.Dial(ctx, "tcp", addr)
	if err != nil {
		return nil, err
	}
	conn := tls.Client(raw, p.tlsCfg)
	if err = conn.HandshakeContext(ctx); err != nil {
		raw.Close()
		return nil, err
	}
	return conn, nil
}

func isFallbackError(err error) bool {
	if err == nil {
		return false
	}
	// Caller cancellation must fail closed immediately.
	if errors.Is(err, context.Canceled) {
		return false
	}
	// Never fall back or enter cooldown on certificate or TLS protocol verification failures.
	var certErr *tls.CertificateVerificationError
	if errors.As(err, &certErr) {
		return false
	}
	var unkAuth x509.UnknownAuthorityError
	var hostErr x509.HostnameError
	var invCert x509.CertificateInvalidError
	var sysRoots x509.SystemRootsError
	var unhandledCrit x509.UnhandledCriticalExtension
	var constraintErr x509.ConstraintViolationError
	if errors.As(err, &unkAuth) || errors.As(err, &hostErr) || errors.As(err, &invCert) ||
		errors.As(err, &sysRoots) || errors.As(err, &unhandledCrit) || errors.As(err, &constraintErr) {
		return false
	}
	var alertErr tls.AlertError
	if errors.As(err, &alertErr) {
		return false
	}
	var recHdrErr tls.RecordHeaderError
	if errors.As(err, &recHdrErr) {
		return false
	}
	if errors.Is(err, context.DeadlineExceeded) || errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) ||
		errors.Is(err, syscall.ECONNRESET) || errors.Is(err, syscall.EPIPE) ||
		errors.Is(err, syscall.ECONNABORTED) || errors.Is(err, syscall.ECONNREFUSED) {
		return true
	}
	// gvisor/gonet returns *net.OpError with Op "connect"/"dial"/"read"/"write" and string-based errors.
	var op *net.OpError
	if errors.As(err, &op) {
		return true
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() {
		return true
	}
	return false
}

type dialResult struct {
	fromRelay bool
	conn      net.Conn
	err       error
}

// Choose a route and complete pinned TLS 1.3 verification before any HTTP headers, ticket, or body are sent.
func (p *routePool) dialTLS(ctx context.Context, viaRelay *atomic.Bool, probe bool) (net.Conn, error) {
	target, relay, err := p.resolvePeers(ctx, probe)
	if err != nil {
		return nil, err
	}
	tryRelay := relay != "" && (probe || time.Now().UnixNano() >= p.relaySkipUntil.Load())
	if !tryRelay {
		conn, e := p.dialOne(ctx, target)
		if e != nil {
			p.invalidatePeers()
			return nil, e
		}
		return conn, nil
	}

	raceCtx, raceCancel := context.WithCancel(ctx)
	var mu sync.Mutex
	done := false
	ch := make(chan dialResult, 2)
	defer func() {
		raceCancel()
		mu.Lock()
		done = true
		mu.Unlock()
		for {
			select {
			case r := <-ch:
				if r.conn != nil {
					r.conn.Close()
				}
			default:
				return
			}
		}
	}()

	send := func(res dialResult) {
		mu.Lock()
		if done {
			mu.Unlock()
			if res.conn != nil {
				res.conn.Close()
			}
			return
		}
		ch <- res
		mu.Unlock()
	}

	go func() {
		rCtx, rCancel := context.WithTimeout(raceCtx, relayDialTimeout)
		defer rCancel()
		conn, e := p.dialOne(rCtx, relay)
		send(dialResult{fromRelay: true, conn: conn, err: e})
	}()

	originStarted := false
	pending := 1
	startOrigin := func() {
		if originStarted {
			return
		}
		originStarted = true
		pending++
		go func() {
			conn, e := p.dialOne(raceCtx, target)
			send(dialResult{fromRelay: false, conn: conn, err: e})
		}()
	}

	var timer *time.Timer
	var raceCh <-chan time.Time
	if relayRaceDelay > 0 && relayRaceDelay < relayDialTimeout {
		timer = time.NewTimer(relayRaceDelay)
		defer timer.Stop()
		raceCh = timer.C
	}

	var lastErr error
	for pending > 0 {
		select {
		case res := <-ch:
			pending--
			if res.err == nil {
				if res.fromRelay {
					if p.relaySkipUntil.Swap(0) > 0 {
						p.closeIdle()
					}
					if viaRelay != nil {
						viaRelay.Store(true)
					}
				} else if ctx.Err() == nil {
					p.relaySkipUntil.Store(time.Now().Add(relayCooldown).UnixNano())
				}
				return res.conn, nil
			}
			lastErr = res.err
			if res.fromRelay {
				if !isFallbackError(res.err) {
					return nil, res.err
				}
				if ctx.Err() == nil {
					p.relaySkipUntil.Store(time.Now().Add(relayCooldown).UnixNano())
				}
				if timer != nil {
					timer.Stop()
				}
				raceCh = nil
				startOrigin()
			} else if !isFallbackError(res.err) {
				return nil, res.err
			}
		case <-raceCh:
			raceCh = nil
			startOrigin()
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
	p.invalidatePeers()
	if lastErr != nil {
		return nil, lastErr
	}
	return nil, fmt.Errorf("dial failed")
}

func execute(s *tsnet.Server, c command) (int, string) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if c.Stream > 0 {
		val, ok := streams.Load(c.Stream)
		if !ok {
			return -1, ""
		}
		entry := val.(*streamEntry)
		switch c.Path {
		case "send":
			if !entry.alive.Load() {
				return -1, ""
			}
			if entry.ws.Write(ctx, websocket.MessageText, []byte(c.Body)) == nil {
				return 200, ""
			}
			entry.stop()
		case "read":
			if entry.ctx.Err() != nil {
				return -1, ""
			}
			read, stop := context.WithTimeout(context.Background(), 120*time.Second)
			defer stop()
			select {
			case data, ok := <-entry.msgs:
				if !ok || entry.ctx.Err() != nil {
					return -1, ""
				}
				if json.Valid(data) {
					return 200, string(data)
				}
			case <-entry.ctx.Done():
			case <-read.Done():
			}
		}
		return -1, ""
	}
	c.viaRelay = new(atomic.Bool)
	pool, err := getPool(s, c)
	if err != nil {
		return -1, ""
	}
	h := http.Header{}
	if c.Bearer != "" {
		h.Set("Authorization", "Bearer "+c.Bearer)
	}
	method := "POST"
	client := pool.pooledClient
	switch c.Path {
	case "/api/ws":
		if c.Bearer == "" || c.Ticket == "" {
			return -1, ""
		}
		ws, resp, e := pool.dialWebSocket(ctx, c.Ticket, h)
		if e != nil {
			if resp != nil && resp.StatusCode == 401 {
				return 401, ""
			}
			pool.closeIdle()
			return -1, ""
		}
		ws.SetReadLimit(maxBytes)
		id := sequence.Add(1)
		streams.Store(id, newStreamEntry(ws))
		return 101, fmt.Sprint(id)
	case "/api/auth/ws-ticket":
		code, data, e := pool.doHandoffHTTP(ctx, "POST", c.Path, c.Body, h)
		if e != nil {
			pool.closeIdle()
			return -1, ""
		}
		if code != 200 {
			return code, ""
		}
		return 200, string(data)
	case "/api/status":
		method = "GET"
		client = pool.probeClient(c.viaRelay)
	case "/auth/native/refresh", "/auth/native/token":
	default:
		if c.Bearer == "" || c.Body != "" || (c.Path != "/api/ultron-trash" && !snapshotPath.MatchString(c.Path)) {
			return -1, ""
		}
		method = "GET"
	}

	req, err := http.NewRequestWithContext(ctx, method, endpoint+c.Path, strings.NewReader(c.Body))
	if err != nil {
		return -1, ""
	}
	req.Header = h
	h.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		if client == pool.pooledClient {
			pool.closeIdle()
		}
		return -1, ""
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
		return resp.StatusCode, ""
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil || len(data) > maxBytes || !json.Valid(data) {
		return -1, ""
	}
	if c.Path == "/api/status" && c.RelayPin != "" {
		var status map[string]any
		if json.Unmarshal(data, &status) != nil || status == nil {
			return -1, ""
		}
		status["_viaRelay"] = c.viaRelay.Load()
		data, _ = json.Marshal(status)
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

func endStream(id int32) {
	if val, ok := streams.LoadAndDelete(id); ok {
		val.(*streamEntry).stop()
	}
}

func streamAlive(id int32) bool {
	val, ok := streams.Load(id)
	if !ok {
		return false
	}
	return val.(*streamEntry).alive.Load()
}

//export ZhaoxiEnd
func ZhaoxiEnd(stream C.int) {
	endStream(int32(stream))
}

//export ZhaoxiAlive
func ZhaoxiAlive(stream C.int) C.int {
	if streamAlive(int32(stream)) {
		return 1
	}
	return 0
}

//export ZhaoxiReset
func ZhaoxiReset(sd C.int) {
	s := getServer(sd)
	if s == nil {
		return
	}
	resetPoolsForServer(s.s)
}
