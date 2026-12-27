#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc Report/main.swift -o build/agent-report
swiftc -parse-as-library Core.swift ReportReader.swift Tests/ReportChecks.swift -o build/ReportChecks
build/ReportChecks build/agent-report
swiftc -whole-module-optimization -swift-version 5 -D TESTING -parse-as-library \
  *.swift Tests/{AgyChecks,EventChecks,LunaCheck,NavigationChecks,MonitorChecks,WindowChecks,Checks,Runner}.swift -o build/Checks
build/Checks "$@"
