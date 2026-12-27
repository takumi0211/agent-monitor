#!/bin/bash
set -eu
cd "$(dirname "$0")"
dest="${1:-$PWD/build}"
mkdir -p "$dest"
stage="$(mktemp -d "$dest/.agent.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Agent.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents"
cp Assets/*.png Assets/CodexBar-LICENSE "$app/Contents/Resources/"
swiftc -O -target "$(uname -m)-apple-macosx15.0" Report/main.swift -o "$app/Contents/MacOS/agent-report"
codesign --force --sign - "$app/Contents/MacOS/agent-report"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -parse-as-library *.swift -o "$app/Contents/MacOS/Agent"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto "$app" "$dest/Agent.app"
codesign --verify --strict "$dest/Agent.app"
