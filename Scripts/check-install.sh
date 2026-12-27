#!/bin/bash
# Exercise bundle replacement without touching an installed application.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
dest="$scratch/Agent.app"
staged="$scratch/new.app"
ditto build/Agent.app "$staged"
swift Scripts/Install.swift "$staged" "$dest"
codesign --verify --deep --strict "$dest"

ditto build/Agent.app "$staged"
touch "$dest/Contents/Resources/obsolete"
swift Scripts/Install.swift "$staged" "$dest"
test -f "$staged/Contents/Resources/obsolete"
test ! -e "$dest/Contents/Resources/obsolete"
codesign --verify --deep --strict "$dest"

mkdir "$scratch/unrelated"
if swift Scripts/Install.swift "$dest" "$scratch/unrelated" 2>/dev/null; then
    echo "Installer accepted an unrelated directory" >&2
    exit 1
fi
report="$dest/Contents/MacOS/agent-report"
bash Tests/LauncherChecks.sh "$dest/Contents/MacOS/agent-run"
"$report" --help | grep '^Usage:'
if "$report" --provider claude --id 11111111-1111-1111-1111-111111111111 --state bad 2>"$scratch/error"; then
    echo "CLI accepted an invalid state" >&2
    exit 1
else
    test "$?" = 64
fi
grep -q 'Invalid --state' "$scratch/error"
echo "Fresh install, upgrade, destination checks and CLI validation passed"
