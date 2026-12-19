import { useEffect, useRef, useState } from "react";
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
  ANTIGRAVITY_PRESETS,
  DEFAULT_MODELS,
  OPENAI_VOICES,
  instructForExpression,
  invokeHost,
  loadSettings,
  postHost,
  runBrainTurn,
  saveSettings,
  type AppSettings,
  type ChatMessage,
  type ExpressionCommand,
  type PermissionKind,
  type Provider,
  type VoiceEngineType,
} from "./llm";
import {
  DEFAULT_STUDY_SNAPSHOT,
  FocusStudio,
  formatClock,
  type StudySnapshot,
} from "./FocusStudio";
import {
  loadCustomPersonas,
  resolvePersona,
  saveCustomPersonas,
  shapeSpokenDelivery,
  type VoicePersona,
} from "./personas";
import { VoicePersonaDrawer } from "./VoicePersonaDrawer";

type Tab = "chat" | "look" | "life" | "usage" | "settings" | "focus";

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
  localVoices: { piper: boolean; omnivoice: boolean };
  hooksInstalled: boolean;
  launchAtLogin: boolean;
  liquidGlass: boolean;
  agyWarm?: boolean;
  agyAccount?: string;
  permissions?: { microphone: boolean; speech: boolean; screen: boolean };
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

type GlassWindow = Window & {
  __glassEvent?: (ev: Record<string, unknown>) => void;
};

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

// Crisp 1.75px monochrome geometric line icons (matching gungporto)
const Icon = {
  Spark: () => (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 3l2.4 6.6L21 12l-6.6 2.4L12 21l-2.4-6.6L3 12l6.6-2.4Z" />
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
  VolumeOff: () => (
    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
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
};

const PROVIDER_LINKS: Record<Provider, { label: string; url: string; switchKey?: string }> = {
  "antigravity-cli": { label: "Antigravity Portal", url: "https://antigravity.google", switchKey: "antigravity" },
  "codex-cli": { label: "ChatGPT / OpenAI", url: "https://chatgpt.com", switchKey: "codex" },
  "gemini-cli": { label: "Google AI Studio", url: "https://aistudio.google.com/apikey", switchKey: "gemini" },
  "claude-cli": { label: "Claude Console", url: "https://claude.ai", switchKey: "claude" },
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
  const [tab, setTab] = useState<Tab>("chat");
  const [settings, setSettings] = useState<AppSettings>(() => loadSettings());
  const [sysInfo, setSysInfo] = useState<SystemInfo>({
    clis: { antigravity: false, codex: false, gemini: false, claude: false },
    localVoices: { piper: false, omnivoice: false },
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
  const [customPersonas, setCustomPersonas] = useState<VoicePersona[]>(() => loadCustomPersonas());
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

  const [messages, setMessages] = useState<ChatMessage[]>([
    {
      id: "welcome",
      role: "assistant",
      text: "Halo Gung. Tekan ⌃⌥M untuk voice command, ⌃⌥F untuk Focus Studio, atau langsung ngobrol di sini.",
    },
  ]);
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [includeScreen, setIncludeScreen] = useState(false);
  const [listening, setListening] = useState(false);
  const [speaking, setSpeaking] = useState(false);

  const listRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const settingsRef = useRef(settings);
  settingsRef.current = settings;
  const submitPromptRef = useRef<(rawText?: string) => Promise<void>>(async () => {});
  const turnSeqRef = useRef(0);
  const stateFlagsRef = useRef({ busy: false, listening: false, speaking: false });
  stateFlagsRef.current = { busy, listening, speaking };

  const sendVisi = (cmd: Record<string, unknown>) => postHost({ type: "visiCmd", cmd });

  function updateSettings(patch: Partial<AppSettings>) {
    setSettings((prev) => {
      const next = { ...prev, ...patch };
      saveSettings(next);
      return next;
    });
  }

  function refreshUsage(force = false) {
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

  // Sync active voice & persona prefs to Swift so study announcements, alarms, voice commands, and speaking choreography ALWAYS match!
  useEffect(() => {
    const persona = resolvePersona(settings.voicePersonaId, customPersonas);
    const lang = settings.sttLocale.startsWith("id") ? "id" : "en";
    const openaiKey =
      settings.openaiTtsKey.trim() || (settings.provider === "openai" ? settings.apiKey.trim() : "");
    postHost({
      type: "syncVoicePrefs",
      personaId: persona.id,
      engine: settings.voiceEngine,
      fx: persona.voiceFx || "none",
      appleVoice: persona.appleVoice || settings.appleVoiceName,
      appleRateWpm: persona.appleRateWpm ?? settings.appleRateWpm,
      omniInstruct: persona.omniInstruct || settings.omniInstruct,
      refAudio: persona.refAudioPath || "",
      refText: persona.refText || "",
      language: lang,
      openaiVoice: persona.openaiVoice || settings.openaiVoice,
      openaiModel: settings.openaiTtsModel,
      openaiKey,
      autoSpeak: settings.autoSpeak,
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
    settings.openaiVoice,
    settings.openaiTtsModel,
    settings.openaiTtsKey,
    settings.apiKey,
    settings.provider,
    settings.autoSpeak,
    customPersonas,
  ]);

  // Initial system info + usage load + auto-connect Antigravity login when available
  useEffect(() => {
    invokeHost<SystemInfo & { ok?: boolean }>({ type: "getSystemInfo" }).then((info) => {
      if (info && info.ok) {
        setSysInfo(info);
        if (settingsRef.current.provider === "local" && info.clis?.antigravity) {
          updateSettings({ provider: "antigravity-cli", model: DEFAULT_MODELS["antigravity-cli"] });
        }
        // Auto-fallback voice engine cleanly if Piper isn't installed
        if (settingsRef.current.voiceEngine === "piper" && !info.localVoices?.piper) {
          updateSettings({ voiceEngine: "apple" });
        }
      }
    });
    refreshUsage(false);
    refreshStudy();
  }, []);

  // Listen to Swift events
  useEffect(() => {
    const win = window as GlassWindow;
    win.__glassEvent = (ev) => {
      const t = ev.type as string;
      if (t === "petState" && ev.state) setPet(ev.state as PetSnapshot);
      else if (t === "setTab" && typeof ev.tab === "string") setTab(ev.tab as Tab);
      else if (t === "studyState" && ev.snapshot) setStudy(ev.snapshot as StudySnapshot);
      else if (t === "openFocus") {
        setTab("focus");
        refreshStudy();
      } else if (t === "opened") {
        setTimeout(() => inputRef.current?.focus(), 60);
        refreshUsage();
        refreshStudy();
        refreshPermissions();
      } else if (t === "speechState") setSpeaking(Boolean(ev.speaking));
      else if (t === "focusState") refreshStudy();
      else if (t === "appContext") setActiveApp((ev.appName as string) || "macOS");
      else if (t === "moveModeChanged" && typeof ev.moveMode === "string") {
        updateSettings({ moveMode: ev.moveMode as AppSettings["moveMode"] });
      } else if (t === "gazeModeChanged" && typeof ev.gazeMode === "string") {
        updateSettings({ gazeMode: ev.gazeMode as AppSettings["gazeMode"] });
      } else if (t === "clickThroughChanged") {
        updateSettings({ clickThrough: Boolean(ev.enabled) });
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
        refreshUsage(true);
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
        if (typeof ev.listening === "boolean") setListening(ev.listening);
        if (typeof ev.text === "string" && ev.text.trim()) {
          setInput(ev.text);
          if (ev.isFinal) void submitPromptRef.current(ev.text);
        }
        if (typeof ev.error === "string" && ev.error) {
          const perm =
            ev.permission === "microphone" || ev.permission === "speech" || ev.permission === "screen"
              ? (ev.permission as PermissionKind)
              : undefined;
          setMessages((prev) => [
            ...prev,
            { id: `stt-${Date.now()}`, role: "assistant", text: ev.error as string, permission: perm },
          ]);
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
  }, [messages, tab]);

  function cancelBrain() {
    turnSeqRef.current += 1;
    postHost({ type: "cancelBrain" });
    setBusy(false);
    sendVisi({ activity: "idle", pill: null });
  }

  function cancelVoiceListen() {
    postHost({ type: "cancelListen" });
    setListening(false);
    setInput("");
    sendVisi({ activity: "idle", pill: null });
  }

  // Native macOS Esc shortcut: cancels thinking/mic/speech first, otherwise closes panel
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== "Escape") return;
      e.preventDefault();
      const f = stateFlagsRef.current;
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
    const persona = overridePersona ?? resolvePersona(s.voicePersonaId, customPersonasRef.current);
    const clean = shapeSpokenDelivery(text, persona);
    if (!clean) return;
    const lang = s.sttLocale.startsWith("id") ? "id" : "en";
    const openaiKey = s.openaiTtsKey.trim() || (s.provider === "openai" ? s.apiKey.trim() : "");
    const fx = persona.voiceFx || "none";
    const hasRefClone = Boolean(persona.refAudioPath);
    const effectiveEngine =
      hasRefClone && sysInfo.localVoices?.omnivoice ? "omnivoice" : s.voiceEngine;

    if (effectiveEngine === "openai" && openaiKey) {
      postHost({
        type: "speak",
        engine: "openai",
        text: clean,
        voice: persona.openaiVoice || s.openaiVoice,
        model: s.openaiTtsModel,
        apiKey: openaiKey,
        fx,
        volume: s.voiceVolume,
      });
    } else if (effectiveEngine === "piper" || effectiveEngine === "omnivoice") {
      postHost({
        type: "speak",
        engine: effectiveEngine,
        text: clean,
        language: lang,
        instruct: instructForExpression(expr, persona.omniInstruct || s.omniInstruct),
        fx,
        refAudio: persona.refAudioPath || "",
        refText: persona.refText || "",
        volume: s.voiceVolume,
      });
    } else {
      postHost({
        type: "speak",
        engine: "apple",
        text: clean,
        voice: persona.appleVoice || s.appleVoiceName,
        rateWpm: persona.appleRateWpm ?? s.appleRateWpm,
        fx,
        volume: s.voiceVolume,
      });
    }
  }

  function buildLiveContext(): string {
    const now = new Date();
    const hh = String(now.getHours()).padStart(2, "0");
    const mm = String(now.getMinutes()).padStart(2, "0");
    const late = now.getHours() >= 23 || now.getHours() < 5;
    const parts = [`Time: ${hh}:${mm}${late ? " (late-night sleep guard)" : ""}`];
    if (study.active) {
      const remMin = Math.max(1, Math.ceil(study.active.remainingSec / 60));
      parts.push(`Active ${study.active.phase}: ${study.active.track} (${remMin}m left)`);
    } else if (study.todayNetMin > 0) {
      parts.push(`Study today: ${study.todayNetMin}m (${study.streakDays}d streak)`);
    }
    if (usage.github?.available) {
      parts.push(`GitHub today: ${usage.github.todayCommits ?? 0} commits (${usage.github.streakDays ?? 0}d streak)`);
    }
    return parts.join(" | ");
  }

  async function submitPrompt(rawText?: string) {
    const text = (rawText ?? input).trim();
    if (!text || busy) return;
    setInput("");
    const useScreen = includeScreen;
    setIncludeScreen(false);
    if (listening) postHost({ type: "stopListen" });

    const mySeq = ++turnSeqRef.current;
    const userMsg: ChatMessage = { id: `u-${Date.now()}`, role: "user", text, withScreen: useScreen };
    const snap = [...messages];
    setMessages((prev) => [...prev, userMsg]);
    setBusy(true);

    // 1. Check instant personalized macOS / Visi voice commands first (zero latency!)
    if (!useScreen) {
      const vc = await invokeHost<{ ok?: boolean; handled?: boolean; reply?: string; personaId?: string | null }>({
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
        setMessages((prev) => [
          ...prev,
          { id: `vc-${Date.now()}`, role: "assistant", text: vc.reply!, expression: vc.personaId || "command" },
        ]);
        if (settingsRef.current.autoSpeak) {
          speakText(vc.reply, { pleasure: 0.7, arousal: 0.4 }, overridePersona);
        }
        setBusy(false);
        return;
      }
    }

    sendVisi({ activity: "thinking", pill: useScreen ? "Reading screen..." : "🧠 Thinking...", pillDuration: 0 });

    try {
      const activePersona = resolvePersona(settingsRef.current.voicePersonaId, customPersonasRef.current);
      const { reply, expr, label, elapsedMs } = await runBrainTurn({
        userText: text,
        history: snap,
        settings: settingsRef.current,
        includeScreen: useScreen,
        appContext: activeApp,
        liveContext: buildLiveContext(),
        persona: activePersona,
      });
      if (turnSeqRef.current !== mySeq) return;

      if (typeof elapsedMs === "number") setLastLatencyMs(elapsedMs);
      setMessages((prev) => [
        ...prev,
        { id: `a-${Date.now()}`, role: "assistant", text: reply, expression: label, latencyMs: elapsedMs },
      ]);
      sendVisi({ pill: null });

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
      sendVisi({ activity: "idle", feeling: "unsure", hold: 3, pill: isScreenPerm ? "Need Permission" : "Error", pillDuration: 2200 });
      setMessages((prev) => [
        ...prev,
        {
          id: `e-${Date.now()}`,
          role: "assistant",
          text: cleanMsg,
          permission: isScreenPerm ? "screen" : undefined,
        },
      ]);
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
    openai: "OpenAI",
    gemini: "Gemini API",
    anthropic: "Claude API",
    ollama: "Ollama",
    local: "Local",
  };

  return (
    <div className="glass-shell" onPointerDown={() => postHost({ type: "focusGlass" })}>
      {/* Minimal Monochrome Header — Zero Colored Dots */}
      <header className="header">
        <div className="brand">
          <div className="brand-mark">
            <Icon.Spark />
          </div>
          <div className="brand-text">
            <div className="brand-row">
              <h1>Visi</h1>
              <span className="meta-pill">{providerShort[settings.provider]}</span>
            </div>
            <span className="brand-sub">
              {pet.activity} · {pet.fps} fps
            </span>
          </div>
        </div>

        <div className="header-actions">
          {study.active ? (
            <button
              type="button"
              className={`gpill sm timer-live ${tab === "focus" ? "active" : ""}`}
              onClick={() => {
                setTab((t) => (t === "focus" ? "chat" : "focus"));
                refreshStudy();
              }}
              title={`${study.active.track} — Focus Studio (⌃⌥F)`}
            >
              <Icon.Timer />
              <span>
                {study.active.paused
                  ? "PAUSED"
                  : study.active.phase === "break"
                    ? `BRK ${formatClock(study.active.remainingSec)}`
                    : formatClock(study.active.remainingSec)}
              </span>
            </button>
          ) : (
            <button
              type="button"
              className={`gpill icon-only quiet-trigger ${tab === "focus" ? "active" : ""}`}
              onClick={() => {
                setTab((t) => (t === "focus" ? "chat" : "focus"));
                refreshStudy();
              }}
              title="Focus Studio (⌃⌥F)"
            >
              <Icon.Timer />
            </button>
          )}
          <button
            type="button"
            className={`gpill icon-only ${tab === "settings" ? "active" : ""}`}
            onClick={() => setTab((t) => (t === "settings" ? "chat" : "settings"))}
            title="AI & Voice Settings"
          >
            <Icon.Gear />
          </button>
          <button
            type="button"
            className="gpill icon-only"
            onClick={() => postHost({ type: "closeGlass" })}
            title="Close"
          >
            <Icon.Close />
          </button>
        </div>
      </header>

      {/* Full-Capsule Segmented Navigation */}
      <nav className="seg-dock">
        {(
          [
            ["chat", "Chat", Icon.Chat],
            ["look", "Look", Icon.Palette],
            ["life", "Life", Icon.Pulse],
            ["usage", "Usage", Icon.Chart],
          ] as const
        ).map(([id, label, Ic]) => (
          <button
            key={id}
            type="button"
            className={`seg-tab ${tab === id ? "active" : ""}`}
            onClick={() => {
              setTab(id);
              if (id === "usage") refreshUsage();
            }}
          >
            <Ic />
            <span>{label}</span>
          </button>
        ))}
      </nav>

      {/* TAB 1: CHAT */}
      {tab === "chat" && (
        <>
          <div className="chat-scroll" ref={listRef}>
            {messages.map((m) => (
              <div key={m.id} className={`msg-row ${m.role}`}>
                <div className={`msg ${m.role}`}>{m.text}</div>
                {m.permission && (
                  <button
                    type="button"
                    className="gpill sm perm-action"
                    onClick={() => postHost({ type: "openSystemSettings", pane: m.permission })}
                  >
                    <span>{PERMISSION_CTA[m.permission]}</span>
                    <Icon.External />
                  </button>
                )}
                {(m.expression || typeof m.latencyMs === "number") && (
                  <div className="msg-tag">
                    {[
                      m.expression,
                      typeof m.latencyMs === "number" ? `${(m.latencyMs / 1000).toFixed(1)}s` : null,
                    ]
                      .filter(Boolean)
                      .join(" · ")}
                  </div>
                )}
              </div>
            ))}
            {busy && (
              <div className="msg-row assistant">
                <div className="msg assistant thinking-row">
                  <span>🧠 Thinking...</span>
                  <button type="button" className="cancel-inline" onClick={cancelBrain}>
                    Cancel
                  </button>
                </div>
              </div>
            )}
          </div>

          <form
            className="composer"
            onSubmit={(e) => {
              e.preventDefault();
              void submitPrompt();
            }}
          >
            <button
              type="button"
              className={`gpill icon-only ${includeScreen ? "active" : ""}`}
              onClick={() => {
                if (!includeScreen && sysInfo.permissions && !sysInfo.permissions.screen) {
                  setMessages((prev) => [
                    ...prev,
                    {
                      id: `perm-ss-${Date.now()}`,
                      role: "assistant",
                      text: "Butuh izin Screen Recording supaya Visi bisa melihat layar kamu.",
                      permission: "screen",
                    },
                  ]);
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
              className={`gpill icon-only ${listening ? "recording" : ""}`}
              onClick={() => {
                if (listening) postHost({ type: "stopListen" });
                else {
                  if (speaking) postHost({ type: "stopSpeak" });
                  postHost({ type: "startListen", locale: settings.sttLocale });
                }
              }}
              title={listening ? "Send voice now" : "Voice input (⌃⌥M)"}
            >
              <Icon.Mic />
            </button>
            {listening && (
              <button
                type="button"
                className="gpill icon-only"
                onClick={cancelVoiceListen}
                title="Cancel voice (Esc)"
              >
                <Icon.Close />
              </button>
            )}
            <input
              ref={inputRef}
              className="composer-input"
              value={input}
              onChange={(e) => {
                setInput(e.target.value);
                if (e.target.value.length > 0 && pet.activity === "idle") sendVisi({ activity: "listening" });
                else if (e.target.value.length === 0 && pet.activity === "listening") sendVisi({ activity: "idle" });
              }}
              placeholder={listening ? "Listening..." : includeScreen ? "Ask about screen..." : "Ask Visi..."}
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
                title="Send"
              >
                <Icon.ArrowUp />
              </button>
            )}
          </form>
        </>
      )}

      {/* TAB 2: LOOK (Visual, Zero Clutter) */}
      {tab === "look" && (
        <div className="body-scroll">
          <div className="well">
            <div className="well-head">
              <span className="well-title">State</span>
              <div className="pill-wrap">
                <button
                  type="button"
                  className={`gpill sm ${pet.form === "ball" ? "active" : ""}`}
                  onClick={() => sendVisi({ form: pet.form === "ball" ? "figure" : "ball" })}
                >
                  Ball
                </button>
                <button
                  type="button"
                  className={`gpill sm ${pet.framing === "face" ? "active" : ""}`}
                  onClick={() => sendVisi({ framing: pet.framing === "face" ? "bust" : "face" })}
                >
                  Face
                </button>
              </div>
            </div>
            <div className="pill-wrap">
              {ACTIVITY_NAMES.map((a) => (
                <button
                  key={a}
                  type="button"
                  className={`gpill sm ${pet.activity === a ? "active" : ""}`}
                  onClick={() => sendVisi({ activity: a })}
                >
                  {a}
                </button>
              ))}
            </div>
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Mood</span>
              <button type="button" className="gpill sm" onClick={() => sendVisi({ feeling: null })}>
                Reset
              </button>
            </div>
            <div className="pill-wrap">
              {FEELING_NAMES.map((f) => (
                <button key={f} type="button" className="gpill sm" onClick={() => sendVisi({ feeling: f })}>
                  {f}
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
          </div>

          <div className="well">
            <span className="well-title">Character</span>
            <div className="pill-wrap">
              {FIGURE_NAMES.map((fig) => (
                <button key={fig} type="button" className="gpill sm" onClick={() => sendVisi({ figure: fig })}>
                  {fig}
                </button>
              ))}
            </div>
            <div className="grid-2">
              <div className="field">
                <label>Head</label>
                <select value={pet.head} onChange={(e) => sendVisi({ head: e.target.value as HeadName })}>
                  {HEAD_NAMES.map((h) => <option key={h} value={h}>{h}</option>)}
                </select>
              </div>
              <div className="field">
                <label>Body</label>
                <select value={pet.body} onChange={(e) => sendVisi({ body: e.target.value as BodyName })}>
                  {BODY_NAMES.map((b) => <option key={b} value={b}>{b}</option>)}
                </select>
              </div>
            </div>
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Finish</span>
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
                    className="gpill sm"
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
                onChange={(e) => sendVisi({ spikiness: Number(e.target.value) })}
              />
              <code>{pet.spikiness.toFixed(2)}</code>
            </div>
          </div>

          <div className="well">
            <span className="well-title">Gestures</span>
            <div className="pill-wrap">
              {QUICK_ACCENTS.map((acc) => (
                <button key={acc} type="button" className="gpill sm" onClick={() => sendVisi({ accent: acc })}>
                  {acc}
                </button>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* TAB 3: LIFE (Gaze, Position, Performance, Open at Login) */}
      {tab === "life" && (
        <div className="body-scroll">
          <div className="well">
            <div className="well-head">
              <span className="well-title">Gaze</span>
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

          <div className="well">
            <div className="well-head">
              <span className="well-title">Movement</span>
              <button
                type="button"
                className={`gpill sm ${study.active ? "timer-live" : "quiet-trigger"}`}
                onClick={() => {
                  setTab("focus");
                  refreshStudy();
                }}
                title="Open Focus Studio (⌃⌥F)"
              >
                <Icon.Timer />
                <span>
                  {study.active
                    ? study.active.paused
                      ? "Paused"
                      : study.active.phase === "break"
                        ? `Brk ${formatClock(study.active.remainingSec)}`
                        : formatClock(study.active.remainingSec)
                    : "Studio"}
                </span>
              </button>
            </div>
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

          <div className="well">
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
              <span className="toggle-label">Always on top</span>
              <input
                type="checkbox"
                className="glass-switch"
                checked={settings.alwaysOnTop}
                onChange={(e) => updateSettings({ alwaysOnTop: e.target.checked })}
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
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Performance</span>
              <span className="well-meta">{pet.fps} fps</span>
            </div>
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
          </div>
        </div>
      )}

      {/* TAB 4: USAGE (Codex 5h/Weekly, Antigravity, Claude) */}
      {tab === "usage" && (
        <div className="body-scroll">
          <div className="well">
            <div className="well-head">
              <span className="well-title">
                Codex {usage.codex?.plan ? `· ${usage.codex.plan}` : ""}
              </span>
              <button type="button" className="gpill sm" onClick={() => refreshUsage(true)} disabled={usageLoading}>
                <Icon.Refresh />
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
                    <span>Last tokens</span>
                    <strong>{formatTokens(usage.codex.lastSessionTokens)}</strong>
                  </div>
                </div>
              </>
            ) : (
              <span className="well-meta">No local Codex sessions yet.</span>
            )}
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">
                Antigravity{usage.antigravity?.account ? ` · ${usage.antigravity.account}` : ""}
              </span>
              <span className="meta-pill">
                {usage.antigravity?.cliConnected ? "Login Connected" : usage.antigravity?.hooksActive ? "Hooks synced" : "Offline"}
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
          </div>

          <div className="well">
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
              <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                <span className="well-meta">
                  {usage.github?.available ? `${usage.github.weekCommits ?? 0} this wk` : "Offline"}
                </span>
                <button
                  type="button"
                  className="gpill sm"
                  onClick={() => postHost({ type: "switchAccount", provider: "github" })}
                  title="Switch GitHub account in Terminal"
                >
                  Switch
                </button>
              </div>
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
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Claude Code</span>
              <span className="well-meta">Local log</span>
            </div>
            <div className="stat-grid">
              <div className="stat-cell">
                <span>Today</span>
                <strong>{usage.claude?.today ?? 0}</strong>
              </div>
              <div className="stat-cell">
                <span>7 days</span>
                <strong>{usage.claude?.week ?? 0}</strong>
              </div>
              <div className="stat-cell">
                <span>Shortcut</span>
                <strong>⌃⌥V</strong>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* FOCUS STUDIO (Study Block, Pomodoro, Weekly Pillars, Alarms) */}
      {tab === "focus" && <FocusStudio snapshot={study} />}

      {/* SETTINGS (AI Brain, Account Switcher, Permissions, Speed Harness, Voice) */}
      {tab === "settings" && (
        <div className="body-scroll">
          <div className="well">
            <div className="well-head">
              <span className="well-title">AI Brain & Accounts</span>
              <span className="meta-pill">
                {settings.provider === "antigravity-cli"
                  ? sysInfo.agyAccount || (sysInfo.agyWarm ? "Warm" : "Standby")
                  : providerShort[settings.provider]}
              </span>
            </div>
            <div className="field">
              <label>Provider</label>
              <select
                value={settings.provider}
                onChange={(e) => {
                  const p = e.target.value as Provider;
                  const nextModel = DEFAULT_MODELS[p];
                  updateSettings({ provider: p, model: nextModel });
                  if (p === "antigravity-cli") {
                    postHost({ type: "warmBrain", model: nextModel });
                  }
                }}
              >
                <optgroup label="Account Login (CLI)">
                  <option value="antigravity-cli">Antigravity Login{sysInfo.clis.antigravity ? " ✓" : ""}</option>
                  <option value="codex-cli">ChatGPT / OpenAI Login{sysInfo.clis.codex ? " ✓" : ""}</option>
                  <option value="gemini-cli">Google Gemini Login{sysInfo.clis.gemini ? " ✓" : ""}</option>
                  <option value="claude-cli">Claude Login{sysInfo.clis.claude ? " ✓" : ""}</option>
                </optgroup>
                <optgroup label="Direct API">
                  <option value="openai">OpenAI API</option>
                  <option value="gemini">Gemini API</option>
                  <option value="anthropic">Anthropic API</option>
                  <option value="ollama">Ollama Local</option>
                  <option value="local">Offline Pet</option>
                </optgroup>
              </select>
            </div>

            {settings.provider === "antigravity-cli" && (
              <div className="field">
                <label>Antigravity Speed</label>
                <div className="seg-mini cols-3">
                  {ANTIGRAVITY_PRESETS.map((preset) => {
                    const activeModel = settings.model.trim() || DEFAULT_MODELS["antigravity-cli"];
                    return (
                      <button
                        key={preset.id}
                        type="button"
                        className={activeModel === preset.id ? "active" : ""}
                        onClick={() => {
                          updateSettings({ model: preset.id });
                          postHost({ type: "warmBrain", model: preset.id });
                        }}
                      >
                        {preset.label}
                      </button>
                    );
                  })}
                </div>
              </div>
            )}

            {settings.provider !== "local" && (
              <div className="field">
                <label>Model</label>
                <input
                  type="text"
                  value={settings.model}
                  onChange={(e) => updateSettings({ model: e.target.value })}
                  placeholder={DEFAULT_MODELS[settings.provider] || "default"}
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

            <div className="link-row">
              {PROVIDER_LINKS[settings.provider].switchKey && (
                <button
                  type="button"
                  className="gpill sm"
                  onClick={() =>
                    postHost({
                      type: "switchAccount",
                      provider: PROVIDER_LINKS[settings.provider].switchKey,
                    })
                  }
                >
                  Switch Account
                </button>
              )}
              {settings.provider === "antigravity-cli" && (
                <button
                  type="button"
                  className="gpill sm"
                  onClick={() => postHost({ type: "switchAccount", provider: "reset-worker" })}
                  title="Reconnect warm worker after switching account"
                >
                  Refresh Login
                </button>
              )}
              <button
                type="button"
                className="gpill sm ext-pill"
                onClick={() => postHost({ type: "openURL", url: PROVIDER_LINKS[settings.provider].url })}
              >
                <span>{PROVIDER_LINKS[settings.provider].label}</span>
                <Icon.External />
              </button>
            </div>
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">macOS Permissions</span>
              <button type="button" className="gpill sm" onClick={refreshPermissions} title="Recheck permissions">
                <Icon.Refresh />
              </button>
            </div>
            {(
              [
                ["screen", "Screen Recording (SS)", sysInfo.permissions?.screen],
                ["microphone", "Microphone (Voice)", sysInfo.permissions?.microphone],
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
                  className={`gpill sm ${granted ? "" : "active"}`}
                  onClick={() => postHost({ type: "openSystemSettings", pane })}
                >
                  <span>Settings</span>
                  <Icon.External />
                </button>
              </div>
            ))}
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Performance Harness</span>
              <button
                type="button"
                className="gpill sm"
                disabled={harnessBusy}
                onClick={runSpeedHarness}
              >
                {harnessBusy ? "Testing..." : "Run Speed Test"}
              </button>
            </div>
            <div className="stat-grid">
              <div className="stat-cell">
                <span>AI Latency</span>
                <strong>{lastLatencyMs !== null ? `${(lastLatencyMs / 1000).toFixed(2)}s` : "--"}</strong>
              </div>
              <div className="stat-cell">
                <span>WebGL</span>
                <strong>{pet.fps} fps</strong>
              </div>
              <div className="stat-cell">
                <span>Worker</span>
                <strong>{sysInfo.agyWarm ? "Warm" : "Cold"}</strong>
              </div>
            </div>
            <div className="link-row">
              <button
                type="button"
                className="gpill sm ext-pill"
                onClick={() => postHost({ type: "openURL", url: "https://www.notion.so" })}
              >
                <span>Notion</span>
                <Icon.External />
              </button>
              <button
                type="button"
                className="gpill sm ext-pill"
                onClick={() => postHost({ type: "openURL", url: "https://github.com/gungfebrian" })}
              >
                <span>GitHub</span>
                <Icon.External />
              </button>
              <button
                type="button"
                className="gpill sm"
                onClick={() => postHost({ type: "openSystemSettings", pane: "login" })}
              >
                Login Items
              </button>
            </div>
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Voice</span>
              <input
                type="checkbox"
                className="glass-switch"
                checked={settings.autoSpeak}
                onChange={(e) => updateSettings({ autoSpeak: e.target.checked })}
                title="Auto-speak replies"
              />
            </div>

            <div className="seg-mini cols-4">
              {(
                [
                  ["piper", "Piper ID"],
                  ["omnivoice", "OmniVoice"],
                  ["apple", "Apple"],
                  ["openai", "OpenAI"],
                ] as [VoiceEngineType, string][]
              ).map(([eng, label]) => (
                <button
                  key={eng}
                  type="button"
                  className={settings.voiceEngine === eng ? "active" : ""}
                  onClick={() => updateSettings({ voiceEngine: eng })}
                >
                  {label}
                </button>
              ))}
            </div>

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

            <VoicePersonaDrawer
              activeId={settings.voicePersonaId}
              customPersonas={customPersonas}
              onSelect={(p) => {
                updateSettings({
                  voicePersonaId: p.id,
                  omniInstruct: p.omniInstruct,
                  ...(p.appleVoice ? { appleVoiceName: p.appleVoice } : {}),
                  ...(p.appleRateWpm ? { appleRateWpm: p.appleRateWpm } : {}),
                  ...(p.openaiVoice ? { openaiVoice: p.openaiVoice } : {}),
                });
              }}
              onSaveCustom={(nextList, selectId) => {
                setCustomPersonas(nextList);
                saveCustomPersonas(nextList);
                if (selectId) {
                  const chosen = resolvePersona(selectId, nextList);
                  updateSettings({ voicePersonaId: chosen.id, omniInstruct: chosen.omniInstruct });
                }
              }}
              onPreview={(p) => {
                sendVisi({ feeling: "delighted", hold: 3.5, accent: "up-nod", pill: p.name, pillDuration: 2600 });
                const sample = settings.sttLocale === "id-ID" ? p.sampleLineId : p.sampleLineEn;
                speakText(sample, { pleasure: 0.85, arousal: 0.6 }, p);
              }}
            />

            {settings.voiceEngine === "omnivoice" && (
              <div className="field">
                <label>Voice style (OmniVoice MLX)</label>
                <input
                  type="text"
                  value={settings.omniInstruct}
                  onChange={(e) => updateSettings({ omniInstruct: e.target.value })}
                />
              </div>
            )}

            {settings.voiceEngine === "apple" && (
              <>
                <div className="field">
                  <label>Voice</label>
                  <select
                    value={settings.appleVoiceName}
                    onChange={(e) => updateSettings({ appleVoiceName: e.target.value })}
                  >
                    {sysInfo.voices.length === 0 && <option value="Damayanti">Damayanti</option>}
                    {sysInfo.voices.map((v) => (
                      <option key={`${v.id}-${v.lang}`} value={v.id}>
                        {v.name}
                      </option>
                    ))}
                  </select>
                </div>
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
              </>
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
                      {OPENAI_VOICES.map((v) => <option key={v} value={v}>{v}</option>)}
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

            <div className="grid-2">
              <div className="field">
                <label>Language</label>
                <select
                  value={settings.sttLocale}
                  onChange={(e) => updateSettings({ sttLocale: e.target.value as "id-ID" | "en-US" })}
                >
                  <option value="id-ID">Indonesia</option>
                  <option value="en-US">English</option>
                </select>
              </div>
              <div className="field" style={{ justifyContent: "flex-end" }}>
                <button
                  type="button"
                  className="gpill emerald"
                  style={{ height: 34 }}
                  onClick={() => {
                    const activeP = resolvePersona(settings.voicePersonaId, customPersonas);
                    sendVisi({ feeling: "delighted", hold: 3.5, accent: "up-nod", pill: activeP.name, pillDuration: 2600 });
                    speakText(
                      settings.sttLocale === "id-ID" ? activeP.sampleLineId : activeP.sampleLineEn,
                      { pleasure: 0.8, arousal: 0.55 },
                      activeP,
                    );
                  }}
                >
                  Test Voice
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
