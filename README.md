# VisiPet `v7.0.0` — Native macOS Liquid Glass AI Companion & Live Co-Pilot

A production-ready native macOS floating 3D AI companion and real-time computer-use co-pilot for **Apple Silicon M5**, combining [`visi-react`](https://github.com/joshkim456/visi) WebGL expressions, genuine `NSGlassEffectView` Liquid Glass, an off-`@MainActor` **Freefall/DeskDive-grade Live Co-Pilot** (`Drive` · `Guide` · `Ghost`), dynamic animated vector & SF Symbol icons (zero emoji clutter, zero `[1..N]` debug boxes on screen), a unified **Cloud LLM vs On-Device** brain, customizable **Live TTS**, and an instant **Connectors & Shortcuts Hub** (`Notion`, `Calendar`, `WhatsApp`, `Safari`, and **MCPs**).

> **Current Version:** `v7.0.0` (`CFBundleVersion 700`) · See [CHANGELOG.md](./CHANGELOG.md) for the full release history.

---

## Real-Time Skydive Live Mode (`v6.0.0` — Zero API Key Needed)

Click the floating **`[🪂]`** button on Visi's shoulder, press **`⌃⌥D`**, or click **`[Skydive]`** in **Chat** to enter **Always-Listening Hands-Free Skydive Mode**:
- **Speak continuously without pressing hotkeys:** Adaptive semantic End-of-Turn commits commands in **`430–650 ms`** (instead of `3.2 s`), pre-focuses apps while you speak, and lets you **barge-in / redirect mid-action** (*"eh bukan itu, klik nomor 2"*, *"stop"*).
- **3 Execution Modes** (switchable live on the Notch-safe top control bar without stealing window focus):
  - **Drive:** Full autonomous cursor, `CGEvent` Unicode typing, `doubleClick`, `rightClick`, `drag`, and batched Action Chunks (`1–4` steps/turn).
  - **Guide (Co-Pilot):** Draws animated directional coach arrows & pulsing target rings without touching your cursor — auto-advances as *you* click.
  - **Ghost AX:** Non-hijacking background `kAXPressAction` clicks so you keep control of your mouse.
- **4-Plane Zero-SPOF Cortex:** Instant `<25 ms` fuzzy router (`"buka youtube di safaari"`, `"tampilkan angka"` → `"klik 7"`) → Pre-warmed `Antigravity` (`gemini-helium-low`) / optional `Gemini Flash` → `.safetensors`-verified M5 MLX → Apple `FoundationModels` 3B floor.

| Tier | Resource Footprint | Engine & Screen Reading | Speed & Autonomy |
| --- | --- | --- | --- |
| **Eco** | `~0 MB` extra RAM | Lazy Apple 3B, AX-only (160 nodes), releases warm sessions & MLX | Up to 4 steps, strict confirmation on all non-safe actions |
| **Balanced** *(default)* | Low RAM | Prewarmed Apple Intelligence, AX (320 nodes) + fast Vision OCR click fallback | Event-driven window wait (`40ms` poll), up to 6 steps, respects `Full Access` with destructive-action guard |
| **Turbo** | M5 24 GB | Local M5 MLX brain priority (fallback to prewarmed Apple), AX (480 nodes) + accurate Vision OCR coordinate click | `30ms` event-driven wait, `80ms` settle, up to 10 steps, Skydive-style mouse-jolt emergency abort |

Open **Chat → Local**. The green indicator means typed messages and voice commands use the on-device route. Turn Local off to return to your configured chat provider. The switch is saved across launches. Existing integrations outside Local chat have their own settings.

| Try | Result |
| --- | --- |
| `Buka Finder lalu baca layar` | Opens Finder and lists readable labels in its focused window. |
| `Ringkas layar` | Asks Apple's on-device model to summarize the window text. |
| `Ringkas layar OCR` | Uses ScreenCaptureKit and Vision to read one matching window in memory. |
| `Klik Search lalu ketik laporan` | Looks for Search, then asks before inserting text in a supported focused field. |
| `Klik tombol untuk berbagi` | Asks the model to select from available controls and shows the proposed target for approval. |

- Use up to six explicit steps joined by `lalu`, `kemudian`, or `then`. Only the command parser creates actions. The model can choose a control from a bounded list. It cannot run scripts. Local tasks have no cloud fallback.
- Accessibility is needed for window inspection, clicks and text insertion. Explicit OCR also needs Screen Recording. The target is the frontmost app or the last active external app while VisiPet has focus. Apps with custom canvases or limited accessibility support may expose few usable controls. OCR reads text and does not enable coordinate clicking.
- A short list of exactly named navigation buttons runs automatically. Other clicks and text insertion require confirmation within 45 seconds. An ambiguous or changed target stops execution. Use Stop or **⌃⌥X** to cancel pending steps. Completed steps cannot be undone this way.
- Apple Intelligence must be available on macOS 26+ for model answers and semantic selection. Direct commands work without the model. Local voice prefers cached Qwen3-ASR via the existing voice-lab Python environment, otherwise it requires an on-device Apple Speech locale. The voice worker uses cached assets only.
- The app restores the avatar, size, pinned position, panel tabs, preferences and current text conversation. Dragging pins the avatar. Chat history uses local WebKit storage in plain text, up to 80 messages, 32,000 characters per message and 256,000 total. **New Chat** clears this conversation. Local messages are excluded from regular provider context. Window-derived replies, screenshots, approvals and running jobs are excluded from saved chat. Previous builds cannot restore choices they never saved.

### Build without installing

Run `npm run build:preview` to typecheck, compile and verify the ad-hoc signed bundle at `dist-macos/VisiPet.app`. This leaves the installed app and the running session alone. Both builds use the same port and bundle identifier, so run only one at a time. The normal `build:pet` command below replaces the installed app.

Run `bash tests/run.sh` with a current Swift SDK and Node 24+ for persistence, command parsing, policy and cancellation tests. Add `--model` for an optional on-device smoke test or `--leaks` to inspect the isolated Swift test process. These checks do not cover the full app, WebKit GPU process or physical microphone.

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

## Resource management

Stationary hover checks use a 12 Hz timer. Active motion uses 60 Hz. Snooze and display sleep suspend motion and window tracking. Eco mode limits rendering to 30 fps even during boosts. Voice capture has a 45-second deadline. Actual memory usage depends on WebKit, model selection and the current workload.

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
