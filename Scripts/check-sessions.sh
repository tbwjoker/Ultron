#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEV="$HOME/Library/Caches/PersonalAssistant"
lib="$DEV/zhaoxi-net"
tmp=$(mktemp -d "$DEV/sessions.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
platform=("$lib/libtailscale.a" -framework CoreServices)
run=()
if [[ -n "${SIM_DEVICE:-}" ]]; then
  export SDKROOT="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  platform=(-target arm64-apple-ios17.0-simulator -sdk "$SDKROOT" "$lib/libtailscale_ios_sim_arm64.a" -framework MobileCoreServices)
  run=(xcrun simctl spawn "$SIM_DEVICE")
fi
swiftc -D SESSION_TEST -import-objc-header App/Bridge.h -I "$lib" App/{Access,Gateway,PrivateSession,Tailnet,Site,Channel,History,MessageBody}.swift Tests/SessionProbe.swift "${platform[@]}" -framework SystemConfiguration -o "$tmp/probe"
if [[ -n "${SIM_DEVICE:-}" ]]; then "${run[@]}" "$tmp/probe"; else "$tmp/probe"; fi
