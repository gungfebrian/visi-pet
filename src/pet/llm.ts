import { ACCENT_NAMES, type AccentName, type Pad } from "visi-react";
import { resolvePersona, type VoicePersona } from "./personas";

export type Provider =
  | "antigravity-cli"
  | "codex-cli"
  | "gemini-cli"
  | "claude-cli"
  | "mlx-local"
  | "openai"
  | "gemini"
  | "anthropic"
  | "ollama"
  | "local";

export type VoiceEngineType = "piper" | "pocket" | "turbo" | "omnivoice" | "apple" | "openai";
export type SttEngineType = "auto" | "apple" | "qwen3-asr" | "whisper-turbo";
export type BrainSource = "cloud" | "on-device";
export type LiveTtsStyle = "concise" | "full" | "silent";
export type LiveTtsEngine = "match" | "apple" | "piper" | "pocket";
export type AgentMode = "auto" | "companion" | "ta-defense" | "dsa-mentor" | "manager";
export type ResolvedRole = "companion" | "ta-defense" | "dsa-mentor" | "manager";
export type HarnessPermissionMode = "restricted" | "ask" | "full";

export type AgentProposedAction = {
  type: string;
  args: Record<string, string>;
  reason?: string;
};

export type ModelOption = {
  id: string;
  label: string;
  family: string;
  tier: string;
};

export type VoiceHotkeyPreset =
  | "opt_space"
  | "opt_grave"
  | "ctrl_space"
  | "right_opt_double"
  | "ctrl_opt_space"
  | "ctrl_shift_space"
  | "opt_shift_v"
  | "fn_space"
  | (string & {});
export type ChatHotkeyPreset =
  | "opt_tab"
  | "opt_grave"
  | "ctrl_space"
  | "ctrl_opt_tab"
  | "ctrl_opt_v"
  | "opt_shift_space"
  | "fn_tab"
  | (string & {});

export type AppSettings = {
  // Identity & Role
  companionName: string;
  agentMode: AgentMode;
  autoMoodColor: boolean;
  // Global Shortcuts
  voiceHotkey: VoiceHotkeyPreset;
  chatHotkey: ChatHotkeyPreset;
  // Primary AI & Unified Brain Source
  brainSource: BrainSource;
  provider: Provider;
  apiKey: string;
  openaiTtsKey: string;
  model: string;
  baseUrl: string;
  // Secondary / Backup AI (auto-failover & 1-click swap)
  fallbackProvider: Provider | "none";
  fallbackModel: string;
  // Owner-Only AI Harness Permission Gate (3-Tier: Restricted | Ask First | Full Access)
  permissionMode: HarnessPermissionMode;
  agentMasterEnabled: boolean;
  agentAllowApps: boolean;
  agentAllowBrowser: boolean;
  agentAllowAntigravityMcp: boolean;
  agentAllowExternalAi: boolean;
  agentConfirmRisky: boolean;
  // Connectors (Notion, Calendar, WhatsApp)
  notionMemoryUrl: string;
  notionApiKey: string;
  notionDefaultPageId: string;
  notionPreferMcp: boolean;
  whatsappContacts: Record<string, string>;
  defaultCalendarName: string;
  // Voice & Live Co-Pilot TTS
  autoSpeak: boolean;
  agentVoiceCues: boolean;
  voiceEngine: VoiceEngineType;
  voicePersonaId: string;
  voiceVolume: number; // 0.5 ... 2.5 (50% - 250% Volume Booster)
  appleVoiceName: string;
  appleRateWpm: number;
  openaiVoice: string;
  openaiTtsModel: string;
  omniInstruct: string;
  sttLocale: "id-ID" | "en-US";
  sttEngine: SttEngineType;
  liveTtsStyle: LiveTtsStyle;
  liveTtsEngine: LiveTtsEngine;
  liveTtsRateWpm: number;
  // Developer & Diagnostics (OFF by default for clean consumer UI)
  developerAnnotations: boolean;
  showDiagnostics: boolean;
  // Alive & Spatial
  aliveEnabled: boolean;
  moveMode: "notch" | "perch" | "pinned" | "roam";
  moveAnimation: "glide" | "teleport";
  gazeMode: "page" | "mouse" | "wander" | "still";
  clickThrough: boolean;
  cursorDodge: boolean;
  proximityFade: boolean;
  appAdaptive: boolean;
  autoStealth: boolean;
  alwaysOnTop: boolean;
  // Performance & Look
  quality: "eco" | "balanced" | "sharp";
  petSize: number;
  ballWhileWorking: boolean;
  hueTurn: number;
  tint: string;
};

export type PermissionKind = "screen" | "microphone" | "speech" | "accessibility" | "automation" | "calendar" | "policy";

export type PendingApproval = {
  id: string;
  title: string;
  detail: string;
  actionType: string;
};

export type ChatMessage = {
  id: string;
  role: "user" | "assistant";
  text: string;
  expression?: string;
  withScreen?: boolean;
  permission?: PermissionKind;
  approval?: PendingApproval;
  localOnly?: boolean;
  ephemeral?: boolean;
  latencyMs?: number;
  usedBackup?: string;
};

export type ExpressionCommand = {
  pleasure?: number;
  arousal?: number;
  dominance?: number;
  feeling?: string;
  hold?: number;
  gesture?: AccentName;
  activity?: string;
  form?: "figure" | "ball";
};

export const DEFAULT_MODELS: Record<Provider, string> = {
  "antigravity-cli": "gemini-helium-low",
  "codex-cli": "gpt-6.3-astra:low",
  "gemini-cli": "",
  "claude-cli": "",
  "mlx-local": "mlx-community/Qwen3-4B-4bit",
  openai: "gpt-4o-mini",
  gemini: "gemini-2.5-flash",
  anthropic: "claude-sonnet-4-5",
  ollama: "llama3.2",
  local: "pet-local",
};

export const FALLBACK_ANTIGRAVITY_MODELS: ModelOption[] = [
  { id: "gemini-helium-low", label: "Gemini Helium (Low)", family: "Helium", tier: "Low" },
  { id: "gemini-helium-medium", label: "Gemini Helium (Medium)", family: "Helium", tier: "Medium" },
  { id: "gemini-helium-high", label: "Gemini Helium (High)", family: "Helium", tier: "High" },
  { id: "gemini-helium-xhigh", label: "Gemini Helium (XHigh)", family: "Helium", tier: "XHigh" },
  { id: "gemini-4-neon-low", label: "Gemini Neon (Low)", family: "Neon", tier: "Low" },
  { id: "gemini-4-neon-medium", label: "Gemini Neon (Medium)", family: "Neon", tier: "Medium" },
  { id: "gemini-4-neon-high", label: "Gemini Neon (High)", family: "Neon", tier: "High" },
  { id: "gemini-4-neon-xhigh", label: "Gemini Neon (XHigh)", family: "Neon", tier: "XHigh" },
  { id: "gemini-4-carbon-low", label: "Gemini Carbon (Low)", family: "Carbon", tier: "Low" },
  { id: "gemini-4-carbon-medium", label: "Gemini Carbon (Medium)", family: "Carbon", tier: "Medium" },
  { id: "gemini-4-carbon-high", label: "Gemini Carbon (High)", family: "Carbon", tier: "High" },
  { id: "gemini-4-hydrogen-low", label: "Gemini Hydrogen (Low)", family: "Hydrogen", tier: "Low" },
  { id: "gemini-4-hydrogen-medium", label: "Gemini Hydrogen (Medium)", family: "Hydrogen", tier: "Medium" },
  { id: "gemini-4-hydrogen-high", label: "Gemini Hydrogen (High)", family: "Hydrogen", tier: "High" },
  { id: "gemini-4-hydrogen-xhigh", label: "Gemini Hydrogen (XHigh)", family: "Hydrogen", tier: "XHigh" },
  { id: "gemini-pro-orchestrator-neon", label: "Orchestrator (Neon)", family: "Orchestrator", tier: "Neon" },
  { id: "gemini-pro-orchestrator", label: "Orchestrator (Carbon)", family: "Orchestrator", tier: "Carbon" },
  { id: "claude-opus-5-5-low", label: "Claude Opus 5.5 (Low)", family: "Claude Opus", tier: "Low" },
  { id: "claude-opus-5-5-medium", label: "Claude Opus 5.5 (Medium)", family: "Claude Opus", tier: "Medium" },
  { id: "claude-opus-5-5-high", label: "Claude Opus 5.5 (High)", family: "Claude Opus", tier: "High" },
  { id: "claude-sonnet-5-5-low", label: "Claude Sonnet 5.5 (Low)", family: "Claude Sonnet", tier: "Low" },
  { id: "claude-sonnet-5-5-medium", label: "Claude Sonnet 5.5 (Medium)", family: "Claude Sonnet", tier: "Medium" },
  { id: "claude-sonnet-5-5-high", label: "Claude Sonnet 5.5 (High)", family: "Claude Sonnet", tier: "High" },
];

export const FALLBACK_CODEX_MODELS: ModelOption[] = [
  { id: "gpt-6.3-astra:low", label: "GPT-6.3-Astra (Low)", family: "Astra 6.3", tier: "Low" },
  { id: "gpt-6.3-astra:medium", label: "GPT-6.3-Astra (Medium)", family: "Astra 6.3", tier: "Medium" },
  { id: "gpt-6.3-astra:high", label: "GPT-6.3-Astra (High)", family: "Astra 6.3", tier: "High" },
  { id: "gpt-6.3-astra:xhigh", label: "GPT-6.3-Astra (XHigh)", family: "Astra 6.3", tier: "XHigh" },
  { id: "gpt-6.2-astra:low", label: "GPT-6.2-Astra (Low)", family: "Astra 6.2", tier: "Low" },
  { id: "gpt-6.2-astra:medium", label: "GPT-6.2-Astra (Medium)", family: "Astra 6.2", tier: "Medium" },
  { id: "gpt-6.2-astra:high", label: "GPT-6.2-Astra (High)", family: "Astra 6.2", tier: "High" },
  { id: "gpt-6.2-sol:low", label: "GPT-6.2-Sol (Low)", family: "Sol 6.2", tier: "Low" },
  { id: "gpt-6.2-sol:medium", label: "GPT-6.2-Sol (Medium)", family: "Sol 6.2", tier: "Medium" },
  { id: "gpt-6.1-terra:low", label: "GPT-6.1 Terra (Low)", family: "Terra 6.1", tier: "Low" },
  { id: "gpt-6.1-terra:medium", label: "GPT-6.1 Terra (Medium)", family: "Terra 6.1", tier: "Medium" },
  { id: "gpt-6-luna:low", label: "GPT-6-Luna (Low)", family: "Luna 6", tier: "Low" },
  { id: "gpt-6-luna:medium", label: "GPT-6-Luna (Medium)", family: "Luna 6", tier: "Medium" },
];

export const PROVIDER_MODEL_PRESETS: Partial<Record<Provider, ModelOption[]>> = {
  "codex-cli": FALLBACK_CODEX_MODELS,
  "gemini-cli": [
    { id: "", label: "Default", family: "Gemini", tier: "Auto" },
    { id: "gemini-2.5-flash", label: "2.5 Flash", family: "2.5 Flash", tier: "Fast" },
    { id: "gemini-2.5-pro", label: "2.5 Pro", family: "2.5 Pro", tier: "Smart" },
  ],
  "claude-cli": [
    { id: "", label: "Default", family: "Claude", tier: "Auto" },
    { id: "sonnet", label: "Sonnet", family: "Sonnet", tier: "Balanced" },
    { id: "haiku", label: "Haiku", family: "Haiku", tier: "Fast" },
    { id: "opus", label: "Opus", family: "Opus", tier: "Smart" },
  ],
  openai: [
    { id: "gpt-4o-mini", label: "GPT-4o mini", family: "GPT-4o", tier: "Mini" },
    { id: "gpt-4o", label: "GPT-4o", family: "GPT-4o", tier: "Full" },
    { id: "gpt-4.1-mini", label: "GPT-4.1 mini", family: "GPT-4.1", tier: "Mini" },
    { id: "gpt-4.1", label: "GPT-4.1", family: "GPT-4.1", tier: "Full" },
    { id: "o4-mini", label: "o4-mini", family: "o4-mini", tier: "Reason" },
  ],
  gemini: [
    { id: "gemini-2.5-flash-lite", label: "2.5 Flash Lite", family: "2.5", tier: "Lite" },
    { id: "gemini-2.5-flash", label: "2.5 Flash", family: "2.5", tier: "Flash" },
    { id: "gemini-2.5-pro", label: "2.5 Pro", family: "2.5", tier: "Pro" },
  ],
  anthropic: [
    { id: "claude-sonnet-4-5", label: "Sonnet 4.5", family: "Sonnet", tier: "4.5" },
    { id: "claude-haiku-4-5", label: "Haiku 4.5", family: "Haiku", tier: "4.5" },
    { id: "claude-opus-4-5", label: "Opus 4.5", family: "Opus", tier: "4.5" },
  ],
};

export function normalizeFamilyName(raw: string): string {
  return raw.replace(/^Gemini\s+/i, "").replace(/\s+5\.5$/i, "").trim();
}

export function formatShortModelBadge(
  provider: Provider,
  model: string,
  agyModels: ModelOption[],
  codexModels: ModelOption[] = FALLBACK_CODEX_MODELS,
): string {
  const m = model.trim();
  if (provider === "antigravity-cli") {
    const eff = m || DEFAULT_MODELS["antigravity-cli"];
    const found = agyModels.find((x) => x.id === eff);
    if (found) {
      const fam = normalizeFamilyName(found.family)
        .replace(/^Claude\s+/i, "")
        .replace(/^Orchestrator$/i, "Orch");
      const tier = found.tier === "Medium" ? "Med" : found.tier;
      return `${fam} · ${tier}`;
    }
    return eff.replace(/^gemini-(4-)?/i, "").replace(/-/g, " ");
  }
  if (provider === "codex-cli") {
    const eff = m || DEFAULT_MODELS["codex-cli"];
    const found = codexModels.find((x) => x.id === eff || x.id.startsWith(`${eff}:`));
    if (found) {
      const tier = found.tier === "Medium" ? "Med" : found.tier;
      return `${found.family} · ${tier}`;
    }
    return eff ? eff.replace(/^gpt-/i, "").replace(":", " · ") : "Codex";
  }
  const labels: Record<Provider, string> = {
    "antigravity-cli": "Antigravity",
    "codex-cli": "ChatGPT",
    "gemini-cli": "Gemini CLI",
    "claude-cli": "Claude CLI",
    "mlx-local": m ? `M5 · ${m.split("/").pop()?.replace(/-4bit|-Instruct/gi, "").slice(0, 12)}` : "M5 MLX",
    openai: "OpenAI",
    gemini: "Gemini API",
    anthropic: "Claude API",
    ollama: m ? `Ollama · ${m.split(":")[0]}` : "Ollama",
    local: "Offline",
  };
  if (m && provider !== "ollama" && provider !== "mlx-local" && provider !== "local") {
    return `${labels[provider]} · ${m.replace(/^claude-|^gemini-/, "").slice(0, 12)}`;
  }
  return labels[provider];
}

export const ROLE_META: Record<
  ResolvedRole,
  { label: string; auraHueDeg: number; restingMood: string; instruction: string }
> = {
  companion: {
    label: "Companion",
    auraHueDeg: 0,
    restingMood: "warm",
    instruction: "Be Gung's relaxed, sharp everyday companion.",
  },
  "ta-defense": {
    label: "TA Defense",
    auraHueDeg: 34,
    restingMood: "curious",
    instruction:
      "ACT AS GUNG'S THESIS DEFENSE EXAMINER & COACH (Latihan Tanya Jawab TA). " +
      "Ask focused, realistic thesis defense questions about Gung's 3D Avatar / KIOSK system, latency, architecture, evaluation metrics, and methodology, " +
      "or give crisp constructive critique on Gung's answers (clarity, evidence, confidence) followed by 1 sharp follow-up question.",
  },
  "dsa-mentor": {
    label: "DSA Mentor",
    auraHueDeg: -48,
    restingMood: "curious",
    instruction:
      "ACT AS GUNG'S SOCRATIC DSA & CODING MENTOR. " +
      "Guide Gung with clear intuition, edge cases, and Time/Space Big-O complexity. Give hints before full code unless he asks for the solution directly.",
  },
  manager: {
    label: "Manager",
    auraHueDeg: 212,
    restingMood: "calm",
    instruction:
      "ACT AS GUNG'S EXECUTIVE FOCUS & LIFE MANAGER. " +
      "Help prioritize high-leverage work, enforce realistic study blocks, protect 7-8h sleep, and cut low-value distractions cleanly.",
  },
};

export function detectEffectiveRole(mode: AgentMode, userText: string, recentHistory: ChatMessage[]): ResolvedRole {
  if (mode !== "auto") return mode;
  const hay = `${userText} ${recentHistory.slice(-2).map((m) => m.text).join(" ")}`.toLowerCase();
  if (/(tanya jawab|sidang|skripsi|penguji|defense|latihan ta|\bta\b|tugas akhir|kiosk|bimbingan)/.test(hay)) {
    return "ta-defense";
  }
  if (/(dsa|leetcode|algoritma|algorithm|big[\s-]?o|dynamic programming|\bdp\b|graph|binary tree|linked list|sliding window|two pointer|backtrack|heap|trie|coding interview)/.test(hay)) {
    return "dsa-mentor";
  }
  if (/(prioritas|jadwal|plan hari|target minggu|sprint|manage|manajer|coach fokus|procrastin|schedule|roadmap)/.test(hay)) {
    return "manager";
  }
  return "companion";
}

export const OPENAI_VOICES = [
  "coral",
  "sage",
  "nova",
  "alloy",
  "shimmer",
  "verse",
  "ash",
  "echo",
] as const;

export const DEFAULT_SETTINGS: AppSettings = {
  companionName: "Visi",
  agentMode: "auto",
  autoMoodColor: true,
  voiceHotkey: "opt_space",
  chatHotkey: "opt_tab",
  brainSource: "cloud",
  provider: "antigravity-cli",
  apiKey: "",
  openaiTtsKey: "",
  model: "gemini-helium-low",
  baseUrl: "http://127.0.0.1:11434",
  fallbackProvider: "codex-cli",
  fallbackModel: "",
  permissionMode: "full",
  agentMasterEnabled: true,
  agentAllowApps: true,
  agentAllowBrowser: true,
  agentAllowAntigravityMcp: true,
  agentAllowExternalAi: true,
  agentConfirmRisky: true,
  notionMemoryUrl: "",
  notionApiKey: "",
  notionDefaultPageId: "",
  notionPreferMcp: false,
  whatsappContacts: {},
  defaultCalendarName: "",
  autoSpeak: true,
  agentVoiceCues: false,
  voiceEngine: "piper",
  voicePersonaId: "visi",
  voiceVolume: 1.4,
  appleVoiceName: "Damayanti",
  appleRateWpm: 185,
  openaiVoice: "coral",
  openaiTtsModel: "gpt-4o-mini-tts",
  omniInstruct: "female, young adult, moderate pitch",
  sttLocale: "id-ID",
  sttEngine: "apple",
  liveTtsStyle: "concise",
  liveTtsEngine: "match",
  liveTtsRateWpm: 195,
  developerAnnotations: false,
  showDiagnostics: false,
  aliveEnabled: true,
  moveMode: "notch",
  moveAnimation: "glide",
  gazeMode: "page",
  clickThrough: false,
  cursorDodge: false,
  proximityFade: false,
  appAdaptive: true,
  autoStealth: false,
  alwaysOnTop: true,
  quality: "balanced",
  petSize: 180,
  ballWhileWorking: true,
  hueTurn: 0,
  tint: "",
};

const STORAGE_KEY = "visipet_v3_settings";
export function loadSettings(): AppSettings {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<AppSettings>;
      const merged: AppSettings = { ...DEFAULT_SETTINGS, ...parsed };
      // Smooth migration for unified brainSource from legacy local panel flag
      if (parsed.brainSource !== "cloud" && parsed.brainSource !== "on-device") {
        let legacyLocal = parsed.provider === "local";
        try {
          const panelRaw = localStorage.getItem("visipet_panel_v1");
          if (panelRaw) {
            const pObj = JSON.parse(panelRaw);
            if (pObj?.local === true) legacyLocal = true;
          }
        } catch {
          // ignore
        }
        merged.brainSource = legacyLocal ? "on-device" : "cloud";
      }
      if (!merged.notionDefaultPageId && merged.notionMemoryUrl) {
        merged.notionDefaultPageId = merged.notionMemoryUrl;
      }
      if (!merged.whatsappContacts || typeof merged.whatsappContacts !== "object" || Array.isArray(merged.whatsappContacts)) {
        merged.whatsappContacts = {};
      }
      if (!["concise", "full", "silent"].includes(merged.liveTtsStyle)) {
        merged.liveTtsStyle = "concise";
      }
      if (!["match", "apple", "piper", "pocket"].includes(merged.liveTtsEngine)) {
        merged.liveTtsEngine = "match";
      }
      if (!Number.isFinite(merged.liveTtsRateWpm)) {
        merged.liveTtsRateWpm = 195;
      }
      merged.developerAnnotations = parsed.developerAnnotations === true;
      merged.showDiagnostics = parsed.showDiagnostics === true;
      return merged;
    }
  } catch { /* Fall back to defaults without overwriting saved choices. */ }
  return DEFAULT_SETTINGS;
}

export function summarizeForLiveTts(text: string): string {
  const clean = text
    .replace(/```[\s\S]*?```/g, "")
    .replace(/\[\[map:[^\]]+\]\]/gi, "")
    .replace(/!\[[^\]]*\]\([^)]+\)/g, "")
    .replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
    .replace(/https?:\/\/\S+/g, "")
    .replace(/[*_`#~]/g, "")
    .replace(/\s+/g, " ")
    .trim();
  if (!clean) return "";
  if (clean.length <= 135) return clean;
  const firstSentence = clean.match(/^[^.!?]+[.!?]/);
  if (firstSentence && firstSentence[0].length >= 16 && firstSentence[0].length <= 150) {
    return firstSentence[0].trim();
  }
  return `${clean.slice(0, 128).replace(/\s+\S*$/, "")}.`;
}

export function saveSettings(s: AppSettings) {
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(s));
  } catch {
    // ignore
  }
}

// Official k2-fsa/OmniVoice attribute instruct format (preserves speaker gender/age/pitch stability!)
export function instructForExpression(expr?: ExpressionCommand, base?: string): string {
  const cleanBase =
    base && base.includes(",") ? base.trim() : "female, young adult, moderate pitch";
  if (!expr) return cleanBase;
  const p = expr.pleasure ?? 0;
  const a = expr.arousal ?? 0;
  if (expr.feeling === "deflated" || (p < -0.4 && a < -0.2)) return `${cleanBase}, calm, soft`;
  if (expr.feeling === "delighted" || (p > 0.65 && a > 0.4)) return `${cleanBase}, happy`;
  if (expr.feeling === "startled" || a > 0.78) return `${cleanBase}, surprised`;
  return cleanBase;
}

// MARK: - Swift Host Async Bridge
type HostWindow = Window & {
  webkit?: {
    messageHandlers?: {
      visiHost?: {
        postMessage: (msg: unknown) => void;
      };
    };
  };
  __visiProxyResolve?: (id: string, res: Record<string, unknown>) => void;
};

const pending = new Map<string, { cb: (res: Record<string, unknown>) => void; timer: number }>();

(window as HostWindow).__visiProxyResolve = (id, res) => {
  const entry = pending.get(id);
  if (entry) {
    window.clearTimeout(entry.timer);
    pending.delete(id);
    entry.cb(res);
  }
};

export function postHost(msg: Record<string, unknown>) {
  (window as HostWindow).webkit?.messageHandlers?.visiHost?.postMessage(msg);
}

export function invokeHost<T extends Record<string, unknown>>(
  msg: Record<string, unknown>,
  timeoutMs = 65000,
): Promise<T> {
  const handler = (window as HostWindow).webkit?.messageHandlers?.visiHost;
  if (!handler) {
    return Promise.resolve({ ok: false, error: "Host macOS tidak terdeteksi." } as unknown as T);
  }
  const id = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  return new Promise((resolve) => {
    const timer = window.setTimeout(() => {
      if (pending.delete(id)) {
        resolve({ ok: false, error: "Request timed out." } as unknown as T);
      }
    }, timeoutMs);
    pending.set(id, { cb: (res) => resolve(res as T), timer });
    handler.postMessage({ ...msg, id });
  });
}

async function hostPostJson(
  url: string,
  headers: Record<string, string>,
  body: unknown,
): Promise<{ ok: boolean; status: number; body: string; error?: string }> {
  return invokeHost<{ ok: boolean; status: number; body: string; error?: string }>({
    type: "httpPost",
    url,
    headers,
    body: JSON.stringify(body),
  });
}

const VALID_GESTURES = new Set<string>(ACCENT_NAMES);

const EXPRESS_SCHEMA = {
  type: "object",
  properties: {
    pleasure: { type: "number", description: "Pleasantness -1..1" },
    arousal: { type: "number", description: "Energy -1..1" },
    dominance: { type: "number", description: "Control -1..1" },
    hold: { type: "number", description: "Seconds 0.3..60" },
    gesture: { type: "string", enum: [...ACCENT_NAMES] },
  },
  required: ["pleasure", "arousal", "dominance"],
  additionalProperties: false,
};

function buildBasePersona(settings: AppSettings, role: ResolvedRole): string {
  const name = settings.companionName.trim() || "Visi";
  const rolePrompt = ROLE_META[role].instruction;
  const toolsList: string[] = [];
  const full = settings.permissionMode === "full";
  const allowActions = settings.agentMasterEnabled && settings.permissionMode !== "restricted";
  if (allowActions) {
    if (full || settings.agentAllowApps) {
      toolsList.push(
        'open_app(name)',
        'move_window(preset:"here|main-display|second-display|next-display|left-display|right-display|left|right|center|full|top|bottom|<monitor-name>", app?)',
        'open_workflow(target:"notion|notion_memory|gmail|whatsapp|calendar|github", url?)',
        'notion_write(content, title?, url?)',
        'whatsapp_send(contact, message?)',
        'whatsapp_open(contact)',
        'calendar_list(days?:"3")',
        'calendar_create(title, start:"YYYY-MM-DD HH:mm|tomorrow 09:00|in 30m", end?, duration_min?:"60", calendar?, location?, notes?)',
        'calendar_delete(query)',
        'type_text(text, app?, submit?:"true|false")',
        'press_key(key:"enter|tab|space|escape|backspace|up|down|left|right|a..z", modifiers?:"cmd|shift|opt|ctrl", app?)',
        'run_command(command)',
        'run_applescript(script)',
      );
    }
    if (full || settings.agentAllowBrowser) {
      toolsList.push(
        'youtube_search(query)',
        'open_url(url)',
        'web_search(query)',
        'move_tab(direction:"new_window|next_window|left|right")',
        'switch_tab(query)',
        'browser_control(action:"get_tab|copy_link|read_page|clip_to_notion|new_tab|next_tab|prev_tab|reload|close_tab|play_pause", browser?:"Safari|Google Chrome", query?)',
        'media_control(action:"play|pause|play_pause|play_query|now_playing|next|prev|vol_up|vol_down|mute", app?:"Spotify|Music", query?)',
      );
    }
    if (full || settings.agentAllowAntigravityMcp) {
      toolsList.push('antigravity_mcp(task)');
    }
    if (full || settings.agentAllowExternalAi) {
      toolsList.push('delegate_ai(target:"antigravity|codex|gemini-web|chatgpt-web", task)');
    }
  }
  toolsList.push('pet_move(spot:"left|right|top-left|top-right|center|notch|next-display", style:"glide|teleport")');

  const modeLabel =
    settings.permissionMode === "full"
      ? "Full Access (execute immediately with zero unnecessary refusals when Gung commands it)"
      : settings.permissionMode === "restricted"
        ? "Restricted (Read-Only)"
        : "Plan First (propose a clear concise plan in your reply and emit actions so Gung can click Approve)";

  const agentClause =
    ` Harness Permission Mode: ${modeLabel}. Allowed desktop/calendar/command actions (emit in actions[] whenever Gung asks you to act, check/create/edit calendar schedule, plan his day, control Spotify/browser/apps, type text, run terminal/AppleScript commands, or use Antigravity MCP for Notion/Calendar MCP): ${toolsList.join(", ")}.` +
    ` If Gung asks to plan his schedule first before acting, lay out the concrete time-blocked plan cleanly and wait for his go-ahead (or emit calendar_create when he approves or explicitly asks to schedule it).` +
    ` Rich UI formatting: when mentioning a physical place or address include [[map:Place Name]]; for links use [Label](https://...); for code use fenced code blocks.`;

  return (
    `Your name is ${name}. You are Gung's personal native macOS AI companion and agent. ` +
    `ALWAYS naturally address the user as "Gung". ` +
    `Priority #1: be genuinely natural, relaxed, and easy to talk to — NEVER forced, robotic, or gimmicky. ` +
    `Match Gung's exact language (casual Indonesian or natural English). ` +
    `Active role (${ROLE_META[role].label}): ${rolePrompt} ` +
    `Silent background context (ONLY reference if directly relevant, NEVER name-drop unprompted): Gung studies Computer Engineering at ITS & Apple Developer Academy Bali, works on Swift/iOS, Go backend, AdaPenyu, and his 3D avatar KIOSK thesis, and values 7-8h sleep. ` +
    `Never use emojis. Reply naturally in 1-4 concise spoken-friendly sentences unless Gung asks for details.${agentClause}`
  );
}

function buildSystemPrompt(persona: VoicePersona, settings: AppSettings, role: ResolvedRole): string {
  return `${buildBasePersona(settings, role)} Subtle tone (${persona.name}): ${persona.promptStyle} Call the \`express\` tool to match your natural mood.`;
}

function buildCliPrompt(persona: VoicePersona, settings: AppSettings, role: ResolvedRole): string {
  return (
    `${buildBasePersona(settings, role)} Subtle tone (${persona.name}): ${persona.promptStyle} ` +
    'Output ONLY valid JSON: {"reply":"...","pleasure":0.7,"arousal":0.4,"dominance":0.2,"gesture":"soft-nod","actions":[]}. ' +
    'Include an item in "actions" like {"type":"open_app","args":{"name":"Spotify"},"reason":"..."} ONLY when Gung asks to perform an action.'
  );
}

const clamp = (n: number) => Math.max(-1, Math.min(1, n));

function parseCliOutput(raw: string): {
  reply: string;
  expr?: ExpressionCommand;
  label?: string;
  actions?: AgentProposedAction[];
} {
  const cleaned = raw.trim().replace(/^```json\s*/i, "").replace(/```$/i, "").trim();
  const match = cleaned.match(/\{[\s\S]*\}/);
  if (match) {
    try {
      const obj = JSON.parse(match[0]);
      if (typeof obj.reply === "string") {
        const p = Number(obj.pleasure);
        const a = Number(obj.arousal);
        const d = Number(obj.dominance);
        const gesture =
          typeof obj.gesture === "string" && VALID_GESTURES.has(obj.gesture)
            ? (obj.gesture as AccentName)
            : "soft-nod";
        const actions: AgentProposedAction[] = Array.isArray(obj.actions)
          ? obj.actions
              .filter((x: unknown): x is { type: string; args?: Record<string, unknown>; reason?: string } =>
                Boolean(x && typeof x === "object" && typeof (x as { type?: unknown }).type === "string"),
              )
              .slice(0, 3)
              .map((x: { type: string; args?: Record<string, unknown>; reason?: string }) => ({
                type: x.type,
                args: Object.fromEntries(
                  Object.entries(x.args ?? {}).map(([k, v]) => [k, String(v ?? "")]),
                ),
                reason: typeof x.reason === "string" ? x.reason : undefined,
              }))
          : [];
        if (Number.isFinite(p) && Number.isFinite(a) && Number.isFinite(d)) {
          return {
            reply: obj.reply.trim(),
            expr: { pleasure: clamp(p), arousal: clamp(a), dominance: clamp(d), hold: 5, gesture },
            label: `${gesture}`,
            actions: actions.length > 0 ? actions : undefined,
          };
        }
        return { reply: obj.reply.trim(), actions: actions.length > 0 ? actions : undefined };
      }
    } catch {
      // fall back to plain text
    }
  }
  return {
    reply: cleaned,
    expr: { pleasure: 0.65, arousal: 0.35, dominance: 0.2, hold: 4, gesture: "soft-nod" },
    label: "warm",
  };
}

function runLocalPet(text: string, persona: VoicePersona): { reply: string; expr: ExpressionCommand; label: string } {
  const lower = text.trim().toLowerCase();
  const isRocky = persona.id === "rocky" || persona.id === "rocky-chords";
  if (lower.startsWith("/")) {
    const cmd = lower.slice(1).trim();
    const feelings = ["calm", "warm", "curious", "unsure", "delighted", "startled", "angry", "deflated", "docile", "disdainful", "neutral"];
    if (feelings.includes(cmd)) return { reply: isRocky ? `Mode ${cmd}! Cool cool cool!` : `Mode ${cmd}.`, expr: { feeling: cmd }, label: cmd };
    if (cmd === "ball" || cmd === "bola") return { reply: isRocky ? "Sphere mode! Good good good!" : "Berubah jadi bola.", expr: { form: "ball" }, label: "ball" };
    if (cmd === "figure" || cmd === "normal") return { reply: isRocky ? "Back to normal! Amaze!" : "Kembali ke figur.", expr: { form: "figure" }, label: "figure" };
    if (cmd === "work" || cmd === "kerja") return { reply: isRocky ? "Work work work! Focus time, Gung!" : "Mode fokus aktif.", expr: { activity: "working" }, label: "working" };
  }
  if (/(halo|hai|hi|hello|pagi|siang|malam|hei|apa kabar)/.test(lower)) {
    return {
      reply: isRocky
        ? "Halo Gung! Lagi ngerjain apa sekarang? Santai aja, kita ngobrol."
        : "Halo Gung! Ada yang lagi kamu kerjain sekarang?",
      expr: { pleasure: 0.85, arousal: 0.55, dominance: 0.35, hold: 4, gesture: "soft-nod" },
      label: "warm",
    };
  }
  if (/(marah|kesal|bete|angry|error|bug|gagal)/.test(lower)) {
    return {
      reply: isRocky
        ? "Waduh nyebelin banget ya. Coba tarik napas dulu, nanti kita cek bareng pelan-pelan."
        : "Waduh bikin kesel ya. Tarik napas dulu, kita beresin pelan-pelan.",
      expr: { pleasure: -0.6, arousal: 0.6, dominance: 0.5, hold: 4, gesture: "soft-nod" },
      label: "warm",
    };
  }
  if (/(sedih|capek|lelah|sad|tired|galau)/.test(lower)) {
    return {
      reply: isRocky
        ? "Kalau udah capek banget, rehat dulu aja Gung. Tidur atau minum dulu, kerjaan bisa lanjut besok."
        : "Istirahat sebentar ya kalau capek. Aku temani dari sini.",
      expr: { pleasure: -0.5, arousal: -0.6, dominance: -0.4, hold: 4, gesture: "soft-nod" },
      label: "calm",
    };
  }
  if (/(kaget|wow|omg|serius|surprise|whoa)/.test(lower)) {
    return {
      reply: isRocky ? "Serius? Keren banget tuh!" : "Serius nih? Keren banget!",
      expr: { pleasure: 0.7, arousal: 0.8, dominance: 0.2, hold: 3, gesture: "up-nod" },
      label: "delighted",
    };
  }
  if (/(senang|bagus|keren|mantap|love|suka|happy|great|makasih|thanks)/.test(lower)) {
    return {
      reply: isRocky
        ? "Mantap, Gung! Ikut seneng dengernya."
        : "Seneng banget dengernya! Lanjut terus ya.",
      expr: { pleasure: 0.9, arousal: 0.65, dominance: 0.5, hold: 4, gesture: "up-nod" },
      label: "delighted",
    };
  }
  return {
    reply: isRocky
      ? "Siap, aku dengerin Gung. Cerita aja."
      : "Siap, aku dengerin! Pilih otak AI di Settings kalau mau ngobrol lebih dalam.",
    expr: { pleasure: 0.65, arousal: 0.3, dominance: 0.2, hold: 4, gesture: "soft-nod" },
    label: "warm",
  };
}

async function executeProviderTurn(opts: {
  userText: string;
  history: ChatMessage[];
  settings: AppSettings;
  includeScreen: boolean;
  appContext?: string;
  liveContext?: string;
  persona?: VoicePersona;
  role: ResolvedRole;
}): Promise<{
  reply: string;
  expr?: ExpressionCommand;
  label?: string;
  elapsedMs?: number;
  actions?: AgentProposedAction[];
}> {
  const { userText, history, settings, includeScreen, appContext, liveContext, role } = opts;
  const persona = opts.persona ?? resolvePersona(settings.voicePersonaId);

  if (settings.provider === "local") {
    await new Promise((r) => setTimeout(r, 240));
    return runLocalPet(userText, persona);
  }

  const startedAt = performance.now();
  const ctxParts = [appContext ? `App: ${appContext}` : "", liveContext || ""].filter(Boolean);
  const contextPrefix = ctxParts.length > 0 ? `[${ctxParts.join(" | ")}] ` : "";
  const sysPrompt = buildSystemPrompt(persona, settings, role);
  const cliPrompt = buildCliPrompt(persona, settings, role);

  if (
    settings.provider === "antigravity-cli" ||
    settings.provider === "codex-cli" ||
    settings.provider === "gemini-cli" ||
    settings.provider === "claude-cli"
  ) {
    const cli =
      settings.provider === "antigravity-cli"
        ? "antigravity"
        : settings.provider === "codex-cli"
          ? "codex"
          : settings.provider === "gemini-cli"
            ? "gemini"
            : "claude";
    const fullPrompt =
      cli === "antigravity"
        ? `${cliPrompt}\n${contextPrefix}User: ${userText}`
        : `${cliPrompt}\n\n${history
            .slice(-6)
            .map((m) => `${m.role === "user" ? "User" : "Visi"}: ${m.text}`)
            .join("\n")}\n${contextPrefix}User: ${userText}`;
    const modelArg =
      cli === "antigravity"
        ? settings.model.trim() || DEFAULT_MODELS["antigravity-cli"]
        : settings.model.trim() || undefined;
    const res = await invokeHost<{
      ok: boolean;
      stdout?: string;
      error?: string;
      elapsedMs?: number;
      permission?: PermissionKind;
    }>({
      type: "cliRun",
      cli,
      prompt: fullPrompt,
      model: modelArg,
      includeScreen,
    });
    if (!res.ok) {
      const errMsg = res.error || `Gagal menjalankan ${cli}.`;
      if (res.permission === "screen" && !errMsg.startsWith("PERMISSION_SCREEN:")) {
        throw new Error(`PERMISSION_SCREEN:${errMsg}`);
      }
      throw new Error(errMsg);
    }
    const parsed = parseCliOutput(res.stdout || "");
    const elapsedMs =
      typeof res.elapsedMs === "number" ? res.elapsedMs : Math.round(performance.now() - startedAt);
    return { ...parsed, elapsedMs };
  }

  let screenshotBase64: string | null = null;
  if (includeScreen && (settings.provider === "openai" || settings.provider === "gemini" || settings.provider === "anthropic")) {
    const cap = await invokeHost<{ ok: boolean; base64?: string; permission?: string; error?: string }>({
      type: "captureScreen",
    });
    if (!cap.ok && cap.permission === "screen") {
      throw new Error("PERMISSION_SCREEN:Izin Screen Recording dibutuhkan agar Visi bisa melihat layar.");
    }
    if (cap.ok && cap.base64) screenshotBase64 = cap.base64;
  }

  const model = settings.model.trim() || DEFAULT_MODELS[settings.provider];

  if (settings.provider === "gemini") {
    if (!settings.apiKey.trim()) throw new Error("Isi API key Gemini di Settings.");
    const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(settings.apiKey.trim())}`;
    const userParts: Record<string, unknown>[] = [{ text: `${contextPrefix}${userText}` }];
    if (screenshotBase64) userParts.push({ inlineData: { mimeType: "image/jpeg", data: screenshotBase64 } });
    const contents = [
      ...history.slice(-8).map((m) => ({ role: m.role === "user" ? "user" : "model", parts: [{ text: m.text }] })),
      { role: "user", parts: userParts },
    ];
    const tools = [{
      functionDeclarations: [{
        name: "express",
        description: "Set facial expression (-1..1 PAD) and gesture.",
        parameters: {
          type: "OBJECT",
          properties: {
            pleasure: { type: "NUMBER" },
            arousal: { type: "NUMBER" },
            dominance: { type: "NUMBER" },
            hold: { type: "NUMBER" },
            gesture: { type: "STRING", enum: [...ACCENT_NAMES] },
          },
          required: ["pleasure", "arousal", "dominance"],
        },
      }],
    }];
    const res = await hostPostJson(url, { "Content-Type": "application/json" }, {
      systemInstruction: { parts: [{ text: sysPrompt }] },
      contents,
      tools,
    });
    if (!res.ok) throw new Error(`Gemini (${res.status})`);
    const data = JSON.parse(res.body);
    const parts = data?.candidates?.[0]?.content?.parts ?? [];
    const fnCall = parts.find((p: { functionCall?: unknown }) => p.functionCall)?.functionCall;
    let reply = parts.filter((p: { text?: string }) => typeof p.text === "string").map((p: { text: string }) => p.text).join("").trim();
    let expr: ExpressionCommand | undefined;
    let label: string | undefined;
    if (fnCall?.args) {
      const a = fnCall.args;
      expr = {
        pleasure: clamp(Number(a.pleasure) || 0),
        arousal: clamp(Number(a.arousal) || 0),
        dominance: clamp(Number(a.dominance) || 0),
        hold: typeof a.hold === "number" ? a.hold : 5,
        gesture: VALID_GESTURES.has(a.gesture) ? (a.gesture as AccentName) : undefined,
      };
      label = expr.gesture ?? "express";
    }
    if (!reply && fnCall) {
      const follow = await hostPostJson(url, { "Content-Type": "application/json" }, {
        systemInstruction: { parts: [{ text: sysPrompt }] },
        contents: [...contents, { role: "model", parts }, { role: "user", parts: [{ functionResponse: { name: fnCall.name, response: { result: "ok" } } }] }],
        tools,
      });
      if (follow.ok) {
        reply = (JSON.parse(follow.body)?.candidates?.[0]?.content?.parts ?? [])
          .filter((p: { text?: string }) => typeof p.text === "string")
          .map((p: { text: string }) => p.text).join("").trim();
      }
    }
    return { reply: reply || "(tersenyum)", expr, label, elapsedMs: Math.round(performance.now() - startedAt) };
  }

  if (settings.provider === "openai" || settings.provider === "ollama" || settings.provider === "mlx-local") {
    const isOllama = settings.provider === "ollama";
    const isMlx = settings.provider === "mlx-local";
    if (!isOllama && !isMlx && !settings.apiKey.trim()) throw new Error("Isi API key OpenAI di Settings.");
    if (isMlx) {
      // Ensure local M5 MLX server is running lazily on demand!
      const st = await invokeHost<{ ok?: boolean; running?: boolean; error?: string }>({
        type: "mlxControl",
        action: "start",
        model,
      });
      if (!st?.running) {
        throw new Error(st?.error || "MLX Local belum aktif. Klik Start MLX di Settings → AI.");
      }
    }
    const base = isMlx
      ? "http://127.0.0.1:11435/v1"
      : isOllama
        ? (settings.baseUrl.trim() || "http://127.0.0.1:11434").replace(/\/$/, "") + "/v1"
        : "https://api.openai.com/v1";
    const headers: Record<string, string> = { "Content-Type": "application/json" };
    if (!isOllama && !isMlx) headers.Authorization = `Bearer ${settings.apiKey.trim()}`;
    const userContent = screenshotBase64
      ? [{ type: "text", text: `${contextPrefix}${userText}` }, { type: "image_url", image_url: { url: `data:image/jpeg;base64,${screenshotBase64}` } }]
      : `${contextPrefix}${userText}`;
    const useJsonPrompt = isMlx || isOllama;
    const messages: Record<string, unknown>[] = [
      { role: "system", content: useJsonPrompt ? cliPrompt : sysPrompt },
      ...history.slice(-8).map((m) => ({ role: m.role, content: m.text })),
      { role: "user", content: userContent },
    ];
    const reqBody: Record<string, unknown> = { model, messages };
    if (!useJsonPrompt) {
      reqBody.tools = [{ type: "function", function: { name: "express", description: "Show emotion on face.", parameters: EXPRESS_SCHEMA } }];
    } else {
      reqBody.max_tokens = 320;
      reqBody.temperature = 0.7;
    }
    const res = await hostPostJson(`${base}/chat/completions`, headers, reqBody);
    if (!res.ok) throw new Error(`${settings.provider} (${res.status})`);
    const msg = JSON.parse(res.body)?.choices?.[0]?.message;
    const rawContent: string = (msg?.content ?? "").replace(/<think>[\s\S]*?<\/think>/gi, "").trim();
    if (useJsonPrompt) {
      const parsed = parseCliOutput(rawContent);
      return { ...parsed, elapsedMs: Math.round(performance.now() - startedAt) };
    }
    let reply = rawContent;
    let expr: ExpressionCommand | undefined;
    let label: string | undefined;
    const call = msg?.tool_calls?.[0];
    if (call?.function?.arguments) {
      try {
        const a = JSON.parse(call.function.arguments);
        expr = {
          pleasure: clamp(Number(a.pleasure) || 0),
          arousal: clamp(Number(a.arousal) || 0),
          dominance: clamp(Number(a.dominance) || 0),
          hold: typeof a.hold === "number" ? a.hold : 5,
          gesture: VALID_GESTURES.has(a.gesture) ? (a.gesture as AccentName) : undefined,
        };
        label = expr.gesture ?? "express";
      } catch {
        // ignore
      }
      if (!reply) {
        const follow = await hostPostJson(`${base}/chat/completions`, headers, {
          model,
          messages: [...messages, msg, { role: "tool", tool_call_id: call.id, content: "ok" }],
        });
        if (follow.ok) reply = (JSON.parse(follow.body)?.choices?.[0]?.message?.content ?? "").trim();
      }
    }
    return { reply: reply || "(mengangguk)", expr, label, elapsedMs: Math.round(performance.now() - startedAt) };
  }

  if (settings.provider === "anthropic") {
    if (!settings.apiKey.trim()) throw new Error("Isi API key Anthropic di Settings.");
    const headers = { "Content-Type": "application/json", "x-api-key": settings.apiKey.trim(), "anthropic-version": "2023-06-01" };
    const userContent = screenshotBase64
      ? [{ type: "image", source: { type: "base64", media_type: "image/jpeg", data: screenshotBase64 } }, { type: "text", text: `${contextPrefix}${userText}` }]
      : `${contextPrefix}${userText}`;
    const messages: Record<string, unknown>[] = [...history.slice(-8).map((m) => ({ role: m.role, content: m.text })), { role: "user", content: userContent }];
    const tools = [{ name: "express", description: "Show emotion on face.", input_schema: EXPRESS_SCHEMA }];
    const res = await hostPostJson("https://api.anthropic.com/v1/messages", headers, { model, max_tokens: 300, system: sysPrompt, messages, tools });
    if (!res.ok) throw new Error(`Anthropic (${res.status})`);
    const blocks = JSON.parse(res.body)?.content ?? [];
    const toolUse = blocks.find((b: { type: string }) => b.type === "tool_use");
    let reply = blocks.filter((b: { type: string }) => b.type === "text").map((b: { text: string }) => b.text).join("").trim();
    let expr: ExpressionCommand | undefined;
    let label: string | undefined;
    if (toolUse?.input) {
      const a = toolUse.input;
      expr = {
        pleasure: clamp(Number(a.pleasure) || 0),
        arousal: clamp(Number(a.arousal) || 0),
        dominance: clamp(Number(a.dominance) || 0),
        hold: typeof a.hold === "number" ? a.hold : 5,
        gesture: VALID_GESTURES.has(a.gesture) ? (a.gesture as AccentName) : undefined,
      };
      label = expr.gesture ?? "express";
      if (!reply) {
        const follow = await hostPostJson("https://api.anthropic.com/v1/messages", headers, {
          model,
          max_tokens: 300,
          system: sysPrompt,
          messages: [...messages, { role: "assistant", content: blocks }, { role: "user", content: [{ type: "tool_result", tool_use_id: toolUse.id, content: "ok" }] }],
          tools,
        });
        if (follow.ok) reply = (JSON.parse(follow.body)?.content ?? []).filter((b: { type: string }) => b.type === "text").map((b: { text: string }) => b.text).join("").trim();
      }
    }
    return { reply: reply || "(berkedip)", expr, label, elapsedMs: Math.round(performance.now() - startedAt) };
  }

  return { reply: "Provider belum didukung." };
}

export async function runBrainTurn(opts: {
  userText: string;
  history: ChatMessage[];
  settings: AppSettings;
  includeScreen: boolean;
  appContext?: string;
  liveContext?: string;
  persona?: VoicePersona;
}): Promise<{
  reply: string;
  expr?: ExpressionCommand;
  label?: string;
  elapsedMs?: number;
  usedBackup?: string;
  actions?: AgentProposedAction[];
  effectiveRole: ResolvedRole;
}> {
  const effectiveRole = detectEffectiveRole(opts.settings.agentMode, opts.userText, opts.history);

  // Zero-SPOF Multi-Tier Failover Chain:
  //   Tier 1: Primary Provider (e.g. Antigravity)
  //   Tier 2: Secondary Backup Provider (e.g. ChatGPT/Codex or M5 MLX)
  //   Tier 3: Automatic Offline Pet Rescue (if network/cloud CLIs all fail -> never dead-ends!)
  try {
    const res = await executeProviderTurn({ ...opts, role: effectiveRole });
    return { ...res, effectiveRole };
  } catch (primaryErr) {
    const msg = primaryErr instanceof Error ? primaryErr.message : String(primaryErr);
    const isPerm = msg.startsWith("PERMISSION_SCREEN:");
    const isCancel = /dibatalkan|cancelled|canceled/i.test(msg);
    if (isPerm || isCancel) throw primaryErr;

    const fb = opts.settings.fallbackProvider;
    if (fb && fb !== "none" && fb !== opts.settings.provider) {
      try {
        const backupSettings: AppSettings = {
          ...opts.settings,
          provider: fb,
          model: opts.settings.fallbackModel.trim() || DEFAULT_MODELS[fb],
        };
        const res = await executeProviderTurn({ ...opts, settings: backupSettings, role: effectiveRole });
        return { ...res, usedBackup: fb, effectiveRole };
      } catch (backupErr) {
        const bMsg = backupErr instanceof Error ? backupErr.message : String(backupErr);
        if (/dibatalkan|cancelled|canceled/i.test(bMsg)) throw backupErr;
        // Tier 3 Zero-SPOF fallback: gracefully fall back to offline companion instead of crashing!
        const persona = opts.persona ?? resolvePersona(opts.settings.voicePersonaId);
        const offline = runLocalPet(opts.userText, persona);
        return {
          ...offline,
          reply: `${offline.reply} (Koneksi primary & backup sedang offline: ${msg.slice(0, 72)})`,
          usedBackup: "offline-safe",
          effectiveRole,
        };
      }
    }
    throw primaryErr;
  }
}

export type PadState = Pad;
