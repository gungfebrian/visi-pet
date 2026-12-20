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

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "4/4 Installing to /Applications/VisiPet.app..."
rm -rf /Applications/VisiPet.app
cp -R "$APP" /Applications/VisiPet.app

echo "Done! Installed at /Applications/VisiPet.app"
