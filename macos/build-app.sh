#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:$PATH"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="/Applications/VisiPet.app"
if [[ "${1:-}" == "--preview" ]]; then
  APP="$ROOT/dist-macos/VisiPet.app"
elif [[ $# -ne 0 ]]; then
  echo "Usage: build-app.sh [--preview]" >&2
  exit 2
fi
STAGE="$(mktemp -d /tmp/visipet-build.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

# Never leave a duplicate VisiPet.app inside the repo folder (prevents macOS TCC picking the wrong bundle!)
if [[ "${1:-}" != "--preview" && -d "$ROOT/VisiPet.app" ]]; then
  echo "Removing duplicate repo copy: $ROOT/VisiPet.app"
  rm -rf "$ROOT/VisiPet.app"
fi

echo "1/4 Building VisiPet v7.0.0 web bundle..."
cd "$ROOT"
"$ROOT/node_modules/.bin/tsc" --noEmit
"$ROOT/node_modules/.bin/vite" build --config vite.pet.config.ts

echo "2/4 Compiling native Swift macOS host..."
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
  "$ROOT/macos/McpHub.swift" \
  "$ROOT/macos/LiveContextEngine.swift" \
  "$ROOT/macos/UsageBridge.swift" \
  "$ROOT/macos/SystemMetricsBridge.swift" \
  "$ROOT/macos/CalendarEngine.swift" \
  "$ROOT/macos/AgentControlEngine.swift" \
  "$ROOT/macos/SCStreamBuffer.swift" \
  "$ROOT/macos/SkydiveOverlay.swift" \
  "$ROOT/macos/LocalPilot.swift" \
  "$ROOT/macos/StudyEngine.swift" \
  "$ROOT/macos/VoiceCommandRouter.swift" \
  "$ROOT/macos/VisiPet.swift" \
  -o "$STAGE/VisiPet"

echo "3/4 Packaging $APP..."
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"
cp "$ROOT/macos/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/macos/AppIcon.icns" ]; then
  cp "$ROOT/macos/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
rsync -a --delete "$ROOT/dist-pet/" "$APP/Contents/Resources/web/"
cp "$ROOT/voice/local_tts_worker.py" "$APP/Contents/Resources/local_tts_worker.py"
# Replace binary atomically inside existing bundle
mv -f "$STAGE/VisiPet" "$APP/Contents/MacOS/VisiPet"
chmod +x "$APP/Contents/MacOS/VisiPet"

if [[ "${1:-}" == "--preview" ]]; then
  codesign --force --sign - --identifier local.visi.pet "$APP"
  codesign --verify --strict "$APP"
  echo "4/4 Verified preview at $APP. No installation or launch."
  exit 0
fi

# Sign in-place with a persistent Apple Development SHA-1 identity so macOS TCC keeps Accessibility & Screen Recording across updates!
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
  echo "4/4 Signed $APP in-place with persistent Apple Development cert: ${SIGNED_WITH:0:10}..."
else
  echo "4/4 No unlocked Apple Development cert found; using deterministic ad-hoc identifier."
  codesign --force --deep --sign - --identifier local.visi.pet "$APP" >/dev/null 2>&1 || true
fi

# Refresh LaunchServices & Finder/Spotlight icon cache for the single canonical /Applications/VisiPet.app
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true

echo "Done! Updated in-place at $APP"
