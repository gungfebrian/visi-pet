import test from "node:test";
import assert from "node:assert/strict";
import { createVisi } from "visi-react";
import { loadAvatar, saveAvatar, loadChat, saveChat, loadPanel, savePanel } from "../src/pet/persistence.ts";

const data = new Map();
Object.defineProperty(globalThis, "localStorage", { value: {
  getItem: (key) => data.get(key), setItem: (key, value) => data.set(key, value),
} });

test("preset, custom body, spikes, framing, and form survive a transient action", () => {
  data.clear();
  const v = createVisi({ figure: "visitor" });
  v.character({ figure: "warden" });
  saveAvatar({ figure: "warden" }, v.state);
  v.character({ body: "column" });
  saveAvatar({ body: "column" }, v.state);
  v.form("ball");
  saveAvatar({ form: "ball" }, v.state);
  v.form("figure");
  v.speak();
  v.setSpikiness(0.75);
  saveAvatar({ spikiness: 0.75, framing: "face" }, v.state);
  assert.deepEqual(loadAvatar(), { head: "dome", body: "column", spikiness: 0.75, framing: "face", form: "ball" });
});

test("bad data falls back without applying arbitrary fields", () => {
  data.set("visipet_avatar_v1", '{"body":"bogus","spikiness":10,"activity":"working"}');
  assert.deepEqual(loadAvatar(), { head: "capsule", body: "slight", spikiness: 1, framing: "bust", form: "figure" });
  data.set("visipet_chat_v1", "{");
  assert.deepEqual(loadChat(), []);
  savePanel("studio", "visi", true);
  assert.deepEqual(loadPanel(), { tab: "studio", studioSub: "visi", local: true, pilotTier: "balanced", pilotHud: true, skydiveMode: "drive" });
  savePanel("chat", "ai", true, "turbo", false, "guide");
  assert.deepEqual(loadPanel(), { tab: "chat", studioSub: "ai", local: true, pilotTier: "turbo", pilotHud: false, skydiveMode: "guide" });
  savePanel("chat", "ai", true, "eco", true, "ghost");
  assert.deepEqual(loadPanel(), { tab: "chat", studioSub: "ai", local: true, pilotTier: "eco", pilotHud: true, skydiveMode: "ghost" });
  data.set("visipet_panel_v1", '{"tab":"chat","studioSub":"ai","local":true,"pilotTier":"invalid","skydiveMode":"bogus"}');
  assert.deepEqual(loadPanel(), { tab: "chat", studioSub: "ai", local: true, pilotTier: "balanced", pilotHud: true, skydiveMode: "drive" });
});

test("bounded text history excludes approvals and screen content; New Chat clears it", () => {
  const sample = { id: "1", role: "user", text: "baca layar", localOnly: true };
  saveChat([sample, { ...sample, approval: {} }, { ...sample, ephemeral: true }]);
  assert.deepEqual(loadChat(), [sample]);
  const rows = Array.from({ length: 120 }, (_, i) => ({ ...sample, id: String(i) }));
  saveChat(rows);
  assert.deepEqual(loadChat(), rows.slice(-80));
  saveChat(rows.map(row => ({ ...row, text: "x".repeat(50_000) })));
  assert.equal(loadChat().map(row => row.text).join("").length, 256_000);
  saveChat([{ id: "welcome-1", role: "assistant", text: "Hi" }]);
  assert.deepEqual(loadChat(), []);
});
