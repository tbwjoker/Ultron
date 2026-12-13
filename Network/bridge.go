package main

import "C"
import (
	"context"
	"net/netip"
	"tailscale.com/tailcfg"
	"tailscale.com/types/logger"
	"time"
)

//export ZhaoxiQuiet
func ZhaoxiQuiet(sd C.int) C.int {
	s := getServer(sd)
	if s == nil {
		return -1
	}
	s.s.UserLogf = logger.Discard
	s.s.Logf = logger.Discard
	return 0
}

//export ZhaoxiPing
func ZhaoxiPing(sd C.int, raw *C.char) C.int {
	s := getServer(sd)
	if s == nil || raw == nil {
		return -1
	}
	ip, err := netip.ParseAddr(C.GoString(raw))
	if err != nil || !netip.MustParsePrefix("100.64.0.0/10").Contains(ip) {
		return -1
	}
	lc, err := s.s.LocalClient()
	if err != nil {
		return -1
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	pong, err := lc.Ping(ctx, ip, tailcfg.PingDisco)
	if err != nil || pong == nil || pong.Err != "" || pong.IP != ip.String() || pong.LatencySeconds <= 0 {
		return -1
	}
	if pong.Endpoint != "" {
		return 1
	}
	if pong.PeerRelay != "" {
		return 3
	}
	if pong.DERPRegionID != 0 {
		return 2
	}
	return 0
}
