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

# Sign with a persistent Apple Development SHA-1 identity when unlocked in Keychain so macOS TCC
# remembers Accessibility & Screen Recording across rebuilds! Falls back cleanly to ad-hoc if none unlocked.
SIGNED_WITH=""
if [ -n "${VISIPET_CODESIGN_ID:-}" ]; then
  if codesign --force --deep --sign "$VISIPET_CODESIGN_ID" "$APP" >/dev/null 2>&1; then
    SIGNED_WITH="$VISIPET_CODESIGN_ID"
  fi
else
  while IFS= read -r sha; do
    [ -z "$sha" ] && continue
    if python3 -c "import subprocess, sys
try:
    r = subprocess.run(['codesign', '--force', '--deep', '--sign', sys.argv[1], sys.argv[2]], timeout=4, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    sys.exit(r.returncode)
except Exception:
    sys.exit(1)
" "$sha" "$APP"; then
      SIGNED_WITH="$sha"
      break
    fi
  done < <(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/{print $2}')
fi

if [ -n "$SIGNED_WITH" ]; then
  echo "Signed VisiPet.app persistently with Apple Development cert: ${SIGNED_WITH:0:10}..."
else
  echo "No unlocked Apple Development cert found; using deterministic ad-hoc identifier."
  codesign --force --deep --sign - --identifier local.visi.pet "$APP" >/dev/null 2>&1 || true
fi

echo "4/4 Installing to /Applications/VisiPet.app..."
rm -rf /Applications/VisiPet.app
cp -R "$APP" /Applications/VisiPet.app
# Re-register bundle with LaunchServices so macOS System Settings & Spotlight always find VisiPet cleanly
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/VisiPet.app >/dev/null 2>&1 || true

echo "Done! Installed at /Applications/VisiPet.app"
