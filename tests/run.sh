#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
node --test tests/persistence.test.mjs
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc macos/{SkydiveOverlay,LocalPilot,AgentControlEngine,CliBridge,CalendarEngine}.swift tests/PilotTests.swift -o "$tmp/PilotTests"
if [[ "${1:-}" == "--leaks" ]]; then
  leaks --atExit -- "$tmp/PilotTests"
else
  "$tmp/PilotTests" "$@"
fi
