#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
node --test tests/persistence.test.mjs
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc macos/{SCStreamBuffer,SkydiveOverlay,LocalPilot,McpHub,LiveContextEngine,SystemMetricsBridge,AgentControlEngine,CliBridge,CalendarEngine,AudioVoiceEngine,UsageBridge,VoiceCommandRouter}.swift tests/PilotTests.swift -o "$tmp/PilotTests"
if [[ "${1:-}" == "--leaks" ]]; then
  leaks --atExit -- "$tmp/PilotTests"
else
  "$tmp/PilotTests" "$@"
fi
