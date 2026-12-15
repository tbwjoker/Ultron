#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEV="$HOME/Library/Caches/PersonalAssistant"
mkdir -p "$DEV"
tmp=$(mktemp -d "$DEV/sessions.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
platform=()
run=()
if [[ -n "${SIM_DEVICE:-}" ]]; then
  export SDKROOT="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  platform=(-target arm64-apple-ios17.0-simulator -sdk "$SDKROOT")
  run=(xcrun simctl spawn "$SIM_DEVICE")
fi
swiftc -D SESSION_TEST App/{Access,Gateway,Site,Channel,History,MessageBody,ChannelStore,TaskStore,MemoryStore,LifeRhythmStore,DocumentStore,CloudSyncEngine,FollowUpEngine,Routines,ReminderActions,TaskThreadSheetView,ReplyBubbles}.swift Tests/SessionProbe.swift ${platform[@]+"${platform[@]}"} -framework Security -framework CoreFoundation -framework SwiftUI -o "$tmp/probe"
if [[ -n "${SIM_DEVICE:-}" ]]; then "${run[@]}" "$tmp/probe"; else "$tmp/probe"; fi
