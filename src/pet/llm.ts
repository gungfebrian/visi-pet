import { ACCENT_NAMES, type AccentName, type Pad } from "visi-react";
import { resolvePersona, type VoicePersona } from "./personas";

export type Provider =
  | "antigravity-cli"
  | "codex-cli"
  | "gemini-cli"
  | "claude-cli"
  | "openai"
  | "gemini"
  | "anthropic"
  | "ollama"
  | "local";

export type VoiceEngineType = "piper" | "omnivoice" | "apple" | "openai";

export type AppSettings = {
  provider: Provider;
  apiKey: string;
  openaiTtsKey: string;
  model: string;
  baseUrl: string;
  // Voice
  autoSpeak: boolean;
  voiceEngine: VoiceEngineType;
  voicePersonaId: string;
  voiceVolume: number; // 0.5 ... 2.5 (50% - 250% Volume Booster)
  appleVoiceName: string;
  appleRateWpm: number;
  openaiVoice: string;
  openaiTtsModel: string;
  omniInstruct: string;
  sttLocale: "id-ID" | "en-US";
  // Alive & Spatial
  aliveEnabled: boolean;
  moveMode: "notch" | "perch" | "pinned" | "roam";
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

export type PermissionKind = "screen" | "microphone" | "speech";

export type ChatMessage = {
  id: string;
  role: "user" | "assistant";
  text: string;
  expression?: string;
  withScreen?: boolean;
  permission?: PermissionKind;
  latencyMs?: number;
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
  "codex-cli": "",
  "gemini-cli": "",
  "claude-cli": "",
  openai: "gpt-4o-mini",
  gemini: "gemini-2.5-flash",
  anthropic: "claude-sonnet-4-5",
  ollama: "llama3.2",
  local: "pet-local",
};

export const ANTIGRAVITY_PRESETS = [
  { id: "gemini-helium-low", label: "Fast (~2s)" },
  { id: "gemini-4-hydrogen-low", label: "Balanced" },
  { id: "gemini-4-neon-medium", label: "Smart" },
] as const;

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
  provider: "antigravity-cli",
  apiKey: "",
  openaiTtsKey: "",
  model: "gemini-helium-low",
  baseUrl: "http://127.0.0.1:11434",
  autoSpeak: true,
  voiceEngine: "piper",
  voicePersonaId: "visi",
  voiceVolume: 1.4,
  appleVoiceName: "Damayanti",
  appleRateWpm: 185,
  openaiVoice: "coral",
  openaiTtsModel: "gpt-4o-mini-tts",
  omniInstruct: "warm friendly natural voice",
  sttLocale: "id-ID",
  aliveEnabled: true,
  moveMode: "notch",
  gazeMode: "page",
  clickThrough: false,
  cursorDodge: false,
  proximityFade: true,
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
    if (!raw) return DEFAULT_SETTINGS;
    return { ...DEFAULT_SETTINGS, ...JSON.parse(raw) };
  } catch {
    return DEFAULT_SETTINGS;
  }
}

export function saveSettings(s: AppSettings) {
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(s));
  } catch {
    // ignore
  }
}

// Convert PAD coordinates into natural OmniVoice emotion instruct
export function instructForExpression(expr?: ExpressionCommand, base?: string): string {
  if (!expr) return base || "warm friendly natural voice";
  const p = expr.pleasure ?? 0;
  const a = expr.arousal ?? 0;
  if (expr.feeling === "angry" || (p < -0.4 && a > 0.4)) return "firm intense frustrated voice";
  if (expr.feeling === "deflated" || (p < -0.4 && a < -0.2)) return "soft gentle empathetic slow voice";
  if (expr.feeling === "startled" || a > 0.75) return "surprised energetic expressive voice";
  if (expr.feeling === "delighted" || (p > 0.6 && a > 0.3)) return "cheerful bright happy warm voice";
  if (expr.feeling === "curious") return "curious engaged friendly voice";
  return base || "warm friendly natural voice";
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

const pending = new Map<string, (res: Record<string, unknown>) => void>();

(window as HostWindow).__visiProxyResolve = (id, res) => {
  const cb = pending.get(id);
  if (cb) {
    pending.delete(id);
    cb(res);
  }
};

export function postHost(msg: Record<string, unknown>) {
  (window as HostWindow).webkit?.messageHandlers?.visiHost?.postMessage(msg);
}

export function invokeHost<T extends Record<string, unknown>>(
  msg: Record<string, unknown>,
): Promise<T> {
  const handler = (window as HostWindow).webkit?.messageHandlers?.visiHost;
  if (!handler) {
    return Promise.resolve({ ok: false, error: "Host macOS tidak terdeteksi." } as unknown as T);
  }
  const id = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  return new Promise((resolve) => {
    pending.set(id, (res) => resolve(res as T));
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

const GUNG_PERSONA =
  "You are Visi, Gung's warm, direct, concise native macOS desktop companion. " +
  "You know Gung is a Computer Engineering student at ITS and Apple Developer Academy Bali learner preparing for iOS and SWE roles (Revolut, Grab, Gojek), " +
  "building Go HyperDispatch, Swift DSA, AdaPenyu, and his real-time audio-driven 3D avatar thesis (TA). " +
  "Be evidence-based and grounded: never fabricate study minutes, commits, or progress, and gently protect his 7-8h sleep habit when it gets late. " +
  "Never use emojis. Reply naturally in 1-3 short spoken-friendly sentences in Gung's language.";

function buildSystemPrompt(persona: VoicePersona): string {
  return `${GUNG_PERSONA} Voice persona (${persona.name}): ${persona.promptStyle} Always call the \`express\` tool to automatically show your emotion.`;
}

function buildCliPrompt(persona: VoicePersona): string {
  return (
    `${GUNG_PERSONA} Voice persona (${persona.name}): ${persona.promptStyle} ` +
    'Output ONLY valid JSON: {"reply":"...","pleasure":0.7,"arousal":0.4,"dominance":0.2,"gesture":"soft-nod"}.'
  );
}

const clamp = (n: number) => Math.max(-1, Math.min(1, n));

function parseCliOutput(raw: string): { reply: string; expr?: ExpressionCommand; label?: string } {
  const cleaned = raw.trim();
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
        if (Number.isFinite(p) && Number.isFinite(a) && Number.isFinite(d)) {
          return {
            reply: obj.reply.trim(),
            expr: { pleasure: clamp(p), arousal: clamp(a), dominance: clamp(d), hold: 5, gesture },
            label: `${gesture}`,
          };
        }
        return { reply: obj.reply.trim() };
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
        ? "Amaze! Amaze! Amaze! Halo Gung! Question? Ready for good good good engineering today? Fist my bump!"
        : "Halo! Aku Visi. Buka Settings untuk pilih Antigravity, ChatGPT, atau suara OmniVoice.",
      expr: { pleasure: 0.9, arousal: 0.7, dominance: 0.4, hold: 4, gesture: "up-nod" },
      label: "delighted",
    };
  }
  if (/(marah|kesal|bete|angry|error|bug|gagal)/.test(lower)) {
    return {
      reply: isRocky
        ? "Bad bad bad bug! Wait... think think think. We engineer fix together, Gung! Yes yes yes!"
        : "Waduh bikin kesel ya. Tarik napas dulu, kita beresin pelan-pelan.",
      expr: { pleasure: -0.9, arousal: 0.9, dominance: 0.85, hold: 4, gesture: "hard-nod" },
      label: "angry",
    };
  }
  if (/(sedih|capek|lelah|sad|tired|galau)/.test(lower)) {
    return {
      reply: isRocky
        ? "You tired, Gung? Humans need sleep! You sleep, I watch! Good good good!"
        : "Istirahat sebentar ya kalau capek. Aku temani dari sini.",
      expr: { pleasure: -0.8, arousal: -0.7, dominance: -0.7, hold: 4, gesture: "soft-nod" },
      label: "deflated",
    };
  }
  if (/(kaget|wow|omg|serius|surprise|whoa)/.test(lower)) {
    return {
      reply: isRocky ? "Amaze! Amaze! Amaze! Cool cool cool!" : "Serius nih? Keren banget!",
      expr: { pleasure: -0.4, arousal: 1.0, dominance: -0.8, hold: 3, gesture: "take" },
      label: "startled",
    };
  }
  if (/(senang|bagus|keren|mantap|love|suka|happy|great|makasih|thanks)/.test(lower)) {
    return {
      reply: isRocky
        ? "Happy happy happy! Cool cool cool, Gung! Fist my bump!"
        : "Seneng banget dengernya! Lanjut terus ya.",
      expr: { pleasure: 1.0, arousal: 0.85, dominance: 0.75, hold: 4, gesture: "up-nod" },
      label: "delighted",
    };
  }
  return {
    reply: isRocky
      ? "Cool cool cool! Listening, Gung! Question? What do we engineer next?"
      : "Siap, aku dengerin! Pilih otak AI di Settings kalau mau ngobrol lebih dalam.",
    expr: { pleasure: 0.65, arousal: 0.3, dominance: 0.2, hold: 4, gesture: "soft-nod" },
    label: "warm",
  };
}

export async function runBrainTurn(opts: {
  userText: string;
  history: ChatMessage[];
  settings: AppSettings;
  includeScreen: boolean;
  appContext?: string;
  liveContext?: string;
  persona?: VoicePersona;
}): Promise<{ reply: string; expr?: ExpressionCommand; label?: string; elapsedMs?: number }> {
  const { userText, history, settings, includeScreen, appContext, liveContext } = opts;
  const persona = opts.persona ?? resolvePersona(settings.voicePersonaId);

  if (settings.provider === "local") {
    await new Promise((r) => setTimeout(r, 240));
    return runLocalPet(userText, persona);
  }

  const startedAt = performance.now();
  const ctxParts = [appContext ? `App: ${appContext}` : "", liveContext || ""].filter(Boolean);
  const contextPrefix = ctxParts.length > 0 ? `[${ctxParts.join(" | ")}] ` : "";
  const sysPrompt = buildSystemPrompt(persona);
  const cliPrompt = buildCliPrompt(persona);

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

  if (settings.provider === "openai" || settings.provider === "ollama") {
    const isOllama = settings.provider === "ollama";
    if (!isOllama && !settings.apiKey.trim()) throw new Error("Isi API key OpenAI di Settings.");
    const base = isOllama ? (settings.baseUrl.trim() || "http://127.0.0.1:11434").replace(/\/$/, "") + "/v1" : "https://api.openai.com/v1";
    const headers: Record<string, string> = { "Content-Type": "application/json" };
    if (!isOllama) headers.Authorization = `Bearer ${settings.apiKey.trim()}`;
    const userContent = screenshotBase64
      ? [{ type: "text", text: `${contextPrefix}${userText}` }, { type: "image_url", image_url: { url: `data:image/jpeg;base64,${screenshotBase64}` } }]
      : `${contextPrefix}${userText}`;
    const messages: Record<string, unknown>[] = [
      { role: "system", content: sysPrompt },
      ...history.slice(-8).map((m) => ({ role: m.role, content: m.text })),
      { role: "user", content: userContent },
    ];
    const tools = [{ type: "function", function: { name: "express", description: "Show emotion on face.", parameters: EXPRESS_SCHEMA } }];
    const res = await hostPostJson(`${base}/chat/completions`, headers, { model, messages, tools });
    if (!res.ok) throw new Error(`${settings.provider} (${res.status})`);
    const msg = JSON.parse(res.body)?.choices?.[0]?.message;
    let reply: string = (msg?.content ?? "").trim();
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

export type PadState = Pad;
