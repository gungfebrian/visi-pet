# VisiPet `v4.3.0` — Native macOS Liquid Glass AI Companion & Personal Agent

A native macOS floating 3D AI companion and autonomous desktop agent built for **Apple Silicon**, combining [`visi-react`](https://github.com/joshkim456/visi) WebGL expressions, genuine macOS `NSGlassEffectView` Liquid Glass, multi-provider AI failover, offline M5 voice cloning & speech recognition, and a distraction-free 2-mode Timer HUD.

> **Current Version:** `v4.3.0` (`CFBundleVersion 430`) · See [CHANGELOG.md](./CHANGELOG.md) for the full release history.

---

## Highlights in `v4.3.0`

- **Live Codex CLI + Antigravity Models:** Automatic discovery of the ChatGPT/Codex CLI (`CodexCLI.app`) and live model + reasoning-effort syncing from `~/.codex/models_cache.json` (**GPT-6.3-Astra**, **GPT-6.2-Astra**, **GPT-6.2-Sol**, **GPT-6.1 Terra**, **GPT-6-Luna**, etc.) alongside all **Antigravity (`agy`)** models (`Helium`, `Neon`, `Carbon`, `Hydrogen`, `Claude Opus/Sonnet 5.5`, `Orchestrator`) and local **M5 MLX** / **Ollama**.
- **Offline Auto-Detect Speech Recognition (`Qwen3-ASR 0.6B 4-bit`):** Choose between **Apple Native STT (`0 MB` RAM)** or **Qwen3-ASR (`mlx-community/Qwen3-ASR-0.6B-4bit`, 100% offline, auto-detects Indonesian + English code-switching, auto-reaps to `0 MB` when idle)**.
- **4-Tab Liquid Glass UI (`Obvious · Important · Unimportant`):** Clean 2-button header (`Voice On/Off` + `Close`), predictable 4-tab dock (`Chat` · `Timer` · `Tasks` · `Studio`), and persistent collapsible accordions (`localStorage`) with zero overlap at `396×528px`.
- **Hands-Free Voice & Background Task Control:**
  - **1st press Voice hotkey** → starts listening with flicker-free live captions above Visi.
  - **2nd press Voice hotkey** → immediately sends (never retries); **3.2s silence** also auto-sends.
  - **Backtick (`` ` ``)** → cancels active voice listening globally without typing into other apps.
  - **`⌃⌥X` or `×` on floating pill** → immediately cancels any running background AI/shell task.
  - **Custom Shortcut Recorder + `↔ Swap`** in `Studio → System → Global Shortcuts`.
- **2-Mode Dynamic Island Timer:** General-purpose additive Timer (`+1m`, `+2m`, `+5m`, `+10m`, `+35m`, `+1h`, `-1m/-5m/-10m`, adjustable Break, live +/- adjustment while running). Sits cleanly to the **left of Visi** when perched/notched (slim progress bar when unhovered → expands on hover with countdown + Pause/Timer).
- **Multi-Display Window & Desktop Agent Control:** Exact `CGDisplayBounds` multi-monitor window placement (`"move Spotify here"`, `"move Spotify to main screen"`, `"display 2"`, monitor names, tile left/right/full), Spotify playback/playlists/volume, native `EventKit` Calendar, `CGEvent` Unicode typing (zero clipboard clobber + password-field guard), browser tab control, and 3-tier permissions (`Read Only` · `Plan First` · `Full Access`).
- **In-Place Persistent App Updater:** `macos/build-app.sh` updates `/Applications/VisiPet.app` **in-place** with persistent Apple Development code signing and removes duplicate repo bundles so macOS TCC permissions (`Accessibility`, `Screen Recording`, `Microphone`, `Speech`, `Calendar`) stay intact across updates.

---

## Default Global Shortcuts (Customizable & Swappable)

| Action | Default Shortcut | Notes |
|---|---|---|
| **Voice Command (Background)** | `⌥Space` *(or `⌥\`` / `Right ⌥ ×2` / Custom)* | 1st press listens, 2nd press sends immediately, never steals focus |
| **Cancel Active Voice** | `` ` `` *(backtick)* | Active only while listening; released immediately after |
| **Open / Toggle Chat Panel** | `⌥Tab` *(or Custom / Swap)* | Opens/closes the `396×528` Liquid Glass panel |
| **Stop Running Background Task** | `⌃⌥X` | Kills active AI CLI / HTTP / shell tasks from anywhere |
| **Mute / Unmute Voice** | `⌃⌥S` | Instant `0 MB` TTS sleep; voice commands `"mute"` / `"unmute"` also work |
| **Open Timer** | `⌃⌥F` | Jumps straight to Timer, Quick To-Do & Weekly Goals |

---

## Zero-Waste Resource Discipline (Apple Silicon M5)

- **Idle footprint:** `~105–145 MB` app RAM, **`0 MB` idle workers** (`agy`, `mlx_lm`, `local_tts_worker.py`, `Ollama` all auto-reap on idle or when switched off).
- **Voice OFF:** `0 MB` Python TTS/STT RAM and `0 Hz` CoreAudio HAL IOProc.
- **Fast M5 Voice Cloning (TTS):** Kyutai **Pocket-TTS 100M** (~395ms warm), **Chatterbox-Turbo 8-bit 350M**, **Piper ID ONNX** (~65ms), **OmniVoice MLX**, and **Apple Native** (`0 MB`).

---

## Build & Update In-Place

Requires macOS 14+ (Apple Silicon), Node.js, and Xcode Command Line Tools (`swiftc`).

```bash
npm install

# Web playground (browser)
npm run dev

# Build & update /Applications/VisiPet.app IN-PLACE (preserves macOS permissions)
npm run build:pet
open /Applications/VisiPet.app
```

### Local HTTP Agent API (`127.0.0.1:4789`)
- `GET /status` — live pet FPS, window state, and 5 macOS permission flags.
- `GET /metrics` — live VisiPet RAM/CPU, Mac unified memory, and worker processes.
- `GET /models` — live Antigravity (`agy`) and Codex (`models_cache.json`) model lists.
- `POST /visi` — drive companion activity, emotion, or crown pill directly.

## Credits
- 3D procedural expressive avatar powered by [`joshkim456/visi`](https://github.com/joshkim456/visi) (`visi-react`, MIT License).
