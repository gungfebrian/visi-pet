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

# Sign cleanly using SHA-1 identity when VISIPET_CODESIGN_ID is explicitly provided, or deterministic ad-hoc identifier
# (avoids hanging on ambiguous duplicate Apple Development keychain certs).
if [ -n "${VISIPET_CODESIGN_ID:-}" ]; then
  echo "Signing VisiPet.app with identity: $VISIPET_CODESIGN_ID"
  codesign --force --deep --sign "$VISIPET_CODESIGN_ID" "$APP" || true
else
  codesign --force --deep --sign - --identifier local.visi.pet "$APP" >/dev/null 2>&1 || true
fi

echo "4/4 Installing to /Applications/VisiPet.app..."
rm -rf /Applications/VisiPet.app
cp -R "$APP" /Applications/VisiPet.app
# Re-register bundle with LaunchServices so macOS System Settings & Spotlight always find VisiPet cleanly
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/VisiPet.app >/dev/null 2>&1 || true

echo "Done! Installed at /Applications/VisiPet.app"
