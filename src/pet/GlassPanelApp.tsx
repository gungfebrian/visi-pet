import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  ACTIVITY_NAMES,
  BODY_NAMES,
  FEELING_NAMES,
  FIGURE_NAMES,
  HEAD_NAMES,
  type AccentName,
  type BodyName,
  type HeadName,
  type Pad,
} from "visi-react";
import {
  DEFAULT_MODELS,
  FALLBACK_ANTIGRAVITY_MODELS,
  FALLBACK_CODEX_MODELS,
  OPENAI_VOICES,
  PROVIDER_MODEL_PRESETS,
  ROLE_META,
  formatShortModelBadge,
  instructForExpression,
  invokeHost,
  loadSettings,
  normalizeFamilyName,
  postHost,
  runBrainTurn,
  saveSettings,
  type AgentMode,
  type AppSettings,
  type ChatHotkeyPreset,
  type ChatMessage,
  type ExpressionCommand,
  type HarnessPermissionMode,
  type ModelOption,
  type PendingApproval,
  type PermissionKind,
  type Provider,
  type ResolvedRole,
  type SttEngineType,
  type VoiceEngineType,
  type VoiceHotkeyPreset,
} from "./llm";
import { RichChatBubble } from "./RichChatBubble";
import {
  DEFAULT_STUDY_SNAPSHOT,
  FocusStudio,
  formatClock,
  type StudySnapshot,
} from "./FocusStudio";
import {
  loadCustomPersonas,
  personaSupportsLang,
  resolveAppleVoiceForLang,
  resolvePersona,
  saveCustomPersonas,
  shapeSpokenDelivery,
  type VoiceLang,
  type VoicePersona,
} from "./personas";
import { VoicePersonaDrawer } from "./VoicePersonaDrawer";

import { loadChat, loadPanel, saveChat, savePanel, type Tab, type StudioSub, type PilotTier, type SkydiveMode } from "./persistence";

const SKYDIVE_MODES: {
  id: SkydiveMode;
  label: string;
  short: string;
  desc: string;
}[] = [
  {
    id: "drive",
    label: "Drive",
    short: "Auto cursor & keyboard",
    desc: "Auto cursor & keyboard — jalankan klik, ketik & navigasi penuh.",
  },
  {
    id: "guide",
    label: "Guide",
    short: "Visual co-pilot",
    desc: "Co-pilot visual coach — menunjuk tombol, lanjut saat kamu klik.",
  },
  {
    id: "ghost",
    label: "Ghost",
    short: "Background AX",
    desc: "Background AX tanpa curi mouse — kerja senyap di balik layar.",
  },
];

const SKYDIVE_EXAMPLES = [
  "Buka YouTube di Safari",
  "Tampilkan angka",
  "Geser jendela ke kiri",
];

const PILOT_TIERS: {
  id: PilotTier;
  label: string;
  short: string;
  ram: string;
  desc: string;
}[] = [
  {
    id: "eco",
    label: "Eco",
    short: "0 MB · Hemat",
    ram: "~0 MB",
    desc: "Apple 3B hemat daya, AX scan ringan (160 node), konfirmasi ketat.",
  },
  {
    id: "balanced",
    label: "Balanced",
    short: "Cepat · AX+OCR",
    ram: "Rendah",
    desc: "Apple prewarmed, wait event-driven, fallback klik Vision OCR cepat.",
  },
  {
    id: "turbo",
    label: "Turbo",
    short: "Skydive · MLX/Vision",
    ram: "M5 24GB",
    desc: "Prioritas MLX lokal + Vision OCR akurat, 10 langkah, stop saat mouse digeser.",
  },
];

const ACCORDION_KEY = "visipet_studio_accordions_v1";

function loadAccordionMap(): Record<string, boolean> {
  try {
    const raw = localStorage.getItem(ACCORDION_KEY);
    if (raw) return JSON.parse(raw);
  } catch {
    // ignore
  }
  return {};
}

function saveAccordionMap(map: Record<string, boolean>) {
  try {
    localStorage.setItem(ACCORDION_KEY, JSON.stringify(map));
  } catch {
    // ignore
  }
}

type TaskEntry = {
  id: string;
  title: string;
  detail?: string;
  source: "visi" | "antigravity" | "action";
  status: "running" | "waiting" | "done" | "cancelled" | "error";
  startedAt: number;
  finishedAt?: number;
};

type PetSnapshot = {
  head: HeadName;
  body: BodyName;
  activity: string;
  form: "figure" | "ball";
  spikiness: number;
  fps: number;
  sleeping: boolean;
  framing: "bust" | "face";
  petSize: number;
};

type SystemInfo = {
  clis: { antigravity: boolean; codex: boolean; gemini: boolean; claude: boolean };
  localVoices: { piper: boolean; omnivoice: boolean; pocket?: boolean; turbo?: boolean; qwen3Asr?: boolean; whisperTurbo?: boolean };
  hooksInstalled: boolean;
  launchAtLogin: boolean;
  liquidGlass: boolean;
  agyWarm?: boolean;
  agyAccount?: string;
  savedAccounts?: Record<string, string[]>;
  mcps?: { name: string; type: string; status: string }[];
  mlxInstalled?: boolean;
  mlxModels?: string[];
  permissions?: { microphone: boolean; speech: boolean; screen: boolean; accessibility?: boolean; calendar?: boolean };
  voices: { id: string; name: string; lang: string }[];
};

type UsageSnapshot = {
  codex?: {
    available?: boolean;
    plan?: string;
    primaryPct?: number;
    primaryResetAt?: number;
    secondaryPct?: number;
    secondaryResetAt?: number;
    lastSessionTokens?: number;
    sessionsToday?: number;
    sessions7d?: number;
  };
  antigravity?: {
    today?: number;
    week?: number;
    total?: number;
    hooksActive?: boolean;
    cliConnected?: boolean;
    account?: string;
    gemini5hRemaining?: number;
    gemini5hResetAt?: number;
    geminiWeekRemaining?: number;
    geminiWeekResetAt?: number;
    partner5hRemaining?: number;
    partnerWeekRemaining?: number;
  };
  claude?: {
    available?: boolean;
    today?: number;
    week?: number;
  };
  github?: {
    available?: boolean;
    username?: string;
    todayCommits?: number;
    weekCommits?: number;
    streakDays?: number;
    totalYear?: number;
    last14?: { date: string; count: number }[];
  };
};

type SystemMetrics = {
  appRamMB: number;
  appCpuPct: number;
  agyRunning: boolean;
  agyRamMB: number;
  ttsRunning: boolean;
  ttsRamMB: number;
  mlxRunning?: boolean;
  mlxRamMB?: number;
  ollamaRunning: boolean;
  ollamaRamMB: number;
  macUsedGB: number;
  macTotalGB: number;
  macMemPct: number;
};

type OllamaStatus = {
  installed: boolean;
  running: boolean;
  models: string[];
  baseUrl: string;
};

type MlxStatus = {
  installed: boolean;
  running: boolean;
  starting?: boolean;
  activeModel: string;
  models: string[];
  baseUrl: string;
};

const TIER_ORDER = ["Low", "Medium", "High", "XHigh", "Neon", "Carbon", "Fast", "Balanced", "Smart"];

function sortTiers(items: ModelOption[]): ModelOption[] {
  return [...items].sort((a, b) => {
    const ia = TIER_ORDER.indexOf(a.tier);
    const ib = TIER_ORDER.indexOf(b.tier);
    if (ia !== -1 && ib !== -1) return ia - ib;
    if (ia !== -1) return -1;
    if (ib !== -1) return 1;
    return a.tier.localeCompare(b.tier);
  });
}

function groupAgyModels(models: ModelOption[]): { family: string; items: ModelOption[] }[] {
  const familyOrder = ["Helium", "Neon", "Carbon", "Hydrogen", "Claude Opus", "Claude Sonnet", "Orchestrator"];
  const map = new Map<string, ModelOption[]>();
  for (const m of models) {
    const fam = normalizeFamilyName(m.family);
    const list = map.get(fam) ?? [];
    list.push({ ...m, family: fam });
    map.set(fam, list);
  }
  return Array.from(map.entries())
    .sort(([a], [b]) => {
      const ia = familyOrder.indexOf(a);
      const ib = familyOrder.indexOf(b);
      if (ia !== -1 && ib !== -1) return ia - ib;
      if (ia !== -1) return -1;
      if (ib !== -1) return 1;
      return a.localeCompare(b);
    })
    .map(([family, items]) => ({ family, items: sortTiers(items) }));
}

function groupCodexModels(models: ModelOption[]): { family: string; items: ModelOption[] }[] {
  const map = new Map<string, ModelOption[]>();
  for (const m of models) {
    const fam = m.family.trim();
    const list = map.get(fam) ?? [];
    list.push(m);
    map.set(fam, list);
  }
  // Preserve live order from ~/.codex/models_cache.json (newest GPT-6.3-Astra first!)
  return Array.from(map.entries()).map(([family, items]) => ({ family, items: sortTiers(items) }));
}

type GlassWindow = Window & {
  __glassEvent?: (ev: Record<string, unknown>) => void;
};

const VOICE_HOTKEY_OPTIONS: { id: VoiceHotkeyPreset; label: string; hint: string }[] = [
  { id: "opt_grave", label: "⌥`", hint: "Safest left-hand chord · zero Raycast/macOS conflict!" },
  { id: "right_opt_double", label: "Right ⌥ ×2", hint: "Double-tap Right Option · zero conflict anywhere!" },
  { id: "ctrl_space", label: "⌃Space", hint: "Left-hand chord · zero Raycast conflict" },
  { id: "opt_space", label: "⌥Space", hint: "One-hand thumb + index (check Raycast if used)" },
  { id: "ctrl_opt_space", label: "⌃⌥Space", hint: "Classic 3-key chord" },
  { id: "fn_space", label: "Fn+Space", hint: "Needs Accessibility" },
];

const CHAT_HOTKEY_OPTIONS: { id: ChatHotkeyPreset; label: string; hint: string }[] = [
  { id: "opt_tab", label: "⌥Tab", hint: "Left hand · zero conflict with ⌘Tab & Raycast!" },
  { id: "opt_grave", label: "⌥`", hint: "Left hand · ultra fast & safe" },
  { id: "ctrl_opt_v", label: "⌃⌥V", hint: "Classic Visi" },
  { id: "ctrl_opt_tab", label: "⌃⌥Tab", hint: "3-key chord" },
  { id: "opt_shift_space", label: "⌥⇧Space", hint: "Quick open" },
  { id: "fn_tab", label: "Fn+Tab", hint: "Needs Accessibility" },
];

const MAC_KEYCODE_MAP: Record<string, { code: number; label: string }> = {
  KeyA: { code: 0, label: "A" }, KeyS: { code: 1, label: "S" }, KeyD: { code: 2, label: "D" },
  KeyF: { code: 3, label: "F" }, KeyH: { code: 4, label: "H" }, KeyG: { code: 5, label: "G" },
  KeyZ: { code: 6, label: "Z" }, KeyX: { code: 7, label: "X" }, KeyC: { code: 8, label: "C" },
  KeyV: { code: 9, label: "V" }, KeyB: { code: 11, label: "B" }, KeyQ: { code: 12, label: "Q" },
  KeyW: { code: 13, label: "W" }, KeyE: { code: 14, label: "E" }, KeyR: { code: 15, label: "R" },
  KeyY: { code: 16, label: "Y" }, KeyT: { code: 17, label: "T" },
  Digit1: { code: 18, label: "1" }, Digit2: { code: 19, label: "2" }, Digit3: { code: 20, label: "3" },
  Digit4: { code: 21, label: "4" }, Digit6: { code: 22, label: "6" }, Digit5: { code: 23, label: "5" },
  Equal: { code: 24, label: "=" }, Digit9: { code: 25, label: "9" }, Digit7: { code: 26, label: "7" },
  Minus: { code: 27, label: "-" }, Digit8: { code: 28, label: "8" }, Digit0: { code: 29, label: "0" },
  BracketRight: { code: 30, label: "]" }, KeyO: { code: 31, label: "O" }, KeyU: { code: 32, label: "U" },
  BracketLeft: { code: 33, label: "[" }, KeyI: { code: 34, label: "I" }, KeyP: { code: 35, label: "P" },
  KeyL: { code: 37, label: "L" }, KeyJ: { code: 38, label: "J" }, Quote: { code: 39, label: "'" },
  KeyK: { code: 40, label: "K" }, Semicolon: { code: 41, label: ";" }, Backslash: { code: 42, label: "\\" },
  Comma: { code: 43, label: "," }, Slash: { code: 44, label: "/" }, KeyN: { code: 45, label: "N" },
  KeyM: { code: 46, label: "M" }, Period: { code: 47, label: "." },
  Tab: { code: 48, label: "Tab" }, Space: { code: 49, label: "Space" }, Backquote: { code: 50, label: "`" },
  F1: { code: 122, label: "F1" }, F2: { code: 120, label: "F2" }, F3: { code: 99, label: "F3" },
  F4: { code: 118, label: "F4" }, F5: { code: 96, label: "F5" }, F6: { code: 97, label: "F6" },
  F7: { code: 98, label: "F7" }, F8: { code: 100, label: "F8" }, F9: { code: 101, label: "F9" },
  F10: { code: 109, label: "F10" }, F11: { code: 103, label: "F11" }, F12: { code: 111, label: "F12" },
};

function formatHotkeyLabel(preset: string): string {
  if (preset.startsWith("custom:")) {
    const parts = preset.split(":");
    return parts.slice(3).join(":") || "Custom";
  }
  const all = [...VOICE_HOTKEY_OPTIONS, ...CHAT_HOTKEY_OPTIONS];
  const hit = all.find((x) => x.id === preset);
  if (hit) return hit.label;
  const fallback: Record<string, string> = {
    ctrl_shift_space: "⌃⇧Space",
    opt_shift_v: "⌥⇧V",
  };
  return fallback[preset] ?? preset;
}

function captureCustomHotkey(e: KeyboardEvent): { value?: string; error?: string } {
  const mapped = MAC_KEYCODE_MAP[e.code];
  if (!mapped) return { error: "Pilih huruf, angka, Space, Tab, `, atau F1-F12." };
  const isFKey = e.code.startsWith("F") && e.code.length <= 3;
  // Carbon modifier bits: cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096
  let mods = 0;
  let sym = "";
  if (e.ctrlKey) { mods |= 4096; sym += "⌃"; }
  if (e.altKey) { mods |= 2048; sym += "⌥"; }
  if (e.shiftKey) { mods |= 512; sym += "⇧"; }
  if (e.metaKey) { mods |= 256; sym += "⌘"; }
  if (!isFKey && (mods === 0 || mods === 512)) {
    return { error: "Tambahkan ⌥, ⌃, atau ⌘ (mis. ⌥`, ⌃Space, ⌥Q)." };
  }
  if (mods === 256 && (e.code === "Space" || e.code === "Tab" || e.code === "KeyQ" || e.code === "KeyW")) {
    return { error: `⌘${mapped.label} dipakai macOS — coba pakai ⌥ atau ⌃.` };
  }
  const label = `${sym}${mapped.label}`;
  return { value: `custom:${mapped.code}:${mods}:${label}` };
}

const QUICK_ACCENTS: AccentName[] = [
  "up-nod",
  "soft-nod",
  "hard-nod",
  "tilt",
  "shake",
  "glance",
  "take",
  "lean-in",
];

// Bespoke Liquid Glass Visi Emblem (replaces generic 4-point star) + Crisp 1.75px monochrome icons
const Icon = {
  VisiMark: () => (
    <svg width="20" height="20" viewBox="0 0 28 28" fill="none">
      <defs>
        <radialGradient id="visiOrb" cx="35%" cy="28%" r="72%">
          <stop offset="0%" stopColor="#ffffff" stopOpacity="0.98" />
          <stop offset="48%" stopColor="#d8e3f2" stopOpacity="0.88" />
          <stop offset="100%" stopColor="#6f7c92" stopOpacity="0.72" />
        </radialGradient>
      </defs>
      <rect x="4" y="4" width="20" height="20" rx="9" fill="url(#visiOrb)" />
      <rect x="4.5" y="4.5" width="19" height="19" rx="8.5" stroke="#ffffff" strokeOpacity="0.65" strokeWidth="1" />
      <ellipse cx="11.1" cy="13.8" rx="1.65" ry="2.6" fill="#0d0f14" />
      <ellipse cx="16.9" cy="13.8" rx="1.65" ry="2.6" fill="#0d0f14" />
      <circle cx="10.6" cy="12.7" r="0.55" fill="#ffffff" />
      <circle cx="16.4" cy="12.7" r="0.55" fill="#ffffff" />
      <path d="M9.5 7.6C11.4 6.6 15.2 6.6 17.5 7.8" stroke="#ffffff" strokeOpacity="0.75" strokeWidth="1.15" strokeLinecap="round" />
    </svg>
  ),
  Chat: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M21 12a8 8 0 0 1-8 8H5l2-3.5A8 8 0 1 1 21 12Z" />
    </svg>
  ),
  Palette: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="12" cy="12" r="9" />
      <circle cx="9.5" cy="9.5" r="1" fill="currentColor" />
      <circle cx="14.5" cy="9.5" r="1" fill="currentColor" />
      <path d="M9 14.5c1 1.2 5 1.2 6 0" />
    </svg>
  ),
  Pulse: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M3 12h4l3-7 4 14 3-7h4" />
    </svg>
  ),
  Chart: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M4 19h16M7 15v-4M12 15V7M17 15v-6" />
    </svg>
  ),
  Gear: () => (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <circle cx="12" cy="12" r="3" />
      <path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.2a1.7 1.7 0 0 0-1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.2a1.7 1.7 0 0 0 1.5-1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3h.1a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.2a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8v.1a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.2a1.7 1.7 0 0 0-1.4 1Z" />
    </svg>
  ),
  Close: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round">
      <path d="M6 6l12 12M18 6L6 18" />
    </svg>
  ),
  Camera: () => (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <rect x="3" y="6" width="18" height="13" rx="3" />
      <circle cx="12" cy="12.5" r="3" />
    </svg>
  ),
  Mic: () => (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <rect x="9" y="3" width="6" height="11" rx="3" />
      <path d="M5 11a7 7 0 0 0 14 0M12 18v3" />
    </svg>
  ),
  ArrowUp: () => (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.1" strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 19V5M6 11l6-6 6 6" />
    </svg>
  ),
  VolumeOn: () => (
    <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M11 5L6 9H3v6h3l5 4V5z" />
      <path d="M15.5 8.5a5 5 0 0 1 0 7" />
      <path d="M19 5a9.5 9.5 0 0 1 0 14" />
    </svg>
  ),
  VolumeOff: () => (
    <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M11 5L6 9H3v6h3l5 4V5zM22 9l-6 6M16 9l6 6" />
    </svg>
  ),
  Stop: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="currentColor">
      <rect x="6" y="6" width="12" height="12" rx="3" />
    </svg>
  ),
  Refresh: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M21 12a9 9 0 1 1-2.6-6.4L21 8M21 3v5h-5" />
    </svg>
  ),
  Timer: () => (
    <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M10 2h4" />
      <path d="M12 14l3-3" />
      <circle cx="12" cy="14" r="7.5" />
    </svg>
  ),
  External: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
      <path d="M14 4h6v6" />
      <path d="M10 14L20 4" />
      <path d="M20 14v4a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h4" />
    </svg>
  ),
  Swap: () => (
    <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
      <path d="M7 16l-4-4 4-4M3 12h18M17 8l4 4-4 4" />
    </svg>
  ),
  ChevronDown: () => (
    <svg width="10" height="10" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M6 9l6 6 6-6" />
    </svg>
  ),
  Pause: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor">
      <rect x="6" y="5" width="4" height="14" rx="1.2" />
      <rect x="14" y="5" width="4" height="14" rx="1.2" />
    </svg>
  ),
  Play: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="currentColor">
      <path d="M7 5.5v13l11-6.5-11-6.5z" />
    </svg>
  ),
  Tasks: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
      <path d="M9 6h11M9 12h11M9 18h11" />
      <path d="M4 6l1 1 2-2M4 12l1 1 2-2M4 18l1 1 2-2" />
    </svg>
  ),
  NewChat: () => (
    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 5v14M5 12h14" />
    </svg>
  ),
  Parachute: () => (
    <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
      <path d="M4 11a8 8 0 0 1 16 0Z" />
      <path d="M4 11l8 7 8-7" />
      <path d="M12 3v15" />
      <circle cx="12" cy="19.5" r="1.5" fill="currentColor" stroke="none" />
    </svg>
  ),
};

const PROVIDER_LINKS: Record<Provider, { label: string; url: string; switchKey?: string }> = {
  "antigravity-cli": { label: "Antigravity Portal", url: "https://antigravity.google", switchKey: "antigravity" },
  "codex-cli": { label: "ChatGPT / OpenAI", url: "https://chatgpt.com", switchKey: "codex" },
  "gemini-cli": { label: "Google AI Studio", url: "https://aistudio.google.com/apikey", switchKey: "gemini" },
  "claude-cli": { label: "Claude Console", url: "https://claude.ai", switchKey: "claude" },
  "mlx-local": { label: "MLX Community Hub", url: "https://huggingface.co/mlx-community" },
  openai: { label: "OpenAI API Keys", url: "https://platform.openai.com/api-keys" },
  gemini: { label: "Gemini API Keys", url: "https://aistudio.google.com/apikey" },
  anthropic: { label: "Anthropic API Keys", url: "https://console.anthropic.com/settings/keys" },
  ollama: { label: "Ollama Docs", url: "https://ollama.com" },
  local: { label: "Antigravity Docs", url: "https://antigravity.google" },
};

const PERMISSION_CTA: Record<PermissionKind, string> = {
  screen: "Open Screen Recording Settings",
  microphone: "Open Microphone Settings",
  speech: "Open Speech Settings",
  accessibility: "Open Accessibility Settings",
  automation: "Open Automation Settings",
  calendar: "Allow Calendar Access",
  policy: "Open Agent Privacy Settings",
};

function ghLevel(count: number, maxCount: number): number {
  if (count <= 0) return 0;
  const scale = Math.max(4, maxCount);
  const ratio = count / scale;
  if (ratio >= 0.75) return 4;
  if (ratio >= 0.45) return 3;
  if (ratio >= 0.2) return 2;
  return 1;
}

function formatReset(epochSec?: number): string {
  if (!epochSec) return "";
  const diffMin = Math.max(0, Math.round((epochSec * 1000 - Date.now()) / 60000));
  if (diffMin < 60) return `${diffMin}m`;
  const h = Math.floor(diffMin / 60);
  const m = diffMin % 60;
  if (h < 24) return `${h}h ${m}m`;
  return `${Math.floor(h / 24)}d ${h % 24}h`;
}

function formatTokens(n?: number): string {
  if (!n) return "0";
  if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(1)}M`;
  if (n >= 1_000) return `${(n / 1_000).toFixed(1)}K`;
  return String(n);
}

export function GlassPanelApp() {
  const [panel] = useState(loadPanel);
  const [tab, setTab] = useState<Tab>(panel.tab);
  const [localMode, setLocalMode] = useState(panel.local);
  const [pilotTier, setPilotTier] = useState<PilotTier>(panel.pilotTier);
  const [pilotHud, setPilotHud] = useState<boolean>(panel.pilotHud);
  const [skydiveActive, setSkydiveActive] = useState(false);
  const [skydiveMode, setSkydiveMode] = useState<SkydiveMode>(panel.skydiveMode);
  const [skydiveMuted, setSkydiveMuted] = useState(false);
  const [skydiveLiveText, setSkydiveLiveText] = useState("");
  const localModeRef = useRef(localMode);
  localModeRef.current = localMode;
  const [studioSub, setStudioSub] = useState<StudioSub>(panel.studioSub);
  const [accordions, setAccordions] = useState<Record<string, boolean>>(() => loadAccordionMap());
  const [renamingName, setRenamingName] = useState(false);
  const [newAccountInput, setNewAccountInput] = useState("");
  const [glassVisible, setGlassVisible] = useState(false);
  const [activeRole, setActiveRole] = useState<ResolvedRole>("companion");

  function isAccordionOpen(id: string, defaultOpen: boolean): boolean {
    return id in accordions ? Boolean(accordions[id]) : defaultOpen;
  }

  function toggleAccordion(id: string, defaultOpen: boolean) {
    setAccordions((prev) => {
      const next = { ...prev, [id]: !(id in prev ? Boolean(prev[id]) : defaultOpen) };
      saveAccordionMap(next);
      return next;
    });
  }

  function renderAccordion(
    id: string,
    title: string,
    summary: string | undefined,
    defaultOpen: boolean,
    children: ReactNode,
    rightAction?: ReactNode,
  ) {
    const open = isAccordionOpen(id, defaultOpen);
    return (
      <section className={`acc-card ${open ? "is-open" : ""}`}>
        <div className="acc-head-wrap">
          <button
            type="button"
            className="acc-head"
            onClick={() => toggleAccordion(id, defaultOpen)}
            aria-expanded={open}
          >
            <span className="acc-head-left">
              <span className="acc-title">{title}</span>
              {summary && <span className="acc-summary">{summary}</span>}
            </span>
            <span className={`acc-chev ${open ? "open" : ""}`} aria-hidden="true">
              <Icon.ChevronDown />
            </span>
          </button>
          {rightAction && <div className="acc-head-action">{rightAction}</div>}
        </div>
        {open && <div className="acc-body">{children}</div>}
      </section>
    );
  }
  const [settings, setSettings] = useState<AppSettings>(() => loadSettings());
  const [sysInfo, setSysInfo] = useState<SystemInfo>({
    clis: { antigravity: false, codex: false, gemini: false, claude: false },
    localVoices: { piper: false, omnivoice: false, pocket: false, turbo: false },
    hooksInstalled: false,
    launchAtLogin: false,
    liquidGlass: true,
    agyWarm: false,
    permissions: { microphone: false, speech: false, screen: false },
    voices: [],
  });
  const [usage, setUsage] = useState<UsageSnapshot>({});
  const [usageLoading, setUsageLoading] = useState(false);
  const [harnessBusy, setHarnessBusy] = useState(false);
  const [lastLatencyMs, setLastLatencyMs] = useState<number | null>(null);
  const [agyModels, setAgyModels] = useState<ModelOption[]>(FALLBACK_ANTIGRAVITY_MODELS);
  const [codexModels, setCodexModels] = useState<ModelOption[]>(FALLBACK_CODEX_MODELS);
  const [quickModelOpen, setQuickModelOpen] = useState(false);
  const [ollama, setOllama] = useState<OllamaStatus>({
    installed: false,
    running: false,
    models: [],
    baseUrl: "http://127.0.0.1:11434",
  });
  const [ollamaBusy, setOllamaBusy] = useState(false);
  const [fnNeedsAccess, setFnNeedsAccess] = useState(false);
  const [recordingHotkey, setRecordingHotkey] = useState<null | "voice" | "chat">(null);
  const [hotkeyNote, setHotkeyNote] = useState("");
  const [calendarSummary, setCalendarSummary] = useState("");
  const calendarSummaryRef = useRef("");
  calendarSummaryRef.current = calendarSummary;
  const [tasks, setTasks] = useState<TaskEntry[]>([]);
  const agyTaskIdRef = useRef<string | null>(null);

  function addTask(entry: Omit<TaskEntry, "startedAt">) {
    setTasks((prev) => [{ ...entry, startedAt: Date.now() }, ...prev].slice(0, 40));
  }

  function updateTask(id: string, patch: Partial<TaskEntry>) {
    setTasks((prev) => prev.map((item) => (item.id === id ? { ...item, ...patch } : item)));
  }

  const activeTaskCount = tasks.filter((t) => t.status === "running" || t.status === "waiting").length;
  const [mlx, setMlx] = useState<MlxStatus>({
    installed: false,
    running: false,
    starting: false,
    activeModel: "",
    models: [],
    baseUrl: "http://127.0.0.1:11435",
  });
  const [mlxBusy, setMlxBusy] = useState(false);
  const [savedAccounts, setSavedAccounts] = useState<Record<string, string[]>>({});
  const [metrics, setMetrics] = useState<SystemMetrics | null>(null);
  const [freeingRam, setFreeingRam] = useState(false);
  const [voiceStatus, setVoiceStatus] = useState<"idle" | "generating" | "speaking">("idle");
  const [voiceHint, setVoiceHint] = useState("");
  const [customPersonas, setCustomPersonas] = useState<VoicePersona[]>(() => loadCustomPersonas());
  const sysInfoRef = useRef(sysInfo);
  sysInfoRef.current = sysInfo;
  const customPersonasRef = useRef(customPersonas);
  customPersonasRef.current = customPersonas;

  const [pet, setPet] = useState<PetSnapshot>({
    head: "capsule",
    body: "slight",
    activity: "idle",
    form: "figure",
    spikiness: 0.3,
    fps: 60,
    sleeping: false,
    framing: "bust",
    petSize: 200,
  });
  const [pad, setPad] = useState<Pad>({ pleasure: 0.7, arousal: -1, dominance: 0.4 });
  const [activeApp, setActiveApp] = useState("macOS");
  const [study, setStudy] = useState<StudySnapshot>(DEFAULT_STUDY_SNAPSHOT);
  const [firedAlarm, setFiredAlarm] = useState<{
    id: string;
    label: string;
    sound: string;
    speakAlert: boolean;
    customMessage: string;
    snoozeMin: number;
  } | null>(null);

  const [messages, setMessages] = useState<ChatMessage[]>(() => {
    const history = loadChat();
    if (history.length) return history;
    const boot = loadSettings();
    const bootName = boot.companionName.trim() || "Visi";
    const vLbl = formatHotkeyLabel(boot.voiceHotkey);
    const cLbl = formatHotkeyLabel(boot.chatHotkey);
    return [
      {
        id: "welcome",
        role: "assistant",
        text: `Halo Gung, aku ${bootName}. ${vLbl} untuk Voice Command di background (tanpa buka chat), ${cLbl} buka/tutup chat, ⌃⌥S mute/unmute, ⌃⌥F Timer.`,
      },
    ];
  });

  const [saveFailed, setSaveFailed] = useState(false);
  useEffect(() => {
    setSaveFailed(!saveChat(messages));
  }, [messages]);
  useEffect(() => {
    savePanel(tab, studioSub, localMode, pilotTier, pilotHud, skydiveMode);
  }, [tab, studioSub, localMode, pilotTier, pilotHud, skydiveMode]);

  useEffect(() => {
    postHost({ type: "localMode", enabled: localMode, tier: pilotTier, hud: pilotHud });
    if (localMode && pilotTier === "turbo" && (mlx.installed || sysInfo.mlxInstalled)) {
      controlMlx("status");
    }
  }, [localMode, pilotTier, pilotHud]);

  function toggleSkydiveLive(nextActive = !skydiveActive) {
    postHost({
      type: "setSkydive",
      active: nextActive,
      mode: skydiveMode,
      tier: pilotTier,
      hud: pilotHud,
    });
  }

  function selectSkydiveMode(nextMode: SkydiveMode) {
    setSkydiveMode(nextMode);
    postHost({ type: "setSkydiveMode", mode: nextMode });
  }

  function toggleSkydiveMute() {
    const nextMuted = !skydiveMuted;
    setSkydiveMuted(nextMuted);
    postHost({ type: "setSkydiveMute", muted: nextMuted });
  }

  function selectPilotTier(next: PilotTier) {
    const releaseMlx = next === "eco" && mlx.running;
    setPilotTier(next);
    if (releaseMlx) {
      postHost({ type: "localMode", enabled: localMode, tier: next, hud: pilotHud, releaseMlx: true });
      setMlx((prev) => ({ ...prev, running: false }));
    }
  }

  function startNewChatPage() {
    if (busy) cancelBrain();
    const name = settingsRef.current.companionName.trim() || "Visi";
    setMessages([
      {
        id: `welcome-${Date.now()}`,
        role: "assistant",
        text: `Chat baru dimulai, Gung. Aku ${name} siap bantu — voice command tetap tercatat di sini sampai kamu klik + New Chat lagi.`,
      },
    ]);
    setInput("");
    setTab("chat");
  }
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [pilotApproval, setPilotApproval] = useState<string | null>(null);
  const [thinkingStage, setThinkingStage] = useState("Thinking...");
  const [includeScreen, setIncludeScreen] = useState(false);
  const [listening, setListening] = useState(false);
  const [micLevel, setMicLevel] = useState(0);
  const [speaking, setSpeaking] = useState(false);

  const listRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const settingsRef = useRef(settings);
  settingsRef.current = settings;
  const submitPromptRef = useRef<(rawText?: string) => Promise<void>>(async () => {});
  const turnSeqRef = useRef(0);
  const stateFlagsRef = useRef({ busy: false, listening: false, speaking: false });
  stateFlagsRef.current = { busy, listening, speaking };

  const sendVisi = (cmd: Record<string, unknown>) => postHost({ type: "visiCmd", cmd });

  function appendMessage(msg: ChatMessage) {
    // Cap chat history to 80 items so DOM & RAM never grow unbounded!
    setMessages((prev) => [...prev.slice(-79), msg]);
  }

  function updateSettings(patch: Partial<AppSettings>) {
    setSettings((prev) => {
      const next = { ...prev, ...patch };
      saveSettings(next);
      return next;
    });
  }

  function refreshModels(force = false) {
    const needOllama =
      settingsRef.current.provider === "ollama" || settingsRef.current.fallbackProvider === "ollama";
    invokeHost<{
      ok?: boolean;
      antigravity?: ModelOption[];
      codex?: ModelOption[];
      ollama?: OllamaStatus;
      ollamaInstalled?: boolean;
    }>({
      type: "getAvailableModels",
      force,
      includeOllama: needOllama,
      ollamaUrl: settingsRef.current.baseUrl,
    }).then((res) => {
      if (!res?.ok) return;
      if (Array.isArray(res.antigravity) && res.antigravity.length > 0) {
        setAgyModels(res.antigravity);
      }
      if (Array.isArray(res.codex) && res.codex.length > 0) {
        setCodexModels(res.codex);
      }
      if (res.ollama) {
        setOllama(res.ollama);
      } else if (typeof res.ollamaInstalled === "boolean") {
        setOllama((prev) => ({ ...prev, installed: Boolean(res.ollamaInstalled) }));
      }
    });
  }

  function controlOllama(action: "status" | "start" | "stop") {
    setOllamaBusy(true);
    invokeHost<OllamaStatus & { ok?: boolean }>({
      type: "ollamaControl",
      action,
      baseUrl: settingsRef.current.baseUrl,
    }).then((res) => {
      setOllamaBusy(false);
      if (res && typeof res.running === "boolean") {
        setOllama({
          installed: Boolean(res.installed),
          running: Boolean(res.running),
          models: Array.isArray(res.models) ? res.models : [],
          baseUrl: res.baseUrl || settingsRef.current.baseUrl,
        });
        if (
          res.running &&
          Array.isArray(res.models) &&
          res.models.length > 0 &&
          settingsRef.current.provider === "ollama" &&
          !res.models.includes(settingsRef.current.model)
        ) {
          updateSettings({ model: res.models[0] });
        }
      }
      refreshMetrics();
    });
  }

  function controlMlx(action: "status" | "start" | "stop", modelOverride?: string) {
    setMlxBusy(true);
    const model =
      modelOverride ??
      (settingsRef.current.provider === "mlx-local"
        ? settingsRef.current.model
        : settingsRef.current.fallbackModel);
    invokeHost<MlxStatus & { ok?: boolean }>({
      type: "mlxControl",
      action,
      model,
    }).then((res) => {
      setMlxBusy(false);
      if (res && typeof res.installed === "boolean") {
        setMlx({
          installed: Boolean(res.installed),
          running: Boolean(res.running),
          starting: Boolean(res.starting),
          activeModel: res.activeModel || "",
          models: Array.isArray(res.models) ? res.models : [],
          baseUrl: res.baseUrl || "http://127.0.0.1:11435",
        });
      }
      refreshMetrics();
    });
  }

  function handleSaveAccount() {
    const email = newAccountInput.trim();
    const provKey = PROVIDER_LINKS[settings.provider].switchKey || "antigravity";
    if (!email) return;
    setNewAccountInput("");
    invokeHost<{ ok?: boolean; accounts?: Record<string, string[]> }>({
      type: "saveAccount",
      provider: provKey,
      account: email,
    }).then((res) => {
      if (res?.accounts) setSavedAccounts(res.accounts);
    });
  }

  function handleRemoveAccount(provKey: string, acc: string) {
    invokeHost<{ ok?: boolean; accounts?: Record<string, string[]> }>({
      type: "removeAccount",
      provider: provKey,
      account: acc,
    }).then((res) => {
      if (res?.accounts) setSavedAccounts(res.accounts);
    });
  }

  async function handleApproveAction(approval: PendingApproval, msgId: string) {
    setMessages((prev) => prev.map((m) => (m.id === msgId ? { ...m, approval: undefined } : m)));
    updateTask(`pend-${approval.id}`, { status: "running", detail: "Running approved action..." });
    sendVisi({ activity: "working", thinkingBar: approval.title, pill: null });
    const res = await invokeHost<{ ok?: boolean; message?: string; permission?: PermissionKind | null }>({
      type: "approveAgentAction",
      pendingId: approval.id,
    });
    updateTask(`pend-${approval.id}`, {
      status: res?.ok ? "done" : "error",
      detail: res?.message || (res?.ok ? "Completed" : "Failed"),
      finishedAt: Date.now(),
    });
    sendVisi({ activity: "idle", thinkingBar: null, pill: null, feeling: res?.ok ? "delighted" : "unsure", hold: 2.5 });
    appendMessage({
      id: `ap-${Date.now()}`,
      role: "assistant",
      text: res?.message || (res?.ok ? "Sudah dijalankan, Gung." : "Gagal menjalankan aksi."),
      permission: res?.permission || undefined,
    });
  }

  function handleRejectAction(approval: PendingApproval, msgId: string) {
    postHost({ type: "rejectAgentAction", pendingId: approval.id });
    setMessages((prev) => prev.map((m) => (m.id === msgId ? { ...m, approval: undefined } : m)));
    updateTask(`pend-${approval.id}`, { status: "error", detail: "Cancelled by Gung", finishedAt: Date.now() });
    appendMessage({ id: `rj-${Date.now()}`, role: "assistant", text: "Oke, aksi dibatalkan, Gung." });
  }

  function refreshMetrics() {
    invokeHost<SystemMetrics & { ok?: boolean }>({ type: "getMetrics" }).then((m) => {
      if (m && m.ok) {
        setMetrics(m);
        setSysInfo((prev) => ({ ...prev, agyWarm: Boolean(m.agyRunning) }));
      }
    });
  }

  function handleFreeMemory() {
    if (freeingRam) return;
    setFreeingRam(true);
    invokeHost<SystemMetrics & { ok?: boolean }>({ type: "freeMemory" }).then((m) => {
      setFreeingRam(false);
      if (m && m.ok) {
        setMetrics(m);
        setSysInfo((prev) => ({ ...prev, agyWarm: Boolean(m.agyRunning) }));
      }
    });
  }

  function swapPrimaryAndBackup() {
    const s = settingsRef.current;
    if (!s.fallbackProvider || s.fallbackProvider === "none" || s.fallbackProvider === s.provider) return;
    const nextPrimary = s.fallbackProvider;
    const nextPrimaryModel = s.fallbackModel.trim() || DEFAULT_MODELS[nextPrimary];
    updateSettings({
      provider: nextPrimary,
      model: nextPrimaryModel,
      fallbackProvider: s.provider,
      fallbackModel: s.model,
    });
  }

  function selectCodexFamily(family: string, target: "primary" | "backup" = "primary") {
    const groups = groupCodexModels(codexModels);
    const targetGroup = groups.find((g) => g.family === family);
    if (!targetGroup || targetGroup.items.length === 0) return;
    const currentId =
      target === "primary"
        ? settings.model.trim() || DEFAULT_MODELS["codex-cli"]
        : settings.fallbackModel.trim() || DEFAULT_MODELS["codex-cli"];
    const currentOpt = codexModels.find((x) => x.id === currentId);
    const matchingTier = currentOpt
      ? targetGroup.items.find((x) => x.tier === currentOpt.tier)
      : undefined;
    const chosen = matchingTier ?? targetGroup.items[0];
    if (target === "primary") updateSettings({ model: chosen.id });
    else updateSettings({ fallbackModel: chosen.id });
  }

  function selectAntigravityFamily(family: string, target: "primary" | "backup" = "primary") {
    const groups = groupAgyModels(agyModels);
    const targetGroup = groups.find((g) => g.family === family);
    if (!targetGroup || targetGroup.items.length === 0) return;
    const currentId =
      target === "primary"
        ? settings.model.trim() || DEFAULT_MODELS["antigravity-cli"]
        : settings.fallbackModel.trim() || DEFAULT_MODELS["antigravity-cli"];
    const currentOpt = agyModels.find((x) => x.id === currentId);
    const matchingTier = currentOpt
      ? targetGroup.items.find((x) => x.tier === currentOpt.tier)
      : undefined;
    const chosen = matchingTier ?? targetGroup.items[0];
    if (target === "primary") {
      updateSettings({ model: chosen.id });
    } else {
      updateSettings({ fallbackModel: chosen.id });
    }
  }

  function refreshUsage(force = false) {
    if (localModeRef.current && !force) return;
    setUsageLoading(true);
    invokeHost<UsageSnapshot & { ok?: boolean }>({ type: "getUsage", force }).then((snap) => {
      setUsageLoading(false);
      if (snap && snap.ok) setUsage(snap);
    });
  }

  function refreshStudy() {
    invokeHost<StudySnapshot>({ type: "getStudyState" }).then((snap) => {
      if (snap && snap.ok !== false && snap.pillars) setStudy(snap);
    });
  }

  // Sync behavior settings to Swift & PetStage
  useEffect(() => {
    postHost({
      type: "setBehavior",
      config: {
        moveMode: settings.moveMode,
        moveAnimation: settings.moveAnimation,
        gazeMode: settings.gazeMode,
        clickThrough: settings.clickThrough,
        cursorDodge: settings.cursorDodge,
        proximityFade: settings.proximityFade,
        appAdaptive: settings.appAdaptive,
        autoStealth: settings.autoStealth,
        alwaysOnTop: settings.alwaysOnTop,
      },
    });
    sendVisi({
      aliveEnabled: settings.aliveEnabled,
      appAdaptive: settings.appAdaptive,
      gazeMode: settings.gazeMode,
      quality: settings.quality,
    });
  }, [
    settings.moveMode,
    settings.moveAnimation,
    settings.gazeMode,
    settings.clickThrough,
    settings.cursorDodge,
    settings.proximityFade,
    settings.appAdaptive,
    settings.autoStealth,
    settings.alwaysOnTop,
    settings.aliveEnabled,
    settings.quality,
  ]);

  // Sync Owner-Only 3-Tier Harness Policy + Dedicated Notion Working Memory URL to Swift
  useEffect(() => {
    postHost({
      type: "syncAgentPolicy",
      policy: {
        permissionMode: settings.permissionMode,
        masterEnabled: settings.agentMasterEnabled,
        allowAppsAndWindows: settings.agentAllowApps,
        allowBrowserAndMedia: settings.agentAllowBrowser,
        allowAntigravityMcp: settings.agentAllowAntigravityMcp,
        allowExternalAiDelegation: settings.agentAllowExternalAi,
        requireConfirmRisky: settings.agentConfirmRisky,
        notionMemoryUrl: settings.notionMemoryUrl,
      },
    });
  }, [
    settings.permissionMode,
    settings.agentMasterEnabled,
    settings.agentAllowApps,
    settings.agentAllowBrowser,
    settings.agentAllowAntigravityMcp,
    settings.agentAllowExternalAi,
    settings.agentConfirmRisky,
    settings.notionMemoryUrl,
  ]);

  // Dynamic zero-rebuild 60/120fps Mood Aura Color shift per adaptive role!
  useEffect(() => {
    const resolved: ResolvedRole = settings.agentMode === "auto" ? activeRole : settings.agentMode;
    const meta = ROLE_META[resolved];
    sendVisi({
      auraHueDeg: settings.autoMoodColor ? meta.auraHueDeg : 0,
      ...(settings.autoMoodColor ? { restingMood: meta.restingMood } : {}),
    });
  }, [settings.agentMode, settings.autoMoodColor, activeRole]);

  function refreshPermissions() {
    invokeHost<{ ok?: boolean; permissions?: SystemInfo["permissions"]; agyWarm?: boolean }>({
      type: "getPermissions",
    }).then((res) => {
      if (res && res.ok) {
        setSysInfo((prev) => ({
          ...prev,
          permissions: res.permissions ?? prev.permissions,
          agyWarm: typeof res.agyWarm === "boolean" ? res.agyWarm : prev.agyWarm,
        }));
      }
    });
  }

  function runSpeedHarness() {
    if (harnessBusy) return;
    setHarnessBusy(true);
    const model =
      settingsRef.current.provider === "antigravity-cli"
        ? settingsRef.current.model.trim() || DEFAULT_MODELS["antigravity-cli"]
        : DEFAULT_MODELS["antigravity-cli"];
    invokeHost<{ ok?: boolean; elapsedMs?: number; agyWarm?: boolean }>({
      type: "runPerfHarness",
      model,
    }).then((res) => {
      setHarnessBusy(false);
      if (res && typeof res.elapsedMs === "number") {
        setLastLatencyMs(res.elapsedMs);
      }
      if (res && typeof res.agyWarm === "boolean") {
        setSysInfo((prev) => ({ ...prev, agyWarm: res.agyWarm }));
      }
    });
  }

  // Sync global hotkeys (Voice Command + Toggle Chat) cleanly to Swift!
  useEffect(() => {
    invokeHost<{ ok?: boolean; fnNeedsAccessibility?: boolean }>({
      type: "setHotkeys",
      voiceHotkey: settings.voiceHotkey,
      chatHotkey: settings.chatHotkey,
    }).then((res) => {
      if (res && typeof res.fnNeedsAccessibility === "boolean") {
        setFnNeedsAccess(res.fnNeedsAccessibility);
      }
    });
  }, [settings.voiceHotkey, settings.chatHotkey]);

  // Sync active voice & persona prefs to Swift so study announcements, alarms, voice commands, and speaking choreography ALWAYS match!
  useEffect(() => {
    const lang: VoiceLang = settings.sttLocale.startsWith("id") ? "id" : "en";
    const rawPersona = resolvePersona(settings.voicePersonaId, customPersonas);
    const persona = personaSupportsLang(rawPersona, lang) ? rawPersona : resolvePersona("visi", customPersonas);
    const openaiKey =
      settings.openaiTtsKey.trim() || (settings.provider === "openai" ? settings.apiKey.trim() : "");
    const safeAppleVoice = resolveAppleVoiceForLang(persona, lang, settings.appleVoiceName);
    const lv = sysInfoRef.current.localVoices;
    let safeEngine = settings.voiceEngine;
    if (safeEngine === "piper" && lang === "en") {
      safeEngine = lv?.pocket ? "pocket" : lv?.turbo ? "turbo" : lv?.omnivoice ? "omnivoice" : "apple";
    } else if ((safeEngine === "pocket" || safeEngine === "turbo") && lang === "id") {
      safeEngine = lv?.piper ? "piper" : lv?.omnivoice ? "omnivoice" : "apple";
    }
    const allowRefClone = Boolean(persona.refAudioPath) && (!persona.refAudioLang || persona.refAudioLang === lang);
    postHost({
      type: "syncVoicePrefs",
      personaId: persona.id,
      engine: safeEngine,
      fx: persona.voiceFx || "none",
      appleVoice: safeAppleVoice,
      appleRateWpm: persona.appleRateWpm ?? settings.appleRateWpm,
      omniInstruct: persona.omniInstruct || settings.omniInstruct,
      refAudio: allowRefClone ? (persona.refAudioPath || "") : "",
      refText: allowRefClone ? (persona.refText || "") : "",
      refLang: allowRefClone ? (persona.refAudioLang || lang) : "",
      language: lang,
      sttLocale: settings.sttLocale,
      sttEngine: settings.sttEngine,
      openaiVoice: persona.openaiVoice || settings.openaiVoice,
      openaiModel: settings.openaiTtsModel,
      openaiKey,
      autoSpeak: settings.autoSpeak,
      agentVoiceCues: settings.agentVoiceCues,
      volume: settings.voiceVolume,
    });
  }, [
    settings.voicePersonaId,
    settings.voiceEngine,
    settings.voiceVolume,
    settings.appleVoiceName,
    settings.appleRateWpm,
    settings.omniInstruct,
    settings.sttLocale,
    settings.sttEngine,
    settings.openaiVoice,
    settings.openaiTtsModel,
    settings.openaiTtsKey,
    settings.apiKey,
    settings.provider,
    settings.autoSpeak,
    settings.agentVoiceCues,
    customPersonas,
  ]);

  // Keep Swift worker strictly aligned with active provider/model (frees ~212 MB agy & MLX immediately when switched away!)
  useEffect(() => {
    postHost({
      type: "syncProvider",
      provider: localMode ? "local" : settings.provider,
      model: settings.model,
      apiKey: settings.apiKey,
    });
    if (localMode) return;
    if (settings.provider === "ollama" || settings.fallbackProvider === "ollama") {
      controlOllama("status");
    }
    if (settings.provider === "mlx-local" || settings.fallbackProvider === "mlx-local") {
      controlMlx("status");
    }
  }, [localMode, settings.provider, settings.model, settings.fallbackProvider]);

  // Poll CPU/RAM metrics ONLY while GlassPanel is OPEN and Studio -> System is visible (0 background work when closed!)
  useEffect(() => {
    if (!glassVisible || tab !== "studio" || studioSub !== "system") return;
    refreshMetrics();
    const id = window.setInterval(refreshMetrics, 3000);
    return () => window.clearInterval(id);
  }, [tab, studioSub, glassVisible]);

  // Initial system info + usage load + auto-connect Antigravity login when available
  useEffect(() => {
    invokeHost<SystemInfo & { ok?: boolean }>({ type: "getSystemInfo" }).then((info) => {
      if (info && info.ok) {
        setSysInfo(info);
        if (info.savedAccounts) setSavedAccounts(info.savedAccounts);
        if (Array.isArray(info.mlxModels)) {
          setMlx((prev) => ({
            ...prev,
            installed: Boolean(info.mlxInstalled),
            models: info.mlxModels ?? prev.models,
          }));
        }
        if (settingsRef.current.voiceEngine === "piper" && !info.localVoices?.piper) {
          updateSettings({ voiceEngine: "apple" });
        }
      }
    });
    refreshUsage(false);
    refreshStudy();
    if (localModeRef.current) return;
    refreshModels(false);
    invokeHost<{ ok?: boolean; authorized?: boolean; summary?: string }>({ type: "getCalendarContext", requestPermission: false }).then((c) => {
      if (c && typeof c.summary === "string") setCalendarSummary(c.summary);
    });
  }, []);

  // Listen to Swift events
  useEffect(() => {
    const win = window as GlassWindow;
    win.__glassEvent = (ev) => {
      const t = ev.type as string;
      if (t === "petState" && ev.state) setPet(ev.state as PetSnapshot);
      else if (t === "setTab" && typeof ev.tab === "string") {
        const dest = ev.tab as string;
        if (dest === "chat" || dest === "focus" || dest === "tasks" || dest === "studio") {
          setTab(dest);
        } else if (dest === "usage") {
          setTab("studio");
          setStudioSub("system");
          refreshUsage();
        } else if (dest === "look" || dest === "life") {
          setTab("studio");
          setStudioSub("visi");
        } else if (dest === "settings") {
          setTab("studio");
          setStudioSub("ai");
        }
      }
      else if (t === "studyState" && ev.snapshot) setStudy(ev.snapshot as StudySnapshot);
      else if (t === "openFocus") {
        setTab("focus");
        refreshStudy();
      } else if (t === "opened") {
        setGlassVisible(true);
        setTimeout(() => inputRef.current?.focus(), 60);
        refreshUsage();
        refreshStudy();
        refreshPermissions();
      } else if (t === "closed") {
        setGlassVisible(false);
        setQuickModelOpen(false);
      } else if (t === "actionApproval" && typeof ev.id === "string") {
        const approval: PendingApproval = {
          id: ev.id as string,
          title: (ev.title as string) || "Confirm Action",
          detail: (ev.detail as string) || "",
          actionType: (ev.actionType as string) || "",
        };
        addTask({
          id: `pend-${approval.id}`,
          title: approval.title,
          detail: approval.detail,
          source: "action",
          status: "waiting",
        });
        appendMessage({
          id: `ask-${approval.id}`,
          role: "assistant",
          text: `Butuh persetujuanmu dulu, Gung: ${approval.title}`,
          approval,
        });
      } else if (t === "agentEvent") {
        const hookEv = typeof ev.hookEvent === "string" ? ev.hookEvent : "";
        const pillTxt = typeof ev.thinkingBar === "string" ? ev.thinkingBar : (typeof ev.pill === "string" ? ev.pill : "");
        const isErr = Boolean(ev.hookError);
        if (hookEv === "PreInvocation") {
          const tid = `agy-${Date.now()}`;
          agyTaskIdRef.current = tid;
          addTask({ id: tid, title: "Antigravity Agent", detail: pillTxt || "Thinking...", source: "antigravity", status: "running" });
        } else if (hookEv === "PostToolUse") {
          const curId = agyTaskIdRef.current;
          if (curId) {
            updateTask(curId, { detail: pillTxt || "Running tool...", status: isErr ? "error" : "running" });
          } else {
            const tid = `agy-${Date.now()}`;
            agyTaskIdRef.current = tid;
            addTask({ id: tid, title: "Antigravity Tool", detail: pillTxt || "Running tool...", source: "antigravity", status: isErr ? "error" : "running" });
          }
        } else if (hookEv === "Stop") {
          const curId = agyTaskIdRef.current;
          if (curId) {
            updateTask(curId, { detail: isErr ? "Stopped with error" : "Completed", status: isErr ? "error" : "done", finishedAt: Date.now() });
            agyTaskIdRef.current = null;
          }
        }
      } else if (t === "speechState") {
        const sp = Boolean(ev.speaking);
        setSpeaking(sp);
        if (sp) setVoiceStatus("speaking");
        else setVoiceStatus((prev) => (prev === "speaking" ? "idle" : prev));
      } else if (t === "voiceStatus") {
        const st = (ev.state as string) || "idle";
        if (st === "generating" || st === "speaking" || st === "idle") {
          setVoiceStatus(st);
        }
        if (st === "idle") setVoiceHint("");
      } else if (t === "focusState") refreshStudy();
      else if (t === "alarmFired" && ev.alarm && typeof ev.alarm === "object") {
        const al = ev.alarm as Record<string, unknown>;
        setFiredAlarm({
          id: String(al.id ?? ""),
          label: String(al.label ?? "Alarm"),
          sound: String(al.sound ?? "Glass"),
          speakAlert: al.speakAlert !== false,
          customMessage: String(al.customMessage ?? ""),
          snoozeMin: typeof al.snoozeMin === "number" ? al.snoozeMin : 5,
        });
        refreshStudy();
      } else if (t === "appContext") setActiveApp((ev.appName as string) || "macOS");
      else if (t === "moveModeChanged" && typeof ev.moveMode === "string") {
        updateSettings({ moveMode: ev.moveMode as AppSettings["moveMode"] });
      } else if (t === "gazeModeChanged" && typeof ev.gazeMode === "string") {
        updateSettings({ gazeMode: ev.gazeMode as AppSettings["gazeMode"] });
      } else if (t === "alwaysOnTopChanged") {
        updateSettings({ alwaysOnTop: Boolean(ev.enabled) });
      } else if (t === "clickThroughChanged") {
        updateSettings({ clickThrough: Boolean(ev.enabled) });
      } else if (t === "voiceMuteChanged" && typeof ev.autoSpeak === "boolean") {
        updateSettings({
          autoSpeak: ev.autoSpeak,
          ...(ev.autoSpeak ? {} : { agentVoiceCues: false }),
        });
      } else if (t === "personaChanged" && typeof ev.personaId === "string") {
        const nextP = resolvePersona(ev.personaId, customPersonasRef.current);
        updateSettings({
          voicePersonaId: nextP.id,
          omniInstruct: nextP.omniInstruct,
        });
      } else if (t === "loginItemChanged") {
        setSysInfo((prev) => ({ ...prev, launchAtLogin: Boolean(ev.enabled) }));
      } else if (t === "accountUpdated") {
        if (typeof ev.agyAccount === "string") {
          setSysInfo((prev) => ({ ...prev, agyAccount: ev.agyAccount as string, agyWarm: true }));
        }
        if (ev.savedAccounts && typeof ev.savedAccounts === "object") {
          setSavedAccounts(ev.savedAccounts as Record<string, string[]>);
        }
        refreshUsage(true);
      } else if (t === "pilotProgress" && typeof ev.stage === "string") {
        setThinkingStage(ev.stage);
        setPilotApproval(typeof ev.approval === "string" && ev.approval ? ev.approval : null);
      } else if (t === "skydiveState") {
        const active = Boolean(ev.active);
        setSkydiveActive(active);
        if (ev.mode === "drive" || ev.mode === "guide" || ev.mode === "ghost") {
          setSkydiveMode(ev.mode);
        }
        setSkydiveMuted(Boolean(ev.muted));
        if (!active) setSkydiveLiveText("");
      } else if (t === "skydivePartial") {
        setSkydiveLiveText(typeof ev.text === "string" ? ev.text : "");
      } else if (t === "skydiveTurnLog") {
        const now = Date.now();
        const userText = typeof ev.userText === "string" ? ev.userText.trim() : "";
        const replyText = typeof ev.replyText === "string" ? ev.replyText.trim() : "";
        const isLocalOnly = Boolean(ev.localOnly);
        const isEphemeral = Boolean(ev.ephemeral);
        const modeTag = typeof ev.mode === "string" && ev.mode ? `Skydive · ${ev.mode}` : "Skydive";
        setMessages((prev) => {
          const additions: ChatMessage[] = [];
          if (userText) {
            additions.push({
              id: `sd-u-${now}-${Math.random().toString(36).slice(2, 6)}`,
              role: "user",
              text: userText,
              localOnly: isLocalOnly,
              ephemeral: isEphemeral,
            });
          }
          if (replyText) {
            additions.push({
              id: `sd-a-${now}-${Math.random().toString(36).slice(2, 6)}`,
              role: "assistant",
              text: replyText,
              expression: modeTag,
              localOnly: isLocalOnly,
              ephemeral: isEphemeral,
            });
          }
          if (additions.length === 0) return prev;
          return [...prev, ...additions].slice(-80);
        });
        setSkydiveLiveText("");
      } else if (t === "backgroundCancelled") {
        setPilotApproval(null);
        turnSeqRef.current += 1;
        setBusy(false);
        setListening(false);
        setMicLevel(0);
        setTasks((prev) =>
          prev.map((item) =>
            item.status === "running" || item.status === "waiting"
              ? { ...item, status: "cancelled", detail: item.detail || "Cancelled by user", finishedAt: Date.now() }
              : item,
          ),
        );
      } else if (t === "toggleVoiceHotkey") {
        setListening((curr) => {
          if (curr) {
            postHost({ type: "stopListen" });
          } else {
            postHost({ type: "stopSpeak" });
            postHost({ type: "startListen", locale: settingsRef.current.sttLocale });
          }
          return curr;
        });
      } else if (t === "stt") {
        if (typeof ev.listening === "boolean") {
          setListening(ev.listening);
          if (!ev.listening) setMicLevel(0);
        }
        if (ev.cancelled === true) {
          setListening(false);
          setMicLevel(0);
          setInput("");
          if (inputRef.current) inputRef.current.style.height = "36px";
          return;
        }
        if (typeof ev.level === "number") {
          setMicLevel(ev.level);
        }
        if (typeof ev.text === "string" && ev.text.trim()) {
          setInput(ev.text);
          if (inputRef.current) {
            inputRef.current.style.height = "auto";
            inputRef.current.style.height = `${Math.min(104, Math.max(36, inputRef.current.scrollHeight))}px`;
          }
          if (ev.isFinal) void submitPromptRef.current(ev.text);
        }
        if (typeof ev.error === "string" && ev.error) {
          const perm =
            ev.permission === "microphone" || ev.permission === "speech" || ev.permission === "screen"
              ? (ev.permission as PermissionKind)
              : undefined;
          appendMessage({ id: `stt-${Date.now()}`, role: "assistant", text: ev.error as string, permission: perm });
        }
      }
    };
    postHost({ type: "glassReady" });
    return () => {
      delete win.__glassEvent;
    };
  }, []);

  useEffect(() => {
    if (listRef.current) listRef.current.scrollTop = listRef.current.scrollHeight;
  }, [messages, tab, thinkingStage, pilotApproval]);

  function cancelBrain() {
    setPilotApproval(null);
    turnSeqRef.current += 1;
    postHost({ type: "cancelBrain" });
    setBusy(false);
    setTasks((prev) =>
      prev.map((item) =>
        item.status === "running" || item.status === "waiting"
          ? { ...item, status: "cancelled", detail: item.detail || "Cancelled by user", finishedAt: Date.now() }
          : item,
      ),
    );
    sendVisi({ activity: "idle", pill: null, thinkingBar: null });
  }

  function cancelVoiceListen() {
    postHost({ type: "cancelListen" });
    setListening(false);
    setInput("");
    sendVisi({ activity: "idle", pill: null });
  }

  // Custom Shortcut Recorder listener (active ONLY while user clicks "Custom..."!)
  useEffect(() => {
    if (!recordingHotkey) return;
    const onRecordKey = (e: KeyboardEvent) => {
      if (e.key === "Meta" || e.key === "Alt" || e.key === "Control" || e.key === "Shift") return;
      e.preventDefault();
      e.stopPropagation();
      if (e.key === "Escape") {
        setRecordingHotkey(null);
        setHotkeyNote("");
        return;
      }
      const res = captureCustomHotkey(e);
      if (res.error || !res.value) {
        setHotkeyNote(res.error || "Key tidak valid.");
        return;
      }
      if (recordingHotkey === "voice") {
        if (res.value === settingsRef.current.chatHotkey) {
          setHotkeyNote("Sama dengan Chat shortcut — pakai tombol Swap atau key lain.");
          return;
        }
        updateSettings({ voiceHotkey: res.value });
      } else {
        if (res.value === settingsRef.current.voiceHotkey) {
          setHotkeyNote("Sama dengan Voice shortcut — pakai tombol Swap atau key lain.");
          return;
        }
        updateSettings({ chatHotkey: res.value });
      }
      setHotkeyNote("");
      setRecordingHotkey(null);
    };
    window.addEventListener("keydown", onRecordKey, true);
    return () => window.removeEventListener("keydown", onRecordKey, true);
  }, [recordingHotkey]);

  // Native macOS shortcuts: ` (backtick) cancels active voice immediately; Esc cancels thinking/mic/speech or closes panel
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const f = stateFlagsRef.current;
      if (f.listening && (e.key === "`" || e.code === "Backquote") && !e.metaKey && !e.ctrlKey && !e.altKey) {
        e.preventDefault();
        cancelVoiceListen();
        return;
      }
      if (e.key !== "Escape") return;
      e.preventDefault();
      if (f.busy) cancelBrain();
      else if (f.listening) cancelVoiceListen();
      else if (f.speaking) postHost({ type: "stopSpeak" });
      else postHost({ type: "closeGlass" });
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);

  function speakText(text: string, expr?: ExpressionCommand, overridePersona?: VoicePersona) {
    const s = settingsRef.current;
    const lang: VoiceLang = s.sttLocale.startsWith("id") ? "id" : "en";
    const rawPersona = overridePersona ?? resolvePersona(s.voicePersonaId, customPersonasRef.current);
    const persona = personaSupportsLang(rawPersona, lang) ? rawPersona : resolvePersona("visi", customPersonasRef.current);
    const clean = shapeSpokenDelivery(text, persona);
    if (!clean) return;
    const openaiKey = s.openaiTtsKey.trim() || (s.provider === "openai" ? s.apiKey.trim() : "");
    const fx = persona.voiceFx || "none";
    const localV = sysInfoRef.current.localVoices;
    const safeAppleVoice = resolveAppleVoiceForLang(persona, lang, s.appleVoiceName);
    const allowRefClone = Boolean(persona.refAudioPath) && (!persona.refAudioLang || persona.refAudioLang === lang);

    // Strictly respect user's chosen Voice Engine + Language Capability Guard (never feed ID to EN-only voices!)
    setVoiceStatus("generating");
    setVoiceHint("");

    if (s.voiceEngine === "openai") {
      if (openaiKey) {
        postHost({
          type: "speak",
          engine: "openai",
          text: clean,
          voice: persona.openaiVoice || s.openaiVoice,
          model: s.openaiTtsModel,
          apiKey: openaiKey,
          language: lang,
          fx,
          volume: s.voiceVolume,
        });
      } else {
        setVoiceHint("OpenAI key belum diisi — memakai Apple voice.");
        postHost({
          type: "speak",
          engine: "apple",
          text: clean,
          voice: safeAppleVoice,
          language: lang,
          rateWpm: persona.appleRateWpm ?? s.appleRateWpm,
          fx,
          volume: s.voiceVolume,
        });
      }
      return;
    }

    if ((s.voiceEngine === "pocket" && localV?.pocket && lang === "en") || (s.voiceEngine === "turbo" && localV?.turbo && lang === "en")) {
      postHost({
        type: "speak",
        engine: s.voiceEngine,
        text: clean,
        language: "en",
        instruct: "",
        fx,
        refAudio: allowRefClone ? (persona.refAudioPath || "") : "",
        refText: "",
        refLang: "en",
        volume: s.voiceVolume,
      });
      return;
    }

    if (s.voiceEngine === "omnivoice" && localV?.omnivoice) {
      postHost({
        type: "speak",
        engine: "omnivoice",
        text: clean,
        language: lang,
        instruct: instructForExpression(expr, persona.omniInstruct || s.omniInstruct),
        fx,
        refAudio: allowRefClone ? (persona.refAudioPath || "") : "",
        refText: allowRefClone ? (persona.refText || "") : "",
        refLang: allowRefClone ? (persona.refAudioLang || lang) : "",
        volume: s.voiceVolume,
      });
      return;
    }

    // Piper model on this Mac (id_ID-news_tts-medium) is strictly Indonesian-capable ONLY!
    if (s.voiceEngine === "piper" && localV?.piper && lang === "id") {
      postHost({
        type: "speak",
        engine: "piper",
        text: clean,
        language: "id",
        instruct: "",
        fx,
        refAudio: "",
        refText: "",
        refLang: "",
        volume: s.voiceVolume,
      });
      return;
    }

    // Apple Native strictly matched to active language (Damayanti for ID; natural EN voice for EN)
    postHost({
      type: "speak",
      engine: "apple",
      text: clean,
      voice: safeAppleVoice,
      language: lang,
      rateWpm: persona.appleRateWpm ?? s.appleRateWpm,
      fx,
      volume: s.voiceVolume,
    });
  }

  function buildLiveContext(extraCalendarSummary?: string): string {
    const now = new Date();
    const yyyy = now.getFullYear();
    const mo = String(now.getMonth() + 1).padStart(2, "0");
    const dd = String(now.getDate()).padStart(2, "0");
    const hh = String(now.getHours()).padStart(2, "0");
    const mm = String(now.getMinutes()).padStart(2, "0");
    const late = now.getHours() >= 23 || now.getHours() < 5;
    const parts = [`Now: ${yyyy}-${mo}-${dd} ${hh}:${mm}${late ? " (late-night sleep guard)" : ""}`];
    if (study.active) {
      const remMin = Math.max(1, Math.ceil(study.active.remainingSec / 60));
      parts.push(`Active ${study.active.phase}: ${study.active.track} (${remMin}m left)`);
    } else if (study.todayNetMin > 0) {
      parts.push(`Study today: ${study.todayNetMin}m (${study.streakDays}d streak)`);
    }
    if (usage.github?.available) {
      parts.push(`GitHub today: ${usage.github.todayCommits ?? 0} commits (${usage.github.streakDays ?? 0}d streak)`);
    }
    const calSum = (extraCalendarSummary ?? calendarSummaryRef.current).trim();
    if (calSum) {
      parts.push(calSum);
    }
    return parts.join(" | ");
  }

  async function submitPrompt(rawText?: string) {
    const text = (rawText ?? input).trim();
    if (!text || (busy && !skydiveActive)) return;
    setInput("");
    if (inputRef.current) inputRef.current.style.height = "36px";
    const routeSkydiveOrLocal = localMode || skydiveActive;
    const useScreen = !routeSkydiveOrLocal && includeScreen;
    setIncludeScreen(false);
    if (!rawText && listening) postHost({ type: "stopListen" });

    const mySeq = ++turnSeqRef.current;
    const userMsg: ChatMessage = { id: `u-${Date.now()}`, role: "user", text, withScreen: useScreen, localOnly: localMode };
    const snap = messages.filter((m) => !m.localOnly);
    appendMessage(userMsg);
    setBusy(true);

    // Route Local or Live Skydive turns directly through Swift's Hybrid Skydive Engine (non-blocking steer!).
    if (routeSkydiveOrLocal) {
      const id = `pilot-${mySeq}`;
      setThinkingStage(skydiveActive ? "Skydive menjalankan…" : "Menyiapkan perintah…");
      setPilotApproval(null);
      sendVisi({ activity: "working", thinkingBar: skydiveActive ? "Skydive" : "Local", pill: null });
      addTask({ id, title: skydiveActive ? "Skydive · Live" : "Local · Mac", source: "visi", status: "running" });
      const result = await invokeHost<{ ok?: boolean; reply?: string; error?: string; ephemeral?: boolean }>(
        { type: "pilotStart", text }, 360_000,
      );
      if (mySeq !== turnSeqRef.current) return;
      if (result.error) postHost({ type: "cancelBrain" });
      appendMessage({
        id: `local-${Date.now()}`, role: "assistant", localOnly: localMode, ephemeral: result.ephemeral !== false,
        text: result.reply || result.error || "Tugas terhenti.",
      });
      updateTask(id, { status: result.ok ? "done" : "error", finishedAt: Date.now() });
      setPilotApproval(null);
      setBusy(false);
      sendVisi({ activity: "idle", thinkingBar: null, pill: result.ok ? "Selesai" : "Cek Chat", pillDuration: 1500 });
      return;
    }

    // 1. Check instant personalized macOS / Agent fast-path commands first (zero latency!)
    if (!useScreen) {
      const vc = await invokeHost<{
        ok?: boolean;
        handled?: boolean;
        reply?: string;
        permission?: PermissionKind | null;
        pendingId?: string | null;
        personaId?: string | null;
        voiceMuted?: boolean | null;
      }>({
        type: "voiceCommand",
        text,
      });
      if (turnSeqRef.current !== mySeq) return;
      if (vc?.handled && vc.reply) {
        let overridePersona: VoicePersona | undefined;
        if (vc.personaId) {
          overridePersona = resolvePersona(vc.personaId, customPersonasRef.current);
          updateSettings({ voicePersonaId: overridePersona.id, omniInstruct: overridePersona.omniInstruct });
        }
        if (typeof vc.voiceMuted === "boolean") {
          updateSettings({
            autoSpeak: !vc.voiceMuted,
            ...(vc.voiceMuted ? { agentVoiceCues: false } : {}),
          });
        }
        // Don't double-post if an actionApproval card already rendered
        if (!vc.pendingId) {
          appendMessage({
            id: `vc-${Date.now()}`,
            role: "assistant",
            text: vc.reply!,
            expression: vc.personaId || (typeof vc.voiceMuted === "boolean" ? (vc.voiceMuted ? "muted" : "voice on") : "action"),
            permission: vc.permission || undefined,
          });
        }
        const shouldSpeakVc = typeof vc.voiceMuted === "boolean" ? !vc.voiceMuted : settingsRef.current.autoSpeak;
        if (shouldSpeakVc && !vc.pendingId) {
          speakText(vc.reply, { pleasure: 0.7, arousal: 0.4 }, overridePersona);
        }
        setBusy(false);
        return;
      }
    }

    const initStage = useScreen ? "Reading screen..." : "Thinking...";
    setThinkingStage(initStage);
    sendVisi({ activity: "thinking", thinkingBar: initStage, pill: null });
    const turnTaskId = `turn-${Date.now()}`;
    addTask({
      id: turnTaskId,
      title: text.length > 46 ? `${text.slice(0, 45)}…` : text,
      detail: initStage,
      source: "visi",
      status: "running",
    });

    try {
      const wantsCalendar = /(calendar|kalender|schedule|jadwal|plan|rencana|agenda|meeting|rapat|besok|tomorrow|today|hari ini|next|selanjutnya)/i.test(text);
      let freshCalSummary = calendarSummaryRef.current;
      if (wantsCalendar || sysInfoRef.current.permissions?.calendar) {
        const calRes = await invokeHost<{ ok?: boolean; authorized?: boolean; summary?: string }>({
          type: "getCalendarContext",
          requestPermission: wantsCalendar,
        }, 4000);
        if (calRes && typeof calRes.summary === "string" && calRes.summary) {
          freshCalSummary = calRes.summary;
          setCalendarSummary(calRes.summary);
        }
        if (calRes && typeof calRes.authorized === "boolean") {
          setSysInfo((prev) => ({
            ...prev,
            permissions: prev.permissions ? { ...prev.permissions, calendar: calRes.authorized } : prev.permissions,
          }));
        }
      }
      const activePersona = resolvePersona(settingsRef.current.voicePersonaId, customPersonasRef.current);
      const { reply, expr, label, elapsedMs, usedBackup, actions, effectiveRole } = await runBrainTurn({
        userText: text,
        history: snap,
        settings: settingsRef.current,
        includeScreen: useScreen,
        appContext: activeApp,
        liveContext: buildLiveContext(freshCalSummary),
        persona: activePersona,
      });
      if (turnSeqRef.current !== mySeq) {
        updateTask(turnTaskId, { status: "error", detail: "Cancelled", finishedAt: Date.now() });
        return;
      }

      setActiveRole(effectiveRole);
      if (typeof elapsedMs === "number") setLastLatencyMs(elapsedMs);
      appendMessage({
        id: `a-${Date.now()}`,
        role: "assistant",
        text: reply,
        expression: effectiveRole !== "companion" ? ROLE_META[effectiveRole].label : label,
        latencyMs: elapsedMs,
        usedBackup,
      });

      // Execute any LLM-proposed typed macOS agent actions safely through Owner-Only AgentControlEngine!
      if (actions && actions.length > 0) {
        for (const act of actions) {
          const actStage =
            act.type === "delegate_ai"
              ? `Consulting ${act.args.target || "AI"}...`
              : act.type === "web_search"
                ? "Searching web..."
                : act.type === "media_control"
                  ? "Controlling Spotify..."
                  : act.type === "calendar_list" || act.type === "calendar_create" || act.type === "calendar_delete"
                    ? "Syncing calendar..."
                    : act.type === "type_text"
                      ? "Typing..."
                      : act.type === "press_key"
                        ? "Pressing key..."
                        : act.type === "run_command" || act.type === "run_applescript"
                          ? "Running on Mac..."
                          : `Running ${act.type.replace(/_/g, " ")}...`;
          setThinkingStage(actStage);
          sendVisi({ thinkingBar: actStage });
          const actTaskId = `act-${Date.now()}-${Math.random().toString(36).slice(2, 5)}`;
          addTask({
            id: actTaskId,
            title: act.type.replace(/_/g, " "),
            detail: act.reason || Object.values(act.args).filter(Boolean).join(" · ") || actStage,
            source: "action",
            status: "running",
          });
          const out = await invokeHost<{
            ok?: boolean;
            message?: string;
            permission?: PermissionKind | null;
            pendingId?: string | null;
          }>({
            type: "executeAgentAction",
            actionType: act.type,
            args: act.args,
            reason: act.reason || "",
          });
          updateTask(actTaskId, {
            status: out?.pendingId ? "waiting" : out?.ok ? "done" : "error",
            detail: out?.message || (out?.ok ? "Done" : "Failed"),
            finishedAt: out?.pendingId ? undefined : Date.now(),
          });
          if (
            out &&
            !out.pendingId &&
            out.message &&
            (!out.ok ||
              act.type === "web_search" ||
              act.type === "delegate_ai" ||
              act.type === "antigravity_mcp" ||
              act.type === "media_control" ||
              act.type === "type_text" ||
              act.type === "calendar_list" ||
              act.type === "calendar_create" ||
              act.type === "calendar_delete" ||
              act.type === "run_command" ||
              act.type === "run_applescript")
          ) {
            appendMessage({
              id: `act-${Date.now()}-${Math.random().toString(36).slice(2, 5)}`,
              role: "assistant",
              text: out.message,
              expression: out.ok ? act.type.replace(/_/g, " ") : undefined,
              permission: out.permission || undefined,
            });
          }
        }
      }

      updateTask(turnTaskId, {
        status: "done",
        detail: reply.length > 72 ? `${reply.slice(0, 71)}…` : reply,
        finishedAt: Date.now(),
      });
      sendVisi({ thinkingBar: null, pill: null });

      if (expr) {
        if (expr.form) sendVisi({ form: expr.form });
        sendVisi({ activity: expr.activity ?? "speaking" });
        if (expr.feeling) {
          sendVisi({ feeling: expr.feeling, hold: expr.hold });
        } else if (typeof expr.pleasure === "number" && typeof expr.arousal === "number" && typeof expr.dominance === "number") {
          sendVisi({ pleasure: expr.pleasure, arousal: expr.arousal, dominance: expr.dominance, hold: expr.hold ?? 5, gesture: expr.gesture });
          setPad({ pleasure: expr.pleasure, arousal: expr.arousal, dominance: expr.dominance });
        } else if (expr.gesture) {
          sendVisi({ accent: expr.gesture });
        }
      } else {
        sendVisi({ activity: "speaking" });
      }

      if (settingsRef.current.autoSpeak) {
        speakText(reply, expr);
      } else {
        const ms = Math.min(4200, Math.max(1400, reply.length * 36));
        window.setTimeout(() => sendVisi({ activity: "idle" }), ms);
      }
    } catch (err) {
      if (turnSeqRef.current !== mySeq) return;
      const rawMsg = err instanceof Error ? err.message : String(err);
      const isScreenPerm = rawMsg.startsWith("PERMISSION_SCREEN:");
      const cleanMsg = isScreenPerm ? rawMsg.replace("PERMISSION_SCREEN:", "").trim() : rawMsg;
      updateTask(turnTaskId, { status: "error", detail: cleanMsg, finishedAt: Date.now() });
      sendVisi({ activity: "idle", feeling: "unsure", hold: 3, thinkingBar: null, pill: isScreenPerm ? "Need Permission" : "Error", pillDuration: 2200 });
      appendMessage({
        id: `e-${Date.now()}`,
        role: "assistant",
        text: cleanMsg,
        permission: isScreenPerm ? "screen" : undefined,
      });
    } finally {
      if (turnSeqRef.current === mySeq) setBusy(false);
    }
  }

  submitPromptRef.current = submitPrompt;

  const providerShort: Record<Provider, string> = {
    "antigravity-cli": "Antigravity",
    "codex-cli": "ChatGPT",
    "gemini-cli": "Gemini",
    "claude-cli": "Claude",
    "mlx-local": "M5 MLX",
    openai: "OpenAI",
    gemini: "Gemini API",
    anthropic: "Claude API",
    ollama: "Ollama",
    local: "Local",
  };

  const agyGroups = groupAgyModels(agyModels);
  const codexGroups = groupCodexModels(codexModels);
  const headerBadge = formatShortModelBadge(settings.provider, settings.model, agyModels, codexModels);

  function shortFamilyLabel(fam: string): string {
    return fam.replace(/^Claude\s+/i, "").replace(/^Orchestrator$/i, "Orch");
  }

  function renderDynamicModelPicker(
    targetProvider: Provider,
    currentModel: string,
    onPick: (nextModel: string) => void,
    target: "primary" | "backup" = "primary",
    compact = false,
  ) {
    const chipCls = compact ? "gpill xs" : "gpill sm";
    if (targetProvider === "antigravity-cli") {
      const effModel = currentModel.trim() || DEFAULT_MODELS["antigravity-cli"];
      const activeOpt = agyModels.find((m) => m.id === effModel);
      const activeFam = activeOpt
        ? normalizeFamilyName(activeOpt.family)
        : agyGroups[0]?.family ?? "Helium";
      const activeGrp = agyGroups.find((g) => g.family === activeFam) ?? agyGroups[0];
      return (
        <div className={`model-picker ${compact ? "compact" : ""}`}>
          <div className="pill-wrap compact-gap">
            {agyGroups.map((g) => (
              <button
                key={g.family}
                type="button"
                className={`${chipCls} ${activeFam === g.family ? "active" : ""}`}
                onClick={() => selectAntigravityFamily(g.family, target)}
                title={g.family}
              >
                {shortFamilyLabel(g.family)}
              </button>
            ))}
          </div>
          {activeGrp && activeGrp.items.length > 0 && (
            <div className={`seg-mini cols-${Math.min(4, Math.max(2, activeGrp.items.length))}`}>
              {activeGrp.items.map((opt) => (
                <button
                  key={opt.id}
                  type="button"
                  className={effModel === opt.id ? "active" : ""}
                  onClick={() => onPick(opt.id)}
                >
                  {opt.tier === "Medium" ? "Med" : opt.tier}
                </button>
              ))}
            </div>
          )}
        </div>
      );
    }

    if (targetProvider === "codex-cli") {
      const effModel = currentModel.trim() || codexModels[0]?.id || DEFAULT_MODELS["codex-cli"];
      const activeOpt = codexModels.find((m) => m.id === effModel || m.id.startsWith(`${effModel}:`));
      const activeFam = activeOpt ? activeOpt.family : codexGroups[0]?.family ?? "Astra 6.3";
      const activeGrp = codexGroups.find((g) => g.family === activeFam) ?? codexGroups[0];
      return (
        <div className={`model-picker ${compact ? "compact" : ""}`}>
          <div className="pill-wrap compact-gap">
            {codexGroups.map((g) => (
              <button
                key={g.family}
                type="button"
                className={`${chipCls} ${activeFam === g.family ? "active" : ""}`}
                onClick={() => selectCodexFamily(g.family, target)}
                title={g.family}
              >
                {g.family}
              </button>
            ))}
          </div>
          {activeGrp && activeGrp.items.length > 0 && (
            <div className={`seg-mini cols-${Math.min(4, Math.max(2, activeGrp.items.length))}`}>
              {activeGrp.items.map((opt) => (
                <button
                  key={opt.id}
                  type="button"
                  className={effModel === opt.id ? "active" : ""}
                  onClick={() => onPick(opt.id)}
                >
                  {opt.tier === "Medium" ? "Med" : opt.tier}
                </button>
              ))}
            </div>
          )}
        </div>
      );
    }

    if (targetProvider === "mlx-local") {
      const models = mlx.models.length > 0 ? mlx.models : (sysInfo.mlxModels ?? []);
      return (
        <div className={`model-picker ${compact ? "compact" : ""}`}>
          <div className="ollama-bar">
            <span className="well-meta">
              {mlx.running
                ? `M5 Metal 4 · Active`
                : mlx.starting || mlxBusy
                  ? "Loading M5 weights..."
                  : mlx.installed || sysInfo.mlxInstalled
                    ? `Stopped · 0 MB RAM`
                    : "mlx_lm not found"}
            </span>
            <div className="pill-wrap compact-gap">
              {mlx.running ? (
                <button
                  type="button"
                  className="gpill xs danger-hover"
                  disabled={mlxBusy}
                  onClick={() => controlMlx("stop")}
                >
                  Stop
                </button>
              ) : (
                <button
                  type="button"
                  className="gpill xs active"
                  disabled={mlxBusy || !(mlx.installed || sysInfo.mlxInstalled)}
                  onClick={() => controlMlx("start", currentModel || models[0])}
                >
                  {mlxBusy ? "Loading..." : "Start MLX"}
                </button>
              )}
            </div>
          </div>
          {models.length > 0 && (
            <div className="pill-wrap compact-gap">
              {models.map((m) => {
                const shortName = m
                  .split("/")
                  .pop()
                  ?.replace(/-abliterated|-it-qat|-Instruct|-4bit|-lm/gi, "")
                  .slice(0, 18) || m;
                return (
                  <button
                    key={m}
                    type="button"
                    className={`${chipCls} ${currentModel === m ? "active" : ""}`}
                    onClick={() => {
                      onPick(m);
                      if (mlx.running && target === "primary") {
                        controlMlx("start", m);
                      }
                    }}
                    title={m}
                  >
                    {shortName}
                  </button>
                );
              })}
            </div>
          )}
        </div>
      );
    }

    if (targetProvider === "ollama") {
      return (
        <div className={`model-picker ${compact ? "compact" : ""}`}>
          <div className="ollama-bar">
            <span className="well-meta">
              {ollama.running
                ? `Running · ${ollama.models.length} model${ollama.models.length === 1 ? "" : "s"}`
                : ollama.installed
                  ? "Stopped · 0 MB RAM"
                  : "Not installed on this Mac"}
            </span>
            <div className="pill-wrap">
              {!ollama.installed ? (
                <>
                  <button
                    type="button"
                    className="gpill sm active"
                    onClick={() => postHost({ type: "openURL", url: "https://ollama.com/download" })}
                  >
                    <span>Install</span>
                    <Icon.External />
                  </button>
                  <button
                    type="button"
                    className="gpill sm"
                    disabled={ollamaBusy}
                    onClick={() => controlOllama("status")}
                  >
                    <Icon.Refresh />
                  </button>
                </>
              ) : ollama.running ? (
                <>
                  <button
                    type="button"
                    className="gpill sm"
                    disabled={ollamaBusy}
                    onClick={() => controlOllama("status")}
                    title="Refresh models"
                  >
                    <Icon.Refresh />
                  </button>
                  <button
                    type="button"
                    className="gpill sm danger-hover"
                    disabled={ollamaBusy}
                    onClick={() => controlOllama("stop")}
                  >
                    Stop
                  </button>
                </>
              ) : (
                <button
                  type="button"
                  className="gpill sm active"
                  disabled={ollamaBusy}
                  onClick={() => controlOllama("start")}
                >
                  {ollamaBusy ? "Starting..." : "Start Ollama"}
                </button>
              )}
            </div>
          </div>
          {ollama.running && ollama.models.length > 0 && (
            <div className="pill-wrap">
              {ollama.models.map((m) => (
                <button
                  key={m}
                  type="button"
                  className={`gpill sm ${currentModel === m ? "active" : ""}`}
                  onClick={() => onPick(m)}
                >
                  {m}
                </button>
              ))}
            </div>
          )}
          {ollama.running && ollama.models.length === 0 && (
            <span className="well-meta">Run `ollama pull llama3.2` in Terminal to add a local model.</span>
          )}
        </div>
      );
    }

    const presets = PROVIDER_MODEL_PRESETS[targetProvider] ?? [];
    if (presets.length > 0) {
      return (
        <div className={`model-picker ${compact ? "compact" : ""}`}>
          <div className="pill-wrap">
            {presets.map((opt) => (
              <button
                key={opt.id || "default"}
                type="button"
                className={`gpill sm ${currentModel.trim() === opt.id ? "active" : ""}`}
                onClick={() => onPick(opt.id)}
              >
                {opt.label}
              </button>
            ))}
          </div>
        </div>
      );
    }

    return null;
  }

  return (
    <div className="glass-shell" onPointerDown={() => postHost({ type: "focusGlass" })}>
      {/* Minimal Monochrome Header — Click Model Pill for Instant Family/Tier Switcher */}
      <header className="header">
        <div className="brand">
          <div className="brand-mark emblem" title="Click name to personalize">
            <Icon.VisiMark />
          </div>
          <div className="brand-text">
            <div className="brand-row">
              {renamingName ? (
                <input
                  type="text"
                  autoFocus
                  className="brand-rename-input"
                  value={settings.companionName}
                  maxLength={20}
                  onChange={(e) => updateSettings({ companionName: e.target.value })}
                  onBlur={() => setRenamingName(false)}
                  onKeyDown={(e) => {
                    if (e.key === "Enter" || e.key === "Escape") {
                      e.preventDefault();
                      setRenamingName(false);
                    }
                  }}
                />
              ) : (
                <h1
                  className="brand-name-btn"
                  onClick={() => setRenamingName(true)}
                  title="Click to rename your companion"
                >
                  {settings.companionName.trim() || "Visi"}
                </h1>
              )}
              <button
                type="button"
                className={`meta-pill clickable ${quickModelOpen ? "open" : ""}`}
                onClick={() => {
                  setQuickModelOpen((v) => {
                    if (!v) refreshModels(false);
                    return !v;
                  });
                }}
                disabled={localMode}
                title={localMode ? `Local · ${PILOT_TIERS.find((t) => t.id === pilotTier)?.desc ?? "On device"}` : "Quick switch AI model, role mode, backup & voice cues"}
              >
                <span>{localMode ? `Local · ${pilotTier === "eco" ? "Eco" : pilotTier === "turbo" ? "Turbo" : "Balanced"}` : headerBadge}</span>
                {!localMode && <Icon.ChevronDown />}
              </button>
            </div>
            <span className="brand-sub">
              {skydiveActive
                ? `Skydive ${skydiveMode}`
                : settings.agentMode !== "auto"
                  ? ROLE_META[settings.agentMode].label
                  : activeRole !== "companion"
                    ? ROLE_META[activeRole].label
                    : pet.activity}
              {" · "}
              {pet.fps} fps
              {metrics ? ` · ${metrics.appRamMB}MB` : ""}
              {" · v6.0"}
            </span>
          </div>
        </div>

        <div className="header-actions">
          {/* Clean 2-Button Header (Zero Overlap at 396px!): Voice Mute/Unmute + Close */}
          <button
            type="button"
            className={`gpill icon-only ${settings.autoSpeak ? "active" : "quiet-trigger"}`}
            onClick={() => {
              const next = !settings.autoSpeak;
              updateSettings({
                autoSpeak: next,
                ...(next ? {} : { agentVoiceCues: false }),
              });
              if (!next) postHost({ type: "stopSpeak" });
            }}
            title={
              settings.autoSpeak
                ? "Voice ON (⌃⌥S to mute · or say 'mute' — frees TTS RAM)"
                : "Muted (0 MB RAM · ⌃⌥S to unmute · or say 'unmute')"
            }
          >
            {settings.autoSpeak ? <Icon.VolumeOn /> : <Icon.VolumeOff />}
          </button>
          <button
            type="button"
            className="gpill icon-only"
            onClick={() => postHost({ type: "closeGlass" })}
            title="Close (Esc)"
          >
            <Icon.Close />
          </button>
        </div>
      </header>

      {/* Instant Floating Quick AI Switcher (Model Family × Tier + Backup Swap + Voice Cues) */}
      {quickModelOpen && (
        <div className="quick-tray">
          <div className="quick-tray-head">
            <span className="well-title">{providerShort[settings.provider]}</span>
            <div className="pill-wrap">
              <button
                type="button"
                className={`gpill sm ${settings.agentVoiceCues ? "active" : ""}`}
                onClick={() => updateSettings({ agentVoiceCues: !settings.agentVoiceCues })}
                title="Subtle voice cues for long thinking & task done"
              >
                Cues {settings.agentVoiceCues ? "On" : "Off"}
              </button>
              {settings.fallbackProvider !== "none" && settings.fallbackProvider !== settings.provider && (
                <button
                  type="button"
                  className="gpill sm"
                  onClick={swapPrimaryAndBackup}
                  title={`Swap with backup (${providerShort[settings.fallbackProvider]})`}
                >
                  <Icon.Swap />
                  <span>{providerShort[settings.fallbackProvider]}</span>
                </button>
              )}
              <button
                type="button"
                className="micro-btn"
                onClick={() => setQuickModelOpen(false)}
                title="Close switcher"
              >
                <Icon.Close />
              </button>
            </div>
          </div>
          {renderDynamicModelPicker(
            settings.provider,
            settings.model,
            (nextModel) => updateSettings({ model: nextModel }),
            "primary",
            true,
          )}
          <div className="seg-mini cols-5">
            {(
              [
                ["auto", "Auto"],
                ["companion", "Buddy"],
                ["ta-defense", "TA"],
                ["dsa-mentor", "DSA"],
                ["manager", "Mgr"],
              ] as [AgentMode, string][]
            ).map(([m, label]) => (
              <button
                key={m}
                type="button"
                className={settings.agentMode === m ? "active" : ""}
                onClick={() => updateSettings({ agentMode: m })}
              >
                {label}
              </button>
            ))}
          </div>
          <div className="seg-mini cols-3">
            {(
              [
                ["restricted", "Read Only"],
                ["ask", "Plan First"],
                ["full", "Full Access"],
              ] as [HarnessPermissionMode, string][]
            ).map(([pm, label]) => (
              <button
                key={pm}
                type="button"
                className={settings.permissionMode === pm ? "active" : ""}
                onClick={() => updateSettings({ permissionMode: pm, agentMasterEnabled: pm !== "restricted" })}
                title="AI Harness Mode: Plan First asks before acting; Full Access executes immediately"
              >
                {label}
              </button>
            ))}
          </div>
        </div>
      )}

      {/* Single Predictable 4-Tab Capsule Navigation (Obvious · Clear Labels · Zero Scattered Hidden Icons!) */}
      <nav className="seg-dock">
        {(
          [
            ["chat", "Chat", Icon.Chat, null],
            ["focus", study.active ? formatClock(study.active.remainingSec) : "Timer", Icon.Timer, null],
            ["tasks", "Tasks", Icon.Tasks, activeTaskCount > 0 ? String(activeTaskCount) : null],
            ["studio", "Studio", Icon.Gear, null],
          ] as const
        ).map(([id, label, Ic, badge]) => (
          <button
            key={id}
            type="button"
            className={`seg-tab ${tab === id ? "active" : ""}`}
            onClick={() => {
              setQuickModelOpen(false);
              setTab(id);
              if (id === "focus") refreshStudy();
              if (id === "studio") {
                refreshUsage();
                refreshPermissions();
              }
            }}
          >
            <Ic />
            <span className="seg-label">{label}</span>
            {badge && <span className="seg-badge">{badge}</span>}
          </button>
        ))}
      </nav>

      {/* Active Ringing Alarm Banner (Snooze + Dismiss!) */}
      {firedAlarm && (
        <div className="alarm-fired-banner">
          <div className="alarm-fired-info">
            <Icon.Timer />
            <span>{firedAlarm.label}</span>
          </div>
          <div className="pill-wrap compact-gap">
            <button
              type="button"
              className="gpill xs"
              onClick={() => {
                postHost({
                  type: "alarmSnooze",
                  label: firedAlarm.label,
                  minutes: firedAlarm.snoozeMin,
                  sound: firedAlarm.sound,
                  speakAlert: firedAlarm.speakAlert,
                  customMessage: firedAlarm.customMessage,
                });
                setFiredAlarm(null);
              }}
            >
              +{firedAlarm.snoozeMin}m
            </button>
            <button
              type="button"
              className="gpill xs active"
              onClick={() => setFiredAlarm(null)}
            >
              Dismiss
            </button>
          </div>
        </div>
      )}

      {/* Compact Live Study Block Progress Bar (visible on Chat/Look/Life/Usage/Settings while a block runs!) */}
      {study.active && tab !== "focus" && (() => {
        const totalSec = Math.max(
          1,
          (study.active.phase === "break" ? study.active.breakMin : study.active.plannedMin) * 60,
        );
        const pct = Math.max(2, Math.min(100, ((totalSec - study.active.remainingSec) / totalSec) * 100));
        return (
          <div
            className={`study-live-ribbon ${study.active.phase === "break" ? "is-break" : ""} ${study.active.paused ? "is-paused" : ""}`}
            onClick={() => {
              setTab("focus");
              refreshStudy();
            }}
            role="button"
            tabIndex={0}
            title="Click to open Focus Studio"
          >
            <div className="study-ribbon-left">
              <Icon.Timer />
              <span className="study-ribbon-track">
                {study.active.phase === "break" ? "Break" : study.active.track}
              </span>
            </div>
            <div className="study-ribbon-right">
              <strong className="study-ribbon-clock">
                {study.active.paused ? "PAUSED" : formatClock(study.active.remainingSec)}
              </strong>
              <button
                type="button"
                className="micro-btn"
                onClick={(e) => {
                  e.stopPropagation();
                  postHost({ type: study.active?.paused ? "studyResume" : "studyPause" });
                }}
                title={study.active.paused ? "Resume block" : "Pause block"}
              >
                {study.active.paused ? <Icon.Play /> : <Icon.Pause />}
              </button>
            </div>
            <div className="study-ribbon-bar" aria-hidden="true">
              <div className="study-ribbon-fill" style={{ width: `${pct.toFixed(1)}%` }} />
            </div>
          </div>
        );
      })()}

      {/* TAB: TASK ACTIVITY PAD (View all running & completed Visi + Antigravity jobs in one place!) */}
      {tab === "tasks" && (
        <div className="body-scroll">
          <div className="well">
            <div className="well-head">
              <span className="well-title">Task Pad ({activeTaskCount} active)</span>
              <div className="pill-wrap compact-gap">
                {(busy || activeTaskCount > 0) && (
                  <button
                    type="button"
                    className="gpill xs danger-hover"
                    onClick={() => {
                      cancelBrain();
                      postHost({ type: "cancelBackgroundTask" });
                    }}
                    title="Stop all running background tasks (⌃⌥X)"
                  >
                    Stop All
                  </button>
                )}
                {tasks.length > 0 && (
                  <button
                    type="button"
                    className="gpill xs"
                    onClick={() => setTasks((prev) => prev.filter((x) => x.status === "running" || x.status === "waiting"))}
                  >
                    Clear Done
                  </button>
                )}
              </div>
            </div>
            {study.active && (
              <div
                className="task-card is-running"
                role="button"
                tabIndex={0}
                onClick={() => {
                  setTab("focus");
                  refreshStudy();
                }}
              >
                <div className="task-card-top">
                  <span className="task-title">Timer · {study.active.track}</span>
                  <span className="task-badge">{study.active.paused ? "Paused" : formatClock(study.active.remainingSec)}</span>
                </div>
                <span className="task-detail">Active timer (click to open Timer)</span>
              </div>
            )}
            {tasks.length === 0 && !study.active ? (
              <span className="well-meta">
                Belum ada kerjaan berjalan. Semua perintah chat, aksi Spotify/Calendar/Terminal, dan hook Antigravity otomatis tercatat real-time di sini.
              </span>
            ) : (
              <div className="task-list">
                {tasks.map((item) => {
                  const sec = Math.max(
                    0,
                    Math.round(((item.finishedAt ?? Date.now()) - item.startedAt) / 1000),
                  );
                  return (
                    <div key={item.id} className={`task-card is-${item.status}`}>
                      <div className="task-card-top">
                        <span className="task-title">{item.title}</span>
                        <span className="task-badge">
                          {item.status === "running"
                            ? "Running"
                            : item.status === "waiting"
                              ? "Approve"
                              : item.status === "cancelled"
                                ? "Cancelled"
                                : item.status === "done"
                                  ? `Done · ${sec}s`
                                  : "Error"}
                        </span>
                      </div>
                      {item.detail && <span className="task-detail">{item.detail}</span>}
                      <div className="task-card-foot">
                        <span>{item.source === "antigravity" ? "Antigravity" : item.source === "action" ? "Mac Action" : settings.companionName.trim() || "Visi"}</span>
                        {item.status === "running" || item.status === "waiting" ? (
                          <button
                            type="button"
                            className="gpill xs danger-hover"
                            onClick={() => {
                              if (item.source === "antigravity") {
                                updateTask(item.id, { status: "cancelled", detail: "Dismissed from Task Pad", finishedAt: Date.now() });
                              } else {
                                cancelBrain();
                                postHost({ type: "cancelBackgroundTask" });
                              }
                            }}
                            title="Cancel this running task (⌃⌥X)"
                          >
                            Cancel
                          </button>
                        ) : (
                          <button
                            type="button"
                            className="micro-btn"
                            onClick={() => setTasks((prev) => prev.filter((x) => x.id !== item.id))}
                            title="Remove"
                          >
                            <Icon.Close />
                          </button>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
            )}
          </div>
          {study.todos && study.todos.filter((t) => !t.done).length > 0 && (
            <div className="well">
              <div className="well-head">
                <span className="well-title">Open To-Dos ({study.todos.filter((t) => !t.done).length})</span>
                <button type="button" className="gpill xs" onClick={() => setTab("focus")}>
                  Timer
                </button>
              </div>
              <div className="task-list">
                {study.todos.filter((t) => !t.done).slice(0, 5).map((td) => (
                  <div key={td.id} className="task-card">
                    <div className="task-card-top">
                      <span className="task-title">{td.text}</span>
                      <span className="task-badge">To-Do</span>
                    </div>
                  </div>
                ))}
              </div>
            </div>
          )}
        </div>
      )}

      {/* TAB 1: CHAT (with clean slim sub-bar for Mode Pill + New Chat — zero header clutter!) */}
      {tab === "chat" && (
        <>
          <div className="chat-subbar">
            <div className="chat-subbar-left">
              <button
                type="button"
                className={`chat-new-btn skydive-toggle ${skydiveActive ? "is-live" : ""} mode-${skydiveMode}`}
                aria-pressed={skydiveActive}
                title={
                  skydiveActive
                    ? `Skydive Live (${skydiveMode}) — klik untuk Stop (⌃⌥D)`
                    : "Mulai Skydive Live Hands-Free (⌃⌥D)"
                }
                onClick={() => {
                  setQuickModelOpen(false);
                  toggleSkydiveLive();
                }}
              >
                <Icon.Parachute />
                <span>Skydive</span>
                {skydiveActive && (
                  <span
                    className={`skydive-pill-dot ${skydiveMuted ? "is-muted" : skydiveMode === "guide" ? "is-guide" : ""}`}
                    aria-hidden="true"
                  />
                )}
              </button>
              <button
                type="button"
                className="chat-new-btn pilot-toggle"
                aria-pressed={localMode}
                disabled={busy || listening}
                title="Local · Apple Intelligence & MLX offline mode"
                onClick={() => {
                  setIncludeScreen(false);
                  setQuickModelOpen(false);
                  setLocalMode(!localMode);
                }}
              >
                <span aria-hidden="true" />Local
              </button>
            </div>
            <span className="chat-subbar-meta">
              {skydiveActive
                ? `${skydiveMuted ? "Muted" : "Live"} · ${skydiveMode === "guide" ? "Guide" : skydiveMode === "ghost" ? "Ghost" : "Drive"}`
                : localMode
                  ? settings.permissionMode === "restricted"
                    ? "Hanya baca"
                    : pilotTier === "eco"
                      ? "Konfirmasi ketat"
                      : settings.permissionMode === "full"
                        ? "Auto aman"
                        : "Konfirmasi aksi"
                  : `${
                      settings.permissionMode === "full"
                        ? "Full"
                        : settings.permissionMode === "restricted"
                          ? "Read"
                          : "Plan"
                    } · ${formatHotkeyLabel(settings.voiceHotkey)}`}
            </span>
            {messages.some((m) => m.role === "user") && (
              <button
                type="button"
                className="chat-new-btn"
                onClick={startNewChatPage}
                title="Clear this conversation from this Mac"
              >
                <Icon.NewChat />
                <span>New</span>
              </button>
            )}
          </div>
          {(skydiveActive || localMode) && (
            <div className={`skydive-strip ${skydiveActive ? "is-live" : ""} mode-${skydiveMode}`}>
              <div className="skydive-strip-row">
                <div className="skydive-mode-group" role="radiogroup" aria-label="Skydive execution mode">
                  {SKYDIVE_MODES.map((m) => (
                    <button
                      key={m.id}
                      type="button"
                      role="radio"
                      aria-checked={skydiveMode === m.id}
                      className={`skydive-mode-btn ${skydiveMode === m.id ? "active" : ""} mode-${m.id}`}
                      title={m.desc}
                      onClick={() => selectSkydiveMode(m.id)}
                    >
                      {m.label}
                    </button>
                  ))}
                </div>
                <span className="skydive-mode-hint">
                  {SKYDIVE_MODES.find((m) => m.id === skydiveMode)?.short}
                </span>
              </div>

              <div className="skydive-strip-row">
                <div className="pilot-tier-group" role="radiogroup" aria-label="Pilih resource tier Local AI">
                  {PILOT_TIERS.map((t) => (
                    <button
                      key={t.id}
                      type="button"
                      role="radio"
                      aria-checked={pilotTier === t.id}
                      className={`pilot-tier-btn ${pilotTier === t.id ? "active" : ""} tier-${t.id}`}
                      disabled={busy}
                      title={`${t.label} (${t.ram}): ${t.desc}`}
                      onClick={() => selectPilotTier(t.id)}
                    >
                      {t.label}
                    </button>
                  ))}
                </div>
                <div className="pilot-tier-meta">
                  <button
                    type="button"
                    className={`pilot-hud-chip ${pilotHud ? "on" : ""}`}
                    aria-pressed={pilotHud}
                    disabled={busy}
                    title="Tampilkan Skydive On-Screen Overlay HUD (highlight tombol, badge SoM, klik ripple, Esc×2 stop)"
                    onClick={() => setPilotHud((v) => !v)}
                  >
                    HUD
                  </button>
                  {pilotTier === "turbo" && (mlx.installed || sysInfo.mlxInstalled) ? (
                    <button
                      type="button"
                      className="pilot-mlx-chip"
                      disabled={mlxBusy || busy}
                      title={mlx.running ? "Stop MLX server untuk bebaskan RAM" : "Nyalakan MLX lokal untuk otak Turbo"}
                      onClick={() => controlMlx(mlx.running ? "stop" : "start")}
                    >
                      {mlxBusy ? "…" : mlx.running ? "Stop MLX" : "+ MLX"}
                    </button>
                  ) : (
                    <span>
                      {pilotTier === "turbo" && mlx.running
                        ? "MLX Live"
                        : PILOT_TIERS.find((t) => t.id === pilotTier)?.short}
                    </span>
                  )}
                </div>
              </div>

              {skydiveActive && (
                <div className={`skydive-live-banner ${skydiveMuted ? "is-muted" : ""}`} role="status" aria-live="polite">
                  <span
                    className={`skydive-live-dot ${skydiveMuted ? "is-muted" : skydiveMode === "guide" ? "is-guide" : ""}`}
                    aria-hidden="true"
                  />
                  <span className="skydive-live-text" title={skydiveLiveText || undefined}>
                    {skydiveMuted
                      ? "🔇 Mic dijeda"
                      : skydiveLiveText || "🎙 Always-Listening aktif — langsung bicara perintahmu…"}
                  </span>
                  <div className="skydive-live-actions">
                    <button
                      type="button"
                      className={`skydive-mini-btn ${skydiveMuted ? "is-muted" : ""}`}
                      onClick={toggleSkydiveMute}
                      title={skydiveMuted ? "Unmute mikrofon Skydive" : "Jeda mikrofon Skydive"}
                    >
                      {skydiveMuted ? "Unmute" : "Mute"}
                    </button>
                    <button
                      type="button"
                      className="skydive-mini-btn is-stop"
                      onClick={() => toggleSkydiveLive(false)}
                      title="Stop Skydive Live (⌃⌥D)"
                    >
                      Stop (⌃⌥D)
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}
          {skydiveActive && !busy && (
            <div className="pilot-hints">
              {SKYDIVE_EXAMPLES.map((example) => (
                <button
                  key={example}
                  type="button"
                  className="chat-new-btn"
                  onClick={() => {
                    setInput(example);
                    inputRef.current?.focus();
                  }}
                >
                  {example}
                </button>
              ))}
            </div>
          )}
          {!skydiveActive && localMode && !busy && (
            <div className="pilot-hints">
              {["Ringkas layar", "Buka Finder lalu baca layar", "skydive: cari pengaturan"].map((example) => (
                <button key={example} type="button" className="chat-new-btn"
                  onClick={() => { setInput(example); inputRef.current?.focus(); }}>{example}</button>
              ))}
            </div>
          )}
          {saveFailed && <div role="alert">Penyimpanan penuh. Chat belum tersimpan.</div>}
          <div className="chat-scroll" ref={listRef}>
            {messages.map((m) => (
              <div key={m.id} className={`msg-row ${m.role}`}>
                {m.localOnly ? <div className={`msg ${m.role} pilot-text`}>{m.text}</div>
                  : <RichChatBubble text={m.text} role={m.role} withScreen={m.withScreen} />}
                {m.localOnly && <div className="msg-tag">{m.ephemeral ? "Local · hanya sesi ini" : "Local"}</div>}
                {m.permission && (
                  <button
                    type="button"
                    className="gpill sm perm-action"
                    onClick={() => {
                      if (m.permission === "policy") {
                        setTab("studio");
                        setStudioSub("ai");
                      } else {
                        postHost({ type: "openSystemSettings", pane: m.permission });
                      }
                    }}
                  >
                    <span>{PERMISSION_CTA[m.permission]}</span>
                    <Icon.External />
                  </button>
                )}
                {m.approval && (
                  <div className="approval-card">
                    <div className="approval-detail">{m.approval.detail}</div>
                    <div className="pill-wrap compact-gap">
                      <button
                        type="button"
                        className="gpill xs emerald"
                        onClick={() => void handleApproveAction(m.approval!, m.id)}
                      >
                        Approve
                      </button>
                      <button
                        type="button"
                        className="gpill xs danger-hover"
                        onClick={() => handleRejectAction(m.approval!, m.id)}
                      >
                        Cancel
                      </button>
                    </div>
                  </div>
                )}
                {(m.expression || typeof m.latencyMs === "number" || m.usedBackup) && (
                  <div className="msg-tag">
                    {[
                      m.expression,
                      typeof m.latencyMs === "number" ? `${(m.latencyMs / 1000).toFixed(1)}s` : null,
                      m.usedBackup ? `backup: ${providerShort[m.usedBackup as Provider] || m.usedBackup}` : null,
                    ]
                      .filter(Boolean)
                      .join(" · ")}
                  </div>
                )}
              </div>
            ))}
            {busy && pilotApproval && (
              <div className="approval-card pilot-approval" role="alert">
                <strong>Konfirmasi tindakan</strong>
                <div className="approval-detail">{thinkingStage}</div>
                <div className="pill-wrap compact-gap">
                  <button type="button" className="gpill sm emerald" onClick={() => {
                    postHost({ type: "pilotDecision", token: pilotApproval, approved: true });
                    setPilotApproval(null);
                    setThinkingStage("Menjalankan…");
                  }}>Lanjutkan</button>
                  <button type="button" className="gpill sm" onClick={cancelBrain}>Batalkan</button>
                </div>
              </div>
            )}
            {busy && !pilotApproval && (
              <div className="msg-row assistant">
                <div className="msg assistant thinking-row animated" role="status">
                  <div className="thinking-wave" aria-hidden="true">
                    <span />
                    <span />
                    <span />
                  </div>
                  <span className="thinking-label">{thinkingStage}</span>
                  <button type="button" className="cancel-inline" onClick={cancelBrain}>
                    Cancel
                  </button>
                </div>
              </div>
            )}
          </div>

          {listening && (
            <div className="voice-live-dock">
              <div className="voice-wave-bars" aria-hidden="true">
                {[0.55, 0.9, 1.0, 0.78, 0.95, 0.7, 0.5].map((w, i) => (
                  <span
                    key={i}
                    style={{
                      height: `${Math.max(4, Math.min(20, 4 + micLevel * 18 * w))}px`,
                    }}
                  />
                ))}
              </div>
              <span className="voice-live-hint">
                {`${formatHotkeyLabel(settings.voiceHotkey)} to send · \` to cancel`}
              </span>
              <div className="pill-wrap compact-gap">
                <button
                  type="button"
                  className="gpill xs emerald"
                  disabled={!input.trim()}
                  onClick={() => postHost({ type: "stopListen" })}
                >
                  Send
                </button>
                <button
                  type="button"
                  className="gpill xs danger-hover"
                  onClick={cancelVoiceListen}
                >
                  Cancel
                </button>
              </div>
            </div>
          )}

          <form
            className={`composer ${listening ? "is-listening" : ""}`}
            onSubmit={(e) => {
              e.preventDefault();
              void submitPrompt();
            }}
          >
            <button
              type="button"
              style={localMode ? { display: "none" } : undefined}
              className={`gpill icon-only ${includeScreen ? "active" : ""}`}
              onClick={() => {
                if (!includeScreen && sysInfo.permissions && !sysInfo.permissions.screen) {
                  appendMessage({
                    id: `perm-ss-${Date.now()}`,
                    role: "assistant",
                    text: "Butuh izin Screen Recording supaya Visi bisa melihat layar kamu.",
                    permission: "screen",
                  });
                  return;
                }
                setIncludeScreen((v) => !v);
              }}
              title="Attach screen (SS)"
            >
              <Icon.Camera />
            </button>
            <button
              type="button"
              disabled={busy && localMode}
              className={`gpill icon-only ${listening ? "recording" : ""}`}
              onClick={() => {
                if (listening) postHost({ type: "stopListen" });
                else {
                  if (speaking) postHost({ type: "stopSpeak" });
                  postHost({ type: "startListen", locale: settings.sttLocale, sttEngine: settings.sttEngine });
                }
              }}
              title={
                listening
                  ? `Send voice now (${formatHotkeyLabel(settings.voiceHotkey)})`
                  : `Voice command (${formatHotkeyLabel(settings.voiceHotkey)})`
              }
            >
              <Icon.Mic />
            </button>
            <textarea
              ref={inputRef}
              rows={1}
              className="composer-textarea"
              value={input}
              onChange={(e) => {
                setInput(e.target.value);
                const el = e.target;
                el.style.height = "auto";
                el.style.height = `${Math.min(104, Math.max(36, el.scrollHeight))}px`;
                if (e.target.value.length > 0 && pet.activity === "idle") sendVisi({ activity: "listening" });
                else if (e.target.value.length === 0 && pet.activity === "listening") sendVisi({ activity: "idle" });
              }}
              onKeyDown={(e) => {
                if (e.key === "Enter" && !e.shiftKey) {
                  e.preventDefault();
                  void submitPrompt();
                  if (inputRef.current) inputRef.current.style.height = "36px";
                }
              }}
              placeholder={listening ? "Speak freely — won't cut off..." : skydiveActive ? "Skydive Live: bicara langsung atau ketik perintah/koreksi…" : localMode ? "Buka, klik, ketik, atau baca layar…" : includeScreen ? "Ask about screen..." : `Message ${settings.companionName.trim() || "Visi"}... (⇧↵ newline)`}
            />
            {busy ? (
              <button
                type="button"
                className="gpill icon-only recording"
                onClick={cancelBrain}
                title="Cancel (Esc)"
              >
                <Icon.Stop />
              </button>
            ) : speaking ? (
              <button
                type="button"
                className="gpill icon-only"
                onClick={() => postHost({ type: "stopSpeak" })}
                title="Stop voice (Esc)"
              >
                <Icon.VolumeOff />
              </button>
            ) : (
              <button
                type="submit"
                className="gpill icon-only emerald"
                disabled={!input.trim()}
                title="Send (Enter)"
              >
                <Icon.ArrowUp />
              </button>
            )}
          </form>
        </>
      )}

      {/* TAB 2: FOCUS STUDIO (Study Block, Pomodoro, Quick To-Do, Weekly Goals) */}
      {tab === "focus" && <FocusStudio snapshot={study} />}

      {/* TAB 4: STUDIO (Unified 4-Section Drawer with Persistent Collapsible Accordions) */}
      {tab === "studio" && (
        <div className="body-scroll">
          <div className="seg-mini cols-4">
            {(
              [
                ["ai", "AI"],
                ["voice", "Voice"],
                ["visi", "Visi"],
                ["system", "System"],
              ] as [StudioSub, string][]
            ).map(([sub, label]) => (
              <button
                key={sub}
                type="button"
                className={studioSub === sub ? "active" : ""}
                onClick={() => {
                  setStudioSub(sub);
                  if (sub === "system") {
                    refreshUsage();
                    refreshPermissions();
                  }
                }}
              >
                {label}
              </button>
            ))}
          </div>

          {/* STUDIO -> AI (Provider & Model · Agent Harness · Calendar & Memory · Backup & Accounts) */}
          {studioSub === "ai" && (() => {
            const permLabel =
              settings.permissionMode === "full"
                ? "Full Access"
                : settings.permissionMode === "restricted"
                  ? "Read Only"
                  : "Plan First";
            const provKey = PROVIDER_LINKS[settings.provider].switchKey;
            const accList = provKey ? (savedAccounts[provKey] ?? []) : [];
            return (
              <>
                {renderAccordion(
                  "ai.localPilot",
                  "Skydive & Local Resources",
                  `${skydiveActive ? `Live · ${skydiveMode}` : localMode ? "Local ON" : "Standby"} · ${pilotTier === "eco" ? "Eco" : pilotTier === "turbo" ? "Turbo" : "Balanced"}`,
                  localMode || skydiveActive,
                  <>
                    <div className="skydive-studio-box">
                      <div className="well-head">
                        <span className="well-title">Skydive Mode</span>
                        <span className="well-meta">{SKYDIVE_MODES.find((m) => m.id === skydiveMode)?.short}</span>
                      </div>
                      <div className="skydive-mode-group is-full" role="radiogroup" aria-label="Skydive execution mode">
                        {SKYDIVE_MODES.map((m) => (
                          <button
                            key={m.id}
                            type="button"
                            role="radio"
                            aria-checked={skydiveMode === m.id}
                            className={`skydive-mode-btn ${skydiveMode === m.id ? "active" : ""} mode-${m.id}`}
                            title={m.desc}
                            onClick={() => selectSkydiveMode(m.id)}
                          >
                            {m.label}
                          </button>
                        ))}
                      </div>
                      <span className="well-meta">{SKYDIVE_MODES.find((m) => m.id === skydiveMode)?.desc}</span>
                      <button
                        type="button"
                        className={`gpill sm ${skydiveActive ? "recording" : "emerald"}`}
                        style={{ width: "100%", height: 33 }}
                        onClick={() => toggleSkydiveLive()}
                      >
                        <Icon.Parachute />
                        <span>{skydiveActive ? `Stop Skydive Live (${skydiveMode}) · ⌃⌥D` : "Skydive Live (⌃⌥D)"}</span>
                      </button>
                    </div>
                    <div className="acc-divider" />
                    <div className="pilot-studio-cards" role="radiogroup" aria-label="Local AI resource profile">
                      {PILOT_TIERS.map((t) => (
                        <button
                          key={t.id}
                          type="button"
                          role="radio"
                          aria-checked={pilotTier === t.id}
                          className={`pilot-studio-card ${pilotTier === t.id ? "active" : ""}`}
                          disabled={busy}
                          onClick={() => selectPilotTier(t.id)}
                        >
                          <div className="pilot-studio-head">
                            <strong>{t.label}</strong>
                            <span>{t.ram}</span>
                          </div>
                          <div className="pilot-studio-desc">{t.desc}</div>
                        </button>
                      ))}
                    </div>
                    <div className="pill-wrap compact-gap" style={{ marginTop: 8 }}>
                      <button
                        type="button"
                        className={`gpill xs ${localMode ? "emerald" : ""}`}
                        disabled={busy || listening}
                        onClick={() => setLocalMode(!localMode)}
                      >
                        {localMode ? "Local Mode: ON" : "Aktifkan Local Mode"}
                      </button>
                      <button
                        type="button"
                        className={`gpill xs ${pilotHud ? "emerald" : ""}`}
                        aria-pressed={pilotHud}
                        disabled={busy}
                        onClick={() => setPilotHud((v) => !v)}
                      >
                        {pilotHud ? "Skydive HUD: ON" : "Skydive HUD: OFF"}
                      </button>
                      {(mlx.installed || sysInfo.mlxInstalled) && (
                        <button
                          type="button"
                          className="gpill xs"
                          disabled={mlxBusy}
                          onClick={() => controlMlx(mlx.running ? "stop" : "start")}
                        >
                          {mlxBusy ? "Loading…" : mlx.running ? "Release MLX RAM" : "Warm M5 MLX"}
                        </button>
                      )}
                    </div>
                  </>
                )}

                {renderAccordion(
                  "ai.provider",
                  "AI Provider & Model",
                  `${providerShort[settings.provider]} · ${headerBadge}`,
                  true,
                  <>
                    <div className="field">
                      <select
                        value={settings.provider}
                        onChange={(e) => {
                          const p = e.target.value as Provider;
                          updateSettings({ provider: p, model: DEFAULT_MODELS[p] });
                        }}
                      >
                        <optgroup label="Account Login (CLI)">
                          <option value="antigravity-cli">Antigravity Login{sysInfo.clis.antigravity ? " ✓" : ""}</option>
                          <option value="codex-cli">ChatGPT / OpenAI Login{sysInfo.clis.codex ? " ✓" : ""}</option>
                          <option value="gemini-cli">Google Gemini Login{sysInfo.clis.gemini ? " ✓" : ""}</option>
                          <option value="claude-cli">Claude Login{sysInfo.clis.claude ? " ✓" : ""}</option>
                        </optgroup>
                        <optgroup label="Apple Silicon M5 Local">
                          <option value="mlx-local">M5 MLX Local{sysInfo.mlxInstalled ? " ✓" : ""}</option>
                          <option value="ollama">Ollama Local</option>
                          <option value="local">Offline Pet</option>
                        </optgroup>
                        <optgroup label="Direct API">
                          <option value="openai">OpenAI API</option>
                          <option value="gemini">Gemini API</option>
                          <option value="anthropic">Anthropic API</option>
                        </optgroup>
                      </select>
                    </div>

                    {settings.provider !== "local" && (
                      <div className="field">
                        <div className="well-head">
                          <label>
                            {settings.provider === "antigravity-cli" || settings.provider === "codex-cli"
                              ? "Model & Effort"
                              : settings.provider === "ollama"
                                ? "Ollama Engine"
                                : "Model"}
                          </label>
                          <div style={{ display: "flex", alignItems: "center", gap: 5 }}>
                            <span className="well-meta">
                              {settings.provider === "antigravity-cli"
                                ? sysInfo.agyAccount || (sysInfo.agyWarm ? "Warm" : "Standby")
                                : headerBadge}
                            </span>
                            {(settings.provider === "antigravity-cli" || settings.provider === "codex-cli") && (
                              <button
                                type="button"
                                className="micro-btn"
                                onClick={() => refreshModels(true)}
                                title="Refresh live models"
                              >
                                <Icon.Refresh />
                              </button>
                            )}
                          </div>
                        </div>
                        {renderDynamicModelPicker(
                          settings.provider,
                          settings.model,
                          (nextModel) => updateSettings({ model: nextModel }),
                          "primary",
                          true,
                        )}
                      </div>
                    )}

                    {settings.provider === "ollama" && (
                      <div className="field">
                        <label>Ollama URL</label>
                        <input
                          type="text"
                          value={settings.baseUrl}
                          onChange={(e) => updateSettings({ baseUrl: e.target.value })}
                          placeholder="http://127.0.0.1:11434"
                        />
                      </div>
                    )}

                    {(settings.provider === "openai" || settings.provider === "gemini" || settings.provider === "anthropic") && (
                      <div className="field">
                        <label>API Key</label>
                        <input
                          type="password"
                          value={settings.apiKey}
                          onChange={(e) => updateSettings({ apiKey: e.target.value })}
                          placeholder="sk-..."
                        />
                      </div>
                    )}
                  </>,
                )}

                {renderAccordion(
                  "ai.harness",
                  "Agent Harness & Role",
                  `${permLabel} · ${ROLE_META[activeRole].label}`,
                  false,
                  <>
                    <div className="seg-mini cols-3">
                      {(
                        [
                          ["restricted", "Read Only"],
                          ["ask", "Plan First"],
                          ["full", "Full Access"],
                        ] as [HarnessPermissionMode, string][]
                      ).map(([pm, label]) => (
                        <button
                          key={pm}
                          type="button"
                          className={settings.permissionMode === pm ? "active" : ""}
                          onClick={() => updateSettings({ permissionMode: pm, agentMasterEnabled: pm !== "restricted" })}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                    <span className="well-meta">
                      {settings.permissionMode === "full"
                        ? "Executes apps, Calendar, Spotify, typing, terminal, MCP & delegation directly."
                        : settings.permissionMode === "restricted"
                          ? "Read-only chat: blocks all OS, Calendar, browser, MCP & delegation actions."
                          : "Plan First: shows a clear plan & Approve button before taking Mac actions."}
                    </span>

                    {settings.permissionMode !== "restricted" && (
                      <>
                        <div className="toggle-row">
                          <span className="toggle-label">Apps, Windows &amp; Workflow</span>
                          <input
                            type="checkbox"
                            className="glass-switch"
                            checked={settings.permissionMode === "full" || settings.agentAllowApps}
                            disabled={settings.permissionMode === "full"}
                            onChange={(e) => updateSettings({ agentAllowApps: e.target.checked })}
                          />
                        </div>
                        <div className="toggle-row">
                          <span className="toggle-label">Browser Tabs, YouTube &amp; Search</span>
                          <input
                            type="checkbox"
                            className="glass-switch"
                            checked={settings.permissionMode === "full" || settings.agentAllowBrowser}
                            disabled={settings.permissionMode === "full"}
                            onChange={(e) => updateSettings({ agentAllowBrowser: e.target.checked })}
                          />
                        </div>
                        <div className="toggle-row">
                          <span className="toggle-label">Delegate to Gemini / ChatGPT</span>
                          <input
                            type="checkbox"
                            className="glass-switch"
                            checked={settings.permissionMode === "full" || settings.agentAllowExternalAi}
                            disabled={settings.permissionMode === "full"}
                            onChange={(e) => updateSettings({ agentAllowExternalAi: e.target.checked })}
                          />
                        </div>
                        <div className="toggle-row">
                          <div className="perm-info">
                            <span className="toggle-label">Antigravity MCP Bridge</span>
                            <span className="perm-state">
                              {sysInfo.mcps && sysInfo.mcps.length > 0
                                ? `${sysInfo.mcps.length} MCP (${sysInfo.mcps.map((x) => x.name).join(", ")})`
                                : "Run MCP tools via agy CLI"}
                            </span>
                          </div>
                          <input
                            type="checkbox"
                            className="glass-switch"
                            checked={settings.permissionMode === "full" || settings.agentAllowAntigravityMcp}
                            disabled={settings.permissionMode === "full"}
                            onChange={(e) => updateSettings({ agentAllowAntigravityMcp: e.target.checked })}
                          />
                        </div>
                      </>
                    )}

                    <div className="field">
                      <div className="well-head">
                        <label>Companion Name</label>
                        <span className="well-meta">Calls you Gung</span>
                      </div>
                      <input
                        type="text"
                        value={settings.companionName}
                        onChange={(e) => updateSettings({ companionName: e.target.value.slice(0, 20) })}
                        placeholder="Visi"
                      />
                    </div>

                    <div className="field">
                      <label>Context Role</label>
                      <div className="seg-mini cols-5">
                        {(
                          [
                            ["auto", "Auto"],
                            ["companion", "Buddy"],
                            ["ta-defense", "TA"],
                            ["dsa-mentor", "DSA"],
                            ["manager", "Mgr"],
                          ] as [AgentMode, string][]
                        ).map(([m, label]) => (
                          <button
                            key={m}
                            type="button"
                            className={settings.agentMode === m ? "active" : ""}
                            onClick={() => updateSettings({ agentMode: m })}
                          >
                            {label}
                          </button>
                        ))}
                      </div>
                    </div>
                  </>,
                )}

                {renderAccordion(
                  "ai.integrations",
                  "Calendar & Notion Memory",
                  sysInfo.permissions?.calendar ? "Calendar On" : "Setup",
                  false,
                  <>
                    <div className="well-head">
                      <span className="well-title">macOS Calendar Sync</span>
                      <button
                        type="button"
                        className={`gpill xs ${sysInfo.permissions?.calendar ? "" : "active"}`}
                        onClick={() => {
                          invokeHost<{ ok?: boolean; authorized?: boolean; summary?: string }>({
                            type: "getCalendarContext",
                            requestPermission: true,
                          }).then((res) => {
                            if (res && typeof res.summary === "string") setCalendarSummary(res.summary);
                            if (res && typeof res.authorized === "boolean") {
                              setSysInfo((prev) => ({
                                ...prev,
                                permissions: prev.permissions ? { ...prev.permissions, calendar: res.authorized } : prev.permissions,
                              }));
                              if (!res.authorized) {
                                postHost({ type: "openSystemSettings", pane: "calendar" });
                              }
                            }
                          });
                        }}
                      >
                        {sysInfo.permissions?.calendar ? "Refresh" : "Connect"}
                      </button>
                    </div>
                    <span className="well-meta">
                      {sysInfo.permissions?.calendar
                        ? calendarSummary || "Connected to macOS Calendar (Google, Kuliah, BINB C26, Family)"
                        : "Connect macOS Calendar so Visi knows what is next and can schedule events."}
                    </span>

                    <div className="field">
                      <div className="well-head">
                        <label>Visi Working Memory (Notion URL)</label>
                        {settings.notionMemoryUrl.trim() && (
                          <button
                            type="button"
                            className="gpill xs"
                            onClick={() => postHost({ type: "openURL", url: settings.notionMemoryUrl.trim() })}
                          >
                            <span>Open</span>
                            <Icon.External />
                          </button>
                        )}
                      </div>
                      <input
                        type="text"
                        value={settings.notionMemoryUrl}
                        onChange={(e) => updateSettings({ notionMemoryUrl: e.target.value })}
                        placeholder="https://www.notion.so/..."
                      />
                    </div>
                  </>,
                )}

                {renderAccordion(
                  "ai.accounts",
                  "Backup AI & Saved Accounts",
                  settings.fallbackProvider === "none" ? "Backup Off" : `Backup ${providerShort[settings.fallbackProvider]}`,
                  false,
                  <>
                    <div className="field">
                      <label>Backup Failover Provider</label>
                      <select
                        value={settings.fallbackProvider}
                        onChange={(e) => {
                          const fb = e.target.value as Provider | "none";
                          updateSettings({
                            fallbackProvider: fb,
                            fallbackModel: fb === "none" ? "" : DEFAULT_MODELS[fb],
                          });
                        }}
                      >
                        <option value="none">Off</option>
                        <option value="antigravity-cli">Antigravity Login</option>
                        <option value="codex-cli">ChatGPT Login</option>
                        <option value="gemini-cli">Gemini Login</option>
                        <option value="claude-cli">Claude Login</option>
                        <option value="mlx-local">M5 MLX Local</option>
                        <option value="openai">OpenAI API</option>
                        <option value="gemini">Gemini API</option>
                        <option value="anthropic">Claude API</option>
                        <option value="ollama">Ollama Local</option>
                        <option value="local">Offline Pet</option>
                      </select>
                    </div>

                    {settings.fallbackProvider !== "none" && settings.fallbackProvider !== "local" && (
                      renderDynamicModelPicker(
                        settings.fallbackProvider,
                        settings.fallbackModel,
                        (nextModel) => updateSettings({ fallbackModel: nextModel }),
                        "backup",
                        true,
                      )
                    )}

                    {provKey && (
                      <>
                        {accList.length > 0 && (
                          <div className="pill-wrap compact-gap">
                            {accList.map((acc) => {
                              const isCurrent =
                                provKey === "antigravity" && sysInfo.agyAccount?.toLowerCase() === acc.toLowerCase();
                              return (
                                <span key={acc} className="saved-acc-chip">
                                  <button
                                    type="button"
                                    className={`gpill xs ${isCurrent ? "active" : ""}`}
                                    onClick={() => postHost({ type: "switchAccount", provider: provKey, account: acc })}
                                    title="Click to copy email & switch account"
                                  >
                                    {acc}
                                  </button>
                                  {!isCurrent && (
                                    <button
                                      type="button"
                                      className="acc-rm"
                                      onClick={() => handleRemoveAccount(provKey, acc)}
                                      title="Remove saved account"
                                    >
                                      ×
                                    </button>
                                  )}
                                </span>
                              );
                            })}
                          </div>
                        )}
                        <div className="alarm-add-row">
                          <input
                            type="text"
                            className="focus-input"
                            value={newAccountInput}
                            onChange={(e) => setNewAccountInput(e.target.value)}
                            placeholder="Save email (e.g. name@gmail.com)"
                            onKeyDown={(e) => {
                              if (e.key === "Enter") {
                                e.preventDefault();
                                handleSaveAccount();
                              }
                            }}
                          />
                          <button type="button" className="gpill xs" onClick={handleSaveAccount}>
                            Save
                          </button>
                        </div>
                        <div className="link-row">
                          <button
                            type="button"
                            className="gpill xs"
                            onClick={() => postHost({ type: "switchAccount", provider: provKey })}
                          >
                            Switch Account
                          </button>
                          {settings.provider === "antigravity-cli" && (
                            <button
                              type="button"
                              className="gpill xs"
                              onClick={() => postHost({ type: "switchAccount", provider: "reset-worker" })}
                            >
                              Refresh Login
                            </button>
                          )}
                          <button
                            type="button"
                            className="gpill xs ext-pill"
                            onClick={() => postHost({ type: "openURL", url: PROVIDER_LINKS[settings.provider].url })}
                          >
                            <span>{PROVIDER_LINKS[settings.provider].label}</span>
                            <Icon.External />
                          </button>
                        </div>
                      </>
                    )}
                  </>,
                  settings.fallbackProvider !== "none" && settings.fallbackProvider !== settings.provider ? (
                    <button
                      type="button"
                      className="gpill xs"
                      onClick={swapPrimaryAndBackup}
                      title="Swap Primary & Backup AI"
                    >
                      <Icon.Swap />
                      <span>Swap</span>
                    </button>
                  ) : undefined,
                )}
              </>
            );
          })()}

          {/* STUDIO -> VOICE (Voice Engine & Persona · Volume, Speed & Cues) */}
          {studioSub === "voice" && (() => {
            const activeLang: VoiceLang = settings.sttLocale.startsWith("id") ? "id" : "en";
            const filteredAppleVoices = sysInfo.voices.filter((v) =>
              activeLang === "id" ? v.lang.toLowerCase().startsWith("id") : v.lang.toLowerCase().startsWith("en"),
            );
            const switchVoiceLanguage = (nextLocale: "id-ID" | "en-US") => {
              const nextLang: VoiceLang = nextLocale === "id-ID" ? "id" : "en";
              const currP = resolvePersona(settings.voicePersonaId, customPersonas);
              const patch: Partial<AppSettings> = { sttLocale: nextLocale };
              if (nextLang === "en" && settings.voiceEngine === "piper") {
                patch.voiceEngine = sysInfo.localVoices?.pocket
                  ? "pocket"
                  : sysInfo.localVoices?.turbo
                    ? "turbo"
                    : sysInfo.localVoices?.omnivoice
                      ? "omnivoice"
                      : "apple";
              } else if (nextLang === "id" && (settings.voiceEngine === "pocket" || settings.voiceEngine === "turbo")) {
                patch.voiceEngine = sysInfo.localVoices?.piper
                  ? "piper"
                  : sysInfo.localVoices?.omnivoice
                    ? "omnivoice"
                    : "apple";
              }
              if (!personaSupportsLang(currP, nextLang)) {
                const visiP = resolvePersona("visi", customPersonas);
                patch.voicePersonaId = visiP.id;
                patch.omniInstruct = visiP.omniInstruct;
              }
              patch.appleVoiceName = nextLang === "id" ? "Damayanti" : "Samantha";
              setVoiceHint("");
              updateSettings(patch);
            };
            const bestEnCloneEngine: VoiceEngineType = sysInfo.localVoices?.pocket
              ? "pocket"
              : sysInfo.localVoices?.turbo
                ? "turbo"
                : sysInfo.localVoices?.omnivoice
                  ? "omnivoice"
                  : "apple";
            const engineTabs: [VoiceEngineType, string, boolean, string][] =
              activeLang === "en"
                ? [
                    ["pocket", "Pocket", Boolean(sysInfo.localVoices?.pocket), "Kyutai Pocket-TTS 100M (~395ms, 559MB RAM, custom EN clone)"],
                    ["turbo", "Turbo", Boolean(sysInfo.localVoices?.turbo), "Chatterbox-Turbo 350M (richest gravelly Rocky EN clone)"],
                    ["omnivoice", "Omni", Boolean(sysInfo.localVoices?.omnivoice), "OmniVoice MLX (instruct + clone)"],
                    ["apple", "Apple", true, "Instant macOS Native (0 MB worker RAM)"],
                    ["openai", "OpenAI", true, "OpenAI Neural TTS API"],
                  ]
                : [
                    ["piper", "Piper ID", Boolean(sysInfo.localVoices?.piper), "Fast offline Indonesian neural (<70ms)"],
                    ["omnivoice", "Omni", Boolean(sysInfo.localVoices?.omnivoice), "OmniVoice MLX (ID + EN)"],
                    ["apple", "Apple", true, "Instant macOS Damayanti (0 MB worker RAM)"],
                    ["openai", "OpenAI", true, "OpenAI Neural TTS API"],
                  ];
            return (
              <>
                {renderAccordion(
                  "voice.engine",
                  "Voice Engine & Persona",
                  `${activeLang.toUpperCase()} · ${settings.voiceEngine}`,
                  true,
                  <>
                    <div className="toggle-row">
                      <span className="toggle-label">Auto-speak replies</span>
                      <input
                        type="checkbox"
                        className="glass-switch"
                        checked={settings.autoSpeak}
                        onChange={(e) => updateSettings({ autoSpeak: e.target.checked })}
                      />
                    </div>

                    <div className="field">
                      <label>Speech Input (STT · Voice Command)</label>
                      <div className="seg-mini cols-3">
                        {(
                          [
                            ["apple", "Apple", true, "0 MB RAM · live captions (EN offline · ID via Apple server)"],
                            ["qwen3-asr", "Qwen3-ASR", Boolean(sysInfo.localVoices?.qwen3Asr), "100% Offline MLX · best Indo+EN code-switching (~320ms, 0 MB idle)"],
                            ["whisper-turbo", "Whisper", Boolean(sysInfo.localVoices?.whisperTurbo), "100% Offline OpenAI Whisper Large-v3-Turbo Q4 · strong on long/noisy audio (0 MB idle)"],
                          ] as [SttEngineType, string, boolean, string][]
                        ).map(([eng, label, capable, tip]) => (
                          <button
                            key={eng}
                            type="button"
                            disabled={!capable}
                            className={settings.sttEngine === eng ? "active" : ""}
                            title={tip}
                            onClick={() => capable && updateSettings({ sttEngine: eng })}
                          >
                            {label}
                          </button>
                        ))}
                      </div>
                      <span className="well-meta">
                        {settings.sttEngine === "qwen3-asr"
                          ? "Qwen3-ASR 0.6B (OSS · Offline) · paling jago campur Indo+Inggris & cepat (~320ms), auto-sleep 0 MB"
                          : settings.sttEngine === "whisper-turbo"
                            ? "Whisper Large-v3-Turbo Q4 (OpenAI OSS · Offline) · paling tahan noise & kalimat panjang, auto-sleep 0 MB"
                            : "Apple Native · paling ringan (0 MB RAM) + live caption real-time, tapi harus pilih ID atau EN"}
                      </span>
                    </div>

                    <div className="seg-mini cols-2">
                      <button
                        type="button"
                        className={activeLang === "id" ? "active" : ""}
                        onClick={() => switchVoiceLanguage("id-ID")}
                      >
                        Indonesia (ID)
                      </button>
                      <button
                        type="button"
                        className={activeLang === "en" ? "active" : ""}
                        onClick={() => switchVoiceLanguage("en-US")}
                      >
                        English (EN)
                      </button>
                    </div>

                    <div className={`seg-mini ${activeLang === "en" ? "cols-5" : "cols-4"}`}>
                      {engineTabs.map(([eng, label, capable, tip]) => (
                        <button
                          key={eng}
                          type="button"
                          disabled={!capable}
                          className={settings.voiceEngine === eng ? "active" : ""}
                          title={tip}
                          onClick={() => {
                            if (!capable) return;
                            setVoiceHint("");
                            updateSettings({ voiceEngine: eng });
                          }}
                        >
                          {label}
                        </button>
                      ))}
                    </div>

                    <span className="well-meta">
                      {settings.voiceEngine === "pocket"
                        ? "Pocket 100M · ~395ms · 559MB RAM (lightest EN voice clone)"
                        : settings.voiceEngine === "turbo"
                          ? "Chatterbox-Turbo 350M · richest gravelly Rocky EN clone"
                          : settings.voiceEngine === "piper"
                            ? "Piper ONNX · ~65ms offline Indonesian neural"
                            : settings.voiceEngine === "omnivoice"
                              ? "OmniVoice MLX · multilingual ID/EN + emotion instruct"
                              : settings.voiceEngine === "apple"
                                ? "Apple Native · instant · 0 MB worker RAM"
                                : "OpenAI Neural TTS API"}
                    </span>

                    <VoicePersonaDrawer
                      activeId={settings.voicePersonaId}
                      activeLang={activeLang}
                      customPersonas={customPersonas}
                      onSelect={(p) => {
                        const refMatches = Boolean(p.refAudioPath) && (!p.refAudioLang || p.refAudioLang === activeLang);
                        const alreadyCloneEngine =
                          settings.voiceEngine === "pocket" ||
                          settings.voiceEngine === "turbo" ||
                          settings.voiceEngine === "omnivoice";
                        updateSettings({
                          voicePersonaId: p.id,
                          omniInstruct: p.omniInstruct,
                          ...(refMatches && !alreadyCloneEngine ? { voiceEngine: bestEnCloneEngine } : {}),
                          appleVoiceName: resolveAppleVoiceForLang(p, activeLang, settings.appleVoiceName),
                          ...(p.appleRateWpm ? { appleRateWpm: p.appleRateWpm } : {}),
                          ...(p.openaiVoice ? { openaiVoice: p.openaiVoice } : {}),
                        });
                      }}
                      onSaveCustom={(nextList, selectId) => {
                        setCustomPersonas(nextList);
                        saveCustomPersonas(nextList);
                        if (selectId) {
                          const chosen = resolvePersona(selectId, nextList);
                          const refMatches = Boolean(chosen.refAudioPath) && (!chosen.refAudioLang || chosen.refAudioLang === activeLang);
                          updateSettings({
                            voicePersonaId: chosen.id,
                            omniInstruct: chosen.omniInstruct,
                            ...(refMatches ? { voiceEngine: bestEnCloneEngine } : {}),
                          });
                        }
                      }}
                      onPreview={(p) => {
                        sendVisi({ feeling: "delighted", hold: 3.5, accent: "up-nod", pill: p.name, pillDuration: 2600 });
                        const sample = activeLang === "id" ? p.sampleLineId : p.sampleLineEn;
                        speakText(sample, { pleasure: 0.85, arousal: 0.6 }, p);
                      }}
                    />

                    {settings.voiceEngine === "apple" && (
                      <div className="field">
                        <label>Apple Voice ({activeLang === "id" ? "ID capable" : "EN natural"})</label>
                        <select
                          value={
                            filteredAppleVoices.some((v) => v.id === settings.appleVoiceName)
                              ? settings.appleVoiceName
                              : filteredAppleVoices[0]?.id || (activeLang === "id" ? "Damayanti" : "Samantha")
                          }
                          onChange={(e) => updateSettings({ appleVoiceName: e.target.value })}
                        >
                          {filteredAppleVoices.length === 0 && (
                            <option value={activeLang === "id" ? "Damayanti" : "Samantha"}>
                              {activeLang === "id" ? "Damayanti (ID)" : "Samantha (EN)"}
                            </option>
                          )}
                          {filteredAppleVoices.map((v) => (
                            <option key={`${v.id}-${v.lang}`} value={v.id}>
                              {v.name}
                            </option>
                          ))}
                        </select>
                      </div>
                    )}

                    {settings.voiceEngine === "openai" && (
                      <>
                        <div className="grid-2">
                          <div className="field">
                            <label>Voice</label>
                            <select
                              value={settings.openaiVoice}
                              onChange={(e) => updateSettings({ openaiVoice: e.target.value })}
                            >
                              {OPENAI_VOICES.map((v) => (
                                <option key={v} value={v}>
                                  {v}
                                </option>
                              ))}
                            </select>
                          </div>
                          <div className="field">
                            <label>Model</label>
                            <select
                              value={settings.openaiTtsModel}
                              onChange={(e) => updateSettings({ openaiTtsModel: e.target.value })}
                            >
                              <option value="gpt-4o-mini-tts">gpt-4o-mini-tts</option>
                              <option value="tts-1">tts-1</option>
                            </select>
                          </div>
                        </div>
                        <div className="field">
                          <label>OpenAI TTS Key</label>
                          <input
                            type="password"
                            value={settings.openaiTtsKey}
                            onChange={(e) => updateSettings({ openaiTtsKey: e.target.value })}
                            placeholder="sk-..."
                          />
                        </div>
                      </>
                    )}

                    {voiceHint && <span className="well-meta">{voiceHint}</span>}

                    <button
                      type="button"
                      className={`gpill ${voiceStatus === "speaking" || speaking ? "recording" : "emerald"}`}
                      style={{ width: "100%", height: 35 }}
                      onClick={() => {
                        if (voiceStatus === "speaking" || voiceStatus === "generating" || speaking) {
                          postHost({ type: "stopSpeak" });
                          setVoiceStatus("idle");
                          return;
                        }
                        const rawP = resolvePersona(settings.voicePersonaId, customPersonas);
                        const activeP = personaSupportsLang(rawP, activeLang) ? rawP : resolvePersona("visi", customPersonas);
                        sendVisi({ feeling: "delighted", hold: 3.5, accent: "up-nod", pill: activeP.name, pillDuration: 2600 });
                        speakText(
                          activeLang === "id" ? activeP.sampleLineId : activeP.sampleLineEn,
                          { pleasure: 0.8, arousal: 0.55 },
                          activeP,
                        );
                      }}
                    >
                      {voiceStatus === "generating"
                        ? "Generating..."
                        : voiceStatus === "speaking" || speaking
                          ? "Stop Voice"
                          : `Test Voice (${activeLang.toUpperCase()})`}
                    </button>
                  </>,
                )}

                {renderAccordion(
                  "voice.tuning",
                  "Volume, Speed & Cues",
                  `${Math.round(settings.voiceVolume * 100)}%`,
                  false,
                  <>
                    <div className="slider-row">
                      <span>Volume</span>
                      <input
                        type="range"
                        min={0.5}
                        max={2.5}
                        step={0.1}
                        value={settings.voiceVolume}
                        onChange={(e) => updateSettings({ voiceVolume: Number(e.target.value) })}
                      />
                      <code>{Math.round(settings.voiceVolume * 100)}%</code>
                    </div>

                    {settings.voiceEngine === "apple" && (
                      <div className="slider-row">
                        <span>Speed</span>
                        <input
                          type="range"
                          min={130}
                          max={250}
                          step={5}
                          value={settings.appleRateWpm}
                          onChange={(e) => updateSettings({ appleRateWpm: Number(e.target.value) })}
                        />
                        <code>{settings.appleRateWpm}</code>
                      </div>
                    )}

                    {settings.voiceEngine === "omnivoice" && (
                      <div className="field">
                        <label>OmniVoice attributes (gender, age, pitch)</label>
                        <input
                          type="text"
                          value={settings.omniInstruct}
                          onChange={(e) => updateSettings({ omniInstruct: e.target.value })}
                        />
                      </div>
                    )}

                    <div className="toggle-row">
                      <div className="perm-info">
                        <span className="toggle-label">Task done voice cue</span>
                        <span className="perm-state">Only announces when done (silent while loading)</span>
                      </div>
                      <input
                        type="checkbox"
                        className="glass-switch"
                        checked={settings.agentVoiceCues}
                        onChange={(e) => updateSettings({ agentVoiceCues: e.target.checked })}
                      />
                    </div>
                  </>,
                )}
              </>
            );
          })()}

          {/* STUDIO -> VISI (Position & Gaze · Character & Size · Colors · Mood & PAD · Window & Perf) */}
          {studioSub === "visi" && (
            <>
              {renderAccordion(
                "visi.motion",
                "Position, Motion & Gaze",
                `${settings.moveMode} · ${settings.gazeMode}`,
                true,
                <>
                  <div className="field">
                    <label>Position Mode</label>
                    <div className="seg-mini cols-4">
                      {(
                        [
                          ["notch", "Notch"],
                          ["perch", "Perch"],
                          ["pinned", "Pin"],
                          ["roam", "Roam"],
                        ] as const
                      ).map(([m, label]) => (
                        <button
                          key={m}
                          type="button"
                          className={settings.moveMode === m ? "active" : ""}
                          onClick={() => updateSettings({ moveMode: m })}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="well-head">
                    <span className="well-meta">Move animation</span>
                    <div className="seg-mini cols-2" style={{ width: 152 }}>
                      <button
                        type="button"
                        className={settings.moveAnimation === "glide" ? "active" : ""}
                        onClick={() => updateSettings({ moveAnimation: "glide" })}
                      >
                        Glide
                      </button>
                      <button
                        type="button"
                        className={settings.moveAnimation === "teleport" ? "active" : ""}
                        onClick={() => updateSettings({ moveAnimation: "teleport" })}
                      >
                        Teleport
                      </button>
                    </div>
                  </div>

                  <div className="pill-wrap compact-gap">
                    {(
                      [
                        ["left", "Left"],
                        ["notch", "Notch"],
                        ["center", "Center"],
                        ["right", "Right"],
                      ] as const
                    ).map(([spot, label]) => (
                      <button
                        key={spot}
                        type="button"
                        className="gpill xs"
                        onClick={() => postHost({ type: "petMove", spot, style: settings.moveAnimation })}
                      >
                        {label}
                      </button>
                    ))}
                  </div>

                  <div className="field">
                    <div className="well-head">
                      <label>Gaze Mode</label>
                      <span className="well-meta">{activeApp}</span>
                    </div>
                    <div className="seg-mini cols-4">
                      {(
                        [
                          ["page", "Page"],
                          ["mouse", "Cursor"],
                          ["wander", "Wander"],
                          ["still", "Still"],
                        ] as const
                      ).map(([g, label]) => (
                        <button
                          key={g}
                          type="button"
                          className={settings.gazeMode === g ? "active" : ""}
                          onClick={() => updateSettings({ gazeMode: g })}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                  </div>
                </>,
              )}

              {renderAccordion(
                "visi.character",
                "Character & Size",
                `${pet.head} · ${settings.petSize}px`,
                false,
                <>
                  <div className="well-head">
                    <span className="well-meta">Presets</span>
                    <div className="pill-wrap compact-gap">
                      <button
                        type="button"
                        className={`gpill xs ${pet.form === "ball" ? "active" : ""}`}
                        onClick={() => sendVisi({ saveAvatar: true, form: pet.form === "ball" ? "figure" : "ball" })}
                      >
                        Ball
                      </button>
                      <button
                        type="button"
                        className={`gpill xs ${pet.framing === "face" ? "active" : ""}`}
                        onClick={() => sendVisi({ saveAvatar: true, framing: pet.framing === "face" ? "bust" : "face" })}
                      >
                        Face
                      </button>
                    </div>
                  </div>

                  <div className="pill-wrap compact-gap">
                    {FIGURE_NAMES.map((fig) => (
                      <button key={fig} type="button" className="gpill xs" onClick={() => sendVisi({ saveAvatar: true, figure: fig })}>
                        {fig}
                      </button>
                    ))}
                  </div>

                  <div className="grid-2">
                    <div className="field">
                      <label>Head</label>
                      <select value={pet.head} onChange={(e) => sendVisi({ saveAvatar: true, head: e.target.value as HeadName })}>
                        {HEAD_NAMES.map((h) => (
                          <option key={h} value={h}>
                            {h}
                          </option>
                        ))}
                      </select>
                    </div>
                    <div className="field">
                      <label>Body</label>
                      <select value={pet.body} onChange={(e) => sendVisi({ saveAvatar: true, body: e.target.value as BodyName })}>
                        {BODY_NAMES.map((b) => (
                          <option key={b} value={b}>
                            {b}
                          </option>
                        ))}
                      </select>
                    </div>
                  </div>

                  <div className="slider-row">
                    <span>Size</span>
                    <input
                      type="range"
                      min={120}
                      max={300}
                      step={10}
                      value={settings.petSize}
                      onChange={(e) => {
                        const px = Number(e.target.value);
                        updateSettings({ petSize: px });
                        postHost({ type: "setPetSize", size: px });
                      }}
                    />
                    <code>{settings.petSize}</code>
                  </div>
                </>,
              )}

              {renderAccordion(
                "visi.finish",
                "Colors & Finish",
                settings.tint ? settings.tint : `Hue ${settings.hueTurn}°`,
                false,
                <>
                  <div className="well-head">
                    <span className="well-meta">Tint</span>
                    <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                      <input
                        type="color"
                        className="color-pick"
                        value={settings.tint || "#ffffff"}
                        onChange={(e) => {
                          updateSettings({ tint: e.target.value });
                          sendVisi({ tint: e.target.value });
                        }}
                      />
                      {settings.tint && (
                        <button
                          type="button"
                          className="gpill xs"
                          onClick={() => {
                            updateSettings({ tint: "" });
                            sendVisi({ tint: "" });
                          }}
                        >
                          Clear
                        </button>
                      )}
                    </div>
                  </div>
                  <div className="slider-row">
                    <span>Hue</span>
                    <input
                      type="range"
                      min={0}
                      max={360}
                      step={5}
                      value={settings.hueTurn}
                      onChange={(e) => {
                        const v = Number(e.target.value);
                        updateSettings({ hueTurn: v });
                        sendVisi({ hueTurn: v });
                      }}
                    />
                    <code>{settings.hueTurn}°</code>
                  </div>
                  <div className="slider-row">
                    <span>Spikes</span>
                    <input
                      type="range"
                      min={0}
                      max={1}
                      step={0.05}
                      value={pet.spikiness}
                      onChange={(e) => sendVisi({ saveAvatar: true, spikiness: Number(e.target.value) })}
                    />
                    <code>{pet.spikiness.toFixed(2)}</code>
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">Auto mood color</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.autoMoodColor}
                      onChange={(e) => updateSettings({ autoMoodColor: e.target.checked })}
                    />
                  </div>
                </>,
              )}

              {renderAccordion(
                "visi.mood",
                "Mood, Gestures & PAD",
                pet.activity,
                false,
                <>
                  <div className="well-head">
                    <span className="well-meta">Activity</span>
                    <button type="button" className="gpill xs" onClick={() => sendVisi({ feeling: null })}>
                      Reset
                    </button>
                  </div>
                  <div className="pill-wrap compact-gap">
                    {ACTIVITY_NAMES.map((a) => (
                      <button
                        key={a}
                        type="button"
                        className={`gpill xs ${pet.activity === a ? "active" : ""}`}
                        onClick={() => sendVisi({ activity: a })}
                      >
                        {a}
                      </button>
                    ))}
                  </div>

                  <span className="well-meta">Feelings</span>
                  <div className="pill-wrap compact-gap">
                    {FEELING_NAMES.map((f) => (
                      <button key={f} type="button" className="gpill xs" onClick={() => sendVisi({ feeling: f })}>
                        {f}
                      </button>
                    ))}
                  </div>

                  <span className="well-meta">Gestures</span>
                  <div className="pill-wrap compact-gap">
                    {QUICK_ACCENTS.map((acc) => (
                      <button key={acc} type="button" className="gpill xs" onClick={() => sendVisi({ accent: acc })}>
                        {acc}
                      </button>
                    ))}
                  </div>

                  <span className="well-meta">Fine-tune PAD</span>
                  {(["pleasure", "arousal", "dominance"] as const).map((axis) => (
                    <div key={axis} className="slider-row">
                      <span>{axis}</span>
                      <input
                        type="range"
                        min={-1}
                        max={1}
                        step={0.05}
                        value={pad[axis]}
                        onChange={(e) => {
                          const next = { ...pad, [axis]: Number(e.target.value) };
                          setPad(next);
                          sendVisi(next);
                        }}
                      />
                      <code>{pad[axis].toFixed(1)}</code>
                    </div>
                  ))}
                </>,
              )}

              {renderAccordion(
                "visi.window",
                "Window & Performance",
                `${settings.quality} · ${pet.fps} fps`,
                false,
                <>
                  <div className="seg-mini cols-3">
                    {(
                      [
                        ["eco", "Eco 30"],
                        ["balanced", "Smooth"],
                        ["sharp", "Retina"],
                      ] as const
                    ).map(([q, label]) => (
                      <button
                        key={q}
                        type="button"
                        className={settings.quality === q ? "active" : ""}
                        onClick={() => updateSettings({ quality: q })}
                      >
                        {label}
                      </button>
                    ))}
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">Alive idle</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.aliveEnabled}
                      onChange={(e) => updateSettings({ aliveEnabled: e.target.checked })}
                    />
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">App adaptive</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.appAdaptive}
                      onChange={(e) => updateSettings({ appAdaptive: e.target.checked })}
                    />
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">Always on top</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.alwaysOnTop}
                      onChange={(e) => updateSettings({ alwaysOnTop: e.target.checked })}
                    />
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">Ghost click-through (⌥)</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.clickThrough}
                      onChange={(e) => updateSettings({ clickThrough: e.target.checked })}
                    />
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">X-Ray hover</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.proximityFade}
                      onChange={(e) => updateSettings({ proximityFade: e.target.checked })}
                    />
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">Stealth meetings</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.autoStealth}
                      onChange={(e) => updateSettings({ autoStealth: e.target.checked })}
                    />
                  </div>
                  <div className="toggle-row">
                    <span className="toggle-label">Open at login</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={sysInfo.launchAtLogin}
                      onChange={(e) => {
                        const next = e.target.checked;
                        invokeHost<{ enabled: boolean }>({ type: "setLoginItem", enabled: next }).then((res) => {
                          setSysInfo((p) => ({ ...p, launchAtLogin: Boolean(res?.enabled) }));
                        });
                      }}
                    />
                  </div>
                </>,
              )}
            </>
          )}

          {/* STUDIO -> SYSTEM (Global Shortcuts · AI Quotas · RAM/CPU/Workers · Permissions · GitHub) */}
          {studioSub === "system" && (() => {
            const vLbl = formatHotkeyLabel(settings.voiceHotkey);
            const cLbl = formatHotkeyLabel(settings.chatHotkey);
            const isCustomVoice = !VOICE_HOTKEY_OPTIONS.some((x) => x.id === settings.voiceHotkey);
            const isCustomChat = !CHAT_HOTKEY_OPTIONS.some((x) => x.id === settings.chatHotkey);
            const permFlags = [
              sysInfo.permissions?.calendar,
              sysInfo.permissions?.accessibility,
              sysInfo.permissions?.screen,
              sysInfo.permissions?.microphone,
              sysInfo.permissions?.speech,
            ];
            const grantedCount = permFlags.filter(Boolean).length;
            return (
              <>
                {renderAccordion(
                  "sys.shortcuts",
                  "Global Shortcuts",
                  `${vLbl} · ${cLbl}`,
                  true,
                  <>
                    <div className="field">
                      <label>Voice Command (Background · Never opens Chat)</label>
                      <div className="pill-wrap compact-gap">
                        {VOICE_HOTKEY_OPTIONS.map((opt) => (
                          <button
                            key={opt.id}
                            type="button"
                            className={`gpill xs ${settings.voiceHotkey === opt.id ? "active" : ""}`}
                            title={opt.hint}
                            onClick={() => {
                              setRecordingHotkey(null);
                              setHotkeyNote("");
                              updateSettings({ voiceHotkey: opt.id });
                            }}
                          >
                            {opt.label}
                          </button>
                        ))}
                        <button
                          type="button"
                          className={`gpill xs ${recordingHotkey === "voice" ? "recording" : isCustomVoice ? "active" : ""}`}
                          title="Record any custom Mac shortcut (e.g. ⌥Q, ⌃`, ⌥S)"
                          onClick={() => {
                            setHotkeyNote("");
                            setRecordingHotkey((curr) => (curr === "voice" ? null : "voice"));
                          }}
                        >
                          {recordingHotkey === "voice"
                            ? "Press keys..."
                            : isCustomVoice
                              ? `Custom: ${vLbl}`
                              : "Custom..."}
                        </button>
                      </div>
                    </div>
                    <div className="field">
                      <label>Open / Toggle Chat Panel</label>
                      <div className="pill-wrap compact-gap">
                        {CHAT_HOTKEY_OPTIONS.map((opt) => (
                          <button
                            key={opt.id}
                            type="button"
                            className={`gpill xs ${settings.chatHotkey === opt.id ? "active" : ""}`}
                            title={opt.hint}
                            onClick={() => {
                              setRecordingHotkey(null);
                              setHotkeyNote("");
                              updateSettings({ chatHotkey: opt.id });
                            }}
                          >
                            {opt.label}
                          </button>
                        ))}
                        <button
                          type="button"
                          className={`gpill xs ${recordingHotkey === "chat" ? "recording" : isCustomChat ? "active" : ""}`}
                          title="Record any custom Mac shortcut for opening Chat"
                          onClick={() => {
                            setHotkeyNote("");
                            setRecordingHotkey((curr) => (curr === "chat" ? null : "chat"));
                          }}
                        >
                          {recordingHotkey === "chat"
                            ? "Press keys..."
                            : isCustomChat
                              ? `Custom: ${cLbl}`
                              : "Custom..."}
                        </button>
                      </div>
                    </div>
                    {hotkeyNote && <span className="well-meta">{hotkeyNote}</span>}
                    <span className="well-meta">Cancel Voice: ` · Stop Task: ⌃⌥X · Mute: ⌃⌥S · Timer: ⌃⌥F</span>
                    {fnNeedsAccess && (
                      <div className="perm-row">
                        <span className="perm-state">Fn+Space / Fn+Tab butuh izin Accessibility</span>
                        <button
                          type="button"
                          className="gpill xs active"
                          onClick={() => postHost({ type: "openSystemSettings", pane: "accessibility" })}
                        >
                          <span>Allow</span>
                          <Icon.External />
                        </button>
                      </div>
                    )}
                  </>,
                  <button
                    type="button"
                    className="gpill xs"
                    onClick={() => {
                      setRecordingHotkey(null);
                      setHotkeyNote("");
                      updateSettings({
                        voiceHotkey: settings.chatHotkey,
                        chatHotkey: settings.voiceHotkey,
                      });
                    }}
                    title="Swap Voice & Chat shortcuts"
                  >
                    <Icon.Swap />
                    <span>Swap</span>
                  </button>,
                )}

                {renderAccordion(
                  "sys.quotas",
                  "AI Quotas",
                  typeof usage.codex?.primaryPct === "number"
                    ? `Codex ${Math.round(usage.codex.primaryPct)}%`
                    : usage.antigravity?.cliConnected
                      ? "Antigravity On"
                      : "Refresh",
                  false,
                  <>
                    <div className="well-head">
                      <span className="well-title">
                        Codex {usage.codex?.plan ? `· ${usage.codex.plan}` : ""}
                      </span>
                      <button
                        type="button"
                        className="gpill xs"
                        onClick={() => postHost({ type: "switchAccount", provider: "codex" })}
                        title="Login or switch ChatGPT / Codex CLI account"
                      >
                        Login
                      </button>
                    </div>
                    {usage.codex?.available ? (
                      <>
                        <div className="usage-row">
                          <div className="usage-top">
                            <span>5-hour window</span>
                            <strong>
                              {Math.round(usage.codex.primaryPct ?? 0)}%
                              {usage.codex.primaryResetAt ? ` · ${formatReset(usage.codex.primaryResetAt)}` : ""}
                            </strong>
                          </div>
                          <div className="usage-track">
                            <div
                              className={`usage-fill ${(usage.codex.primaryPct ?? 0) >= 85 ? "high" : ""}`}
                              style={{ width: `${Math.min(100, usage.codex.primaryPct ?? 0)}%` }}
                            />
                          </div>
                        </div>
                        <div className="usage-row">
                          <div className="usage-top">
                            <span>Weekly limit</span>
                            <strong>
                              {Math.round(usage.codex.secondaryPct ?? 0)}%
                              {usage.codex.secondaryResetAt ? ` · ${formatReset(usage.codex.secondaryResetAt)}` : ""}
                            </strong>
                          </div>
                          <div className="usage-track">
                            <div
                              className={`usage-fill ${(usage.codex.secondaryPct ?? 0) >= 85 ? "high" : ""}`}
                              style={{ width: `${Math.min(100, usage.codex.secondaryPct ?? 0)}%` }}
                            />
                          </div>
                        </div>
                        <div className="stat-grid">
                          <div className="stat-cell">
                            <span>Today</span>
                            <strong>{usage.codex.sessionsToday ?? 0}</strong>
                          </div>
                          <div className="stat-cell">
                            <span>7 days</span>
                            <strong>{usage.codex.sessions7d ?? 0}</strong>
                          </div>
                          <div className="stat-cell">
                            <span>Tokens</span>
                            <strong>{formatTokens(usage.codex.lastSessionTokens)}</strong>
                          </div>
                        </div>
                      </>
                    ) : (
                      <span className="well-meta">No local Codex sessions yet.</span>
                    )}

                    <div className="acc-divider" />

                    <div className="well-head">
                      <span className="well-title">
                        Antigravity{usage.antigravity?.account ? ` · ${usage.antigravity.account}` : ""}
                      </span>
                      <span className="meta-pill">
                        {usage.antigravity?.cliConnected ? "Connected" : usage.antigravity?.hooksActive ? "Hooks" : "Offline"}
                      </span>
                    </div>
                    {typeof usage.antigravity?.gemini5hRemaining === "number" && (
                      <>
                        <div className="usage-row">
                          <div className="usage-top">
                            <span>Gemini 5h left</span>
                            <strong>
                              {Math.round(usage.antigravity.gemini5hRemaining)}%
                              {usage.antigravity.gemini5hResetAt ? ` · ${formatReset(usage.antigravity.gemini5hResetAt)}` : ""}
                            </strong>
                          </div>
                          <div className="usage-track">
                            <div
                              className={`usage-fill ${usage.antigravity.gemini5hRemaining <= 15 ? "high" : ""}`}
                              style={{ width: `${Math.min(100, usage.antigravity.gemini5hRemaining)}%` }}
                            />
                          </div>
                        </div>
                        {typeof usage.antigravity?.geminiWeekRemaining === "number" && (
                          <div className="usage-row">
                            <div className="usage-top">
                              <span>Gemini weekly left</span>
                              <strong>
                                {Math.round(usage.antigravity.geminiWeekRemaining)}%
                                {usage.antigravity.geminiWeekResetAt ? ` · ${formatReset(usage.antigravity.geminiWeekResetAt)}` : ""}
                              </strong>
                            </div>
                            <div className="usage-track">
                              <div
                                className={`usage-fill ${usage.antigravity.geminiWeekRemaining <= 15 ? "high" : ""}`}
                                style={{ width: `${Math.min(100, usage.antigravity.geminiWeekRemaining)}%` }}
                              />
                            </div>
                          </div>
                        )}
                      </>
                    )}
                    <div className="stat-grid">
                      <div className="stat-cell">
                        <span>Today</span>
                        <strong>{usage.antigravity?.today ?? 0}</strong>
                      </div>
                      <div className="stat-cell">
                        <span>7 days</span>
                        <strong>{usage.antigravity?.week ?? 0}</strong>
                      </div>
                      <div className="stat-cell">
                        <span>Total</span>
                        <strong>{usage.antigravity?.total ?? 0}</strong>
                      </div>
                    </div>

                    <div className="well-head">
                      <span className="well-meta">Claude Code</span>
                      <span className="well-meta">
                        Today {usage.claude?.today ?? 0} · 7d {usage.claude?.week ?? 0}
                      </span>
                    </div>
                  </>,
                  <button
                    type="button"
                    className="micro-btn"
                    onClick={() => refreshUsage(true)}
                    disabled={usageLoading}
                    title="Refresh AI quotas"
                  >
                    <Icon.Refresh />
                  </button>,
                )}

                {renderAccordion(
                  "sys.telemetry",
                  "RAM, CPU & Workers",
                  metrics ? `${metrics.appRamMB}MB · ${metrics.appCpuPct.toFixed(0)}%` : `${pet.fps} fps`,
                  false,
                  <>
                    <div className="stat-grid">
                      <div className="stat-cell">
                        <span>VisiPet</span>
                        <strong>{metrics ? `${metrics.appRamMB} MB` : "--"}</strong>
                      </div>
                      <div className="stat-cell">
                        <span>CPU · FPS</span>
                        <strong>{metrics ? `${metrics.appCpuPct.toFixed(0)}% · ${pet.fps}` : `${pet.fps}`}</strong>
                      </div>
                      <div className="stat-cell">
                        <span>Latency</span>
                        <strong>{lastLatencyMs !== null ? `${(lastLatencyMs / 1000).toFixed(2)}s` : "--"}</strong>
                      </div>
                    </div>
                    {metrics && (
                      <>
                        <div className="usage-row">
                          <div className="usage-top">
                            <span>Unified memory</span>
                            <strong>
                              {metrics.macUsedGB.toFixed(1)} / {metrics.macTotalGB.toFixed(0)} GB ({metrics.macMemPct}%)
                            </strong>
                          </div>
                          <div className="usage-track">
                            <div
                              className={`usage-fill ${metrics.macMemPct >= 85 ? "high" : ""}`}
                              style={{ width: `${Math.min(100, metrics.macMemPct)}%` }}
                            />
                          </div>
                        </div>
                        <div className="worker-strip">
                          <span className={`worker-chip ${metrics.agyRunning ? "on" : ""}`}>
                            Agy · {metrics.agyRunning ? `${metrics.agyRamMB}MB` : "Off"}
                          </span>
                          <span className={`worker-chip ${metrics.mlxRunning ? "on" : ""}`}>
                            M5 MLX · {metrics.mlxRunning ? `${metrics.mlxRamMB}MB` : "Off"}
                          </span>
                          <span className={`worker-chip ${metrics.ttsRunning ? "on" : ""}`}>
                            TTS · {metrics.ttsRunning ? `${metrics.ttsRamMB}MB` : "Off"}
                          </span>
                          <span className={`worker-chip ${metrics.ollamaRunning ? "on" : ""}`}>
                            Ollama · {metrics.ollamaRunning ? `${metrics.ollamaRamMB}MB` : "Off"}
                          </span>
                        </div>
                      </>
                    )}
                    <div className="pill-wrap compact-gap">
                      <button
                        type="button"
                        className="gpill xs"
                        disabled={freeingRam}
                        onClick={handleFreeMemory}
                      >
                        {freeingRam ? "Freeing..." : "Free Idle RAM"}
                      </button>
                      <button
                        type="button"
                        className="gpill xs"
                        disabled={harnessBusy}
                        onClick={runSpeedHarness}
                      >
                        {harnessBusy ? "Testing..." : "Speed Test"}
                      </button>
                    </div>
                  </>,
                )}

                {renderAccordion(
                  "sys.permissions",
                  "macOS Permissions",
                  `${grantedCount}/5 allowed`,
                  false,
                  <>
                    <div className="well-head">
                      <span className="well-meta">Register app for full control</span>
                      <div className="pill-wrap compact-gap">
                        <button
                          type="button"
                          className="gpill xs active"
                          onClick={() => {
                            invokeHost<{ ok?: boolean; permissions?: SystemInfo["permissions"] }>({
                              type: "requestAllMacPermissions",
                            }).then((res) => {
                              if (res?.permissions) {
                                setSysInfo((prev) => ({ ...prev, permissions: res.permissions }));
                              }
                            });
                          }}
                          title="Register VisiPet in Mac Accessibility, Screen, Mic, Speech & Calendar"
                        >
                          Setup Mac
                        </button>
                        <button type="button" className="micro-btn" onClick={refreshPermissions} title="Recheck permissions">
                          <Icon.Refresh />
                        </button>
                      </div>
                    </div>
                    {(!sysInfo.permissions?.accessibility || !sysInfo.permissions?.screen) && (
                      <span className="well-meta">
                        Jika VisiPet sudah ON di Accessibility / Screen Recording tapi masih Needs access: klik VisiPet lalu klik tombol − (hapus entry lama), lalu klik + dan pilih /Applications/VisiPet.app (cukup 1×, tidak perlu restart Mac!).
                      </span>
                    )}
                    {(
                      [
                        ["calendar", "Calendar (Schedule & Planning)", sysInfo.permissions?.calendar],
                        ["accessibility", "Accessibility (Window, Typing & Fn)", sysInfo.permissions?.accessibility],
                        ["screen", "Screen Recording", sysInfo.permissions?.screen],
                        ["microphone", "Microphone", sysInfo.permissions?.microphone],
                        ["speech", "Speech Recognition", sysInfo.permissions?.speech],
                      ] as const
                    ).map(([pane, label, granted]) => (
                      <div key={pane} className="perm-row">
                        <div className="perm-info">
                          <span className="perm-name">{label}</span>
                          <span className="perm-state">{granted ? "Allowed" : "Needs access"}</span>
                        </div>
                        <button
                          type="button"
                          className={`gpill xs ${granted ? "" : "active"}`}
                          onClick={() => postHost({ type: "openSystemSettings", pane })}
                        >
                          <span>Open</span>
                          <Icon.External />
                        </button>
                      </div>
                    ))}
                    <div className="link-row">
                      <button
                        type="button"
                        className="gpill xs"
                        onClick={() => postHost({ type: "openSystemSettings", pane: "login" })}
                      >
                        Login Items
                      </button>
                      <button
                        type="button"
                        className="gpill xs ext-pill"
                        onClick={() => postHost({ type: "openURL", url: "https://www.notion.so" })}
                      >
                        <span>Notion</span>
                        <Icon.External />
                      </button>
                      <button
                        type="button"
                        className="gpill xs ext-pill"
                        onClick={() => postHost({ type: "openURL", url: "https://github.com/gungfebrian" })}
                      >
                        <span>GitHub</span>
                        <Icon.External />
                      </button>
                    </div>
                  </>,
                )}

                {renderAccordion(
                  "sys.github",
                  "GitHub Activity",
                  usage.github?.available
                    ? `${usage.github.todayCommits ?? 0} today · ${usage.github.streakDays ?? 0}d`
                    : usage.github?.username || "gungfebrian",
                  false,
                  <>
                    <div className="well-head">
                      <button
                        type="button"
                        className="link-title"
                        onClick={() =>
                          postHost({
                            type: "openURL",
                            url: `https://github.com/${usage.github?.username || "gungfebrian"}`,
                          })
                        }
                        title="Open GitHub profile"
                      >
                        <span>GitHub · {usage.github?.username || "gungfebrian"}</span>
                        <Icon.External />
                      </button>
                      <button
                        type="button"
                        className="gpill xs"
                        onClick={() => postHost({ type: "switchAccount", provider: "github" })}
                        title="Switch GitHub account in Terminal"
                      >
                        Switch
                      </button>
                    </div>
                    {usage.github?.available ? (
                      <>
                        <div className="stat-grid">
                          <div className="stat-cell">
                            <span>Today</span>
                            <strong>{usage.github.todayCommits ?? 0}</strong>
                          </div>
                          <div className="stat-cell">
                            <span>Streak</span>
                            <strong>{usage.github.streakDays ?? 0}d</strong>
                          </div>
                          <div className="stat-cell">
                            <span>Year</span>
                            <strong>{usage.github.totalYear ?? 0}</strong>
                          </div>
                        </div>
                        {usage.github.last14 && usage.github.last14.length > 0 && (() => {
                          const days = usage.github!.last14!.slice(-14);
                          const maxCount = days.reduce((m, d) => Math.max(m, d.count), 0);
                          return (
                            <div className="gh-wrap">
                              <div className="gh-heatmap" role="list" aria-label="14-day GitHub commit heatmap">
                                {days.map((d) => (
                                  <div
                                    key={d.date}
                                    role="listitem"
                                    className={`gh-cell lv-${ghLevel(d.count, maxCount)}`}
                                    title={`${d.date}: ${d.count} commit${d.count === 1 ? "" : "s"}`}
                                  />
                                ))}
                              </div>
                              <div className="gh-caption">
                                <span>14-day cadence</span>
                                <span>Today</span>
                              </div>
                            </div>
                          );
                        })()}
                      </>
                    ) : (
                      <span className="well-meta">GitHub activity unavailable.</span>
                    )}
                  </>,
                )}
              </>
            );
          })()}
        </div>
      )}
    </div>
  );
}
