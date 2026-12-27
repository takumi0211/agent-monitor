#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc Sources/Providers/Presence.swift Run/*.swift -o build/agent-run
bash Tests/LauncherChecks.sh
swiftc Report/main.swift -o build/agent-report
swiftc -parse-as-library Sources/Domain/Session.swift Sources/Providers/ReportReader.swift Tests/ReportChecks.swift -o build/ReportChecks
build/ReportChecks build/agent-report
swiftc -whole-module-optimization -swift-version 5 -D TESTING -parse-as-library \
  Sources/*/*.swift Tests/{AgyChecks,EventChecks,LunaCheck,NavigationChecks,MonitorChecks,WorkChecks,WindowChecks,Checks,Runner}.swift -o build/Checks
build/Checks "$@"
