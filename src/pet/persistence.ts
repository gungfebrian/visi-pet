import { BODY_NAMES, HEAD_NAMES, type BodyName, type HeadName } from "visi-react";
import type { ChatMessage } from "./llm";

const AVATAR = "visipet_avatar_v1";
const CHAT = "visipet_chat_v1";
const PANEL = "visipet_panel_v1";
const SHORTCUTS = "visipet_shortcuts_v1";

function read(key: string) {
  try { return JSON.parse(localStorage.getItem(key) ?? "null"); }
  catch { return null; }
}

function write(key: string, value: unknown) {
  try {
    localStorage.setItem(key, JSON.stringify(value));
    return true;
  } catch { return false; }
}

type Avatar = {
  head: HeadName;
  body: BodyName;
  framing: "face" | "bust";
  form: "ball" | "figure";
  spikiness: number;
};

export function loadAvatar(): Avatar {
  const s = read(AVATAR);
  return {
    head: HEAD_NAMES.includes(s?.head) ? s.head : "capsule",
    body: BODY_NAMES.includes(s?.body) ? s.body : "slight",
    framing: s?.framing === "face" ? "face" : "bust",
    form: s?.form === "ball" ? "ball" : "figure",
    spikiness: Number.isFinite(s?.spikiness) ? Math.max(0, Math.min(1, s.spikiness)) : 0.3,
  };
}

// Only explicit choices survive. Work, speech, gestures and hooks can change the live store.
export function saveAvatar(cmd: Record<string, unknown>, live: Pick<Avatar, "head" | "body" | "spikiness">) {
  const saved = loadAvatar();
  if (cmd.figure || cmd.head) saved.head = live.head;
  if (cmd.figure || cmd.body) saved.body = live.body;
  if (cmd.form === "ball" || cmd.form === "figure") saved.form = cmd.form;
  if (cmd.framing === "face" || cmd.framing === "bust") saved.framing = cmd.framing;
  if (typeof cmd.spikiness === "number") saved.spikiness = live.spikiness;
  return write(AVATAR, saved);
}

export type Tab = "chat" | "focus" | "tasks" | "studio";
export type StudioSub = "ai" | "connectors" | "voice" | "visi" | "system";
export type PilotTier = "eco" | "balanced" | "turbo";
export type SkydiveMode = "drive" | "guide" | "ghost";

export function loadPanel(): { tab: Tab; studioSub: StudioSub; local: boolean; pilotTier: PilotTier; pilotHud: boolean; skydiveMode: SkydiveMode } {
  const s = read(PANEL);
  return {
    tab: ["chat", "focus", "tasks", "studio"].includes(s?.tab) ? s.tab : "chat",
    studioSub: ["ai", "connectors", "voice", "visi", "system"].includes(s?.studioSub) ? s.studioSub : "ai",
    local: s?.local === true,
    pilotTier: s?.pilotTier === "eco" || s?.pilotTier === "turbo" ? s.pilotTier : "balanced",
    pilotHud: s?.pilotHud !== false,
    skydiveMode: s?.skydiveMode === "guide" || s?.skydiveMode === "ghost" ? s.skydiveMode : "drive",
  };
}

export function savePanel(
  tab: Tab,
  studioSub: StudioSub,
  local: boolean,
  pilotTier: PilotTier = "balanced",
  pilotHud = true,
  skydiveMode: SkydiveMode = "drive",
) {
  return write(PANEL, { tab, studioSub, local, pilotTier, pilotHud, skydiveMode });
}

// Text only. Never rehydrate approvals, screen attachments, pending actions or jobs.
function transcript(rows: unknown): ChatMessage[] {
  if (!Array.isArray(rows)) return [];
  let remaining = 256_000;
  const result: ChatMessage[] = [];
  for (const row of rows.slice(-80).reverse()) {
    if (row?.approval || row?.ephemeral || typeof row?.text !== "string" ||
        typeof row.id !== "string" || row.id.startsWith("welcome") ||
        (row.role !== "user" && row.role !== "assistant")) continue;
    const text = row.text.slice(0, Math.min(32_000, remaining));
    result.push({ id: row.id.slice(0, 100), role: row.role, text, localOnly: row.localOnly === true });
    remaining -= text.length;
    if (!remaining) break;
  }
  return result.reverse();
}

export function loadChat() { return transcript(read(CHAT)); }
export function saveChat(messages: ChatMessage[]) { return write(CHAT, transcript(messages)); }

export type ShortcutTarget =
  | "notion_write"
  | "calendar_create"
  | "whatsapp_send"
  | "safari_open"
  | "safari_clip_notion"
  | "antigravity_mcp"
  | "open_url";

export type CustomShortcut = {
  id: string;
  trigger: string;
  target: ShortcutTarget;
  template: string;
  enabled: boolean;
};

const VALID_SHORTCUT_TARGETS: readonly ShortcutTarget[] = [
  "notion_write",
  "calendar_create",
  "whatsapp_send",
  "safari_open",
  "safari_clip_notion",
  "antigravity_mcp",
  "open_url",
];

export const DEFAULT_SHORTCUTS: CustomShortcut[] = [
  {
    id: "sc-log-ide",
    trigger: "log ide",
    target: "notion_write",
    template: "Ide: {arg}",
    enabled: true,
  },
  {
    id: "sc-bookmark",
    trigger: "bookmark",
    target: "safari_clip_notion",
    template: "",
    enabled: true,
  },
  {
    id: "sc-catat-notion",
    trigger: "catat notion",
    target: "notion_write",
    template: "{arg}",
    enabled: true,
  },
];

function sanitizeShortcut(raw: unknown): CustomShortcut | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Record<string, unknown>;
  const id = typeof r.id === "string" && r.id.trim() ? r.id.trim().slice(0, 64) : "";
  const trigger = typeof r.trigger === "string" ? r.trigger.trim().slice(0, 80) : "";
  const target = VALID_SHORTCUT_TARGETS.includes(r.target as ShortcutTarget)
    ? (r.target as ShortcutTarget)
    : null;
  if (!id || !trigger || !target) return null;
  const template = typeof r.template === "string" ? r.template.slice(0, 240) : "";
  const enabled = r.enabled !== false;
  return { id, trigger, target, template, enabled };
}

export function loadShortcuts(): CustomShortcut[] {
  try {
    const raw = localStorage.getItem(SHORTCUTS);
    if (raw === null) return DEFAULT_SHORTCUTS.map((s) => ({ ...s }));
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return DEFAULT_SHORTCUTS.map((s) => ({ ...s }));
    return parsed
      .map(sanitizeShortcut)
      .filter((item): item is CustomShortcut => item !== null)
      .slice(0, 40);
  } catch {
    return DEFAULT_SHORTCUTS.map((s) => ({ ...s }));
  }
}

export function saveShortcuts(list: CustomShortcut[]): boolean {
  const clean = list
    .map(sanitizeShortcut)
    .filter((item): item is CustomShortcut => item !== null)
    .slice(0, 40);
  return write(SHORTCUTS, clean);
}

export type ShortcutMatch = {
  shortcut: CustomShortcut;
  arg: string;
  rendered: string;
};

export function matchCustomShortcut(input: string, list: CustomShortcut[]): ShortcutMatch | null {
  const trimmed = input.trim();
  if (!trimmed || !Array.isArray(list) || list.length === 0) return null;
  const lower = trimmed.toLowerCase();

  const candidates = list
    .filter((sc) => sc.enabled && sc.trigger.trim().length > 0)
    .sort((a, b) => b.trigger.trim().length - a.trigger.trim().length);

  for (const sc of candidates) {
    const trig = sc.trigger.trim().toLowerCase();
    if (lower === trig) {
      const rendered = sc.template.includes("{arg}")
        ? sc.template.replace(/\{arg\}/g, "").trim()
        : sc.template.trim();
      return { shortcut: sc, arg: "", rendered };
    }
    if (lower.startsWith(trig)) {
      const nextChar = trimmed.charAt(trig.length);
      if (nextChar === " " || nextChar === ":" || nextChar === "," || nextChar === "-" || nextChar === "\n") {
        const arg = trimmed.slice(trig.length).replace(/^[\s:,\-]+/, "").trim();
        let rendered: string;
        if (sc.template.includes("{arg}")) {
          rendered = sc.template.replace(/\{arg\}/g, arg).trim();
        } else if (sc.template.trim() && arg) {
          rendered = `${sc.template.trim()} ${arg}`;
        } else {
          rendered = sc.template.trim() || arg;
        }
        return { shortcut: sc, arg, rendered };
      }
    }
  }
  return null;
}
