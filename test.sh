#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
check() {
    local name="$1"
    shift
    swiftc -parse-as-library "$@" "Tests/$name.swift" -o "build/$name"
    "build/$name"
}
check AgyChecks Core.swift Agy.swift
swiftc Report/main.swift -o build/agent-report
swiftc -parse-as-library Core.swift ReportReader.swift Tests/ReportChecks.swift -o build/ReportChecks
build/ReportChecks build/agent-report
swiftc -D TESTING -parse-as-library *.swift Tests/LunaCheck.swift -o build/LunaCheck
build/LunaCheck --offline
check EventChecks Core.swift Claude.swift Codex.swift
if [[ "${1:-}" == --local ]]; then
    check Checks Core.swift Claude.swift Codex.swift Agy.swift
fi
