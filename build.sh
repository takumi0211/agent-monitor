#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p "${1:-build}"
dest="$(cd "${1:-build}" && pwd -P)"
if pgrep -x Agent >/dev/null && ps -ax -o command= | grep -Fx "$dest/Agent.app/Contents/MacOS/Agent" >/dev/null; then
    echo "Quit the running Agent at $dest before replacing it." >&2
    exit 1
fi
stage="$(mktemp -d "$dest/.agent.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Agent.app"
target="$(uname -m)-apple-macosx15.0"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents"
cp Assets/*.png Assets/CodexBar-LICENSE LICENSE "$app/Contents/Resources/"
swiftc -O -target "$target" Report/main.swift -o "$app/Contents/MacOS/agent-report"
codesign --force --sign - "$app/Contents/MacOS/agent-report"
swiftc -O -target "$target" Sources/Providers/Presence.swift Run/*.swift -o "$app/Contents/MacOS/agent-run"
codesign --force --sign - "$app/Contents/MacOS/agent-run"
swiftc -O -swift-version 5 -target "$target" -parse-as-library Sources/*/*.swift -o "$app/Contents/MacOS/Agent"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

swift Scripts/Install.swift "$app" "$dest/Agent.app"
if ! codesign --verify --deep --strict "$dest/Agent.app"; then
    if [[ -d "$app" ]]; then
        trap - EXIT
        echo "Verification failed. Restoring the previous app from $stage." >&2
        swift Scripts/Install.swift "$app" "$dest/Agent.app"
        rm -rf "$stage"
    fi
    exit 1
fi
