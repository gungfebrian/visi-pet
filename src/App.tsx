import { useEffect, useMemo, useRef, useState } from "react";
import {
  ACCENT_NAMES,
  ACTIVITY_NAMES,
  BODY_NAMES,
  FEELING_NAMES,
  FIGURE_NAMES,
  HEAD_NAMES,
  Visi,
  createVisi,
  expressTool,
  useVisi,
  type AccentName,
  type Activity,
  type BodyName,
  type FeelingName,
  type FigureName,
  type HeadName,
  type Pad,
} from "visi-react";

const LISTENING_ACCENTS = new Set<AccentName>(["soft-nod", "tilt", "shake", "glance"]);

const SAMPLE_TOOL_CALLS: { label: string; payload: Record<string, unknown> }[] = [
  {
    label: "Penasaran + Tilt",
    payload: { pleasure: 0.8, arousal: 0.7, dominance: -0.5, gesture: "tilt" },
  },
  {
    label: "Senang (3 dtk) + Up-nod",
    payload: { pleasure: 0.95, arousal: 0.85, dominance: 0.7, hold: 3, gesture: "up-nod" },
  },
  {
    label: "Kaget + Take",
    payload: { pleasure: -0.8, arousal: 1, dominance: -0.9, hold: 2.5, gesture: "take" },
  },
  {
    label: "Tegas + Hard-nod",
    payload: { pleasure: -0.4, arousal: 0.8, dominance: 0.9, gesture: "hard-nod" },
  },
];

export function App() {
  const [visi] = useState(() =>
    createVisi({
      figure: "visitor",
      restingMood: "calm",
      spikiness: 0.3,
    }),
  );
  const express = useMemo(() => expressTool(visi), [visi]);
  const state = useVisi(visi);

  const [framing, setFraming] = useState<"bust" | "face">("bust");
  const [still, setStill] = useState(false);
  const [lookAtButton, setLookAtButton] = useState(false);
  const [activeFeeling, setActiveFeeling] = useState<FeelingName | "custom" | null>(null);
  const [pad, setPad] = useState<Pad>({ pleasure: 0.7, arousal: -1, dominance: 0.4 });
  const [voiceSim, setVoiceSim] = useState(false);
  const [charError, setCharError] = useState<string | null>(null);
  const [toolInput, setToolInput] = useState(() =>
    JSON.stringify(SAMPLE_TOOL_CALLS[0].payload, null, 2),
  );
  const [toolOutput, setToolOutput] = useState<string>(
    'Klik "Jalankan express.run()" untuk mensimulasikan tool call dari LLM.',
  );

  const targetButtonRef = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!voiceSim || state.activity !== "speaking") {
      visi.voice(null);
      return;
    }
    let raf = 0;
    const start = performance.now();
    const tick = (now: number) => {
      const t = (now - start) / 1000;
      const syllable = Math.max(0, Math.sin(t * 14) * 0.5 + 0.5);
      const envelope = Math.sin(t * 2.2) > -0.35 ? 1 : 0;
      visi.voice(envelope * (0.25 + 0.75 * syllable));
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => {
      cancelAnimationFrame(raf);
      visi.voice(null);
    };
  }, [voiceSim, state.activity, visi]);

  function setActivity(activity: Activity) {
    if (activity === "idle") visi.idle();
    else if (activity === "listening") visi.listen();
    else if (activity === "thinking") visi.think();
    else if (activity === "speaking") visi.speak();
    else if (activity === "working") visi.work();
  }

  function handleFeeling(name: FeelingName) {
    setActiveFeeling(name);
    visi.feel(name);
    const current = visi.state.feeling;
    if (current) {
      setPad({
        pleasure: Number(current.pleasure.toFixed(2)),
        arousal: Number(current.arousal.toFixed(2)),
        dominance: Number(current.dominance.toFixed(2)),
      });
    }
  }

  function handlePadChange(axis: keyof Pad, value: number) {
    const next = { ...pad, [axis]: value };
    setPad(next);
    setActiveFeeling("custom");
    visi.feel(next);
  }

  function handleAccent(kind?: AccentName) {
    if (state.form !== "figure") {
      visi.form("figure");
    }
    const isListeningAllowed = kind !== undefined && LISTENING_ACCENTS.has(kind);
    if (state.activity !== "speaking" && !(state.activity === "listening" && isListeningAllowed)) {
      visi.speak();
    }
    visi.accent(kind);
  }

  function handleCharacter(change: { figure?: FigureName; head?: HeadName; body?: BodyName }) {
    try {
      setCharError(null);
      visi.character(change);
    } catch (err) {
      setCharError(err instanceof Error ? err.message : String(err));
    }
  }

  function runExpressTool(raw?: string) {
    const text = raw ?? toolInput;
    const result = express.run(text);
    setToolOutput(result);
    const current = visi.state.feeling;
    if (current) {
      setActiveFeeling("custom");
      setPad({
        pleasure: Number(current.pleasure.toFixed(2)),
        arousal: Number(current.arousal.toFixed(2)),
        dominance: Number(current.dominance.toFixed(2)),
      });
    }
  }

  const shownPad = state.feeling ?? state.restingMood;

  return (
    <div className="layout">
      <section className="stage-col">
        <div className="stage-header">
          <div className="brand">
            <h1>Visi Playground</h1>
            <p>Gerakkan mouse di layar agar mata & kepala Visi mengikuti kursor.</p>
          </div>
          <div className="pill-grid">
            <button
              type="button"
              className={framing === "bust" ? "active" : ""}
              onClick={() => setFraming("bust")}
            >
              Bust
            </button>
            <button
              type="button"
              className={framing === "face" ? "active" : ""}
              onClick={() => setFraming("face")}
            >
              Face
            </button>
          </div>
        </div>

        <div className="canvas-frame">
          <Visi
            visi={visi}
            framing={framing}
            still={still}
            target={lookAtButton ? targetButtonRef : null}
          />
        </div>

        <div className="stage-actions">
          <button
            ref={targetButtonRef}
            type="button"
            className={lookAtButton ? "primary" : ""}
            onClick={() => setLookAtButton((v) => !v)}
          >
            {lookAtButton ? "👀 Sedang melihat tombol ini (lepas)" : "🎯 Suruh Visi lihat tombol ini"}
          </button>

          <button
            type="button"
            className={state.form === "ball" ? "active" : ""}
            onClick={() => visi.form(state.form === "ball" ? "figure" : "ball")}
          >
            Form: {state.form}
          </button>

          <button
            type="button"
            className={still ? "active" : ""}
            onClick={() => setStill((v) => !v)}
          >
            {still ? "⏸ Still (Diam)" : "▶ Animasi Aktif"}
          </button>

          <button
            type="button"
            className={voiceSim ? "active" : ""}
            onClick={() => {
              if (!voiceSim && state.activity !== "speaking") visi.speak();
              setVoiceSim((v) => !v);
            }}
          >
            {voiceSim ? "🔊 Simulasi Suara: ON" : "🔈 Simulasi Suara: OFF"}
          </button>
        </div>

        <div className="hud">
          <div className="hud-item">
            <span>Karakter</span>
            <strong>
              {state.head} / {state.body}
            </strong>
          </div>
          <div className="hud-item">
            <span>Activity / Form</span>
            <strong>
              {state.activity} · {state.form}
            </strong>
          </div>
          <div className="hud-item">
            <span>PAD (P / A / D)</span>
            <strong>
              {shownPad.pleasure.toFixed(2)} / {shownPad.arousal.toFixed(2)} /{" "}
              {shownPad.dominance.toFixed(2)}
            </strong>
          </div>
        </div>
      </section>

      <aside className="controls-col">
        <div className="card">
          <div className="card-title">
            <h2>1. Activity (Status Agent)</h2>
            <span className="hint">Working &gt; 0.6 dtk otomatis jadi bola</span>
          </div>
          <div className="pill-grid">
            {ACTIVITY_NAMES.map((act) => (
              <button
                key={act}
                type="button"
                className={state.activity === act ? "active" : ""}
                onClick={() => setActivity(act)}
              >
                {act}
              </button>
            ))}
          </div>
        </div>

        <div className="card">
          <div className="card-title">
            <h2>2. Feelings (11 Emosi + PAD 3D)</h2>
            <button
              type="button"
              onClick={() => {
                setActiveFeeling(null);
                visi.feel(null);
              }}
            >
              Kembali ke Resting Mood
            </button>
          </div>
          <div className="pill-grid" style={{ marginBottom: 14 }}>
            {FEELING_NAMES.map((name) => (
              <button
                key={name}
                type="button"
                className={activeFeeling === name ? "active" : ""}
                onClick={() => handleFeeling(name)}
              >
                {name}
              </button>
            ))}
          </div>

          <div className="sliders">
            {(["pleasure", "arousal", "dominance"] as const).map((axis) => (
              <div key={axis} className="slider-row">
                <label htmlFor={`pad-${axis}`}>{axis}</label>
                <input
                  id={`pad-${axis}`}
                  type="range"
                  min={-1}
                  max={1}
                  step={0.05}
                  value={pad[axis]}
                  onChange={(e) => handlePadChange(axis, Number(e.target.value))}
                />
                <code>{pad[axis].toFixed(2)}</code>
              </div>
            ))}
            <div className="slider-row">
              <label htmlFor="spikiness">spikiness</label>
              <input
                id="spikiness"
                type="range"
                min={0}
                max={1}
                step={0.05}
                value={state.spikiness}
                onChange={(e) => visi.setSpikiness(Number(e.target.value))}
              />
              <code>{state.spikiness.toFixed(2)}</code>
            </div>
          </div>
        </div>

        <div className="card">
          <div className="card-title">
            <h2>3. Accents / Gestur Mikro (15 Gerakan)</h2>
            <button type="button" onClick={() => handleAccent()}>
              🎲 Random
            </button>
          </div>
          <div className="pill-grid">
            {ACCENT_NAMES.map((name) => {
              const listeningOk = LISTENING_ACCENTS.has(name);
              return (
                <button
                  key={name}
                  type="button"
                  title={
                    listeningOk
                      ? "Bisa dipakai saat listening & speaking"
                      : "Otomatis masuk mode speaking saat diklik"
                  }
                  onClick={() => handleAccent(name)}
                >
                  {name}
                </button>
              );
            })}
          </div>
        </div>

        <div className="card">
          <div className="card-title">
            <h2>4. Karakter (7 Figure / 56 Kombinasi)</h2>
            <span className="hint">Morph mulus tanpa reload shader</span>
          </div>
          <div className="pill-grid">
            {FIGURE_NAMES.map((fig) => (
              <button
                key={fig}
                type="button"
                onClick={() => handleCharacter({ figure: fig })}
              >
                {fig}
              </button>
            ))}
          </div>
          <div className="select-row">
            <div className="field">
              <label htmlFor="head-select">Head ({HEAD_NAMES.length})</label>
              <select
                id="head-select"
                value={state.head}
                onChange={(e) => handleCharacter({ head: e.target.value as HeadName })}
              >
                {HEAD_NAMES.map((h) => (
                  <option key={h} value={h}>
                    {h}
                  </option>
                ))}
              </select>
            </div>
            <div className="field">
              <label htmlFor="body-select">Body ({BODY_NAMES.length})</label>
              <select
                id="body-select"
                value={state.body}
                onChange={(e) => handleCharacter({ body: e.target.value as BodyName })}
              >
                {BODY_NAMES.map((b) => (
                  <option key={b} value={b}>
                    {b}
                  </option>
                ))}
              </select>
            </div>
          </div>
          {charError && <div className="error-banner">{charError}</div>}
        </div>

        <div className="card">
          <div className="card-title">
            <h2>5. Simulasi LLM Tool (`expressTool`)</h2>
            <span className="hint">name: &quot;{express.name}&quot;</span>
          </div>
          <div className="pill-grid" style={{ marginBottom: 10 }}>
            {SAMPLE_TOOL_CALLS.map((sample) => (
              <button
                key={sample.label}
                type="button"
                onClick={() => {
                  const json = JSON.stringify(sample.payload, null, 2);
                  setToolInput(json);
                  if (state.activity !== "speaking" && state.activity !== "listening") {
                    visi.speak();
                  }
                  runExpressTool(json);
                }}
              >
                {sample.label}
              </button>
            ))}
          </div>
          <textarea
            value={toolInput}
            onChange={(e) => setToolInput(e.target.value)}
            aria-label="expressTool JSON input"
          />
          <div style={{ marginTop: 8, display: "flex", gap: 8 }}>
            <button type="button" className="primary" onClick={() => runExpressTool()}>
              Jalankan express.run()
            </button>
          </div>
          <div className="tool-output">{toolOutput}</div>
        </div>
      </aside>
    </div>
  );
}
