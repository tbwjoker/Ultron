#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEV="$HOME/Library/Caches/PersonalAssistant"
export GOPATH="$DEV/gopath" GOCACHE="$DEV/go-build" PATH="$DEV/go/bin:$PATH" GOPROXY=off
cp Tests/channel_test.go "$DEV/zhaoxi-net/zhaoxi_channel_test.go"
cd "$DEV/zhaoxi-net"
go test -tags ts_omit_logtail -run '^TestPrivateChannel$' -timeout 70s -count=1 .
