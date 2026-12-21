import { BODY_NAMES, HEAD_NAMES, type BodyName, type HeadName } from "visi-react";
import type { ChatMessage } from "./llm";

const AVATAR = "visipet_avatar_v1";
const CHAT = "visipet_chat_v1";
const PANEL = "visipet_panel_v1";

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
export type StudioSub = "ai" | "voice" | "visi" | "system";
export type PilotTier = "eco" | "balanced" | "turbo";
export type SkydiveMode = "drive" | "guide" | "ghost";

export function loadPanel(): { tab: Tab; studioSub: StudioSub; local: boolean; pilotTier: PilotTier; pilotHud: boolean; skydiveMode: SkydiveMode } {
  const s = read(PANEL);
  return {
    tab: ["chat", "focus", "tasks", "studio"].includes(s?.tab) ? s.tab : "chat",
    studioSub: ["ai", "voice", "visi", "system"].includes(s?.studioSub) ? s.studioSub : "ai",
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
