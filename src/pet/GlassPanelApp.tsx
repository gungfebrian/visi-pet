import { useEffect, useRef, useState, type ReactNode } from "react";
import {
  ArrowLeftRight,
  ArrowUp,
  BookOpen,
  Calendar,
  Camera,
  ChevronDown,
  Clock,
  Code2,
  Compass,
  Copy,
  ExternalLink,
  GitBranch,
  HelpCircle,
  ListTodo,
  MessageCircle,
  MessageSquarePlus,
  Mic,
  MicOff,
  Pause,
  Play,
  Plus,
  RefreshCw,
  Send,
  SlidersHorizontal,
  Sparkles,
  Square,
  Terminal,
  Trash2,
  VolumeX,
  X,
  Zap,
} from "lucide-react";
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
  summarizeForLiveTts,
  type AgentMode,
  type AppSettings,
  type BrainSource,
  type ChatHotkeyPreset,
  type ChatMessage,
  type ExpressionCommand,
  type HarnessPermissionMode,
  type LiveTtsEngine,
  type LiveTtsStyle,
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
import {
  BrainSourceIcon,
  ConnectorGlyph,
  DynamicVoiceIcon,
  LivePulseIcon,
  ModeMotionIcon,
  type ConnectorKind,
} from "./AnimatedIcons";
import { BrandIcon } from "./BrandAssets";
import {
  loadChat,
  loadPanel,
  loadShortcuts,
  matchCustomShortcut,
  saveChat,
  savePanel,
  saveShortcuts,
  type CustomShortcut,
  type PilotTier,
  type ShortcutMatch,
  type ShortcutTarget,
  type SkydiveMode,
  type StudioSub,
  type Tab,
} from "./persistence";

const SKYDIVE_MODES: {
  id: SkydiveMode;
  label: string;
  short: string;
  desc: string;
}[] = [
  {
    id: "drive",
    label: "Drive",
    short: "Full cursor control",
    desc: "Automated clicks, typing, and navigation across macOS.",
  },
  {
    id: "guide",
    label: "Guide",
    short: "Visual pointer coach",
    desc: "Highlights target buttons and advances as you click.",
  },
  {
    id: "ghost",
    label: "Ghost",
    short: "Silent background",
    desc: "Executes Accessibility actions quietly without moving your cursor.",
  },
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
    short: "0 MB",
    ram: "~0 MB",
    desc: "Apple 3B low-power profile, light AX scan, strict confirmation.",
  },
  {
    id: "balanced",
    label: "Balanced",
    short: "AX + OCR",
    ram: "Low",
    desc: "Prewarmed Apple intelligence with fast Vision OCR fallback.",
  },
  {
    id: "turbo",
    label: "Turbo",
    short: "MLX + Vision",
    ram: "Unified RAM",
    desc: "Prioritizes local MLX and high-accuracy Vision OCR up to 10 steps.",
  },
];

const SHORTCUT_TARGETS: { id: ShortcutTarget; label: string; placeholder: string }[] = [
  { id: "notion_write", label: "Notion Note", placeholder: "Ide: {arg}" },
  { id: "calendar_create", label: "Calendar Event", placeholder: "{arg}" },
  { id: "whatsapp_send", label: "WhatsApp Message", placeholder: "Budi: {arg}" },
  { id: "safari_clip_notion", label: "Clip Safari to Notion", placeholder: "{arg}" },
  { id: "safari_open", label: "Open in Safari", placeholder: "https://..." },
  { id: "antigravity_mcp", label: "Antigravity MCP", placeholder: "{arg}" },
  { id: "open_url", label: "Open URL", placeholder: "https://..." },
];

const BUILTIN_VOICE_HINTS = [
  { label: "/brief · Daily Brief", target: "Calendar + GitHub" },
  { label: "/gpt · Tanya GPT Partner", target: "Codex / GPT" },
  { label: "/duet · Visi + GPT Second Opinion", target: "Dual Brain" },
  { label: "Catat di Notion: …", target: "Notion" },
  { label: "/clip · Simpan tab ke Notion", target: "Any Browser" },
  { label: "/clipnote · Clipboard → Notion", target: "Notion" },
  { label: "Buka YouTube [cari]", target: "YouTube" },
  { label: "Cari di Google [query]", target: "Web Search" },
  { label: "My GitHub", target: "GitHub Card" },
  { label: "Jadwal hari ini", target: "Calendar" },
  { label: "Kirim WA ke [Nama]: …", target: "WhatsApp" },
  { label: "/docs [lib] · Docs MCP", target: "Context7 / MCP" },
];

type SlashCommandDef = {
  cmd: string;
  label: string;
  hint: string;
  needsArg: boolean;
  icon: "calendar" | "book" | "globe" | "github" | "code" | "sparkles" | "zap";
};

const SLASH_COMMANDS: SlashCommandDef[] = [
  { cmd: "/brief", label: "Daily Brief", hint: "Agenda + GitHub + konteks hari ini", needsArg: false, icon: "calendar" },
  { cmd: "/perf", label: "Mac Performance", hint: "Cek Unified Memory, CPU & RAM live", needsArg: false, icon: "zap" },
  { cmd: "/coding", label: "Mode Coding", hint: "IDE kiri + Browser kanan (<35ms)", needsArg: false, icon: "code" },
  { cmd: "/study", label: "Mode Belajar", hint: "Notion kiri + Browser kanan (<35ms)", needsArg: false, icon: "book" },
  { cmd: "/tidy", label: "Rapikan Layar", hint: "Auto-tile 2 app terakhir kiri–kanan", needsArg: false, icon: "zap" },
  { cmd: "/gather", label: "Kumpulkan Layar", hint: "Tarik semua app aktif ke layar ini", needsArg: false, icon: "zap" },
  { cmd: "/gpt ", label: "Ask GPT Partner", hint: "Visi tanya GPT/Codex bawa konteks layar", needsArg: true, icon: "sparkles" },
  { cmd: "/duet ", label: "Visi + GPT Duet", hint: "Second opinion paralel dari Visi & GPT", needsArg: true, icon: "sparkles" },
  { cmd: "/chatgpt ", label: "Handoff ChatGPT / Dots", hint: "Kirim brief + konteks ke ChatGPT / Dots", needsArg: true, icon: "globe" },
  { cmd: "/notion ", label: "Note to Notion", hint: "Catat cepat langsung ke Notion", needsArg: true, icon: "book" },
  { cmd: "/clip", label: "Clip Active Tab", hint: "Simpan halaman browser aktif ke Notion", needsArg: false, icon: "book" },
  { cmd: "/clipnote", label: "Save Clipboard", hint: "Simpan isi clipboard ke Notion", needsArg: false, icon: "book" },
  { cmd: "/yt ", label: "YouTube Search", hint: "Buka atau cari video di YouTube", needsArg: true, icon: "globe" },
  { cmd: "/g ", label: "Google Search", hint: "Cari cepat di Google", needsArg: true, icon: "globe" },
  { cmd: "/gh", label: "My GitHub", hint: "Status, heatmap & commit terbaru", needsArg: false, icon: "github" },
  { cmd: "/cal", label: "Calendar", hint: "Cek jadwal atau tambah acara (/cal ...)", needsArg: false, icon: "calendar" },
  { cmd: "/map ", label: "Map Pin", hint: "Tampilkan kartu peta interaktif", needsArg: true, icon: "globe" },
  { cmd: "/docs ", label: "Live Docs", hint: "Cari dokumentasi library terbaru", needsArg: true, icon: "code" },
  { cmd: "/mcp ", label: "Run MCP", hint: "Jalankan tool MCP apa pun", needsArg: true, icon: "zap" },
];

const ACCORDION_KEY = "visipet_studio_accordions_v2";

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

type McpEntry = {
  name: string;
  type: string;
  status: string;
  source?: string;
  enabled?: boolean;
  editable?: boolean;
  canProbe?: boolean;
  toolCount?: number;
  toolNames?: string[];
};

type McpPreset = {
  id: string;
  name: string;
  description: string;
  category: string;
  requiresToken?: boolean;
  tokenEnv?: string;
  tokenPlaceholder?: string;
  zeroKey?: boolean;
};

type ContextSuggestion = {
  id: string;
  label: string;
  prompt: string;
  icon?: string;
};

type LiveContextSnapshot = {
  appName?: string;
  bundleId?: string;
  category?: string;
  label?: string;
  tabTitle?: string;
  tabUrl?: string;
  tabDomain?: string;
  clipboardKind?: string;
  clipboardPreview?: string;
  clipboardChars?: number;
  suggestions?: ContextSuggestion[];
};

type SystemInfo = {
  clis: { antigravity: boolean; codex: boolean; gemini: boolean; claude: boolean };
  localVoices: {
    piper: boolean;
    omnivoice: boolean;
    pocket?: boolean;
    turbo?: boolean;
    qwen3Asr?: boolean;
    whisperTurbo?: boolean;
  };
  hooksInstalled: boolean;
  launchAtLogin: boolean;
  liquidGlass: boolean;
  agyWarm?: boolean;
  agyAccount?: string;
  savedAccounts?: Record<string, string[]>;
  mcps?: McpEntry[];
  antigravityMcps?: McpEntry[];
  mcpPresets?: McpPreset[];
  liveContext?: LiveContextSnapshot;
  calendars?: string[];
  mlxInstalled?: boolean;
  mlxModels?: string[];
  permissions?: {
    microphone: boolean;
    speech: boolean;
    screen: boolean;
    accessibility?: boolean;
    calendar?: boolean;
  };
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
  return Array.from(map.entries()).map(([family, items]) => ({ family, items: sortTiers(items) }));
}

type GlassWindow = Window & {
  __glassEvent?: (ev: Record<string, unknown>) => void;
};

const VOICE_HOTKEY_OPTIONS: { id: VoiceHotkeyPreset; label: string; hint: string }[] = [
  { id: "opt_grave", label: "⌥`", hint: "Safest left-hand chord with zero macOS conflict" },
  { id: "right_opt_double", label: "Right ⌥ ×2", hint: "Double-tap Right Option" },
  { id: "ctrl_space", label: "⌃Space", hint: "Left-hand chord" },
  { id: "opt_space", label: "⌥Space", hint: "One-hand thumb and index" },
  { id: "ctrl_opt_space", label: "⌃⌥Space", hint: "Three-key chord" },
  { id: "fn_space", label: "Fn+Space", hint: "Requires Accessibility permission" },
];

const CHAT_HOTKEY_OPTIONS: { id: ChatHotkeyPreset; label: string; hint: string }[] = [
  { id: "opt_tab", label: "⌥Tab", hint: "Left hand with zero conflict" },
  { id: "opt_grave", label: "⌥`", hint: "Fast left-hand chord" },
  { id: "ctrl_opt_v", label: "⌃⌥V", hint: "Classic Visi" },
  { id: "ctrl_opt_tab", label: "⌃⌥Tab", hint: "Three-key chord" },
  { id: "opt_shift_space", label: "⌥⇧Space", hint: "Quick open" },
  { id: "fn_tab", label: "Fn+Tab", hint: "Requires Accessibility permission" },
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

function VisiMark() {
  return (
    <svg width="18" height="18" viewBox="0 0 28 28" fill="none" aria-hidden="true">
      <defs>
        <radialGradient id="visiOrbV7" cx="35%" cy="28%" r="72%">
          <stop offset="0%" stopColor="#ffffff" stopOpacity="0.98" />
          <stop offset="48%" stopColor="#d8e3f2" stopOpacity="0.88" />
          <stop offset="100%" stopColor="#6f7c92" stopOpacity="0.72" />
        </radialGradient>
      </defs>
      <rect x="4" y="4" width="20" height="20" rx="9" fill="url(#visiOrbV7)" />
      <rect x="4.5" y="4.5" width="19" height="19" rx="8.5" stroke="#ffffff" strokeOpacity="0.65" strokeWidth="1" />
      <ellipse cx="11.1" cy="13.8" rx="1.65" ry="2.6" fill="#0d0f14" />
      <ellipse cx="16.9" cy="13.8" rx="1.65" ry="2.6" fill="#0d0f14" />
      <circle cx="10.6" cy="12.7" r="0.55" fill="#ffffff" />
      <circle cx="16.4" cy="12.7" r="0.55" fill="#ffffff" />
      <path d="M9.5 7.6C11.4 6.6 15.2 6.6 17.5 7.8" stroke="#ffffff" strokeOpacity="0.75" strokeWidth="1.15" strokeLinecap="round" />
    </svg>
  );
}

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

function compactBrainLabel(
  settings: AppSettings,
  agyModels: ModelOption[],
  codexModels: ModelOption[],
): string {
  if (settings.brainSource === "on-device") return "On-Device";
  const badge = formatShortModelBadge(settings.provider, settings.model, agyModels, codexModels);
  const first = badge.split("·")[0]?.trim();
  return first || badge;
}

export function GlassPanelApp() {
  const [panel] = useState(loadPanel);
  const [settings, setSettings] = useState<AppSettings>(() => loadSettings());
  const [tab, setTab] = useState<Tab>(panel.tab);
  const [studioSub, setStudioSub] = useState<StudioSub>(
    panel.studioSub === "system" ? "visi" : panel.studioSub,
  );
  const [pilotTier, setPilotTier] = useState<PilotTier>(panel.pilotTier);
  const [pilotHud, setPilotHud] = useState<boolean>(panel.pilotHud);
  const [skydiveActive, setSkydiveActive] = useState(false);
  const [skydiveMode, setSkydiveMode] = useState<SkydiveMode>(panel.skydiveMode);
  const [skydiveMuted, setSkydiveMuted] = useState(false);
  const [skydiveLiveText, setSkydiveLiveText] = useState("");
  const [accordions, setAccordions] = useState<Record<string, boolean>>(() => loadAccordionMap());
  const [renamingName, setRenamingName] = useState(false);
  const [newAccountInput, setNewAccountInput] = useState("");
  const [glassVisible, setGlassVisible] = useState(false);
  const [activeRole, setActiveRole] = useState<ResolvedRole>("companion");

  // Connectors & Custom Shortcuts State
  const [customShortcuts, setCustomShortcuts] = useState<CustomShortcut[]>(() => loadShortcuts());
  const customShortcutsRef = useRef(customShortcuts);
  customShortcutsRef.current = customShortcuts;
  const [expandedConn, setExpandedConn] = useState<ConnectorKind | null>("notion");
  const [connFeedback, setConnFeedback] = useState<Record<string, string>>({});
  const [connBusy, setConnBusy] = useState<string | null>(null);
  const [waNameInput, setWaNameInput] = useState("");
  const [waPhoneInput, setWaPhoneInput] = useState("");
  const [scTriggerInput, setScTriggerInput] = useState("");
  const [scTargetInput, setScTargetInput] = useState<ShortcutTarget>("notion_write");
  const [scTemplateInput, setScTemplateInput] = useState("{arg}");
  const [mcpQuickTask, setMcpQuickTask] = useState("");
  const [mcpRefreshing, setMcpRefreshing] = useState(false);
  const [mcpPresets, setMcpPresets] = useState<McpPreset[]>([]);
  const [mcpActivePreset, setMcpActivePreset] = useState<McpPreset | null>(null);
  const [mcpPresetToken, setMcpPresetToken] = useState("");
  const [mcpShowCustom, setMcpShowCustom] = useState(false);
  const [mcpCustomMode, setMcpCustomMode] = useState<"json" | "manual">("json");
  const [mcpJsonInput, setMcpJsonInput] = useState("");
  const [mcpNameInput, setMcpNameInput] = useState("");
  const [mcpCmdOrUrlInput, setMcpCmdOrUrlInput] = useState("");
  const [mcpSyncAgy, setMcpSyncAgy] = useState(true);
  const [mcpProbing, setMcpProbing] = useState<string | null>(null);
  const [liveContext, setLiveContext] = useState<LiveContextSnapshot | null>(null);
  const liveContextRef = useRef<LiveContextSnapshot | null>(null);
  liveContextRef.current = liveContext;
  const [slashIndex, setSlashIndex] = useState(0);
  const [scriptGuideOpen, setScriptGuideOpen] = useState(false);
  const [nowPlaying, setNowPlaying] = useState<{
    playing: boolean;
    app: string;
    title: string;
    artist: string;
    genre: string;
    genreLabel: string;
    bpm: number;
  }>({
    playing: false,
    app: "",
    title: "",
    artist: "",
    genre: "pop",
    genreLabel: "",
    bpm: 114,
  });
  const [manualGroove, setManualGroove] = useState(false);
  const typingSignalRef = useRef(0);
  const [calendarNames, setCalendarNames] = useState<string[]>([]);

  const isOnDevice = settings.brainSource === "on-device";
  const isOnDeviceRef = useRef(isOnDevice);
  isOnDeviceRef.current = isOnDevice;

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
              <ChevronDown size={13} strokeWidth={2} />
            </span>
          </button>
          {rightAction && <div className="acc-head-action">{rightAction}</div>}
        </div>
        {open && <div className="acc-body">{children}</div>}
      </section>
    );
  }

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
    return [
      {
        id: "welcome",
        role: "assistant",
        text: `Halo Gung, aku ${bootName}. Ada yang bisa kubantu hari ini?`,
      },
    ];
  });

  const [saveFailed, setSaveFailed] = useState(false);
  useEffect(() => {
    setSaveFailed(!saveChat(messages));
  }, [messages]);

  useEffect(() => {
    savePanel(tab, studioSub, isOnDevice, pilotTier, pilotHud, skydiveMode);
  }, [tab, studioSub, isOnDevice, pilotTier, pilotHud, skydiveMode]);

  // Sync shortcuts to localStorage + Swift host
  useEffect(() => {
    saveShortcuts(customShortcuts);
    postHost({ type: "syncShortcuts", shortcuts: customShortcuts });
  }, [customShortcuts]);

  // Sync Unified Brain Mode + Compute Tier + Developer Annotations + Language to Swift
  useEffect(() => {
    postHost({
      type: "localMode",
      enabled: isOnDevice,
      brainMode: settings.brainSource,
      tier: pilotTier,
      hud: pilotHud,
      developerAnnotations: settings.developerAnnotations,
      language: settings.sttLocale,
    });
    if (isOnDevice && pilotTier === "turbo" && (mlx.installed || sysInfo.mlxInstalled)) {
      controlMlx("status");
    }
  }, [isOnDevice, settings.brainSource, pilotTier, pilotHud, settings.developerAnnotations, settings.sttLocale]);

  function setBrainSource(next: BrainSource) {
    if (next === "on-device") {
      setIncludeScreen(false);
      updateSettings({ brainSource: "on-device" });
    } else {
      const nextProvider: Provider =
        settings.provider === "local" ? "antigravity-cli" : settings.provider;
      updateSettings({
        brainSource: "cloud",
        provider: nextProvider,
        ...(nextProvider !== settings.provider ? { model: DEFAULT_MODELS[nextProvider] } : {}),
      });
    }
  }

  function toggleSkydiveLive(nextActive = !skydiveActive) {
    postHost({
      type: "setSkydive",
      active: nextActive,
      mode: skydiveMode,
      brainMode: settingsRef.current.brainSource,
      tier: pilotTier,
      hud: pilotHud,
      developerAnnotations: settingsRef.current.developerAnnotations,
      language: settingsRef.current.sttLocale,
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
      postHost({
        type: "localMode",
        enabled: isOnDevice,
        brainMode: settingsRef.current.brainSource,
        tier: next,
        hud: pilotHud,
        developerAnnotations: settingsRef.current.developerAnnotations,
        language: settingsRef.current.sttLocale,
        releaseMlx: true,
      });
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
        text: `Chat baru dimulai, Gung. Aku ${name} siap bantu.`,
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

  async function refreshConnectors() {
    setMcpRefreshing(true);
    const res = await invokeHost<{
      ok?: boolean;
      antigravityMcps?: McpEntry[];
      mcps?: McpEntry[];
      mcpPresets?: McpPreset[];
      calendars?: string[];
    }>({ type: "refreshConnectors" }, 6000);
    if (res?.ok) {
      const list = Array.isArray(res.antigravityMcps)
        ? res.antigravityMcps
        : Array.isArray(res.mcps)
          ? res.mcps
          : undefined;
      if (list) {
        setSysInfo((prev) => ({ ...prev, antigravityMcps: list, mcps: list }));
      }
      if (Array.isArray(res.mcpPresets)) {
        setMcpPresets(res.mcpPresets);
      }
      if (Array.isArray(res.calendars)) {
        setCalendarNames(res.calendars);
      }
      setMcpRefreshing(false);
      return;
    }
    const info = await invokeHost<SystemInfo & { ok?: boolean }>({ type: "getSystemInfo" }, 6000);
    if (info?.ok) {
      setSysInfo(info);
      if (Array.isArray(info.mcpPresets)) setMcpPresets(info.mcpPresets);
      if (info.liveContext) setLiveContext(info.liveContext);
      if (Array.isArray(info.calendars)) setCalendarNames(info.calendars);
    }
    setMcpRefreshing(false);
  }

  async function refreshLiveContext() {
    const res = await invokeHost<{ ok?: boolean; context?: LiveContextSnapshot }>({
      type: "getLiveContext",
      includeClipboard: true,
    }, 3000);
    if (res?.ok && res.context) {
      setLiveContext(res.context);
    }
  }

  async function handleConnectMcpPreset(preset: McpPreset, token?: string) {
    setConnBusy(`mcp-${preset.id}`);
    setConnFeedback((prev) => ({ ...prev, mcp: `Connecting ${preset.name}...` }));
    const res = await invokeHost<{ ok?: boolean; message?: string; mcps?: McpEntry[] }>({
      type: "mcpAddPreset",
      presetId: preset.id,
      token: token?.trim() || "",
      syncToAntigravity: mcpSyncAgy,
    }, 8000);
    setConnBusy(null);
    if (res?.mcps) {
      setSysInfo((prev) => ({ ...prev, antigravityMcps: res.mcps, mcps: res.mcps }));
    }
    setConnFeedback((prev) => ({ ...prev, mcp: res?.message || (res?.ok ? `${preset.name} connected.` : "Failed.") }));
    if (res?.ok) {
      setMcpActivePreset(null);
      setMcpPresetToken("");
    }
  }

  async function handleAddCustomMcp() {
    setConnBusy("mcp-custom");
    if (mcpCustomMode === "json") {
      const res = await invokeHost<{ ok?: boolean; message?: string; mcps?: McpEntry[] }>({
        type: "mcpImportJson",
        json: mcpJsonInput.trim(),
        syncToAntigravity: mcpSyncAgy,
      }, 6000);
      setConnBusy(null);
      if (res?.mcps) setSysInfo((prev) => ({ ...prev, antigravityMcps: res.mcps, mcps: res.mcps }));
      setConnFeedback((prev) => ({ ...prev, mcp: res?.message || (res?.ok ? "Imported." : "Invalid JSON.") }));
      if (res?.ok) {
        setMcpJsonInput("");
        setMcpShowCustom(false);
      }
      return;
    }
    const name = mcpNameInput.trim();
    const raw = mcpCmdOrUrlInput.trim();
    if (!name || !raw) {
      setConnBusy(null);
      return;
    }
    const isUrl = /^https?:\/\//i.test(raw);
    const parts = raw.split(/\s+/).filter(Boolean);
    const res = await invokeHost<{ ok?: boolean; message?: string; mcps?: McpEntry[] }>({
      type: "mcpAddCustom",
      name,
      ...(isUrl ? { url: raw } : { command: parts[0], args: parts.slice(1) }),
      syncToAntigravity: mcpSyncAgy,
    }, 6000);
    setConnBusy(null);
    if (res?.mcps) setSysInfo((prev) => ({ ...prev, antigravityMcps: res.mcps, mcps: res.mcps }));
    setConnFeedback((prev) => ({ ...prev, mcp: res?.message || (res?.ok ? "Added." : "Failed.") }));
    if (res?.ok) {
      setMcpNameInput("");
      setMcpCmdOrUrlInput("");
      setMcpShowCustom(false);
    }
  }

  async function handleProbeMcp(name: string) {
    setMcpProbing(name);
    setConnFeedback((prev) => ({ ...prev, mcp: `Testing ${name} tools...` }));
    const res = await invokeHost<{ ok?: boolean; message?: string; mcps?: McpEntry[] }>({
      type: "mcpProbeTools",
      name,
    }, 12000);
    setMcpProbing(null);
    if (res?.mcps) setSysInfo((prev) => ({ ...prev, antigravityMcps: res.mcps, mcps: res.mcps }));
    setConnFeedback((prev) => ({ ...prev, mcp: res?.message || (res?.ok ? `${name} OK.` : "Probe failed.") }));
  }

  async function handleRemoveMcp(name: string) {
    const res = await invokeHost<{ ok?: boolean; message?: string; mcps?: McpEntry[] }>({
      type: "mcpRemove",
      name,
    }, 5000);
    if (res?.mcps) setSysInfo((prev) => ({ ...prev, antigravityMcps: res.mcps, mcps: res.mcps }));
    setConnFeedback((prev) => ({ ...prev, mcp: res?.message || "" }));
  }

  async function runConnectorTest(
    key: string,
    actionType: string,
    args: Record<string, string>,
    reason: string,
  ) {
    setConnBusy(key);
    setConnFeedback((prev) => ({ ...prev, [key]: "Running..." }));
    const res = await invokeHost<{ ok?: boolean; message?: string; permission?: PermissionKind | null }>({
      type: "executeAgentAction",
      actionType,
      args,
      reason,
    });
    setConnBusy(null);
    setConnFeedback((prev) => ({
      ...prev,
      [key]: res?.message || (res?.ok ? "Success." : "Action failed."),
    }));
  }

  function handleAddWhatsappContact() {
    const name = waNameInput.trim();
    const phone = waPhoneInput.replace(/[^\d+]/g, "").trim();
    if (!name || !phone) return;
    updateSettings({
      whatsappContacts: {
        ...settings.whatsappContacts,
        [name]: phone,
      },
    });
    setWaNameInput("");
    setWaPhoneInput("");
  }

  function handleRemoveWhatsappContact(name: string) {
    const next = { ...settings.whatsappContacts };
    delete next[name];
    updateSettings({ whatsappContacts: next });
  }

  function handleAddCustomShortcut() {
    const trigger = scTriggerInput.trim();
    if (!trigger) return;
    const item: CustomShortcut = {
      id: `sc-${Date.now().toString(36)}`,
      trigger,
      target: scTargetInput,
      template: scTemplateInput.trim(),
      enabled: true,
    };
    setCustomShortcuts((prev) => [item, ...prev].slice(0, 40));
    setScTriggerInput("");
    setScTemplateInput(scTargetInput === "safari_clip_notion" ? "" : "{arg}");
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
    if (isOnDeviceRef.current && !force) return;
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

  // Sync Owner-Only 3-Tier Harness Policy + Connectors (Notion, WhatsApp, Calendar) to Swift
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
        notionMemoryUrl: settings.notionDefaultPageId || settings.notionMemoryUrl,
        notionApiKey: settings.notionApiKey,
        notionDefaultPageId: settings.notionDefaultPageId,
        notionPreferMcp: settings.notionPreferMcp,
        whatsappContacts: settings.whatsappContacts,
        defaultCalendarName: settings.defaultCalendarName,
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
    settings.notionApiKey,
    settings.notionDefaultPageId,
    settings.notionPreferMcp,
    settings.whatsappContacts,
    settings.defaultCalendarName,
  ]);

  // Dynamic zero-rebuild 60/120fps Mood Aura Color shift per adaptive role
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

  // Sync global hotkeys to Swift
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

  function resolveEffectiveSttEngine(engine: SttEngineType): "apple" | "qwen3-asr" | "whisper-turbo" {
    if (engine === "auto") {
      return sysInfoRef.current.localVoices?.qwen3Asr ? "qwen3-asr" : "apple";
    }
    return engine;
  }

  // Sync active voice, persona & Live TTS prefs to Swift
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
      sttEngine: resolveEffectiveSttEngine(settings.sttEngine),
      openaiVoice: persona.openaiVoice || settings.openaiVoice,
      openaiModel: settings.openaiTtsModel,
      openaiKey,
      autoSpeak: settings.autoSpeak,
      agentVoiceCues: settings.agentVoiceCues,
      volume: settings.voiceVolume,
      liveTtsStyle: settings.liveTtsStyle,
      liveTtsEngine: settings.liveTtsEngine,
      liveTtsRateWpm: settings.liveTtsRateWpm,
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
    settings.liveTtsStyle,
    settings.liveTtsEngine,
    settings.liveTtsRateWpm,
    customPersonas,
  ]);

  // Keep Swift worker strictly aligned with active brainSource + provider/model
  useEffect(() => {
    postHost({
      type: "syncProvider",
      provider: isOnDevice ? "local" : settings.provider,
      model: settings.model,
      apiKey: settings.apiKey,
    });
    if (isOnDevice) return;
    if (settings.provider === "ollama" || settings.fallbackProvider === "ollama") {
      controlOllama("status");
    }
    if (settings.provider === "mlx-local" || settings.fallbackProvider === "mlx-local") {
      controlMlx("status");
    }
  }, [isOnDevice, settings.provider, settings.model, settings.fallbackProvider]);

  // Poll CPU/RAM metrics ONLY when Diagnostics is enabled OR Developer drawer is open
  const devDrawerOpen = isAccordionOpen("visi.developer", false);
  useEffect(() => {
    const needsMetrics =
      glassVisible &&
      (settings.showDiagnostics || (tab === "studio" && studioSub === "visi" && devDrawerOpen));
    if (!needsMetrics) return;
    refreshMetrics();
    const id = window.setInterval(refreshMetrics, 3500);
    return () => window.clearInterval(id);
  }, [tab, studioSub, glassVisible, devDrawerOpen, settings.showDiagnostics]);

  // Initial system info + usage + calendar load
  useEffect(() => {
    invokeHost<SystemInfo & { ok?: boolean }>({ type: "getSystemInfo" }).then((info) => {
      if (info && info.ok) {
        setSysInfo(info);
        if (info.savedAccounts) setSavedAccounts(info.savedAccounts);
        if (Array.isArray(info.mcpPresets)) setMcpPresets(info.mcpPresets);
        if (info.liveContext) setLiveContext(info.liveContext);
        if (Array.isArray(info.calendars)) setCalendarNames(info.calendars);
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
    if (isOnDeviceRef.current) return;
    refreshModels(false);
    invokeHost<{ ok?: boolean; authorized?: boolean; summary?: string; calendars?: string[] }>({
      type: "getCalendarContext",
      requestPermission: false,
    }).then((c) => {
      if (c && typeof c.summary === "string") setCalendarSummary(c.summary);
      if (c && Array.isArray(c.calendars)) setCalendarNames(c.calendars);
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
        } else if (dest === "connectors") {
          setTab("studio");
          setStudioSub("connectors");
        } else if (dest === "usage") {
          setTab("studio");
          setStudioSub("visi");
          setAccordions((prev) => {
            const next = { ...prev, "visi.developer": true };
            saveAccordionMap(next);
            return next;
          });
          refreshUsage();
        } else if (dest === "look" || dest === "life") {
          setTab("studio");
          setStudioSub("visi");
        } else if (dest === "settings") {
          setTab("studio");
          setStudioSub("ai");
        }
      } else if (t === "studyState" && ev.snapshot) setStudy(ev.snapshot as StudySnapshot);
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
      else if (t === "liveContext" && ev.context && typeof ev.context === "object") {
        setLiveContext(ev.context as LiveContextSnapshot);
      } else if (t === "nowPlaying" && ev.nowPlaying && typeof ev.nowPlaying === "object") {
        const np = ev.nowPlaying as Record<string, unknown>;
        setNowPlaying({
          playing: Boolean(np.playing),
          app: typeof np.app === "string" ? np.app : "",
          title: typeof np.title === "string" ? np.title : "",
          artist: typeof np.artist === "string" ? np.artist : "",
          genre: typeof np.genre === "string" ? np.genre : "pop",
          genreLabel: typeof np.genreLabel === "string" ? np.genreLabel : "",
          bpm: typeof np.bpm === "number" ? np.bpm : 114,
        });
      }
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
        const modeTag = typeof ev.mode === "string" && ev.mode ? `Live · ${ev.mode}` : "Live";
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
            postHost({
              type: "startListen",
              locale: settingsRef.current.sttLocale,
              sttEngine: resolveEffectiveSttEngine(settingsRef.current.sttEngine),
            });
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

  // Custom Shortcut Recorder listener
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

  // Native macOS shortcuts: ` cancels active voice; Esc cancels thinking/mic/speech or closes panel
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

  function speakText(
    text: string,
    expr?: ExpressionCommand,
    overridePersona?: VoicePersona,
    opts?: { engineOverride?: VoiceEngineType; rateWpmOverride?: number },
  ) {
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
    const chosenEngine: VoiceEngineType = opts?.engineOverride ?? s.voiceEngine;
    const effectiveRateWpm = opts?.rateWpmOverride ?? (persona.appleRateWpm ?? s.appleRateWpm);

    setVoiceStatus("generating");
    setVoiceHint("");

    if (chosenEngine === "openai") {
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
          rateWpm: effectiveRateWpm,
          fx,
          volume: s.voiceVolume,
        });
      }
      return;
    }

    if (
      (chosenEngine === "pocket" && localV?.pocket && lang === "en") ||
      (chosenEngine === "turbo" && localV?.turbo && lang === "en")
    ) {
      postHost({
        type: "speak",
        engine: chosenEngine,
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

    if (chosenEngine === "omnivoice" && localV?.omnivoice) {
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

    if (chosenEngine === "piper" && localV?.piper && lang === "id") {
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

    postHost({
      type: "speak",
      engine: "apple",
      text: clean,
      voice: safeAppleVoice,
      language: lang,
      rateWpm: effectiveRateWpm,
      fx,
      volume: s.voiceVolume,
    });
  }

  function speakLiveReply(replyText: string, forceTest = false) {
    const s = settingsRef.current;
    if (!forceTest && (!s.autoSpeak || s.liveTtsStyle === "silent")) return;
    const spoken = s.liveTtsStyle === "concise" && !forceTest ? summarizeForLiveTts(replyText) : replyText;
    if (!spoken) return;
    const engineOverride: VoiceEngineType | undefined =
      s.liveTtsEngine === "match" ? undefined : s.liveTtsEngine;
    speakText(
      spoken,
      { pleasure: 0.65, arousal: 0.35 },
      undefined,
      { engineOverride, rateWpmOverride: s.liveTtsRateWpm },
    );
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
    const lc = liveContextRef.current;
    if (lc?.tabUrl && lc.tabTitle) {
      parts.push(`Active Browser Tab (${lc.appName || "Browser"}): "${lc.tabTitle}" (${lc.tabUrl})`);
    } else if (lc?.appName) {
      parts.push(`Active App: ${lc.appName}`);
    }
    if (lc?.clipboardPreview && lc.clipboardKind && lc.clipboardKind !== "none") {
      parts.push(`Clipboard (${lc.clipboardKind}, ${lc.clipboardChars ?? 0} chars): "${lc.clipboardPreview}"`);
    }
    const calSum = (extraCalendarSummary ?? calendarSummaryRef.current).trim();
    if (calSum) parts.push(calSum);
    return parts.join(" | ");
  }

  function buildShortcutAction(match: ShortcutMatch): {
    actionType: string;
    args: Record<string, string>;
    stage: string;
  } {
    const payload = match.rendered || match.arg;
    switch (match.shortcut.target) {
      case "notion_write":
        return {
          actionType: "notion_write",
          args: {
            content: payload || match.shortcut.trigger,
            title: match.shortcut.trigger,
            ...(settingsRef.current.notionDefaultPageId ? { url: settingsRef.current.notionDefaultPageId } : {}),
          },
          stage: "Saving to Notion...",
        };
      case "calendar_create":
        return {
          actionType: "calendar_create",
          args: {
            title: payload || "Jadwal Baru",
            start: match.arg || "in 30m",
            ...(settingsRef.current.defaultCalendarName ? { calendar: settingsRef.current.defaultCalendarName } : {}),
          },
          stage: "Adding to Calendar...",
        };
      case "whatsapp_send": {
        const idx = payload.indexOf(":");
        const contact = idx >= 0 ? payload.slice(0, idx).trim() : payload.trim();
        const message = idx >= 0 ? payload.slice(idx + 1).trim() : "";
        return {
          actionType: "whatsapp_send",
          args: { contact, message },
          stage: "Sending via WhatsApp...",
        };
      }
      case "safari_clip_notion":
        return {
          actionType: "browser_control",
          args: { action: "clip_to_notion", browser: "Safari", ...(payload ? { query: payload } : {}) },
          stage: "Clipping Safari to Notion...",
        };
      case "safari_open": {
        const url = /^https?:\/\//i.test(payload)
          ? payload
          : payload.includes(".") && !payload.includes(" ")
            ? `https://${payload}`
            : `https://www.google.com/search?q=${encodeURIComponent(payload || match.shortcut.trigger)}`;
        return {
          actionType: "open_url",
          args: { url, browser: "Safari" },
          stage: "Opening in Safari...",
        };
      }
      case "antigravity_mcp":
        return {
          actionType: "antigravity_mcp",
          args: { task: payload || match.shortcut.trigger },
          stage: "Running MCP...",
        };
      case "open_url": {
        const url = /^https?:\/\//i.test(payload) ? payload : `https://${payload}`;
        return {
          actionType: "open_url",
          args: { url },
          stage: "Opening link...",
        };
      }
    }
  }

  async function submitPrompt(rawText?: string) {
    const text = (rawText ?? input).trim();
    if (!text || (busy && !skydiveActive)) return;
    setInput("");
    if (inputRef.current) inputRef.current.style.height = "36px";
    const onDev = settingsRef.current.brainSource === "on-device";
    const routeSkydiveOrLocal = onDev || skydiveActive;
    const useScreen = !routeSkydiveOrLocal && includeScreen;
    setIncludeScreen(false);
    if (!rawText && listening) postHost({ type: "stopListen" });

    const mySeq = ++turnSeqRef.current;
    const userMsg: ChatMessage = { id: `u-${Date.now()}`, role: "user", text, withScreen: useScreen, localOnly: onDev };
    const snap = messages.filter((m) => !m.localOnly);
    appendMessage(userMsg);
    setBusy(true);

    // 0. Evaluate Custom Shortcuts first (instant execution!)
    const matchedShortcut = matchCustomShortcut(text, customShortcutsRef.current);
    if (matchedShortcut) {
      const mapped = buildShortcutAction(matchedShortcut);
      setThinkingStage(mapped.stage);
      sendVisi({ activity: "working", thinkingBar: mapped.stage, pill: null });
      const scTaskId = `sc-${mySeq}`;
      addTask({
        id: scTaskId,
        title: `Shortcut · ${matchedShortcut.shortcut.trigger}`,
        detail: mapped.stage,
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
        actionType: mapped.actionType,
        args: mapped.args,
        reason: `Shortcut: ${matchedShortcut.shortcut.trigger}`,
      });
      if (mySeq !== turnSeqRef.current) return;
      const replyText = out?.message || (out?.ok ? "Selesai dijalankan, Gung." : "Gagal menjalankan shortcut.");
      updateTask(scTaskId, {
        status: out?.pendingId ? "waiting" : out?.ok ? "done" : "error",
        detail: replyText,
        finishedAt: out?.pendingId ? undefined : Date.now(),
      });
      if (!out?.pendingId) {
        appendMessage({
          id: `sc-a-${Date.now()}`,
          role: "assistant",
          text: replyText,
          expression: matchedShortcut.shortcut.target,
          permission: out?.permission || undefined,
        });
        if (skydiveActive || onDev) speakLiveReply(replyText);
        else if (settingsRef.current.autoSpeak) speakText(replyText, { pleasure: 0.72, arousal: 0.4 });
      }
      sendVisi({ activity: "idle", thinkingBar: null, pill: out?.ok ? "Done" : "Check Chat", pillDuration: 1400 });
      setBusy(false);
      return;
    }

    // 1. Unified On-Device or Live Co-Pilot route (with Live TTS response!)
    if (routeSkydiveOrLocal) {
      const id = `pilot-${mySeq}`;
      setThinkingStage(skydiveActive ? "Running live action..." : "Processing on-device...");
      setPilotApproval(null);
      sendVisi({ activity: "working", thinkingBar: skydiveActive ? "Live" : "On-Device", pill: null });
      addTask({ id, title: skydiveActive ? "Live Co-Pilot" : "On-Device", source: "visi", status: "running" });
      const result = await invokeHost<{ ok?: boolean; reply?: string; error?: string; ephemeral?: boolean }>(
        { type: "pilotStart", text },
        360_000,
      );
      if (mySeq !== turnSeqRef.current) return;
      if (result.error) postHost({ type: "cancelBrain" });
      const replyText = result.reply || result.error || "Tugas terhenti.";
      appendMessage({
        id: `local-${Date.now()}`,
        role: "assistant",
        localOnly: onDev,
        ephemeral: result.ephemeral !== false,
        text: replyText,
      });
      updateTask(id, { status: result.ok ? "done" : "error", detail: replyText, finishedAt: Date.now() });
      setPilotApproval(null);
      setBusy(false);
      sendVisi({ activity: "idle", thinkingBar: null, pill: result.ok ? "Done" : "Check Chat", pillDuration: 1500 });
      speakLiveReply(replyText);
      return;
    }

    // 2. Instant macOS / Agent fast-path voice commands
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
        if (!vc.pendingId) {
          appendMessage({
            id: `vc-${Date.now()}`,
            role: "assistant",
            text: vc.reply,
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
        const calRes = await invokeHost<{ ok?: boolean; authorized?: boolean; summary?: string; calendars?: string[] }>({
          type: "getCalendarContext",
          requestPermission: wantsCalendar,
        }, 4000);
        if (calRes && typeof calRes.summary === "string" && calRes.summary) {
          freshCalSummary = calRes.summary;
          setCalendarSummary(calRes.summary);
        }
        if (calRes && Array.isArray(calRes.calendars)) {
          setCalendarNames(calRes.calendars);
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

      if (actions && actions.length > 0) {
        for (const act of actions) {
          const actStage =
            act.type === "delegate_ai"
              ? `Consulting ${act.args.target || "AI"}...`
              : act.type === "web_search"
                ? "Searching web..."
                : act.type === "notion_write"
                  ? "Saving to Notion..."
                  : act.type === "whatsapp_send" || act.type === "whatsapp_open"
                    ? "Opening WhatsApp..."
                    : act.type === "media_control"
                      ? "Controlling media..."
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
              act.type === "notion_write" ||
              act.type === "whatsapp_send" ||
              act.type === "browser_control" ||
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
        } else if (
          typeof expr.pleasure === "number" &&
          typeof expr.arousal === "number" &&
          typeof expr.dominance === "number"
        ) {
          sendVisi({
            pleasure: expr.pleasure,
            arousal: expr.arousal,
            dominance: expr.dominance,
            hold: expr.hold ?? 5,
            gesture: expr.gesture,
          });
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
      sendVisi({
        activity: "idle",
        feeling: "unsure",
        hold: 3,
        thinkingBar: null,
        pill: isScreenPerm ? "Need Permission" : "Error",
        pillDuration: 2200,
      });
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
    local: "On-Device",
  };

  const agyGroups = groupAgyModels(agyModels);
  const codexGroups = groupCodexModels(codexModels);
  const headerBadge = formatShortModelBadge(settings.provider, settings.model, agyModels, codexModels);
  const brainPillLabel = compactBrainLabel(settings, agyModels, codexModels);
  const hasUserMessages = messages.some((m) => m.role === "user");
  const discoveredMcps: McpEntry[] = sysInfo.antigravityMcps ?? sysInfo.mcps ?? [];

  // Clean human status subtitle (diagnostics strictly gated behind settings.showDiagnostics!)
  const skydiveModeLabel =
    skydiveMode === "guide" ? "Guide" : skydiveMode === "ghost" ? "Ghost" : "Drive";
  const humanStatus = listening
    ? "Listening"
    : speaking
      ? "Speaking"
      : busy
        ? "Thinking"
        : skydiveActive
          ? skydiveMuted
            ? "Live · Paused"
            : `Live · ${skydiveModeLabel}`
          : "Ready";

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
                ? "M5 Metal 4 · Active"
                : mlx.starting || mlxBusy
                  ? "Loading weights..."
                  : mlx.installed || sysInfo.mlxInstalled
                    ? "Standby"
                    : "mlx_lm not installed"}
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
                const shortName =
                  m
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
                  ? "Stopped"
                  : "Not installed"}
            </span>
            <div className="pill-wrap compact-gap">
              {!ollama.installed ? (
                <>
                  <button
                    type="button"
                    className="gpill xs active"
                    onClick={() => postHost({ type: "openURL", url: "https://ollama.com/download" })}
                  >
                    <span>Install</span>
                    <ExternalLink size={11} strokeWidth={1.9} />
                  </button>
                  <button
                    type="button"
                    className="gpill xs"
                    disabled={ollamaBusy}
                    onClick={() => controlOllama("status")}
                    aria-label="Refresh Ollama status"
                  >
                    <RefreshCw size={11} strokeWidth={1.9} />
                  </button>
                </>
              ) : ollama.running ? (
                <>
                  <button
                    type="button"
                    className="gpill xs"
                    disabled={ollamaBusy}
                    onClick={() => controlOllama("status")}
                    title="Refresh models"
                    aria-label="Refresh Ollama models"
                  >
                    <RefreshCw size={11} strokeWidth={1.9} />
                  </button>
                  <button
                    type="button"
                    className="gpill xs danger-hover"
                    disabled={ollamaBusy}
                    onClick={() => controlOllama("stop")}
                  >
                    Stop
                  </button>
                </>
              ) : (
                <button
                  type="button"
                  className="gpill xs active"
                  disabled={ollamaBusy}
                  onClick={() => controlOllama("start")}
                >
                  {ollamaBusy ? "Starting..." : "Start Ollama"}
                </button>
              )}
            </div>
          </div>
          {ollama.running && ollama.models.length > 0 && (
            <div className="pill-wrap compact-gap">
              {ollama.models.map((m) => (
                <button
                  key={m}
                  type="button"
                  className={`gpill xs ${currentModel === m ? "active" : ""}`}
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
          <div className="pill-wrap compact-gap">
            {presets.map((opt) => (
              <button
                key={opt.id || "default"}
                type="button"
                className={`gpill xs ${currentModel.trim() === opt.id ? "active" : ""}`}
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

  const activeStudioSub: Exclude<StudioSub, "system"> =
    studioSub === "system" ? "visi" : studioSub;
  const isVibingNow = nowPlaying.playing || manualGroove;

  function toggleManualGroove() {
    const next = !manualGroove;
    setManualGroove(next);
    sendVisi({
      musicGroove: next,
      feeling: next ? "delighted" : "calm",
      hold: next ? 3.5 : 1.5,
      accent: next ? "up-nod" : "soft-nod",
      pill: next ? "Vibing" : null,
      pillDuration: 2000,
    });
  }

  return (
    <div className="glass-shell" onPointerDown={() => postHost({ type: "focusGlass" })}>
      {/* Clean 52px Liquid Glass Header — Unified Brain Pill + Animated Icon Controls */}
      <header className="header v7-header">
        <div className="brand">
          <button
            type="button"
            className={`brand-mark emblem brand-alive-btn ${isVibingNow ? "is-vibing" : busy ? "is-thinking" : "is-breathing"}`}
            onClick={toggleManualGroove}
            title={isVibingNow ? "Visi is vibing! Click to calm down" : "Click to make Visi vibe & groove"}
            aria-label={isVibingNow ? "Stop Visi groove" : "Start Visi groove"}
          >
            <VisiMark />
          </button>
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
                className={`meta-pill brain-pill clickable ${quickModelOpen ? "open" : ""} ${isOnDevice ? "is-local" : "is-cloud"}`}
                onClick={() => {
                  setQuickModelOpen((v) => {
                    if (!v) refreshModels(false);
                    return !v;
                  });
                }}
                aria-expanded={quickModelOpen}
                aria-label="Switch Brain Source and Model"
                title="Switch Cloud LLM vs On-Device Brain and model"
              >
                <BrainSourceIcon onDevice={isOnDevice} active={busy || skydiveActive} size={11} />
                <span>{brainPillLabel}</span>
                <ChevronDown size={10} strokeWidth={2.2} className="brain-pill-chev" />
              </button>
            </div>
            <span className="brand-sub">
              {isVibingNow ? (
                <span className="chat-vibe-status">
                  {nowPlaying.app && (
                    <BrandIcon name={nowPlaying.app} size={13} className="chat-vibe-brand" />
                  )}
                  <span className="chat-vibe-eq" aria-hidden="true">
                    <i />
                    <i />
                    <i />
                  </span>
                  <span className="chat-vibe-track">
                    {nowPlaying.title
                      ? `${nowPlaying.genreLabel ? `${nowPlaying.genreLabel} · ` : ""}${nowPlaying.title}`
                      : "Vibing"}
                  </span>
                </span>
              ) : (
                <>
                  {humanStatus}
                  {settings.showDiagnostics && (
                    <>
                      {" · "}
                      {pet.fps} fps
                      {metrics ? ` · ${metrics.appRamMB}MB · Mac ${metrics.macMemPct}%` : ""}
                    </>
                  )}
                </>
              )}
            </span>
          </div>
        </div>

        <div className="header-actions">
          <button
            type="button"
            className={`gpill icon-only header-btn live-btn ${skydiveActive ? `is-live mode-${skydiveMode}` : ""} ${skydiveActive && skydiveMuted ? "is-muted" : ""}`}
            onClick={() => {
              setQuickModelOpen(false);
              toggleSkydiveLive();
            }}
            aria-pressed={skydiveActive}
            aria-label="Toggle Live Co-Pilot (⌃⌥D)"
            title={
              skydiveActive
                ? `Live Co-Pilot (${skydiveModeLabel}) — Click to Stop (⌃⌥D)`
                : "Toggle Live Co-Pilot (⌃⌥D)"
            }
          >
            <LivePulseIcon active={skydiveActive} muted={skydiveMuted} mode={skydiveMode} size={15} />
          </button>

          <button
            type="button"
            className={`gpill icon-only header-btn ${settings.autoSpeak ? "voice-on" : "quiet-trigger"} ${speaking ? "is-speaking" : ""}`}
            onClick={() => {
              const next = !settings.autoSpeak;
              updateSettings({
                autoSpeak: next,
                ...(next ? {} : { agentVoiceCues: false }),
              });
              if (!next) postHost({ type: "stopSpeak" });
            }}
            aria-pressed={settings.autoSpeak}
            aria-label={settings.autoSpeak ? "Mute Voice Audio (⌃⌥S)" : "Unmute Voice Audio (⌃⌥S)"}
            title={settings.autoSpeak ? "Voice On — Click to Mute (⌃⌥S)" : "Voice Muted — Click to Unmute (⌃⌥S)"}
          >
            <DynamicVoiceIcon speaking={speaking} muted={!settings.autoSpeak} size={15} />
          </button>

          <button
            type="button"
            className="gpill icon-only header-btn"
            onClick={() => postHost({ type: "closeGlass" })}
            aria-label="Close Panel (Esc)"
            title="Close (Esc)"
          >
            <X size={14} strokeWidth={2} />
          </button>
        </div>
      </header>

      {/* Unified Cloud vs On-Device Brain Popover */}
      {quickModelOpen && (
        <div className="quick-tray">
          <div className="quick-tray-head">
            <div className="seg-mini cols-2 brain-source-seg" role="radiogroup" aria-label="Brain source">
              <button
                type="button"
                role="radio"
                aria-checked={!isOnDevice}
                className={!isOnDevice ? "active" : ""}
                onClick={() => setBrainSource("cloud")}
              >
                <BrainSourceIcon onDevice={false} size={11} />
                <span>Cloud LLM</span>
              </button>
              <button
                type="button"
                role="radio"
                aria-checked={isOnDevice}
                className={isOnDevice ? "active" : ""}
                onClick={() => setBrainSource("on-device")}
              >
                <BrainSourceIcon onDevice={true} size={11} />
                <span>On-Device</span>
              </button>
            </div>
            <button
              type="button"
              className="micro-btn"
              onClick={() => setQuickModelOpen(false)}
              aria-label="Close brain switcher"
              title="Close"
            >
              <X size={12} strokeWidth={2} />
            </button>
          </div>

          {!isOnDevice ? (
            <>
              <div className="quick-tray-subhead">
                <span className="well-meta">{providerShort[settings.provider]}</span>
                <div className="pill-wrap compact-gap">
                  {settings.fallbackProvider !== "none" && settings.fallbackProvider !== settings.provider && (
                    <button
                      type="button"
                      className="gpill xs"
                      onClick={swapPrimaryAndBackup}
                      title={`Swap with backup (${providerShort[settings.fallbackProvider]})`}
                    >
                      <ArrowLeftRight size={11} strokeWidth={1.85} />
                      <span>{providerShort[settings.fallbackProvider]}</span>
                    </button>
                  )}
                  <button
                    type="button"
                    className="micro-btn"
                    onClick={() => refreshModels(true)}
                    aria-label="Refresh models"
                    title="Refresh models"
                  >
                    <RefreshCw size={11} strokeWidth={1.85} />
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
            </>
          ) : (
            <div className="ondevice-tray-box">
              <div className="quick-tray-subhead">
                <span className="well-title">Apple On-Device Intelligence</span>
                <span className="well-meta">Private · Mac Native</span>
              </div>
              <div className="seg-mini cols-3">
                {SKYDIVE_MODES.map((m) => (
                  <button
                    key={m.id}
                    type="button"
                    className={skydiveMode === m.id ? "active" : ""}
                    onClick={() => selectSkydiveMode(m.id)}
                  >
                    <ModeMotionIcon mode={m.id} active={skydiveMode === m.id} size={11} />
                    <span>{m.label}</span>
                  </button>
                ))}
              </div>
            </div>
          )}

          <div className="seg-mini cols-3">
            {(
              [
                ["restricted", "Read Only"],
                ["ask", "Confirm"],
                ["full", "Full Auto"],
              ] as [HarnessPermissionMode, string][]
            ).map(([pm, label]) => (
              <button
                key={pm}
                type="button"
                className={settings.permissionMode === pm ? "active" : ""}
                onClick={() => updateSettings({ permissionMode: pm, agentMasterEnabled: pm !== "restricted" })}
                title="Autonomy Level"
              >
                {label}
              </button>
            ))}
          </div>
        </div>
      )}

      {/* Single Predictable 4-Tab Capsule Navigation */}
      <nav className="seg-dock">
        {(
          [
            ["chat", "Chat", MessageCircle, null],
            ["focus", study.active ? formatClock(study.active.remainingSec) : "Timer", Clock, null],
            ["tasks", "Tasks", ListTodo, activeTaskCount > 0 ? String(activeTaskCount) : null],
            ["studio", "Studio", SlidersHorizontal, null],
          ] as const
        ).map(([id, label, IconComp, badge]) => (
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
            <IconComp size={13} strokeWidth={1.85} />
            <span className="seg-label">{label}</span>
            {badge && <span className="seg-badge">{badge}</span>}
          </button>
        ))}
      </nav>

      {/* Active Ringing Alarm Banner */}
      {firedAlarm && (
        <div className="alarm-fired-banner">
          <div className="alarm-fired-info">
            <Clock size={14} strokeWidth={1.85} />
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

      {/* Compact Live Study Block Progress Bar */}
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
            title="Open Focus Timer"
          >
            <div className="study-ribbon-left">
              <Clock size={13} strokeWidth={1.85} />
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
                aria-label={study.active.paused ? "Resume timer" : "Pause timer"}
                title={study.active.paused ? "Resume block" : "Pause block"}
              >
                {study.active.paused ? <Play size={10} fill="currentColor" /> : <Pause size={10} fill="currentColor" />}
              </button>
            </div>
            <div className="study-ribbon-bar" aria-hidden="true">
              <div className="study-ribbon-fill" style={{ width: `${pct.toFixed(1)}%` }} />
            </div>
          </div>
        );
      })()}

      {/* TAB: TASK ACTIVITY PAD */}
      {tab === "tasks" && (
        <div className="body-scroll">
          <div className="well">
            <div className="well-head">
              <span className="well-title">Activity ({activeTaskCount} active)</span>
              <div className="pill-wrap compact-gap">
                {(busy || activeTaskCount > 0) && (
                  <button
                    type="button"
                    className="gpill xs danger-hover"
                    onClick={() => {
                      cancelBrain();
                      postHost({ type: "cancelBackgroundTask" });
                    }}
                    title="Stop all running tasks (⌃⌥X)"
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
                <span className="task-detail">Active focus block</span>
              </div>
            )}
            {tasks.length === 0 && !study.active ? (
              <span className="well-meta">
                Belum ada aktivitas berjalan. Semua perintah chat, aksi Mac, dan konektor akan tampil real-time di sini.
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
                        <span>
                          {item.source === "antigravity"
                            ? "Antigravity"
                            : item.source === "action"
                              ? "Mac Action"
                              : settings.companionName.trim() || "Visi"}
                        </span>
                        {item.status === "running" || item.status === "waiting" ? (
                          <button
                            type="button"
                            className="gpill xs danger-hover"
                            onClick={() => {
                              if (item.source === "antigravity") {
                                updateTask(item.id, { status: "cancelled", detail: "Dismissed", finishedAt: Date.now() });
                              } else {
                                cancelBrain();
                                postHost({ type: "cancelBackgroundTask" });
                              }
                            }}
                            title="Cancel task (⌃⌥X)"
                          >
                            Cancel
                          </button>
                        ) : (
                          <button
                            type="button"
                            className="micro-btn"
                            onClick={() => setTasks((prev) => prev.filter((x) => x.id !== item.id))}
                            aria-label="Remove activity item"
                            title="Remove"
                          >
                            <X size={11} strokeWidth={2} />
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

      {/* TAB 1: CHAT (Spacious Viewport — Single 36px Live Strip ONLY when Active!) */}
      {tab === "chat" && (
        <>
          {skydiveActive && (
            <div
              className={`live-strip mode-${skydiveMode} ${skydiveMuted ? "is-muted" : ""}`}
              role="status"
              aria-live="polite"
            >
              <div className="live-mode-pills" role="radiogroup" aria-label="Live Co-Pilot mode">
                {SKYDIVE_MODES.map((m) => {
                  const isActive = skydiveMode === m.id;
                  return (
                    <button
                      key={m.id}
                      type="button"
                      role="radio"
                      aria-checked={isActive}
                      aria-label={`${m.label} mode — ${m.short}`}
                      title={`${m.label}: ${m.desc}`}
                      className={`live-mode-pill mode-${m.id} ${isActive ? "active" : ""}`}
                      onClick={() => selectSkydiveMode(m.id)}
                    >
                      <ModeMotionIcon mode={m.id} active={isActive} size={12} />
                      {isActive && <span className="live-mode-label">{m.label}</span>}
                    </button>
                  );
                })}
              </div>
              <span className="live-strip-text" title={skydiveLiveText || undefined}>
                {skydiveMuted ? "Mic paused" : skydiveLiveText || "Listening..."}
              </span>
              <div className="live-strip-actions">
                <button
                  type="button"
                  className={`live-icon-btn ${skydiveMuted ? "is-muted" : ""}`}
                  onClick={toggleSkydiveMute}
                  aria-label={skydiveMuted ? "Resume live microphone" : "Pause live microphone"}
                  title={skydiveMuted ? "Resume mic" : "Pause mic"}
                >
                  {skydiveMuted ? <MicOff size={12} strokeWidth={1.9} /> : <Mic size={12} strokeWidth={1.9} />}
                </button>
                <button
                  type="button"
                  className="live-icon-btn is-stop"
                  onClick={() => toggleSkydiveLive(false)}
                  aria-label="Stop Live Co-Pilot (⌃⌥D)"
                  title="Stop Live Co-Pilot (⌃⌥D)"
                >
                  <Square size={10} fill="currentColor" strokeWidth={0} />
                </button>
              </div>
            </div>
          )}

          {saveFailed && (
            <div className="save-warn-bar" role="alert">
              Penyimpanan penuh. Chat belum tersimpan.
            </div>
          )}

          <div className="chat-viewport">
            {hasUserMessages && (
              <button
                type="button"
                className="chat-float-new"
                onClick={startNewChatPage}
                aria-label="New Chat"
                title="New Chat"
              >
                <MessageSquarePlus size={14} strokeWidth={1.8} />
              </button>
            )}

            <div className="chat-scroll" ref={listRef}>
              {messages.map((m) => (
                <div key={m.id} className={`msg-row ${m.role}`}>
                  {m.localOnly ? (
                    <div className={`msg ${m.role} pilot-text`}>{m.text}</div>
                  ) : (
                    <RichChatBubble text={m.text} role={m.role} withScreen={m.withScreen} />
                  )}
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
                      <ExternalLink size={11} strokeWidth={1.9} />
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
                  {settings.showDiagnostics &&
                    (m.localOnly || m.expression || typeof m.latencyMs === "number" || m.usedBackup) && (
                      <div className="msg-tag">
                        {[
                          m.localOnly ? (m.ephemeral ? "On-Device · Session" : "On-Device") : null,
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

              {!hasUserMessages && !busy && (
                <div className="welcome-chips" aria-label="Quick actions">
                  <button
                    type="button"
                    className="welcome-chip"
                    onClick={() => void submitPrompt("/brief")}
                  >
                    <BrandIcon name="calendar" size={14} />
                    <span>Daily Brief</span>
                  </button>
                  <button
                    type="button"
                    className="welcome-chip"
                    onClick={() => void submitPrompt("my github")}
                  >
                    <BrandIcon name="github" size={14} preferNative={false} />
                    <span>My GitHub</span>
                  </button>
                  <button
                    type="button"
                    className="welcome-chip"
                    onClick={() => {
                      if (liveContext?.tabUrl) {
                        void submitPrompt("/clip");
                      } else {
                        setInput("/notion ");
                        inputRef.current?.focus();
                      }
                    }}
                  >
                    <BrandIcon name="notion" size={14} />
                    <span>{liveContext?.tabUrl ? "Clip Tab → Notion" : "Note to Notion"}</span>
                  </button>
                </div>
              )}

              {busy && pilotApproval && (
                <div className="approval-card pilot-approval" role="alert">
                  <strong>Konfirmasi tindakan</strong>
                  <div className="approval-detail">{thinkingStage}</div>
                  <div className="pill-wrap compact-gap">
                    <button
                      type="button"
                      className="gpill sm emerald"
                      onClick={() => {
                        postHost({ type: "pilotDecision", token: pilotApproval, approved: true });
                        setPilotApproval(null);
                        setThinkingStage("Running...");
                      }}
                    >
                      Lanjutkan
                    </button>
                    <button type="button" className="gpill sm" onClick={cancelBrain}>
                      Batalkan
                    </button>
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

          {!listening && liveContext && (liveContext.suggestions?.length ?? 0) > 0 && !input.startsWith("/") && (
            <div className="ambient-ctx-bar" aria-label="Active desktop context">
              <button
                type="button"
                className="ambient-ctx-pill"
                onClick={() => void refreshLiveContext()}
                title={`Active context: ${liveContext.label || liveContext.appName || "Desktop"} (click to refresh)`}
              >
                <span className="ambient-ctx-dot" aria-hidden="true" />
                <span className="ambient-ctx-label">{liveContext.label || liveContext.appName || "Desktop"}</span>
              </button>
              <div className="ambient-ctx-actions">
                {(liveContext.suggestions ?? []).slice(0, 2).map((sg) => (
                  <button
                    key={sg.id}
                    type="button"
                    className="ambient-act-chip"
                    disabled={busy}
                    onClick={() => void submitPrompt(sg.prompt)}
                  >
                    {sg.icon === "book" ? (
                      <BookOpen size={10} strokeWidth={2} />
                    ) : sg.icon === "github" ? (
                      <GitBranch size={10} strokeWidth={2} />
                    ) : sg.icon === "code" ? (
                      <Code2 size={10} strokeWidth={2} />
                    ) : sg.icon === "calendar" ? (
                      <Calendar size={10} strokeWidth={2} />
                    ) : (
                      <Sparkles size={10} strokeWidth={2} />
                    )}
                    <span>{sg.label}</span>
                  </button>
                ))}
              </div>
            </div>
          )}

          {input.startsWith("/") && !input.includes(" ") && (() => {
            const q = input.toLowerCase();
            const matches = SLASH_COMMANDS.filter(
              (c) => c.cmd.toLowerCase().startsWith(q) || c.label.toLowerCase().includes(q.slice(1)),
            ).slice(0, 6);
            if (matches.length === 0) return null;
            const activeIdx = Math.min(slashIndex, matches.length - 1);
            return (
              <div className="slash-palette" role="listbox" aria-label="Quick commands">
                {matches.map((item, idx) => (
                  <button
                    key={item.cmd}
                    type="button"
                    role="option"
                    aria-selected={idx === activeIdx}
                    className={`slash-item ${idx === activeIdx ? "active" : ""}`}
                    onMouseEnter={() => setSlashIndex(idx)}
                    onClick={() => {
                      if (item.needsArg) {
                        setInput(item.cmd);
                        inputRef.current?.focus();
                      } else {
                        setInput("");
                        void submitPrompt(item.cmd.trim());
                      }
                    }}
                  >
                    <span className="slash-cmd">{item.cmd.trim()}</span>
                    <span className="slash-hint">{item.hint}</span>
                  </button>
                ))}
              </div>
            );
          })()}

          <form
            className={`composer ${listening ? "is-listening" : ""}`}
            onSubmit={(e) => {
              e.preventDefault();
              void submitPrompt();
            }}
          >
            <button
              type="button"
              style={isOnDevice ? { display: "none" } : undefined}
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
              aria-label="Attach screenshot"
              title="Attach screen"
            >
              <Camera size={15} strokeWidth={1.75} />
            </button>
            <button
              type="button"
              disabled={busy && isOnDevice}
              className={`gpill icon-only ${listening ? "recording" : ""}`}
              onClick={() => {
                if (listening) postHost({ type: "stopListen" });
                else {
                  if (speaking) postHost({ type: "stopSpeak" });
                  postHost({
                    type: "startListen",
                    locale: settings.sttLocale,
                    sttEngine: resolveEffectiveSttEngine(settings.sttEngine),
                  });
                }
              }}
              aria-label={listening ? "Stop and send voice" : "Start voice command"}
              title={
                listening
                  ? `Send voice (${formatHotkeyLabel(settings.voiceHotkey)})`
                  : `Voice command (${formatHotkeyLabel(settings.voiceHotkey)})`
              }
            >
              <Mic size={15} strokeWidth={1.75} />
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
                const nowMs = Date.now();
                if (e.target.value.length > 0) {
                  if (nowMs - typingSignalRef.current > 650) {
                    typingSignalRef.current = nowMs;
                    sendVisi({
                      chatTyping: true,
                      ...(pet.activity === "idle" ? { activity: "listening" } : {}),
                    });
                  }
                } else {
                  sendVisi({
                    chatTyping: false,
                    ...(pet.activity === "listening" ? { activity: "idle" } : {}),
                  });
                }
              }}
              onKeyDown={(e) => {
                if (input.startsWith("/") && !input.includes(" ")) {
                  const q = input.toLowerCase();
                  const matches = SLASH_COMMANDS.filter(
                    (c) => c.cmd.toLowerCase().startsWith(q) || c.label.toLowerCase().includes(q.slice(1)),
                  ).slice(0, 6);
                  if (matches.length > 0) {
                    if (e.key === "ArrowDown") {
                      e.preventDefault();
                      setSlashIndex((i) => (i + 1) % matches.length);
                      return;
                    }
                    if (e.key === "ArrowUp") {
                      e.preventDefault();
                      setSlashIndex((i) => (i - 1 + matches.length) % matches.length);
                      return;
                    }
                    if (e.key === "Tab" || (e.key === "Enter" && !e.shiftKey)) {
                      e.preventDefault();
                      const chosen = matches[Math.min(slashIndex, matches.length - 1)];
                      if (chosen.needsArg) {
                        setInput(chosen.cmd);
                        setSlashIndex(0);
                      } else {
                        setInput("");
                        setSlashIndex(0);
                        void submitPrompt(chosen.cmd.trim());
                      }
                      return;
                    }
                    if (e.key === "Escape") {
                      e.preventDefault();
                      setInput("");
                      setSlashIndex(0);
                      return;
                    }
                  }
                }
                if (e.key === "Enter" && !e.shiftKey) {
                  e.preventDefault();
                  void submitPrompt();
                  if (inputRef.current) inputRef.current.style.height = "36px";
                }
              }}
              placeholder={
                listening
                  ? "Speak freely..."
                  : skydiveActive
                    ? "Speak or type a live command..."
                    : isOnDevice
                      ? "Ask or control your Mac..."
                      : includeScreen
                        ? "Ask about your screen..."
                        : `Ask ${settings.companionName.trim() || "Visi"} or type / for commands...`
              }
            />
            {busy ? (
              <button
                type="button"
                className="gpill icon-only recording"
                onClick={cancelBrain}
                aria-label="Cancel response"
                title="Cancel (Esc)"
              >
                <Square size={12} fill="currentColor" strokeWidth={0} />
              </button>
            ) : speaking ? (
              <button
                type="button"
                className="gpill icon-only"
                onClick={() => postHost({ type: "stopSpeak" })}
                aria-label="Stop speaking"
                title="Stop voice (Esc)"
              >
                <VolumeX size={14} strokeWidth={1.85} />
              </button>
            ) : (
              <button
                type="submit"
                className="gpill icon-only emerald"
                disabled={!input.trim()}
                aria-label="Send message"
                title="Send (Enter)"
              >
                <ArrowUp size={15} strokeWidth={2.1} />
              </button>
            )}
          </form>
        </>
      )}

      {/* TAB 2: FOCUS STUDIO */}
      {tab === "focus" && <FocusStudio snapshot={study} />}

      {/* TAB 4: STUDIO (4 Crisp Sub-Tabs: Brain · Connectors · Voice · Visi + compact ? Script Guide) */}
      {tab === "studio" && (
        <div className="body-scroll">
          <div className="studio-nav-row">
            <div className="seg-mini cols-4">
              {(
                [
                  ["ai", "Brain"],
                  ["connectors", "Connectors"],
                  ["voice", "Voice"],
                  ["visi", "Visi"],
                ] as [Exclude<StudioSub, "system">, string][]
              ).map(([sub, label]) => (
                <button
                  key={sub}
                  type="button"
                  className={!scriptGuideOpen && activeStudioSub === sub ? "active" : ""}
                  onClick={() => {
                    setScriptGuideOpen(false);
                    setStudioSub(sub);
                    if (sub === "connectors") void refreshConnectors();
                    if (sub === "visi") {
                      refreshPermissions();
                      refreshUsage();
                    }
                  }}
                >
                  {label}
                </button>
              ))}
            </div>
            <button
              type="button"
              className={`studio-help-btn ${scriptGuideOpen ? "active" : ""}`}
              onClick={() => setScriptGuideOpen((v) => !v)}
              aria-pressed={scriptGuideOpen}
              aria-label="Quick Scripts & Commands Guide"
              title="Quick Scripts & Commands (?)"
            >
              <HelpCircle size={14} strokeWidth={1.9} />
            </button>
          </div>

          {scriptGuideOpen && (() => {
            const runGuideCmd = (cmd: string, fillOnly = false) => {
              setScriptGuideOpen(false);
              setTab("chat");
              if (fillOnly) {
                setInput(cmd);
                window.setTimeout(() => inputRef.current?.focus(), 60);
              } else {
                void submitPrompt(cmd);
              }
            };
            const groups: {
              title: string;
              badge: string;
              items: { label: string; cmd: string; fill?: boolean }[];
            }[] = [
              {
                title: "Window & Multi-Monitor",
                badge: "<15ms",
                items: [
                  { label: "Bawa Spotify ke layar utama", cmd: "bawa spotify ke layar utama" },
                  { label: "Taruh Notion kiri", cmd: "taruh notion kiri" },
                  { label: "Bawa Chrome ke monitor 2", cmd: "bawa chrome ke monitor 2" },
                  { label: "Rapikan layar (split 2 app)", cmd: "rapikan layar" },
                  { label: "Bawa semua ke sini", cmd: "bawa semua ke sini" },
                ],
              },
              {
                title: "Scenes & Chain Scripts",
                badge: "<35ms",
                items: [
                  { label: "Mode coding", cmd: "mode coding" },
                  { label: "Mode belajar", cmd: "mode belajar" },
                  { label: "Mode santai", cmd: "mode santai" },
                  { label: "Visi joget / vibe", cmd: "visi joget" },
                  { label: "Buka Spotify lalu bawa ke layar utama", cmd: "buka spotify lalu bawa ke layar utama" },
                  { label: "Taruh Notion kiri lalu Chrome kanan", cmd: "taruh notion kiri lalu chrome kanan" },
                ],
              },
              {
                title: "Daily & Notion (/)",
                badge: "Fast",
                items: [
                  { label: "/brief · Agenda + GitHub", cmd: "/brief" },
                  { label: "/perf · Mac Performance", cmd: "/perf" },
                  { label: "/notion · Catat cepat", cmd: "/notion ", fill: true },
                  { label: "/clip · Tab aktif → Notion", cmd: "/clip" },
                  { label: "/clipnote · Clipboard → Notion", cmd: "/clipnote" },
                  { label: "/yt · Cari YouTube", cmd: "/yt ", fill: true },
                  { label: "/g · Cari Google", cmd: "/g ", fill: true },
                  { label: "/gh · Kartu GitHub", cmd: "/gh" },
                  { label: "/map · Pin Peta", cmd: "/map ", fill: true },
                ],
              },
              {
                title: "GPT Partner & MCP",
                badge: "Multi-Agent",
                items: [
                  { label: "/gpt · Tanya GPT (bawa konteks)", cmd: "/gpt ", fill: true },
                  { label: "/duet · Visi + GPT Second Opinion", cmd: "/duet ", fill: true },
                  { label: "/chatgpt · Handoff ChatGPT / Dots", cmd: "/chatgpt ", fill: true },
                  { label: "/docs · Docs library terbaru", cmd: "/docs ", fill: true },
                  { label: "/mcp · Jalankan MCP apa pun", cmd: "/mcp ", fill: true },
                ],
              },
            ];
            return (
              <section className="well script-guide-card">
                <div className="well-head">
                  <span className="well-title">Quick Scripts</span>
                  <span className="well-meta">Click any pill to run</span>
                </div>
                <div className="script-guide-groups">
                  {groups.map((grp) => (
                    <div key={grp.title} className="script-guide-group">
                      <div className="script-guide-head">
                        <strong>{grp.title}</strong>
                        <span>{grp.badge}</span>
                      </div>
                      <div className="pill-wrap compact-gap">
                        {grp.items.map((it) => (
                          <button
                            key={it.label}
                            type="button"
                            className="gpill xs"
                            onClick={() => runGuideCmd(it.cmd, Boolean(it.fill))}
                            title={it.fill ? `Fill "${it.cmd}" in Chat` : `Run "${it.cmd}"`}
                          >
                            {it.label}
                          </button>
                        ))}
                      </div>
                    </div>
                  ))}
                </div>
                <span className="conn-hint">Tip: Sambungkan aksi apa pun dengan kata "lalu" atau "terus" — jalan native tanpa LLM.</span>
              </section>
            );
          })()}

          {/* STUDIO -> BRAIN (Obvious: Brain Switch, Model, Live Mode, Autonomy · Important: Backup & Accounts) */}
          {!scriptGuideOpen && activeStudioSub === "ai" && (() => {
            const provKey = PROVIDER_LINKS[settings.provider].switchKey;
            const accList = provKey ? (savedAccounts[provKey] ?? []) : [];
            return (
              <>
                {/* OBVIOUS: Unified Cloud vs On-Device Brain Card */}
                <section className="well">
                  <div className="well-head">
                    <span className="well-title">Brain</span>
                    <span className="well-meta">
                      {isOnDevice ? "Private on Mac" : headerBadge}
                    </span>
                  </div>

                  <div className="seg-mini cols-2 brain-source-seg" role="radiogroup" aria-label="Brain source">
                    <button
                      type="button"
                      role="radio"
                      aria-checked={!isOnDevice}
                      className={!isOnDevice ? "active" : ""}
                      onClick={() => setBrainSource("cloud")}
                    >
                      <BrainSourceIcon onDevice={false} size={12} />
                      <span>Cloud LLM</span>
                    </button>
                    <button
                      type="button"
                      role="radio"
                      aria-checked={isOnDevice}
                      className={isOnDevice ? "active" : ""}
                      onClick={() => setBrainSource("on-device")}
                    >
                      <BrainSourceIcon onDevice={true} size={12} />
                      <span>On-Device</span>
                    </button>
                  </div>

                  {!isOnDevice ? (
                    <>
                      <div className="field">
                        <label>Provider</label>
                        <select
                          value={settings.provider}
                          onChange={(e) => {
                            const p = e.target.value as Provider;
                            updateSettings({ provider: p, model: DEFAULT_MODELS[p] });
                          }}
                        >
                          <optgroup label="Account Login">
                            <option value="antigravity-cli">
                              Antigravity{sysInfo.clis.antigravity ? " (Connected)" : ""}
                            </option>
                            <option value="codex-cli">
                              ChatGPT / Codex{sysInfo.clis.codex ? " (Connected)" : ""}
                            </option>
                            <option value="gemini-cli">
                              Google Gemini{sysInfo.clis.gemini ? " (Connected)" : ""}
                            </option>
                            <option value="claude-cli">
                              Claude{sysInfo.clis.claude ? " (Connected)" : ""}
                            </option>
                          </optgroup>
                          <optgroup label="Direct API">
                            <option value="openai">OpenAI API</option>
                            <option value="gemini">Gemini API</option>
                            <option value="anthropic">Anthropic API</option>
                          </optgroup>
                          <optgroup label="Local Servers">
                            <option value="mlx-local">
                              Apple Silicon MLX{sysInfo.mlxInstalled ? " (Ready)" : ""}
                            </option>
                            <option value="ollama">Ollama Local</option>
                          </optgroup>
                        </select>
                      </div>

                      {settings.provider !== "local" && (
                        <div className="field">
                          <div className="well-head">
                            <label>
                              {settings.provider === "antigravity-cli" || settings.provider === "codex-cli"
                                ? "Model & Effort"
                                : "Model"}
                            </label>
                            <div className="inline-meta-actions">
                              <span className="well-meta">
                                {settings.provider === "antigravity-cli"
                                  ? sysInfo.agyAccount || (sysInfo.agyWarm ? "Ready" : "Standby")
                                  : headerBadge}
                              </span>
                              {(settings.provider === "antigravity-cli" || settings.provider === "codex-cli") && (
                                <button
                                  type="button"
                                  className="micro-btn"
                                  onClick={() => refreshModels(true)}
                                  aria-label="Refresh models"
                                  title="Refresh available models"
                                >
                                  <RefreshCw size={11} strokeWidth={1.85} />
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
                    </>
                  ) : (
                    <div className="ondevice-card-info">
                      <span className="well-meta">
                        Runs privately on your Mac using Apple Intelligence and Accessibility vision. Switch compute tier anytime in Visi → Developer.
                      </span>
                    </div>
                  )}
                </section>

                {/* OBVIOUS: Live Co-Pilot Mode Visual Cards */}
                <section className="well">
                  <div className="well-head">
                    <span className="well-title">Live Co-Pilot Mode</span>
                    <span className="well-meta">{skydiveActive ? "Active" : "⌃⌥D"}</span>
                  </div>
                  <div className="mode-card-grid" role="radiogroup" aria-label="Live Co-Pilot mode">
                    {SKYDIVE_MODES.map((m) => {
                      const active = skydiveMode === m.id;
                      return (
                        <button
                          key={m.id}
                          type="button"
                          role="radio"
                          aria-checked={active}
                          className={`mode-visual-card mode-${m.id} ${active ? "active" : ""}`}
                          onClick={() => selectSkydiveMode(m.id)}
                          title={m.desc}
                        >
                          <ModeMotionIcon mode={m.id} active={active} size={15} />
                          <strong>{m.label}</strong>
                          <span>{m.short}</span>
                        </button>
                      );
                    })}
                  </div>
                  <button
                    type="button"
                    className={`gpill sm ${skydiveActive ? "recording" : "emerald"}`}
                    style={{ width: "100%", height: 34 }}
                    onClick={() => toggleSkydiveLive()}
                  >
                    <LivePulseIcon active={skydiveActive} muted={skydiveMuted} mode={skydiveMode} size={14} />
                    <span>
                      {skydiveActive ? `Stop Live Co-Pilot (${skydiveModeLabel})` : "Start Live Co-Pilot (⌃⌥D)"}
                    </span>
                  </button>
                </section>

                {/* OBVIOUS: Autonomy Level & Context Role */}
                <section className="well">
                  <div className="well-head">
                    <span className="well-title">Autonomy Level</span>
                    <span className="well-meta">{ROLE_META[activeRole].label}</span>
                  </div>
                  <div className="seg-mini cols-3">
                    {(
                      [
                        ["restricted", "Read Only"],
                        ["ask", "Confirm Risky"],
                        ["full", "Full Auto"],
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
                      ? "Executes apps, Calendar, Notion, WhatsApp, Safari, and MCP actions directly."
                      : settings.permissionMode === "restricted"
                        ? "Chat only. Blocks all desktop, browser, and connector actions."
                        : "Shows an approval card before running actions on your Mac."}
                  </span>
                  <div className="field">
                    <label>Assistant Role</label>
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
                </section>

                {/* IMPORTANT (Collapsible): Backup AI & Saved Accounts */}
                {renderAccordion(
                  "ai.accounts",
                  "Backup AI & Saved Accounts",
                  settings.fallbackProvider === "none" ? "Off" : providerShort[settings.fallbackProvider],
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
                        <option value="antigravity-cli">Antigravity</option>
                        <option value="codex-cli">ChatGPT / Codex</option>
                        <option value="gemini-cli">Google Gemini</option>
                        <option value="claude-cli">Claude</option>
                        <option value="mlx-local">M5 MLX Local</option>
                        <option value="openai">OpenAI API</option>
                        <option value="gemini">Gemini API</option>
                        <option value="anthropic">Anthropic API</option>
                        <option value="ollama">Ollama Local</option>
                        <option value="local">Offline Companion</option>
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
                                    title="Copy email and switch account"
                                  >
                                    {acc}
                                  </button>
                                  {!isCurrent && (
                                    <button
                                      type="button"
                                      className="acc-rm"
                                      onClick={() => handleRemoveAccount(provKey, acc)}
                                      aria-label={`Remove ${acc}`}
                                      title="Remove saved account"
                                    >
                                      <X size={11} strokeWidth={2} />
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
                            <ExternalLink size={11} strokeWidth={1.9} />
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
                      title="Swap Primary and Backup AI"
                    >
                      <ArrowLeftRight size={11} strokeWidth={1.85} />
                      <span>Swap</span>
                    </button>
                  ) : undefined,
                )}

                {settings.permissionMode !== "restricted" &&
                  renderAccordion(
                    "ai.scopes",
                    "Action Scopes",
                    settings.permissionMode === "full" ? "All Enabled" : "Custom",
                    false,
                    <>
                      <div className="toggle-row">
                        <span className="toggle-label">Apps, Windows &amp; Workflows</span>
                        <input
                          type="checkbox"
                          className="glass-switch"
                          checked={settings.permissionMode === "full" || settings.agentAllowApps}
                          disabled={settings.permissionMode === "full"}
                          onChange={(e) => updateSettings({ agentAllowApps: e.target.checked })}
                        />
                      </div>
                      <div className="toggle-row">
                        <span className="toggle-label">Browser Tabs &amp; Media</span>
                        <input
                          type="checkbox"
                          className="glass-switch"
                          checked={settings.permissionMode === "full" || settings.agentAllowBrowser}
                          disabled={settings.permissionMode === "full"}
                          onChange={(e) => updateSettings({ agentAllowBrowser: e.target.checked })}
                        />
                      </div>
                      <div className="toggle-row">
                        <span className="toggle-label">Antigravity MCP Bridge</span>
                        <input
                          type="checkbox"
                          className="glass-switch"
                          checked={settings.permissionMode === "full" || settings.agentAllowAntigravityMcp}
                          disabled={settings.permissionMode === "full"}
                          onChange={(e) => updateSettings({ agentAllowAntigravityMcp: e.target.checked })}
                        />
                      </div>
                      <div className="toggle-row">
                        <span className="toggle-label">External AI Delegation</span>
                        <input
                          type="checkbox"
                          className="glass-switch"
                          checked={settings.permissionMode === "full" || settings.agentAllowExternalAi}
                          disabled={settings.permissionMode === "full"}
                          onChange={(e) => updateSettings({ agentAllowExternalAi: e.target.checked })}
                        />
                      </div>
                    </>,
                  )}
              </>
            );
          })()}

          {/* STUDIO -> CONNECTORS (NEW Production Hub: Notion, Calendar, WhatsApp, Safari, Shortcuts, MCPs) */}
          {!scriptGuideOpen && activeStudioSub === "connectors" && (() => {
            const hasNotionMcp = discoveredMcps.some((m) => /notion/i.test(m.name));
            const notionConnected = Boolean(
              settings.notionApiKey.trim() ||
                (settings.notionPreferMcp && hasNotionMcp) ||
                settings.notionDefaultPageId.trim() ||
                hasNotionMcp,
            );
            const notionBadge = settings.notionPreferMcp || hasNotionMcp
              ? "MCP"
              : settings.notionApiKey.trim()
                ? "Direct API"
                : settings.notionDefaultPageId.trim()
                  ? "Page Linked"
                  : "Setup";
            const calConnected = Boolean(sysInfo.permissions?.calendar);
            const waEntries = Object.entries(settings.whatsappContacts);

            const toggleConn = (kind: ConnectorKind) => {
              setExpandedConn((prev) => (prev === kind ? null : kind));
            };

            return (
              <>
                {/* OBVIOUS: Connected Apps Apple-Style Card */}
                <section className="well conn-hub">
                  <div className="well-head">
                    <span className="well-title">Connected Apps</span>
                    <button
                      type="button"
                      className="micro-btn"
                      onClick={() => void refreshConnectors()}
                      disabled={mcpRefreshing}
                      aria-label="Refresh connected apps"
                      title="Refresh connector status"
                    >
                      <RefreshCw size={11} strokeWidth={1.9} className={mcpRefreshing ? "vp-spin" : ""} />
                    </button>
                  </div>

                  {/* 1. Notion */}
                  <div className={`conn-item ${expandedConn === "notion" ? "is-open" : ""}`}>
                    <button type="button" className="conn-row" onClick={() => toggleConn("notion")}>
                      <ConnectorGlyph
                        kind="notion"
                        connected={notionConnected}
                        statusTone={notionConnected ? "emerald" : "amber"}
                      />
                      <div className="conn-info">
                        <strong>Notion</strong>
                        <span>Quick notes &amp; web clipping</span>
                      </div>
                      <span className={`conn-badge ${notionConnected ? "is-on" : ""}`}>{notionBadge}</span>
                      <ChevronDown size={13} className={`conn-chev ${expandedConn === "notion" ? "open" : ""}`} />
                    </button>
                    {expandedConn === "notion" && (
                      <div className="conn-drawer">
                        <div className="field">
                          <label>Page or Database URL</label>
                          <input
                            type="text"
                            value={settings.notionDefaultPageId}
                            onChange={(e) =>
                              updateSettings({
                                notionDefaultPageId: e.target.value,
                                notionMemoryUrl: e.target.value,
                              })
                            }
                            placeholder="https://www.notion.so/..."
                          />
                        </div>
                        <div className="field">
                          <label>Integration Token (optional if MCP active)</label>
                          <input
                            type="password"
                            value={settings.notionApiKey}
                            onChange={(e) => updateSettings({ notionApiKey: e.target.value })}
                            placeholder="ntn_... or secret_..."
                          />
                        </div>
                        <div className="toggle-row">
                          <span className="toggle-label">Prefer MCP Bridge</span>
                          <input
                            type="checkbox"
                            className="glass-switch"
                            checked={settings.notionPreferMcp}
                            onChange={(e) => updateSettings({ notionPreferMcp: e.target.checked })}
                          />
                        </div>
                        <div className="pill-wrap compact-gap">
                          <button
                            type="button"
                            className="gpill xs emerald"
                            disabled={connBusy === "notion"}
                            onClick={() =>
                              void runConnectorTest(
                                "notion",
                                "notion_write",
                                {
                                  title: "VisiPet Connection Test",
                                  content: "Koneksi Notion aktif dari VisiPet.",
                                  ...(settings.notionDefaultPageId ? { url: settings.notionDefaultPageId } : {}),
                                },
                                "Test Notion connection",
                              )
                            }
                          >
                            {connBusy === "notion" ? "Sending..." : "Test Note"}
                          </button>
                          <button
                            type="button"
                            className="gpill xs"
                            onClick={() => postHost({ type: "openAgyPluginLogin" })}
                            title="Buka agy CLI di Terminal untuk login plugin Notion/Google (/plugin)"
                          >
                            <span>Sign in CLI</span>
                            <ExternalLink size={10} strokeWidth={1.9} />
                          </button>
                          {settings.notionDefaultPageId.trim() && (
                            <button
                              type="button"
                              className="gpill xs"
                              onClick={() =>
                                postHost({
                                  type: "openURL",
                                  url: settings.notionDefaultPageId.trim().startsWith("http")
                                    ? settings.notionDefaultPageId.trim()
                                    : "https://www.notion.so",
                                })
                              }
                            >
                              <span>Open</span>
                              <ExternalLink size={10} strokeWidth={1.9} />
                            </button>
                          )}
                        </div>
                        {connFeedback.notion && <span className="conn-feedback">{connFeedback.notion}</span>}
                        <span className="conn-hint">Voice: "Catat di Notion: ..."</span>
                      </div>
                    )}
                  </div>

                  {/* 2. Calendar */}
                  <div className={`conn-item ${expandedConn === "calendar" ? "is-open" : ""}`}>
                    <button type="button" className="conn-row" onClick={() => toggleConn("calendar")}>
                      <ConnectorGlyph
                        kind="calendar"
                        connected={calConnected}
                        statusTone={calConnected ? "emerald" : "amber"}
                      />
                      <div className="conn-info">
                        <strong>Calendar</strong>
                        <span>Native macOS EventKit</span>
                      </div>
                      <span className={`conn-badge ${calConnected ? "is-on" : ""}`}>
                        {calConnected ? "Connected" : "Access"}
                      </span>
                      <ChevronDown size={13} className={`conn-chev ${expandedConn === "calendar" ? "open" : ""}`} />
                    </button>
                    {expandedConn === "calendar" && (
                      <div className="conn-drawer">
                        <div className="field">
                          <label>Default Calendar</label>
                          {calendarNames.length > 0 ? (
                            <select
                              value={settings.defaultCalendarName}
                              onChange={(e) => updateSettings({ defaultCalendarName: e.target.value })}
                            >
                              <option value="">System Default</option>
                              {calendarNames.map((name) => (
                                <option key={name} value={name}>
                                  {name}
                                </option>
                              ))}
                            </select>
                          ) : (
                            <input
                              type="text"
                              value={settings.defaultCalendarName}
                              onChange={(e) => updateSettings({ defaultCalendarName: e.target.value })}
                              placeholder="System Default (or calendar name)"
                            />
                          )}
                        </div>
                        <div className="pill-wrap compact-gap">
                          <button
                            type="button"
                            className={`gpill xs ${calConnected ? "" : "active"}`}
                            onClick={() => {
                              invokeHost<{ ok?: boolean; authorized?: boolean; summary?: string; calendars?: string[] }>({
                                type: "getCalendarContext",
                                requestPermission: true,
                              }).then((res) => {
                                if (res && typeof res.summary === "string") setCalendarSummary(res.summary);
                                if (res && Array.isArray(res.calendars)) setCalendarNames(res.calendars);
                                if (res && typeof res.authorized === "boolean") {
                                  setSysInfo((prev) => ({
                                    ...prev,
                                    permissions: prev.permissions
                                      ? { ...prev.permissions, calendar: res.authorized }
                                      : prev.permissions,
                                  }));
                                  if (!res.authorized) {
                                    postHost({ type: "openSystemSettings", pane: "calendar" });
                                  }
                                }
                              });
                            }}
                          >
                            {calConnected ? "Sync" : "Connect"}
                          </button>
                          <button
                            type="button"
                            className="gpill xs emerald"
                            disabled={connBusy === "calendar"}
                            onClick={() =>
                              void runConnectorTest(
                                "calendar",
                                "calendar_list",
                                { days: "1" },
                                "Check today's schedule",
                              )
                            }
                          >
                            {connBusy === "calendar" ? "Checking..." : "Test Today"}
                          </button>
                        </div>
                        {(connFeedback.calendar || calendarSummary) && (
                          <span className="conn-feedback">{connFeedback.calendar || calendarSummary}</span>
                        )}
                        <span className="conn-hint">Voice: "Catat kalender besok jam 9 ..."</span>
                      </div>
                    )}
                  </div>

                  {/* 3. WhatsApp */}
                  <div className={`conn-item ${expandedConn === "whatsapp" ? "is-open" : ""}`}>
                    <button type="button" className="conn-row" onClick={() => toggleConn("whatsapp")}>
                      <ConnectorGlyph
                        kind="whatsapp"
                        connected={waEntries.length > 0}
                        statusTone={waEntries.length > 0 ? "emerald" : "muted"}
                      />
                      <div className="conn-info">
                        <strong>WhatsApp</strong>
                        <span>Quick contacts &amp; messaging</span>
                      </div>
                      <span className={`conn-badge ${waEntries.length > 0 ? "is-on" : ""}`}>
                        {waEntries.length > 0 ? `${waEntries.length} saved` : "Ready"}
                      </span>
                      <ChevronDown size={13} className={`conn-chev ${expandedConn === "whatsapp" ? "open" : ""}`} />
                    </button>
                    {expandedConn === "whatsapp" && (
                      <div className="conn-drawer">
                        {waEntries.length > 0 && (
                          <div className="pill-wrap compact-gap">
                            {waEntries.map(([name, phone]) => (
                              <span key={name} className="saved-acc-chip">
                                <button
                                  type="button"
                                  className="gpill xs"
                                  onClick={() =>
                                    void runConnectorTest(
                                      "whatsapp",
                                      "whatsapp_open",
                                      { contact: name },
                                      `Open WhatsApp chat with ${name}`,
                                    )
                                  }
                                  title={`${name} (${phone}) — Click to open chat`}
                                >
                                  {name} · {phone.slice(-4)}
                                </button>
                                <button
                                  type="button"
                                  className="acc-rm"
                                  onClick={() => handleRemoveWhatsappContact(name)}
                                  aria-label={`Remove ${name}`}
                                  title="Remove contact"
                                >
                                  <X size={11} strokeWidth={2} />
                                </button>
                              </span>
                            ))}
                          </div>
                        )}
                        <div className="wa-add-grid">
                          <input
                            type="text"
                            className="focus-input"
                            value={waNameInput}
                            onChange={(e) => setWaNameInput(e.target.value)}
                            placeholder="Name"
                          />
                          <input
                            type="text"
                            className="focus-input"
                            value={waPhoneInput}
                            onChange={(e) => setWaPhoneInput(e.target.value)}
                            placeholder="628..."
                            onKeyDown={(e) => {
                              if (e.key === "Enter") {
                                e.preventDefault();
                                handleAddWhatsappContact();
                              }
                            }}
                          />
                          <button
                            type="button"
                            className="gpill xs active"
                            onClick={handleAddWhatsappContact}
                            disabled={!waNameInput.trim() || !waPhoneInput.trim()}
                          >
                            <Plus size={11} strokeWidth={2.2} />
                          </button>
                        </div>
                        {connFeedback.whatsapp && <span className="conn-feedback">{connFeedback.whatsapp}</span>}
                        <span className="conn-hint">Voice: "Kirim WA ke [Nama]: ..."</span>
                      </div>
                    )}
                  </div>

                  {/* 4. Safari & Browser */}
                  <div className={`conn-item ${expandedConn === "safari" ? "is-open" : ""}`}>
                    <button type="button" className="conn-row" onClick={() => toggleConn("safari")}>
                      <ConnectorGlyph kind="safari" connected={true} statusTone="emerald" />
                      <div className="conn-info">
                        <strong>Browser Clipper</strong>
                        <span>Safari · Chrome · Arc → Notion</span>
                      </div>
                      <span className="conn-badge is-on">Ready</span>
                      <ChevronDown size={13} className={`conn-chev ${expandedConn === "safari" ? "open" : ""}`} />
                    </button>
                    {expandedConn === "safari" && (
                      <div className="conn-drawer">
                        <div className="pill-wrap compact-gap">
                          <button
                            type="button"
                            className="gpill xs"
                            disabled={connBusy === "safari"}
                            onClick={() =>
                              void runConnectorTest(
                                "safari",
                                "browser_control",
                                { action: "copy_link", browser: "Safari" },
                                "Copy active Safari link",
                              )
                            }
                          >
                            <Copy size={11} strokeWidth={1.85} />
                            <span>Copy Link</span>
                          </button>
                          <button
                            type="button"
                            className="gpill xs emerald"
                            disabled={connBusy === "safari"}
                            onClick={() =>
                              void runConnectorTest(
                                "safari",
                                "browser_control",
                                { action: "clip_to_notion", browser: "Safari" },
                                "Clip active Safari tab to Notion",
                              )
                            }
                          >
                            <BookOpen size={11} strokeWidth={1.85} />
                            <span>Clip Tab to Notion</span>
                          </button>
                        </div>
                        {connFeedback.safari && <span className="conn-feedback">{connFeedback.safari}</span>}
                        <span className="conn-hint">Voice: "Simpan tab ini ke Notion"</span>
                      </div>
                    )}
                  </div>

                  {/* 5. GPT Partner (Codex CLI + ChatGPT / Dots Handoff) */}
                  <div className={`conn-item ${expandedConn === "gpt" ? "is-open" : ""}`}>
                    <button type="button" className="conn-row" onClick={() => toggleConn("gpt")}>
                      <ConnectorGlyph
                        kind="gpt"
                        connected={Boolean(sysInfo.clis.codex)}
                        statusTone={sysInfo.clis.codex ? "emerald" : "amber"}
                      />
                      <div className="conn-info">
                        <strong>GPT Partner</strong>
                        <span>Codex · Second Opinion · ChatGPT / Dots</span>
                      </div>
                      <span className={`conn-badge ${sysInfo.clis.codex ? "is-on" : ""}`}>
                        {sysInfo.clis.codex ? "Connected" : "Web Only"}
                      </span>
                      <ChevronDown size={13} className={`conn-chev ${expandedConn === "gpt" ? "open" : ""}`} />
                    </button>
                    {expandedConn === "gpt" && (
                      <div className="conn-drawer">
                        <div className="pill-wrap compact-gap">
                          <button
                            type="button"
                            className="gpill xs emerald"
                            disabled={connBusy === "gpt"}
                            onClick={() =>
                              void runConnectorTest(
                                "gpt",
                                "gpt_ask",
                                { task: "Say hello briefly in 1 short sentence confirming Visi + GPT Partner link is ready." },
                                "Test GPT Partner",
                              )
                            }
                          >
                            {connBusy === "gpt" ? "Testing..." : "Test GPT"}
                          </button>
                          <button
                            type="button"
                            className="gpill xs"
                            onClick={() => postHost({ type: "openURL", url: "https://chatgpt.com/" })}
                          >
                            <span>Open ChatGPT</span>
                            <ExternalLink size={10} strokeWidth={1.9} />
                          </button>
                        </div>
                        {connFeedback.gpt && <span className="conn-feedback">{connFeedback.gpt}</span>}
                        <span className="conn-hint">Chat: /gpt … · /duet … · /chatgpt …</span>
                      </div>
                    )}
                  </div>
                </section>

                {/* IMPORTANT (Collapsible): Voice & Chat Shortcuts */}
                {renderAccordion(
                  "conn.shortcuts",
                  "Voice & Chat Shortcuts",
                  `${customShortcuts.filter((s) => s.enabled).length} active`,
                  false,
                  <>
                    <div className="field">
                      <label>Built-in Commands</label>
                      <div className="pill-wrap compact-gap">
                        {BUILTIN_VOICE_HINTS.map((h) => (
                          <span key={h.label} className="worker-chip" title={h.target}>
                            {h.label}
                          </span>
                        ))}
                      </div>
                    </div>

                    <div className="acc-divider" />

                    <div className="shortcut-list">
                      {customShortcuts.map((sc) => (
                        <div key={sc.id} className={`shortcut-row ${sc.enabled ? "" : "is-off"}`}>
                          <ConnectorGlyph kind="shortcut" connected={sc.enabled} size={13} />
                          <div className="shortcut-info">
                            <strong>{sc.trigger}</strong>
                            <span>
                              {SHORTCUT_TARGETS.find((t) => t.id === sc.target)?.label || sc.target}
                              {sc.template ? ` · ${sc.template}` : ""}
                            </span>
                          </div>
                          <input
                            type="checkbox"
                            className="glass-switch mini-switch"
                            checked={sc.enabled}
                            aria-label={`Toggle shortcut ${sc.trigger}`}
                            onChange={(e) =>
                              setCustomShortcuts((prev) =>
                                prev.map((x) => (x.id === sc.id ? { ...x, enabled: e.target.checked } : x)),
                              )
                            }
                          />
                          <button
                            type="button"
                            className="micro-btn danger-hover"
                            aria-label={`Delete shortcut ${sc.trigger}`}
                            onClick={() => setCustomShortcuts((prev) => prev.filter((x) => x.id !== sc.id))}
                          >
                            <Trash2 size={11} strokeWidth={1.85} />
                          </button>
                        </div>
                      ))}
                    </div>

                    <div className="shortcut-builder">
                      <div className="grid-2">
                        <div className="field">
                          <label>Trigger Phrase</label>
                          <input
                            type="text"
                            value={scTriggerInput}
                            onChange={(e) => setScTriggerInput(e.target.value)}
                            placeholder="e.g. log ide"
                          />
                        </div>
                        <div className="field">
                          <label>Action</label>
                          <select
                            value={scTargetInput}
                            onChange={(e) => {
                              const nextT = e.target.value as ShortcutTarget;
                              setScTargetInput(nextT);
                              const preset = SHORTCUT_TARGETS.find((x) => x.id === nextT);
                              if (preset) setScTemplateInput(nextT === "safari_clip_notion" ? "" : preset.placeholder);
                            }}
                          >
                            {SHORTCUT_TARGETS.map((t) => (
                              <option key={t.id} value={t.id}>
                                {t.label}
                              </option>
                            ))}
                          </select>
                        </div>
                      </div>
                      <div className="alarm-add-row">
                        <input
                          type="text"
                          className="focus-input"
                          value={scTemplateInput}
                          onChange={(e) => setScTemplateInput(e.target.value)}
                          placeholder="Template (use {arg})"
                          onKeyDown={(e) => {
                            if (e.key === "Enter") {
                              e.preventDefault();
                              handleAddCustomShortcut();
                            }
                          }}
                        />
                        <button
                          type="button"
                          className="gpill xs emerald"
                          disabled={!scTriggerInput.trim()}
                          onClick={handleAddCustomShortcut}
                        >
                          <Zap size={11} strokeWidth={2} />
                          <span>Add</span>
                        </button>
                      </div>
                    </div>
                  </>,
                )}

                {/* OBVIOUS / IMPORTANT: Universal MCP Hub (Auto-Synced + 1-Click Presets + JSON Import) */}
                {renderAccordion(
                  "conn.mcps",
                  "MCP Hub",
                  discoveredMcps.length > 0 ? `${discoveredMcps.length} connected` : "1-Click Connect",
                  true,
                  <>
                    {discoveredMcps.length > 0 ? (
                      <div className="mcp-list">
                        {discoveredMcps.map((m) => {
                          const ok = m.enabled !== false && /ok|ready|connected|active|enabled|installed/i.test(m.status);
                          return (
                            <div key={`${m.name}-${m.source || m.type}`} className="mcp-row">
                              <ConnectorGlyph kind="mcp" brandName={m.name} connected={ok} statusTone={ok ? "emerald" : "amber"} size={18} />
                              <div className="shortcut-info">
                                <strong>{m.name}</strong>
                                <span>
                                  {m.source || m.type}
                                  {typeof m.toolCount === "number" && m.toolCount > 0 ? ` · ${m.toolCount} tools` : ""}
                                </span>
                              </div>
                              <button
                                type="button"
                                className="gpill xs"
                                disabled={mcpProbing === m.name}
                                onClick={() => void handleProbeMcp(m.name)}
                                title={`Test ${m.name} tools`}
                              >
                                {mcpProbing === m.name ? "..." : "Test"}
                              </button>
                              {m.editable && (
                                <button
                                  type="button"
                                  className="micro-btn danger-hover"
                                  onClick={() => void handleRemoveMcp(m.name)}
                                  aria-label={`Remove ${m.name}`}
                                  title="Remove MCP"
                                >
                                  <Trash2 size={11} strokeWidth={1.85} />
                                </button>
                              )}
                            </div>
                          );
                        })}
                      </div>
                    ) : (
                      <span className="well-meta">
                        Pick any MCP below for 1-click setup, or paste a JSON snippet.
                      </span>
                    )}

                    {/* 1-Click Open-Source MCP Quick-Connect */}
                    {(() => {
                      const installedNames = new Set(discoveredMcps.map((m) => m.name.toLowerCase()));
                      const catalog = mcpPresets.length > 0
                        ? mcpPresets
                        : [
                            { id: "notion", name: "Notion", description: "Pages & databases", category: "Notes", requiresToken: true, tokenPlaceholder: "ntn_..." },
                            { id: "context7", name: "Context7 Docs", description: "Live library docs", category: "Dev", zeroKey: true },
                            { id: "fetch", name: "Web Fetch", description: "Read any webpage", category: "Web", zeroKey: true },
                            { id: "memory", name: "Memory", description: "Persistent knowledge graph", category: "Memory", zeroKey: true },
                            { id: "filesystem", name: "Local Files", description: "Documents & Desktop", category: "Files", zeroKey: true },
                            { id: "playwright", name: "Playwright", description: "Browser automation", category: "Web", zeroKey: true },
                          ];
                      const available = catalog.filter((p) => !installedNames.has(p.id.toLowerCase()));
                      if (available.length === 0) return null;
                      return (
                        <div className="mcp-presets-wrap">
                          <div className="field">
                            <label>1-Click Add MCP</label>
                            <div className="pill-wrap compact-gap">
                              {available.map((preset) => (
                                <button
                                  key={preset.id}
                                  type="button"
                                  className={`gpill xs ${mcpActivePreset?.id === preset.id ? "active" : ""}`}
                                  disabled={connBusy === `mcp-${preset.id}`}
                                  title={preset.description}
                                  onClick={() => {
                                    if (preset.requiresToken) {
                                      setMcpActivePreset(mcpActivePreset?.id === preset.id ? null : preset);
                                      setMcpPresetToken("");
                                    } else {
                                      void handleConnectMcpPreset(preset);
                                    }
                                  }}
                                >
                                  <BrandIcon name={preset.id} size={13} />
                                  <span>{preset.name}</span>
                                </button>
                              ))}
                            </div>
                          </div>
                          {mcpActivePreset && (
                            <div className="mcp-token-box">
                              <span className="well-meta">{mcpActivePreset.description}</span>
                              <div className="alarm-add-row">
                                <input
                                  type="password"
                                  className="focus-input"
                                  value={mcpPresetToken}
                                  onChange={(e) => setMcpPresetToken(e.target.value)}
                                  placeholder={mcpActivePreset.tokenPlaceholder || "API Token..."}
                                />
                                <button
                                  type="button"
                                  className="gpill xs emerald"
                                  disabled={connBusy === `mcp-${mcpActivePreset.id}`}
                                  onClick={() => void handleConnectMcpPreset(mcpActivePreset, mcpPresetToken)}
                                >
                                  Connect
                                </button>
                              </div>
                            </div>
                          )}
                        </div>
                      );
                    })()}

                    {/* Custom MCP / JSON Importer (Hidden until expanded — zero overload!) */}
                    <div className="pill-wrap compact-gap">
                      <button
                        type="button"
                        className={`gpill xs ${mcpShowCustom ? "active" : ""}`}
                        onClick={() => setMcpShowCustom((v) => !v)}
                      >
                        <Terminal size={10} strokeWidth={2} />
                        <span>{mcpShowCustom ? "Hide Custom" : "Add Custom / JSON"}</span>
                      </button>
                      <label className="mcp-sync-check">
                        <input
                          type="checkbox"
                          checked={mcpSyncAgy}
                          onChange={(e) => setMcpSyncAgy(e.target.checked)}
                        />
                        <span>Sync to Antigravity</span>
                      </label>
                    </div>

                    {mcpShowCustom && (
                      <div className="mcp-custom-box">
                        <div className="seg-row compact-seg">
                          <button
                            type="button"
                            className={`seg-btn ${mcpCustomMode === "json" ? "active" : ""}`}
                            onClick={() => setMcpCustomMode("json")}
                          >
                            Paste JSON
                          </button>
                          <button
                            type="button"
                            className={`seg-btn ${mcpCustomMode === "manual" ? "active" : ""}`}
                            onClick={() => setMcpCustomMode("manual")}
                          >
                            Command / URL
                          </button>
                        </div>
                        {mcpCustomMode === "json" ? (
                          <textarea
                            className="mcp-json-input"
                            rows={3}
                            value={mcpJsonInput}
                            onChange={(e) => setMcpJsonInput(e.target.value)}
                            placeholder={'{"mcpServers":{"fetch":{"command":"npx","args":["-y","@modelcontextprotocol/server-fetch"]}}}'}
                          />
                        ) : (
                          <div className="grid-2">
                            <input
                              type="text"
                              className="focus-input"
                              value={mcpNameInput}
                              onChange={(e) => setMcpNameInput(e.target.value)}
                              placeholder="Server name"
                            />
                            <input
                              type="text"
                              className="focus-input"
                              value={mcpCmdOrUrlInput}
                              onChange={(e) => setMcpCmdOrUrlInput(e.target.value)}
                              placeholder="npx -y ... or https://..."
                            />
                          </div>
                        )}
                        <button
                          type="button"
                          className="gpill xs emerald"
                          disabled={connBusy === "mcp-custom" || (mcpCustomMode === "json" ? !mcpJsonInput.trim() : (!mcpNameInput.trim() || !mcpCmdOrUrlInput.trim()))}
                          onClick={() => void handleAddCustomMcp()}
                        >
                          {connBusy === "mcp-custom" ? "Saving..." : "Save & Connect"}
                        </button>
                      </div>
                    )}

                    <div className="alarm-add-row">
                      <input
                        type="text"
                        className="focus-input"
                        value={mcpQuickTask}
                        onChange={(e) => setMcpQuickTask(e.target.value)}
                        placeholder="Quick MCP command..."
                        onKeyDown={(e) => {
                          if (e.key === "Enter" && mcpQuickTask.trim()) {
                            e.preventDefault();
                            void runConnectorTest("mcp", "antigravity_mcp", { task: mcpQuickTask.trim() }, "Run MCP task");
                            setMcpQuickTask("");
                          }
                        }}
                      />
                      <button
                        type="button"
                        className="gpill xs active"
                        disabled={!mcpQuickTask.trim() || connBusy === "mcp"}
                        onClick={() => {
                          const task = mcpQuickTask.trim();
                          if (!task) return;
                          setMcpQuickTask("");
                          void runConnectorTest("mcp", "antigravity_mcp", { task }, "Run MCP task");
                        }}
                      >
                        <Send size={11} strokeWidth={1.9} />
                        <span>Run</span>
                      </button>
                    </div>
                    {connFeedback.mcp && <span className="conn-feedback">{connFeedback.mcp}</span>}
                  </>,
                  <button
                    type="button"
                    className="micro-btn"
                    onClick={() => void refreshConnectors()}
                    disabled={mcpRefreshing}
                    aria-label="Refresh MCP servers"
                    title="Refresh MCP servers"
                  >
                    <RefreshCw size={11} strokeWidth={1.9} className={mcpRefreshing ? "vp-spin" : ""} />
                  </button>,
                )}
              </>
            );
          })()}

          {/* STUDIO -> VOICE (Obvious: Language, Chat Voice, Live Co-Pilot TTS · Important: STT & Tuning) */}
          {!scriptGuideOpen && activeStudioSub === "voice" && (() => {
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
                    ["pocket", "Pocket", Boolean(sysInfo.localVoices?.pocket), "Kyutai Pocket-TTS (fast EN clone)"],
                    ["turbo", "Turbo", Boolean(sysInfo.localVoices?.turbo), "Chatterbox-Turbo (rich EN clone)"],
                    ["omnivoice", "Omni", Boolean(sysInfo.localVoices?.omnivoice), "OmniVoice MLX"],
                    ["apple", "Apple", true, "Instant macOS Native"],
                    ["openai", "OpenAI", true, "OpenAI Neural TTS API"],
                  ]
                : [
                    ["piper", "Piper ID", Boolean(sysInfo.localVoices?.piper), "Fast offline Indonesian neural"],
                    ["omnivoice", "Omni", Boolean(sysInfo.localVoices?.omnivoice), "OmniVoice MLX (ID + EN)"],
                    ["apple", "Apple", true, "Instant macOS Damayanti"],
                    ["openai", "OpenAI", true, "OpenAI Neural TTS API"],
                  ];

            const liveEngineTabs: [LiveTtsEngine, string, boolean, string][] = [
              ["match", "Match Chat", true, "Uses your active chat voice engine"],
              ["apple", "Fast Native", true, "Zero-latency macOS native voice"],
              ["piper", "Piper", Boolean(sysInfo.localVoices?.piper) && activeLang === "id", "Fast offline Indonesian neural"],
              ["pocket", "Pocket", Boolean(sysInfo.localVoices?.pocket) && activeLang === "en", "Fast offline English voice"],
            ];

            return (
              <>
                {/* OBVIOUS: Language, Auto-Speak & Chat Voice */}
                <section className="well">
                  <div className="well-head">
                    <span className="well-title">Chat Voice &amp; Persona</span>
                    <span className="well-meta">{activeLang.toUpperCase()}</span>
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

                  <div className="toggle-row">
                    <span className="toggle-label">Auto-speak replies</span>
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={settings.autoSpeak}
                      onChange={(e) => updateSettings({ autoSpeak: e.target.checked })}
                    />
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
                        const refMatches =
                          Boolean(chosen.refAudioPath) && (!chosen.refAudioLang || chosen.refAudioLang === activeLang);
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
                      <label>Apple Voice ({activeLang.toUpperCase()})</label>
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
                    className={`gpill sm ${voiceStatus === "speaking" || speaking ? "recording" : "emerald"}`}
                    style={{ width: "100%", height: 34 }}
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
                    <DynamicVoiceIcon speaking={voiceStatus === "speaking" || speaking} muted={false} size={14} />
                    <span>
                      {voiceStatus === "generating"
                        ? "Generating..."
                        : voiceStatus === "speaking" || speaking
                          ? "Stop Voice"
                          : `Preview Voice (${activeLang.toUpperCase()})`}
                    </span>
                  </button>
                </section>

                {/* OBVIOUS: Dedicated Live Co-Pilot Voice (TTS) Card */}
                <section className="well">
                  <div className="well-head">
                    <span className="well-title">Live Co-Pilot Voice (TTS)</span>
                    <span className="well-meta">{settings.liveTtsStyle}</span>
                  </div>

                  <div className="field">
                    <label>Spoken Style</label>
                    <div className="seg-mini cols-3">
                      {(
                        [
                          ["concise", "Concise"],
                          ["full", "Full"],
                          ["silent", "Silent"],
                        ] as [LiveTtsStyle, string][]
                      ).map(([st, label]) => (
                        <button
                          key={st}
                          type="button"
                          className={settings.liveTtsStyle === st ? "active" : ""}
                          onClick={() => updateSettings({ liveTtsStyle: st })}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="field">
                    <label>Live Voice Engine</label>
                    <div className="seg-mini cols-4">
                      {liveEngineTabs.map(([eng, label, capable, tip]) => (
                        <button
                          key={eng}
                          type="button"
                          disabled={!capable}
                          title={tip}
                          className={settings.liveTtsEngine === eng ? "active" : ""}
                          onClick={() => capable && updateSettings({ liveTtsEngine: eng })}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="slider-row">
                    <span>Live Speed</span>
                    <input
                      type="range"
                      min={140}
                      max={250}
                      step={5}
                      value={settings.liveTtsRateWpm}
                      onChange={(e) => updateSettings({ liveTtsRateWpm: Number(e.target.value) })}
                    />
                    <code>{settings.liveTtsRateWpm}</code>
                  </div>

                  <button
                    type="button"
                    className="gpill sm"
                    style={{ width: "100%", height: 32 }}
                    disabled={settings.liveTtsStyle === "silent"}
                    onClick={() => {
                      const sample =
                        activeLang === "id"
                          ? "Siap Gung, suara Live Co-Pilot sudah aktif dan responsif."
                          : "Ready Gung, Live Co-Pilot voice confirmation is active.";
                      speakLiveReply(sample, true);
                    }}
                  >
                    <LivePulseIcon active={speaking} muted={settings.liveTtsStyle === "silent"} mode="drive" size={13} />
                    <span>Test Live Voice</span>
                  </button>
                </section>

                {/* IMPORTANT (Collapsible): Speech-to-Text Engine */}
                {renderAccordion(
                  "voice.stt",
                  "Speech-to-Text Engine",
                  settings.sttEngine === "auto"
                    ? "Auto"
                    : settings.sttEngine === "qwen3-asr"
                      ? "Qwen3-ASR"
                      : settings.sttEngine === "whisper-turbo"
                        ? "Whisper"
                        : "Apple Native",
                  false,
                  <>
                    <div className="seg-mini cols-4">
                      {(
                        [
                          ["auto", "Auto", true, "Automatically picks Qwen3-ASR when installed, otherwise Apple Native"],
                          ["qwen3-asr", "Qwen3-ASR", Boolean(sysInfo.localVoices?.qwen3Asr), "Offline bilingual ID + EN"],
                          ["whisper-turbo", "Whisper", Boolean(sysInfo.localVoices?.whisperTurbo), "Offline noise-resistant STT"],
                          ["apple", "Apple", true, "Lightest live captions"],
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
                      {settings.sttEngine === "auto"
                        ? sysInfo.localVoices?.qwen3Asr
                          ? "Auto selects offline Qwen3-ASR for bilingual ID and English accuracy."
                          : "Auto selects Apple Native for instant live captions."
                        : settings.sttEngine === "qwen3-asr"
                          ? "Offline MLX bilingual Indonesian and English recognition with automatic idle sleep."
                          : settings.sttEngine === "whisper-turbo"
                            ? "Offline Whisper Turbo Q4 optimized for longer utterances and noisy rooms."
                            : "Built-in macOS speech recognition with instant live captions."}
                    </span>
                  </>,
                )}

                {/* IMPORTANT (Collapsible): Volume, Speed & Voice Tuning */}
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
                        <span>Chat Speed</span>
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
                        <span className="perm-state">Announces subtly when a background task completes</span>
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

          {/* STUDIO -> VISI (Obvious: Companion/Form/Position/Gaze/Size/Theme · Important: Shortcuts/Permissions · Unimportant: Collapsed Developer & Diagnostics) */}
          {!scriptGuideOpen && activeStudioSub === "visi" && (() => {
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
                {/* OBVIOUS: Companion Identity, Character & Form */}
                <section className="well">
                  <div className="well-head">
                    <span className="well-title">Companion &amp; Appearance</span>
                    <span className="well-meta">{pet.form === "ball" ? "Ball" : "Figure"}</span>
                  </div>

                  <div className="grid-2">
                    <div className="field">
                      <label>Name</label>
                      <input
                        type="text"
                        value={settings.companionName}
                        onChange={(e) => updateSettings({ companionName: e.target.value.slice(0, 20) })}
                        placeholder="Visi"
                      />
                    </div>
                    <div className="field">
                      <label>Form</label>
                      <div className="seg-mini cols-3">
                        <button
                          type="button"
                          className={pet.form === "figure" && pet.framing === "bust" ? "active" : ""}
                          onClick={() => sendVisi({ saveAvatar: true, form: "figure", framing: "bust" })}
                        >
                          Body
                        </button>
                        <button
                          type="button"
                          className={pet.form === "figure" && pet.framing === "face" ? "active" : ""}
                          onClick={() => sendVisi({ saveAvatar: true, form: "figure", framing: "face" })}
                        >
                          Head
                        </button>
                        <button
                          type="button"
                          className={pet.form === "ball" ? "active" : ""}
                          onClick={() => sendVisi({ saveAvatar: true, form: "ball" })}
                        >
                          Ball
                        </button>
                      </div>
                    </div>
                  </div>

                  <div className="pill-wrap compact-gap">
                    {FIGURE_NAMES.map((fig) => (
                      <button
                        key={fig}
                        type="button"
                        className="gpill xs"
                        onClick={() => sendVisi({ saveAvatar: true, figure: fig })}
                      >
                        {fig}
                      </button>
                    ))}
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
                    <code>{settings.petSize}px</code>
                  </div>

                  <div className="well-head">
                    <span className="well-meta">Theme Color</span>
                    <div className="inline-meta-actions">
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
                          Reset
                        </button>
                      )}
                    </div>
                  </div>

                  <div className="slider-row">
                    <span>Hue</span>
                    <input
                      type="range"
                      className="hue-slider"
                      min={0}
                      max={360}
                      step={1}
                      value={settings.hueTurn}
                      onWheel={(e) => e.currentTarget.blur()}
                      onInput={(e) => {
                        const v = Number((e.target as HTMLInputElement).value);
                        sendVisi({ hueTurn: v });
                        updateSettings({ hueTurn: v });
                      }}
                      onChange={(e) => {
                        const v = Number(e.target.value);
                        sendVisi({ hueTurn: v });
                        updateSettings({ hueTurn: v });
                      }}
                    />
                    <code>{settings.hueTurn}°</code>
                  </div>
                </section>

                {/* OBVIOUS: Screen Position & Gaze */}
                <section className="well">
                  <div className="well-head">
                    <span className="well-title">Screen Position &amp; Gaze</span>
                    <span className="well-meta">{activeApp}</span>
                  </div>

                  <div className="field">
                    <label>Position</label>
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

                  <div className="field">
                    <label>Gaze Mode</label>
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

                  <div className="well-head">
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
                  </div>
                </section>

                {/* IMPORTANT (Collapsible): Global Keyboard Shortcuts */}
                {renderAccordion(
                  "visi.shortcuts",
                  "Global Keyboard Shortcuts",
                  `${vLbl} · ${cLbl}`,
                  false,
                  <>
                    <div className="field">
                      <label>Voice Command (Background)</label>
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
                          onClick={() => {
                            setHotkeyNote("");
                            setRecordingHotkey((curr) => (curr === "voice" ? null : "voice"));
                          }}
                        >
                          {recordingHotkey === "voice" ? "Press keys..." : isCustomVoice ? vLbl : "Custom..."}
                        </button>
                      </div>
                    </div>

                    <div className="field">
                      <label>Toggle Chat Panel</label>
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
                          onClick={() => {
                            setHotkeyNote("");
                            setRecordingHotkey((curr) => (curr === "chat" ? null : "chat"));
                          }}
                        >
                          {recordingHotkey === "chat" ? "Press keys..." : isCustomChat ? cLbl : "Custom..."}
                        </button>
                      </div>
                    </div>

                    {hotkeyNote && <span className="well-meta">{hotkeyNote}</span>}
                    <span className="well-meta">Live Co-Pilot: ⌃⌥D · Stop: ⌃⌥X · Mute: ⌃⌥S · Timer: ⌃⌥F</span>
                    {fnNeedsAccess && (
                      <div className="perm-row">
                        <span className="perm-state">Fn hotkeys require Accessibility access</span>
                        <button
                          type="button"
                          className="gpill xs active"
                          onClick={() => postHost({ type: "openSystemSettings", pane: "accessibility" })}
                        >
                          <span>Allow</span>
                          <ExternalLink size={10} strokeWidth={1.9} />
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
                    title="Swap Voice and Chat shortcuts"
                  >
                    <ArrowLeftRight size={11} strokeWidth={1.85} />
                    <span>Swap</span>
                  </button>,
                )}

                {/* IMPORTANT (Collapsible): macOS Permissions */}
                {renderAccordion(
                  "visi.permissions",
                  "macOS Permissions",
                  `${grantedCount}/5 allowed`,
                  false,
                  <>
                    <div className="well-head">
                      <span className="well-meta">System access status</span>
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
                        >
                          Setup Mac
                        </button>
                        <button
                          type="button"
                          className="micro-btn"
                          onClick={refreshPermissions}
                          aria-label="Recheck permissions"
                          title="Recheck permissions"
                        >
                          <RefreshCw size={11} strokeWidth={1.85} />
                        </button>
                      </div>
                    </div>
                    {(
                      [
                        ["accessibility", "Accessibility", sysInfo.permissions?.accessibility],
                        ["screen", "Screen Recording", sysInfo.permissions?.screen],
                        ["microphone", "Microphone", sysInfo.permissions?.microphone],
                        ["calendar", "Calendar", sysInfo.permissions?.calendar],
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
                          <ExternalLink size={10} strokeWidth={1.9} />
                        </button>
                      </div>
                    ))}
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

                {/* UNIMPORTANT / DEVELOPER (Collapsed by default — OFF for clean consumer experience!) */}
                {renderAccordion(
                  "visi.developer",
                  "Developer & Diagnostics",
                  settings.developerAnnotations || settings.showDiagnostics ? "Active" : "Off",
                  false,
                  <>
                    <div className="toggle-row">
                      <div className="perm-info">
                        <span className="toggle-label">Screen Debug Annotations ([1..N] Boxes)</span>
                        <span className="perm-state">Show numbered element overlays during visual actions</span>
                      </div>
                      <input
                        type="checkbox"
                        className="glass-switch"
                        checked={settings.developerAnnotations}
                        onChange={(e) => updateSettings({ developerAnnotations: e.target.checked })}
                      />
                    </div>

                    <div className="toggle-row">
                      <div className="perm-info">
                        <span className="toggle-label">Show UI Diagnostics (FPS, RAM &amp; Latency)</span>
                        <span className="perm-state">Display performance counters in header and chat</span>
                      </div>
                      <input
                        type="checkbox"
                        className="glass-switch"
                        checked={settings.showDiagnostics}
                        onChange={(e) => updateSettings({ showDiagnostics: e.target.checked })}
                      />
                    </div>

                    <div className="acc-divider" />

                    {/* On-Device Compute Profile & Worker Controls */}
                    <div className="field">
                      <label>On-Device Compute Profile</label>
                      <div className="seg-mini cols-3" role="radiogroup" aria-label="On-device compute profile">
                        {PILOT_TIERS.map((t) => (
                          <button
                            key={t.id}
                            type="button"
                            role="radio"
                            aria-checked={pilotTier === t.id}
                            className={pilotTier === t.id ? "active" : ""}
                            disabled={busy}
                            title={`${t.label} (${t.ram}): ${t.desc}`}
                            onClick={() => selectPilotTier(t.id)}
                          >
                            {t.label}
                          </button>
                        ))}
                      </div>
                      <span className="well-meta">{PILOT_TIERS.find((t) => t.id === pilotTier)?.desc}</span>
                    </div>

                    <div className="toggle-row">
                      <span className="toggle-label">On-Screen Overlay HUD</span>
                      <input
                        type="checkbox"
                        className="glass-switch"
                        checked={pilotHud}
                        onChange={(e) => setPilotHud(e.target.checked)}
                      />
                    </div>

                    <div className="pill-wrap compact-gap">
                      {(mlx.installed || sysInfo.mlxInstalled) && (
                        <button
                          type="button"
                          className={`gpill xs ${mlx.running ? "danger-hover" : ""}`}
                          disabled={mlxBusy}
                          onClick={() => controlMlx(mlx.running ? "stop" : "start")}
                        >
                          {mlxBusy ? "Loading..." : mlx.running ? "Stop MLX" : "Start MLX"}
                        </button>
                      )}
                      {ollama.installed && (
                        <button
                          type="button"
                          className={`gpill xs ${ollama.running ? "danger-hover" : ""}`}
                          disabled={ollamaBusy}
                          onClick={() => controlOllama(ollama.running ? "stop" : "start")}
                        >
                          {ollamaBusy ? "Working..." : ollama.running ? "Stop Ollama" : "Start Ollama"}
                        </button>
                      )}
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

                    <div className="acc-divider" />

                    {/* System Telemetry */}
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
                            MLX · {metrics.mlxRunning ? `${metrics.mlxRamMB}MB` : "Off"}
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

                    <div className="acc-divider" />

                    {/* AI Quotas & GitHub Activity */}
                    <div className="well-head">
                      <span className="well-title">Quotas &amp; Telemetry</span>
                      <button
                        type="button"
                        className="micro-btn"
                        onClick={() => refreshUsage(true)}
                        disabled={usageLoading}
                        aria-label="Refresh AI quotas"
                      >
                        <RefreshCw size={11} strokeWidth={1.85} />
                      </button>
                    </div>

                    {usage.codex?.available && (
                      <div className="usage-row">
                        <div className="usage-top">
                          <span>Codex 5h · {formatTokens(usage.codex.lastSessionTokens)}</span>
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
                    )}

                    {typeof usage.antigravity?.gemini5hRemaining === "number" && (
                      <div className="usage-row">
                        <div className="usage-top">
                          <span>Antigravity 5h left</span>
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
                    )}

                    {usage.github?.available && usage.github.last14 && usage.github.last14.length > 0 && (() => {
                      const days = usage.github!.last14!.slice(-14);
                      const maxCount = days.reduce((m, d) => Math.max(m, d.count), 0);
                      return (
                        <div className="gh-wrap">
                          <div className="well-head">
                            <span className="well-meta">
                              GitHub · {usage.github.todayCommits ?? 0} today · {usage.github.streakDays ?? 0}d streak
                            </span>
                          </div>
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
                        </div>
                      );
                    })()}

                    <div className="acc-divider" />

                    {/* Window, Anatomy & PAD Fine-Tuning */}
                    <div className="field">
                      <label>Render Quality</label>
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

                    <div className="well-head">
                      <span className="well-meta">Move animation</span>
                      <div className="seg-mini cols-2" style={{ width: 148 }}>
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

                    <div className="well-head">
                      <span className="well-meta">Framing</span>
                      <div className="seg-mini cols-2" style={{ width: 148 }}>
                        <button
                          type="button"
                          className={pet.framing === "bust" ? "active" : ""}
                          onClick={() => sendVisi({ saveAvatar: true, framing: "bust" })}
                        >
                          Bust
                        </button>
                        <button
                          type="button"
                          className={pet.framing === "face" ? "active" : ""}
                          onClick={() => sendVisi({ saveAvatar: true, framing: "face" })}
                        >
                          Face
                        </button>
                      </div>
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

                    <div className="acc-divider" />

                    <div className="well-head">
                      <span className="well-meta">Activity &amp; PAD</span>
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
                    <div className="pill-wrap compact-gap">
                      {FEELING_NAMES.map((f) => (
                        <button key={f} type="button" className="gpill xs" onClick={() => sendVisi({ feeling: f })}>
                          {f}
                        </button>
                      ))}
                    </div>
                    <div className="pill-wrap compact-gap">
                      {QUICK_ACCENTS.map((acc) => (
                        <button key={acc} type="button" className="gpill xs" onClick={() => sendVisi({ accent: acc })}>
                          {acc}
                        </button>
                      ))}
                    </div>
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
              </>
            );
          })()}
        </div>
      )}
    </div>
  );
}
