#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEV="$HOME/Library/Caches/PersonalAssistant"
export GOPATH="$DEV/gopath" GOCACHE="$DEV/go-build" PATH="$DEV/go/bin:$PATH" GOPROXY=off
lib="$DEV/zhaoxi-net"
tmp=$(mktemp -d "$DEV/probe.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
sed 's/func main() {}/import "os"\nfunc main() { var b [256]C.char; if RunControl(\&b[0],256)!=0 {panic("control")}; os.Stdout.WriteString(C.GoString(\&b[0])+"\\n"); os.Stdin.Read(make([]byte,1)) }/' "$lib/tstestcontrol/tstestcontrol.go" > "$tmp/control.go"
sed -i '' 's/control := \&testcontrol.Server{/control := \&testcontrol.Server{RequireAuth:true,/;s@httptest.NewUnstartedServer(control)@httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter,r *http.Request){ if r.Method=="GET" \&\& control.CompleteAuth(r.URL.Path) {w.WriteHeader(204);return};control.ServeHTTP(w,r) }))@' "$tmp/control.go"
(cd "$lib" && go build -o "$tmp/control" "$tmp/control.go")
platform=("$lib/libtailscale.a" -framework CoreServices)
if [[ -n "${SIM_DEVICE:-}" ]]; then
  export SDKROOT="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  platform=(-target arm64-apple-ios17.0-simulator -sdk "$SDKROOT" "$lib/libtailscale_ios_sim_arm64.a" -framework MobileCoreServices)
fi
swiftc -import-objc-header App/Bridge.h -I "$lib" App/{Access,Gateway,PrivateSession,Tailnet,Site,Channel,History}.swift Tests/Probe.swift "${platform[@]}" -framework SystemConfiguration -o "$tmp/probe"
python3 Tests/probe.py "$tmp"
