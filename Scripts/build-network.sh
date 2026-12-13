#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
DEV="${HOME}/Library/Caches/PersonalAssistant"
export GOPATH="$DEV/gopath" GOCACHE="$DEV/go-build" PATH="$DEV/go/bin:$PATH" GOMAXPROCS=4 GOPROXY=off GOTOOLCHAIN=local
mkdir -p "$DEV"
cd "$DEV"
if [ ! -d libtailscale ]; then
  git clone --depth 1 https://github.com/tailscale/libtailscale.git
fi
cd libtailscale
ref=6e39932dde8ba75d13a79281cb0792d78e74e79f
if [ "$(git rev-parse HEAD)" != "$ref" ]; then
  git fetch --depth=1 origin "$ref"
  git checkout --detach "$ref"
fi
git diff --quiet HEAD
go mod verify
out="$DEV/zhaoxi-net"
mkdir -p "$out"
git archive "$ref" | tar -xf - -C "$out"
cp "$root/Network/bridge.go" "$out/zhaoxi.go"
cp "$root/Network/channel.go" "$out/channel.go"
cd "$out"
sed -i '' 's/-tags ios /-tags ios,ts_omit_logtail /g;s/go build -buildmode/go build -tags ts_omit_logtail -buildmode/g' Makefile
make -B libtailscale.a libtailscale_ios_sim_arm64.a libtailscale_ios.a
