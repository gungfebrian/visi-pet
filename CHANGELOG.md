# Changelog — VisiPet

All notable releases and engineering updates for **VisiPet** (`gungfebrian/visi-pet`).

---

## `v5.0.0` — 2026-12-22
### Added
- **Local Skydive Engine (Hybrid 2-Speed + Live On-Screen HUD):**
  - Added [SkydiveOverlay.swift](./macos/SkydiveOverlay.swift): 100% click-through transparent `NSPanel` overlay that highlights targeted AX/OCR bounding boxes, flashes Set-of-Mark (`[1]..[N]`) indices, renders click ripples, displays a top-center live status pill, and arms global **Esc ×2** emergency abort (0% CPU when idle).
  - Upgraded [LocalPilot.swift](./macos/LocalPilot.swift) with **AX Geometry + Set-of-Mark Vision OCR Fusion**, `CGEvent` click fallback for web/Electron/canvas elements, safe keyboard shortcuts (`tekan cmd+f`, `enter`, `tab`, `cmd+l`, blocking destructive `cmd+q`/`cmd+w`), and **System-2 Autonomous Goal Loop** (`skydive: <goal>` / `auto: <goal>`).
  - Added persistent **Skydive HUD** toggle (`HUD` chip in Chat Local bar and `Studio → AI → Local Agent Resources`).

## `v4.5.0` — 2026-12-21
### Added
- **Flexible Local Resource Tiers (`Eco` / `Balanced` / `Turbo`):** Accessible segmented picker in Chat (when Local is active) and detailed profile cards in `Studio → AI → Local Agent Resources` so you can scale resources down (`Eco`: ~0 MB extra RAM, 160 AX nodes, strict approvals, releases prewarmed sessions & idle MLX) or up (`Balanced`: prewarmed Apple Intelligence + fast Vision OCR click fallback; `Turbo`: MLX local brain priority + accurate Vision OCR coordinate clicking + up to 10 steps + Skydive-style mouse-jolt abort).
- **Skydive-Inspired Speedups & Actions:** Replaced fixed `550ms` app-open sleeps with `30–90ms` event-driven polling, shortened post-click settle times (`80–240ms`), added Vision OCR bounding-box `CGEvent` clicking for web/Electron/canvas UIs, added `scroll`/`gulir` commands, and added a destructive-action safety guard so `Full Access` flows smoothly while still protecting destructive verbs (`Delete`, `Hapus`, `Send`, `Kirim`, `Pay`, `Beli`, `Quit`, etc.).

## `v4.4.0` — 2026-12-21

- Added Local chat, on-demand window reading, explicit single-window OCR, on-device control selection, approval and Stop.
- Restored explicit avatar choices, pinned position, panel state and bounded text history. Removed startup overrides of saved provider, permission mode, shortcuts and fade preferences.
- Reduced idle timer wakeups and repeated WebGL rebuilds. Suspended hidden panel polling, bounded microphone sessions and localhost requests, released inactive voice models and invalidated superseded MLX launches.
- Added `npm run build:preview` and isolated checks in `tests/`.

## `v4.3.1` — 2026-12-20
### Added
- **Multi-Engine OSS Speech Recognition & Native Liquid Glass App Icon (`45c47cf`):** Added `Whisper Large-v3-Turbo Q4` (MLX) alongside `Qwen3-ASR 0.6B 4-bit` and `Apple Native STT` in `Studio → Voice`, plus a full-resolution Liquid Glass `AppIcon.icns` for Spotlight, Finder, and System Settings.
- **3-Tier Zero-SPOF STT Fallback Chain:** Offline MLX STT (`Qwen3-ASR` ↔ `Whisper Turbo`) automatically escalates on error or 18s timeout to the alternate local model, then transcribes the exact saved WAV using native macOS `SFSpeechURLRecognitionRequest` so spoken commands are never lost.
- **Zero-Waste Memory & Orphan Hardening:**
  - Strict **64 MB MLX Metal cache cap** (`mx.set_cache_limit`) + post-turn `mx.clear_cache()` after every STT/TTS call.
  - **Zero-Orphan Watchdog** in `local_tts_worker.py` (self-terminates if parent exits) + on-demand `unload_stt` / `unload_tts` RPCs when toggling back to Apple native engines.
  - **Tightened Idle Reapers** (local STT/TTS `120s`, `mlx_lm` `180s`, `agy` `300s`) + **macOS kernel `DispatchSource` Memory-Pressure Reaper** (auto-unloads idle workers in `15s` under RAM warning/critical).
  - Eliminated data races in STT fallback delivery (`NSLock`) and 64 KB pipe-buffer deadlocks in CLI runners (`codex`/`gemini`/`claude`/`agy` MCP).

---

## `v4.3.0` — 2026-12-20
### Added
- **Live Codex CLI + Model Discovery (`gpt-6.3-astra` & family):** Auto-detects ChatGPT's bundled `CodexCLI.app` binary and reads live models + reasoning efforts (`Low` / `Med` / `High` / `XHigh`) directly from `~/.codex/models_cache.json` (**Astra 6.3**, **Astra 6.2**, **Sol 6.2**, **Terra 6.1**, **Sol 6.1**, **Luna 6**, **Luna 5.6**), with full agent JSON action support.
- **Offline Auto-Detect STT (`Qwen3-ASR 0.6B 4-bit` MLX):** Optional 100% on-device speech recognition in `Studio → Voice` that automatically handles Indonesian + English code-switching (`~320ms` inference on M5, `0 MB` RAM when idle), selectable alongside **Apple Native STT (`0 MB`)**.
- **Custom Shortcut Recorder & 1-Click `↔ Swap`:** Record any safe Mac shortcut for Voice Command or Open Chat, or swap them in 1 click inside `Studio → System → Global Shortcuts`.
- **Background Task Cancellation:** Cancel running background tasks anytime via the floating `×` button above Visi, global shortcut `⌃⌥X`, Menu Bar item, or per-task `Cancel` / `Stop All` buttons in `Tasks` (terminates active shell, CLI, and HTTP processes).
- **2-Mode Dynamic Island Timer (Side-Left when Perched):** General-purpose additive Timer (`+1m`, `+2m`, `+5m`, `+10m`, `+35m`, `+1h`, `-1m/-5m/-10m`, adjustable Break, live `+/-` adjustment). Sits neatly to the left of Visi when perched/notched (ambient progress bar unhovered → expands on hover with countdown + Pause/Timer).

### Fixed
- **In-Place App Updates (Zero Permission Reset):** `macos/build-app.sh` now updates `/Applications/VisiPet.app` in-place with persistent Apple Development signing and removes duplicate repo bundles so macOS TCC preserves Accessibility & Screen Recording across updates.
- **Multi-Display Window Control (`Spotify`, Chrome, etc.):** Exact `CGDisplayBounds` coordinate mapping across mixed-resolution monitors (including negative X/Y secondary displays), `"ke sini" / "here"` cursor-screen targeting, monitor name matching, unminimize support, and `NSAppleEventsUsageDescription` in `Info.plist`.
- **Desktop Media & Typing Audit:** Fixed broken AppleScript `min()`/`max()` volume controls, added polite-prefix parsing (`"tolong..."`, `"please..."`), and improved `CGEvent` Unicode chunk pacing for Electron/web apps.
- **Voice Hotkey & Live Captions:** 2nd press of the Voice hotkey always sends immediately (never retries), backtick (`` ` ``) cancels listening globally without leaking keystrokes, fixed 60ms caption flicker on the above-Visi pill, and raised VAD noise floor so 3.2s auto-send triggers reliably.
- **Hover Darkening Bug:** Disabled `proximityFade` X-Ray dimming by default and synced OS-level hover state directly from Swift hit-testing.

---

## `v4.2.0` — 2026-12-20
- **4-Tab Liquid Glass UX Redesign (`6e5af6b`):** Slim 2-button header (`Voice` + `Close`), unified 4-tab dock (`Chat` · `Timer` · `Tasks` · `Studio`), and persistent collapsible accordions (`Obvious · Important · Unimportant`), visually audited for zero overlap/clipping at `396×528px`.
- **Background Hands-Free Voice (`cf564ad`):** Decoupled Voice Command from opening Chat so Visi listens, acts, speaks, and logs into the active thread silently until `+ New Chat`.
- **Task Activity Pad & Singularity Portal FX (`e6426f1`, `c99a918`):** Real-time dashboard of Visi, Mac action, and Antigravity hook jobs plus black-hole/white-hole warp teleport animation.
- **Native macOS Calendar & Fast M5 Voice Cloning (`d43cc98`, `04ae6c4`):** `EventKit` Calendar integration, utterance-reset-proof STT accumulator, Kyutai Pocket-TTS 100M, and Chatterbox-Turbo 8-bit 350M Rocky voice cloning.

---

## `v4.1.0` — 2026-12-19
- **Super Agent Architecture:** 3-tier AI harness (`Read Only` · `Plan First` · `Full Access`), multi-provider failover (`Antigravity` → `Codex` / `M5 MLX` → `Offline`), saved account switcher, rich Chat cards (Maps, YouTube, Photos, Code), Focus Studio, and zero-waste worker idle reapers.

## `v4.0.0` — 2026-12-19
- **Native macOS Liquid Glass Dual-Panel App:** `PetPanel` (WebGL 3D `visi-react`) + `GlassPanel` (`NSGlassEffectView`), Piper Indonesian neural + OmniVoice MLX lip-sync, 4 Gaze Modes, Notch/Perch/Pin/Roam positioning, and local AI Usage + GitHub cadence tracker.
