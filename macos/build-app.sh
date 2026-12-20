#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:$PATH"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/VisiPet.app"

echo "1/4 Building VisiPet v3 web bundle..."
cd "$ROOT"
npx vite build --config vite.pet.config.ts

echo "2/4 Assembling VisiPet.app bundle..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"
cp "$ROOT/macos/Info.plist" "$APP/Contents/Info.plist"
cp -R "$ROOT/dist-pet/"* "$APP/Contents/Resources/web/"
cp "$ROOT/voice/local_tts_worker.py" "$APP/Contents/Resources/local_tts_worker.py"

echo "3/4 Compiling native Swift macOS host..."
swiftc -O \
  -target arm64-apple-macosx14.0 \
  -framework Cocoa \
  -framework WebKit \
  -framework Network \
  -framework AVFoundation \
  -framework Accelerate \
  -framework Speech \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework Carbon \
  -framework EventKit \
  "$ROOT/macos/AudioVoiceEngine.swift" \
  "$ROOT/macos/WindowBehavior.swift" \
  "$ROOT/macos/CliBridge.swift" \
  "$ROOT/macos/UsageBridge.swift" \
  "$ROOT/macos/SystemMetricsBridge.swift" \
  "$ROOT/macos/CalendarEngine.swift" \
  "$ROOT/macos/AgentControlEngine.swift" \
  "$ROOT/macos/StudyEngine.swift" \
  "$ROOT/macos/VoiceCommandRouter.swift" \
  "$ROOT/macos/VisiPet.swift" \
  -o "$APP/Contents/MacOS/VisiPet"

# Sign with a stable Apple Development identity if installed on this Mac so macOS TCC NEVER wipes
# Accessibility, Screen Recording, Microphone, Speech, Automation, or Calendar permissions across rebuilds!
SIGN_ID="${VISIPET_CODESIGN_ID:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/{print $2; exit}')"
fi
if [ -n "$SIGN_ID" ]; then
  echo "Signing VisiPet.app with stable identity: $SIGN_ID"
  codesign --force --deep --options runtime --sign "$SIGN_ID" "$APP" 2>/dev/null || \
    codesign --force --deep --sign "$SIGN_ID" "$APP" >/dev/null 2>&1 || \
    codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
else
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
fi

echo "4/4 Installing to /Applications/VisiPet.app..."
rm -rf /Applications/VisiPet.app
cp -R "$APP" /Applications/VisiPet.app
# Re-register bundle with LaunchServices so macOS System Settings & Spotlight always find VisiPet cleanly
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/VisiPet.app >/dev/null 2>&1 || true

echo "Done! Installed at /Applications/VisiPet.app"
