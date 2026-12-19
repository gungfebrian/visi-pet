# VisiPet — Native macOS Liquid Glass AI Companion

A native macOS floating desktop companion built on [`visi-react`](https://github.com/joshkim456/visi) (WebGL procedural expressive avatar) and Swift/AppKit (`NSPanel` + `NSGlassEffectView` Liquid Glass).

## Features

- **Dual-Panel Native macOS Architecture**:
  - **PetPanel**: Tight, borderless, 100% transparent WebGL avatar panel that never steals keyboard focus.
  - **GlassPanel**: Genuine macOS `NSGlassEffectView` (macOS 26+ with `NSVisualEffectView` fallback) layered with a 4-layer specular Liquid Glass UI (`Chat`, `Look`, `Life`, `Usage`, and `Settings`). Auto-hides cleanly when switching to another app.
- **Multi-Brain AI Support**:
  - **Account-Login CLIs (Zero API Key)**: OpenAI / ChatGPT (`codex`), Google Gemini (`gemini`), and Anthropic Claude (`claude`).
  - **Direct APIs**: OpenAI, Google Gemini, Anthropic, Ollama local, and Offline Pet mode — all wired to `visi-react` PAD emotional expressions and gestures, with optional screen-aware Vision.
  - **Antigravity Lifecycle Hooks**: Syncs live agent states (`thinking`, `working` ball morph, `error`, `done`) via `~/.gemini/config/hooks.json`.
- **Two-Way Voice & Real-Time RMS Lip-Sync**:
  - Unified playback-only `AVAudioEngine` + `Accelerate.vDSP_rmsqv` 25Hz RMS level piped straight into `visi.voice(level)`.
  - Supports **Piper Neural (Indonesian)**, **OmniVoice MLX** (with emotion `instruct`), **Apple Native (`say`)**, and **OpenAI Neural TTS (`gpt-4o-mini-tts`)**, plus native macOS `SFSpeechRecognizer` voice input.
- **Alive & Spatial Behaviors**:
  - **4 Gaze Modes**: `Page` (focuses calmly on the active window, ignores cursor), `Cursor` (global mouse follow), `Wander`, and `Still`.
  - **3 Position Modes**: `Pin`, `Perch` (auto-compacts to `112px` and sits cleanly above non-maximized windows or tucks neatly into the bottom-right corner when maximized), and `Roam`.
  - **X-Ray Proximity Fade**, **App-Context Adaptation**, **Meeting Auto-Stealth**, **25m Focus Timer**, **Global Shortcut (`⌃⌥V`)**, and **Open at Login** (`LaunchAgent`).
- **Local Check Usage**:
  - Read-only local usage dashboard for Codex (`5-hour` & `weekly` limits + reset timers), Antigravity sessions, and Claude Code history.
- **Performance Governor**:
  - Smooth `60 FPS` active → `30 FPS` calm idle → `0 FPS` paused on sleep/snooze, with `Eco 1x` / `Balanced` / `Sharp 60` quality tiers.

## Build & Run

Requires macOS 14+ (Apple Silicon), Node.js, and Xcode Command Line Tools (`swiftc`).

```bash
npm install

# Web playground (browser)
npm run dev

# Build & install standalone macOS app (/Applications/VisiPet.app)
npm run build:pet
open /Applications/VisiPet.app
```

### Optional Local Neural Voice (Piper / OmniVoice MLX)
Set `VISIPET_VOICE_LAB` to a directory containing `.venv/bin/python` and `.assets/` (defaults to `~/Documents/CodingProject/TugasAkhirKIOSK/voice-lab`).

### Local HTTP Agent API (`127.0.0.1:4789`)
```bash
curl -X POST http://127.0.0.1:4789/visi \
  -H 'Content-Type: application/json' \
  -d '{"activity":"working","feeling":"curious","pill":"Building..."}'
```

## Credits
- Powered by [`joshkim456/visi`](https://github.com/joshkim456/visi) (`visi-react`, MIT License).
