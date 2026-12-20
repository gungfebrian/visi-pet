import { useEffect, useMemo, useRef, useState } from "react";
import {
  Visi,
  createVisi,
  expressTool,
  type AccentName,
  type Activity,
  type BodyName,
  type Colours,
  type FeelingName,
  type FigureName,
  type HeadName,
  type VisiStore,
} from "visi-react";
import {
  boostFps,
  getMeasuredFps,
  setHardPaused,
  setQualityTier,
  setSleepThrottle,
  type QualityTier,
} from "./aliveEngine";

export type GazeMode = "page" | "mouse" | "wander" | "still";

type PetStudyBar = {
  active: boolean;
  phase: "study" | "break";
  track: string;
  paused: boolean;
  remainingSec: number;
  elapsedSec?: number;
  plannedMin?: number;
  totalSec: number;
};

function formatMiniClock(sec: number): string {
  const s = Math.max(0, Math.floor(sec));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  if (h > 0) {
    return `${h}:${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`;
  }
  return `${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`;
}

function formatTotalBadge(totalSec: number): string {
  const mins = Math.max(1, Math.round(totalSec / 60));
  if (mins < 60) return `${mins}m`;
  const h = Math.floor(mins / 60);
  const rem = mins % 60;
  return rem === 0 ? `${h}h` : `${h}h${rem}m`;
}

function shortTrackName(track: string): string {
  const clean = track.trim();
  if (!clean) return "Focus";
  const first = clean.split("·")[0].trim();
  return first.length > 9 ? `${first.slice(0, 8)}…` : first;
}

// Zero-Idle-Cost Particle System: ONLY mounts during 450ms teleport depart/arrive, unmounts to 0% CPU when idle!
function TeleportParticles({ phase }: { phase: "depart" | "arrive" }) {
  const canvasRef = useRef<HTMLCanvasElement>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const w = canvas.clientWidth || 160;
    const h = canvas.clientHeight || 160;
    canvas.width = Math.round(w * dpr);
    canvas.height = Math.round(h * dpr);
    ctx.scale(dpr, dpr);

    const cx = w * 0.5;
    const cy = h * 0.5;
    const maxR = Math.min(w, h) * 0.44;
    const count = phase === "arrive" ? 28 : 22;

    type Spark = {
      angle: number;
      dist: number;
      vDist: number;
      vAngle: number;
      size: number;
      tint: string;
      alpha: number;
      twinkle: number;
    };

    const palette = ["#ffffff", "#d9f9ff", "#6eeba5", "#e2d9ff", "#ffffff"];
    const sparks: Spark[] = Array.from({ length: count }, (_, i) => {
      const a = (Math.PI * 2 * i) / count + (Math.random() - 0.5) * 0.35;
      if (phase === "depart") {
        return {
          angle: a,
          dist: maxR * (0.48 + Math.random() * 0.55),
          vDist: -(maxR * (2.2 + Math.random() * 1.4)),
          vAngle: 4.5 + Math.random() * 3.5,
          size: 1.5 + Math.random() * 2.4,
          tint: palette[i % palette.length],
          alpha: 0.95,
          twinkle: Math.random() * Math.PI * 2,
        };
      }
      return {
        angle: a,
        dist: maxR * (0.08 + Math.random() * 0.16),
        vDist: maxR * (1.7 + Math.random() * 1.9),
        vAngle: (Math.random() - 0.5) * 2.2,
        size: 1.4 + Math.random() * 2.6,
        tint: palette[i % palette.length],
        alpha: 1,
        twinkle: Math.random() * Math.PI * 2,
      };
    });

    const durationMs = phase === "depart" ? 280 : 480;
    const start = performance.now();
    let last = start;
    let rafId = 0;

    const draw = (now: number) => {
      const elapsed = now - start;
      const dt = Math.min(0.05, Math.max(0.004, (now - last) / 1000));
      last = now;
      const t = Math.min(1, elapsed / durationMs);

      ctx.clearRect(0, 0, w, h);

      // Luminous portal shockwave rings
      if (phase === "arrive") {
        const ringR = maxR * (0.18 + 0.92 * (1 - Math.pow(1 - t, 3)));
        const ringAlpha = Math.max(0, (1 - t) * 0.78);
        ctx.save();
        ctx.beginPath();
        ctx.arc(cx, cy, ringR, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(255, 255, 255, ${ringAlpha.toFixed(3)})`;
        ctx.lineWidth = 2.2 * (1 - t * 0.65);
        ctx.shadowColor = "rgba(110, 235, 165, 0.85)";
        ctx.shadowBlur = 12;
        ctx.stroke();

        // Inner secondary emerald refraction ring
        const innerR = ringR * 0.68;
        ctx.beginPath();
        ctx.arc(cx, cy, innerR, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(110, 235, 165, ${(ringAlpha * 0.65).toFixed(3)})`;
        ctx.lineWidth = 1.4;
        ctx.stroke();
        ctx.restore();
      } else {
        const ringR = Math.max(2, maxR * (0.95 * (1 - t * t)));
        const ringAlpha = Math.max(0, (1 - t * 0.7) * 0.82);
        ctx.save();
        ctx.beginPath();
        ctx.arc(cx, cy, ringR, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(255, 255, 255, ${ringAlpha.toFixed(3)})`;
        ctx.lineWidth = 2.0;
        ctx.shadowColor = "rgba(255, 255, 255, 0.85)";
        ctx.shadowBlur = 14;
        ctx.stroke();
        ctx.restore();
      }

      // Physics particles
      for (const p of sparks) {
        p.dist = Math.max(0, p.dist + p.vDist * dt);
        p.angle += p.vAngle * dt;
        if (phase === "arrive") {
          p.vDist *= Math.pow(0.08, dt); // smooth exponential air drag
        }
        const x = cx + Math.cos(p.angle) * p.dist;
        const y = cy + Math.sin(p.angle) * p.dist;
        const fade = phase === "depart" ? 1 - t * 0.85 : Math.pow(1 - t, 1.35);
        const pulse = 0.72 + 0.28 * Math.sin(p.twinkle + elapsed * 0.025);
        const a = Math.max(0, Math.min(1, p.alpha * fade * pulse));
        if (a <= 0.01) continue;

        // Subtle motion trail streak
        const tailDist = Math.max(0, p.dist - (phase === "depart" ? -6 : 6) * (1 - t));
        const tx = cx + Math.cos(p.angle - p.vAngle * 0.025) * tailDist;
        const ty = cy + Math.sin(p.angle - p.vAngle * 0.025) * tailDist;

        ctx.save();
        ctx.globalAlpha = a * 0.55;
        ctx.strokeStyle = p.tint;
        ctx.lineWidth = Math.max(0.8, p.size * 0.65);
        ctx.lineCap = "round";
        ctx.beginPath();
        ctx.moveTo(tx, ty);
        ctx.lineTo(x, y);
        ctx.stroke();

        ctx.globalAlpha = a;
        ctx.fillStyle = p.tint;
        ctx.shadowColor = p.tint;
        ctx.shadowBlur = 7;
        ctx.beginPath();
        ctx.arc(x, y, Math.max(0.7, p.size * (1 - t * 0.45)), 0, Math.PI * 2);
        ctx.fill();
        ctx.restore();
      }

      if (t < 1) {
        rafId = window.requestAnimationFrame(draw);
      } else {
        ctx.clearRect(0, 0, w, h);
      }
    };

    rafId = window.requestAnimationFrame(draw);
    return () => {
      if (rafId) window.cancelAnimationFrame(rafId);
    };
  }, [phase]);

  return <canvas ref={canvasRef} className="teleport-particles" aria-hidden="true" />;
}

type HostWindow = Window & {
  webkit?: {
    messageHandlers?: {
      visiHost?: {
        postMessage: (msg: unknown) => void;
      };
    };
  };
  __visiCommand?: (cmd: Record<string, unknown>) => void;
  __visiVoiceLevel?: (level: number | null) => void;
  __visiGaze?: (x: number, y: number) => void;
  __visiAppContext?: (ctx: { bundleId: string; appName: string; category: string }) => void;
  __visiPower?: (p: { paused: boolean }) => void;
  __visiGazeMode?: string;
};

function postHost(msg: unknown) {
  (window as HostWindow).webkit?.messageHandlers?.visiHost?.postMessage(msg);
}

function readSavedBootPrefs(): {
  gazeMode: GazeMode;
  aliveEnabled: boolean;
  appAdaptive: boolean;
  quality: QualityTier;
  petSize: number;
  ballWhileWorking: boolean;
  hueTurn: number;
  tint: string;
  personaId: string;
} {
  try {
    const raw = localStorage.getItem("visipet_v3_settings");
    if (raw) {
      const s = JSON.parse(raw);
      return {
        gazeMode: (["page", "mouse", "wander", "still"].includes(s.gazeMode) ? s.gazeMode : "page") as GazeMode,
        aliveEnabled: s.aliveEnabled ?? true,
        appAdaptive: s.appAdaptive ?? true,
        quality: (["eco", "balanced", "sharp"].includes(s.quality) ? s.quality : "balanced") as QualityTier,
        petSize: typeof s.petSize === "number" ? Math.max(110, Math.min(300, s.petSize)) : 180,
        ballWhileWorking: s.ballWhileWorking ?? true,
        hueTurn: typeof s.hueTurn === "number" ? s.hueTurn : 0,
        tint: typeof s.tint === "string" ? s.tint : "",
        personaId: typeof s.voicePersonaId === "string" ? s.voicePersonaId : "visi",
      };
    }
  } catch {
    // ignore
  }
  return {
    gazeMode: "page",
    aliveEnabled: true,
    appAdaptive: true,
    quality: "balanced",
    petSize: 180,
    ballWhileWorking: true,
    hueTurn: 0,
    tint: "",
    personaId: "visi",
  };
}

// Expressive mid-speech body-language choreography per persona (fires organic accents while speaking!)
const SPEAK_CHOREOGRAPHY: Record<
  string,
  { intervalMs: number; opener: AccentName; accents: AccentName[]; aura?: FeelingName }
> = {
  rocky: {
    intervalMs: 2100,
    opener: "soft-nod",
    accents: ["soft-nod", "tilt", "up-nod"],
    aura: "warm",
  },
  "rocky-chords": {
    intervalMs: 2100,
    opener: "soft-nod",
    accents: ["soft-nod", "tilt", "up-nod"],
    aura: "warm",
  },
  jarvis: {
    intervalMs: 2400,
    opener: "soft-nod",
    accents: ["soft-nod", "lean-in"],
    aura: "calm",
  },
  tars: {
    intervalMs: 2500,
    opener: "soft-nod",
    accents: ["tilt", "soft-nod"],
  },
  baymax: {
    intervalMs: 2600,
    opener: "soft-nod",
    accents: ["soft-nod"],
    aura: "warm",
  },
  coach: {
    intervalMs: 2100,
    opener: "soft-nod",
    accents: ["soft-nod", "lean-in"],
    aura: "curious",
  },
  visi: {
    intervalMs: 2200,
    opener: "soft-nod",
    accents: ["soft-nod", "tilt"],
    aura: "warm",
  },
};

function buildStore(
  opts: {
    figure?: FigureName;
    head?: HeadName;
    body?: BodyName;
    ballWhileWorking: boolean;
    colours?: Colours;
    followPointer: boolean;
  },
  prev?: VisiStore,
): VisiStore {
  const charOpt =
    opts.head && opts.body
      ? { head: opts.head, body: opts.body }
      : { figure: opts.figure ?? ("visitor" as FigureName) };
  const store = createVisi({
    ...charOpt,
    restingMood: "calm",
    spikiness: 0.3,
    ballWhileWorking: opts.ballWhileWorking,
    followPointer: opts.followPointer,
    colours: opts.colours,
  });
  if (prev) {
    try {
      store.load(prev.state);
    } catch {
      // ignore mismatch
    }
  }
  return store;
}

export function PetStage() {
  const boot = useMemo(() => readSavedBootPrefs(), []);

  const [storeConfig, setStoreConfig] = useState(() => ({
    ballWhileWorking: boot.ballWhileWorking,
    hueTurn: boot.hueTurn,
    tint: boot.tint,
    followPointer: boot.gazeMode === "mouse",
  }));

  const [visi, setVisi] = useState<VisiStore>(() => {
    setQualityTier(boot.quality);
    const colours: Colours | undefined =
      boot.hueTurn !== 0 || boot.tint
        ? {
            ...(boot.hueTurn !== 0 ? { turn: boot.hueTurn } : {}),
            ...(boot.tint ? { tint: boot.tint } : {}),
          }
        : undefined;
    return buildStore({
      figure: "visitor",
      ballWhileWorking: boot.ballWhileWorking,
      followPointer: boot.gazeMode === "mouse",
      colours,
    });
  });

  const express = useMemo(() => expressTool(visi), [visi]);

  const [framing, setFraming] = useState<"bust" | "face">("bust");
  const [still, setStill] = useState(false);
  const [dragging, setDragging] = useState(false);
  const [aliveEnabled, setAliveEnabled] = useState(boot.aliveEnabled);
  const [gazeMode, setGazeMode] = useState<GazeMode>(boot.gazeMode);
  const [pill, setPill] = useState<string | null>(null);
  const [studyBar, setStudyBar] = useState<PetStudyBar | null>(null);
  const [thinkingBar, setThinkingBar] = useState<string | null>(null);
  const [portalPhase, setPortalPhase] = useState<"idle" | "depart" | "arrive">("idle");
  const [auraHueDeg, setAuraHueDeg] = useState(0);
  const [glassOpen, setGlassOpen] = useState(false);

  // Refs avoid ANY unnecessary React re-renders during idle gaze, animations, or IPC!
  const gazeAnchorRef = useRef<HTMLDivElement>(null);
  const visiRef = useRef(visi);
  const expressRef = useRef(express);
  const storeConfigRef = useRef(storeConfig);
  const petSizeRef = useRef(boot.petSize);
  const framingRef = useRef(framing);
  const pillRef = useRef(pill);
  const personaIdRef = useRef(boot.personaId);
  const speakChoreoTimerRef = useRef<number | null>(null);
  const speakChoreoStepRef = useRef(0);
  const lastActivityAtRef = useRef(Date.now());
  const sleepingRef = useRef(false);
  const appAdaptiveRef = useRef(boot.appAdaptive);
  const gazeModeRef = useRef(gazeMode);
  const pageTargetRef = useRef({ x: -0.22, y: 0.06 });
  const pageMicroRef = useRef({ x: 0, y: 0 });
  const wanderTargetRef = useRef({ x: 0, y: 0 });
  const pillTimerRef = useRef<number | null>(null);
  const portalTimerRef = useRef<number | null>(null);
  const rebuildTimerRef = useRef<number | null>(null);
  const speakEndTimerRef = useRef<number | null>(null);
  const dragRef = useRef({ active: false, moved: false, startX: 0, startY: 0 });
  const clickTimerRef = useRef<number | null>(null);

  visiRef.current = visi;
  expressRef.current = express;
  storeConfigRef.current = storeConfig;
  framingRef.current = framing;
  pillRef.current = pill;
  gazeModeRef.current = gazeMode;
  (window as HostWindow).__visiGazeMode = gazeMode;

  // Directly moves the invisible DOM gaze anchor -> ZERO React re-renders,
  // while unlocking visi-react's full 120Hz damped spring physics + natural blinking!
  function syncGazeAnchor() {
    const el = gazeAnchorRef.current;
    if (!el) return;
    let nx = 0;
    let ny = 0;
    if (gazeModeRef.current === "page") {
      nx = Math.max(-0.85, Math.min(0.85, pageTargetRef.current.x + pageMicroRef.current.x));
      ny = Math.max(-0.6, Math.min(0.6, pageTargetRef.current.y + pageMicroRef.current.y));
    } else if (gazeModeRef.current === "wander") {
      nx = wanderTargetRef.current.x;
      ny = wanderTargetRef.current.y;
    }
    const leftPct = 50 + nx * 46;
    const topPct = 44 - ny * 42;
    el.style.left = `${leftPct.toFixed(1)}%`;
    el.style.top = `${topPct.toFixed(1)}%`;
  }

  useEffect(() => {
    syncGazeAnchor();
  }, [gazeMode]);

  function showPill(text: string | null, durationMs = 3000) {
    if (pillTimerRef.current) {
      window.clearTimeout(pillTimerRef.current);
      pillTimerRef.current = null;
    }
    const clean = text ? text.replace(/🧠\s*/g, "").trim() : null;
    setPill(clean || null);
    if (clean && durationMs > 0) {
      pillTimerRef.current = window.setTimeout(() => setPill(null), durationMs);
    }
  }

  function markAliveWake(boostMs = 2000) {
    lastActivityAtRef.current = Date.now();
    boostFps(boostMs);
    if (sleepingRef.current) {
      sleepingRef.current = false;
      setSleepThrottle(false);
      const v = visiRef.current;
      if (v.state.activity === "idle") {
        v.feel("warm", { hold: 1.8, over: 0.45 });
        showPill(null);
      }
    }
  }

  function rebuildVisi(patch: Partial<typeof storeConfig>) {
    const next = { ...storeConfigRef.current, ...patch };
    storeConfigRef.current = next;
    setStoreConfig(next);
    const colours: Colours | undefined =
      next.hueTurn !== 0 || next.tint
        ? {
            ...(next.hueTurn !== 0 ? { turn: next.hueTurn } : {}),
            ...(next.tint ? { tint: next.tint } : {}),
          }
        : undefined;
    setVisi((prev) =>
      buildStore(
        {
          head: prev.state.head,
          body: prev.state.body,
          ballWhileWorking: next.ballWhileWorking,
          followPointer: next.followPointer,
          colours,
        },
        prev,
      ),
    );
  }

  // Publish pet snapshot to GlassPanel ONLY while GlassPanel is open (stable interval, zero churn)
  useEffect(() => {
    if (!glassOpen) return;
    const publish = () => {
      postHost({
        type: "petState",
        state: {
          ...visiRef.current.state,
          fps: getMeasuredFps(),
          sleeping: sleepingRef.current,
          framing: framingRef.current,
          petSize: petSizeRef.current,
          pill: pillRef.current,
        },
      });
    };
    publish();
    const timer = window.setInterval(publish, 500);
    return () => window.clearInterval(timer);
  }, [glassOpen]);

  // 3-Tier Organic Alive Engine (ZERO React re-renders on gaze ticks!)
  useEffect(() => {
    if (!aliveEnabled) {
      pageMicroRef.current = { x: 0, y: 0 };
      syncGazeAnchor();
      if (sleepingRef.current) {
        sleepingRef.current = false;
        setSleepThrottle(false);
      }
      return;
    }

    const gazeTick = window.setInterval(() => {
      if (sleepingRef.current) return;
      if (gazeModeRef.current === "page") {
        pageMicroRef.current = {
          x: (Math.random() * 2 - 1) * 0.14,
          y: (Math.random() * 2 - 1) * 0.08,
        };
        syncGazeAnchor();
      } else if (gazeModeRef.current === "wander") {
        wanderTargetRef.current = {
          x: (Math.random() * 2 - 1) * 0.65,
          y: (Math.random() * 2 - 1) * 0.32,
        };
        syncGazeAnchor();
      }
    }, 3600);

    const lifeTick = window.setInterval(() => {
      const v = visiRef.current;
      const idleSec = (Date.now() - lastActivityAtRef.current) / 1000;

      if (idleSec > 240 && v.state.activity === "idle" && !sleepingRef.current) {
        sleepingRef.current = true;
        setSleepThrottle(true);
        v.feel("deflated", { over: 1.8 });
        showPill("Resting...", 0);
        return;
      }

      if (!sleepingRef.current && v.state.activity === "idle" && v.state.form === "figure") {
        const roll = Math.random();
        if (roll < 0.35) {
          v.feel(roll < 0.18 ? "curious" : "warm", { hold: 2.6, over: 0.9, settleMotion: true });
        }
      }
    }, 26000);

    return () => {
      window.clearInterval(gazeTick);
      window.clearInterval(lifeTick);
    };
  }, [aliveEnabled]);

  // Register Swift <-> PetStage hooks
  useEffect(() => {
    const win = window as HostWindow;

    win.__visiVoiceLevel = (level) => {
      if (level !== null && level > 0.02) boostFps(900);
      visiRef.current.voice(level);
    };

    // Only responds when gazeMode === "mouse"
    win.__visiGaze = (clientX, clientY) => {
      if (gazeModeRef.current !== "mouse") return;
      markAliveWake(1800);
      window.dispatchEvent(
        new PointerEvent("pointermove", {
          clientX,
          clientY,
          pointerType: "mouse",
        }),
      );
    };

    win.__visiPower = ({ paused }) => setHardPaused(paused);

    win.__visiAppContext = ({ category }) => {
      if (!appAdaptiveRef.current) return;
      const v = visiRef.current;
      if (v.state.activity !== "idle" || sleepingRef.current) return;
      if (category === "coding") {
        v.setRestingMood("curious");
        v.feel("curious", { hold: 2.0, over: 0.8, settleMotion: true });
      } else if (category === "design") {
        v.setRestingMood("warm");
      } else if (category === "media" || category === "browser") {
        v.setRestingMood("calm");
      }
    };

    win.__visiCommand = (cmd) => {
      const v = visiRef.current;

      if (typeof cmd.glassOpen === "boolean") {
        setGlassOpen(cmd.glassOpen);
        return;
      }

      if ("studyBar" in cmd) {
        const sb = cmd.studyBar;
        if (sb && typeof sb === "object" && (sb as PetStudyBar).active) {
          setStudyBar(sb as PetStudyBar);
        } else {
          setStudyBar(null);
        }
        if (Object.keys(cmd).length === 1) return;
      }

      if ("thinkingBar" in cmd) {
        const tb = cmd.thinkingBar;
        const cleanTb = typeof tb === "string" ? tb.replace(/🧠\s*/g, "").trim() : "";
        setThinkingBar(cleanTb || null);
        if (Object.keys(cmd).length === 1) return;
      }

      if (cmd.pageTarget && typeof cmd.pageTarget === "object") {
        const pt = cmd.pageTarget as { x?: number; y?: number };
        if (typeof pt.x === "number" && typeof pt.y === "number") {
          pageTargetRef.current = { x: pt.x, y: pt.y };
          syncGazeAnchor();
        }
        return;
      }

      markAliveWake(2400);

      try {
        if (typeof cmd.size === "number") petSizeRef.current = cmd.size;
        if (typeof cmd.personaId === "string" && cmd.personaId.trim()) {
          personaIdRef.current = cmd.personaId.trim().toLowerCase();
        }
        if (cmd.framing === "bust" || cmd.framing === "face") setFraming(cmd.framing);
        if (typeof cmd.still === "boolean") setStill(cmd.still);
        if (typeof cmd.aliveEnabled === "boolean") setAliveEnabled(cmd.aliveEnabled);
        if (typeof cmd.appAdaptive === "boolean") appAdaptiveRef.current = cmd.appAdaptive;

        if (cmd.gazeMode === "page" || cmd.gazeMode === "mouse" || cmd.gazeMode === "wander" || cmd.gazeMode === "still") {
          gazeModeRef.current = cmd.gazeMode;
          setGazeMode(cmd.gazeMode);
          syncGazeAnchor();
          const wantFollow = cmd.gazeMode === "mouse";
          if (storeConfigRef.current.followPointer !== wantFollow) {
            rebuildVisi({ followPointer: wantFollow });
          }
        }

        if (cmd.quality === "eco" || cmd.quality === "balanced" || cmd.quality === "sharp") {
          setQualityTier(cmd.quality as QualityTier);
        }

        if (cmd.portalFx === "depart" || cmd.portalFx === "arrive") {
          boostFps(1800);
          if (portalTimerRef.current) window.clearTimeout(portalTimerRef.current);
          setPortalPhase(cmd.portalFx);
          if (cmd.portalFx === "arrive") {
            v.feel("delighted", { hold: 2.2, over: 0.28 });
            v.accent("up-nod");
            portalTimerRef.current = window.setTimeout(() => setPortalPhase("idle"), 500);
          } else {
            portalTimerRef.current = window.setTimeout(() => setPortalPhase("idle"), 360);
          }
          if (Object.keys(cmd).length === 1) return;
        }

        if (typeof cmd.auraHueDeg === "number") {
          setAuraHueDeg(cmd.auraHueDeg);
        }

        if (
          typeof cmd.hueTurn === "number" ||
          typeof cmd.tint === "string" ||
          typeof cmd.ballWhileWorking === "boolean"
        ) {
          const patch = {
            ...(typeof cmd.hueTurn === "number" ? { hueTurn: cmd.hueTurn } : {}),
            ...(typeof cmd.tint === "string" ? { tint: cmd.tint } : {}),
            ...(typeof cmd.ballWhileWorking === "boolean"
              ? { ballWhileWorking: cmd.ballWhileWorking }
              : {}),
          };
          // Debounce WebGL rebuilds so Hue/Tint slider scrubbing never stalls frames!
          if (rebuildTimerRef.current) window.clearTimeout(rebuildTimerRef.current);
          rebuildTimerRef.current = window.setTimeout(() => rebuildVisi(patch), 160);
        }

        if (typeof cmd.speechActive === "boolean") {
          if (speakChoreoTimerRef.current) {
            window.clearInterval(speakChoreoTimerRef.current);
            speakChoreoTimerRef.current = null;
          }
          if (cmd.speechActive) {
            if (v.state.form !== "figure") v.form("figure");
            v.speak();
            const choreo = SPEAK_CHOREOGRAPHY[personaIdRef.current] ?? SPEAK_CHOREOGRAPHY.visi;
            speakChoreoStepRef.current = 0;
            v.accent(choreo.opener);
            if (choreo.aura && !v.state.feeling) {
              v.feel(choreo.aura, { hold: 2.6, over: 0.35 });
            }
            speakChoreoTimerRef.current = window.setInterval(() => {
              const curr = visiRef.current;
              if (curr.state.activity !== "speaking" || curr.state.form !== "figure") return;
              const c = SPEAK_CHOREOGRAPHY[personaIdRef.current] ?? SPEAK_CHOREOGRAPHY.visi;
              const pick = c.accents[speakChoreoStepRef.current % c.accents.length];
              speakChoreoStepRef.current += 1;
              curr.accent(pick);
            }, choreo.intervalMs);
          } else {
            v.voice(null);
            if (v.state.activity === "speaking") v.idle();
          }
        }
        if (typeof cmd.sttListening === "boolean") {
          if (cmd.sttListening) {
            v.listen();
            showPill("Listening...", 0);
          } else {
            if (v.state.activity === "listening") v.idle();
            showPill(null);
          }
        }

        if (typeof cmd.figure === "string") {
          v.character({ figure: cmd.figure as FigureName });
        } else if (typeof cmd.head === "string" || typeof cmd.body === "string") {
          v.character({
            ...(typeof cmd.head === "string" ? { head: cmd.head as HeadName } : {}),
            ...(typeof cmd.body === "string" ? { body: cmd.body as BodyName } : {}),
          });
        }
        if (typeof cmd.spikiness === "number") v.setSpikiness(cmd.spikiness);
        if (typeof cmd.restingMood === "string") v.setRestingMood(cmd.restingMood as FeelingName);
        if (cmd.form === "figure" || cmd.form === "ball") v.form(cmd.form);

        if (typeof cmd.activity === "string") {
          const a = cmd.activity as Activity;
          if (a === "idle") {
            v.idle();
            if (!("thinkingBar" in cmd)) setThinkingBar(null);
          } else if (a === "listening") v.listen();
          else if (a === "thinking") {
            v.think();
            if (!("thinkingBar" in cmd)) setThinkingBar("Thinking...");
          } else if (a === "speaking") {
            v.speak();
            if (!("thinkingBar" in cmd)) setThinkingBar(null);
          } else if (a === "working") v.work();
        }

        if (cmd.feeling === null) {
          v.feel(null);
        } else if (typeof cmd.feeling === "string") {
          const hold = typeof cmd.hold === "number" ? cmd.hold : undefined;
          const over = typeof cmd.over === "number" ? cmd.over : undefined;
          v.feel(cmd.feeling as FeelingName, {
            ...(hold !== undefined ? { hold } : {}),
            ...(over !== undefined ? { over } : {}),
          });
        } else if (
          typeof cmd.pleasure === "number" &&
          typeof cmd.arousal === "number" &&
          typeof cmd.dominance === "number"
        ) {
          expressRef.current.run(cmd);
        }

        if (typeof cmd.accent === "string") {
          if (v.state.form !== "figure") v.form("figure");
          if (v.state.activity !== "speaking" && v.state.activity !== "listening") {
            v.speak();
            if (speakEndTimerRef.current) window.clearTimeout(speakEndTimerRef.current);
            speakEndTimerRef.current = window.setTimeout(() => {
              if (visiRef.current.state.activity === "speaking") visiRef.current.idle();
            }, 1400);
          }
          v.accent(cmd.accent as AccentName);
        }

        if (cmd.pill === null) {
          showPill(null);
        } else if (typeof cmd.pill === "string" && cmd.pill.trim()) {
          const dur = typeof cmd.pillDuration === "number" ? cmd.pillDuration : 3200;
          showPill(cmd.pill, dur);
        }
      } catch (err) {
        console.error("PetStage command error:", err);
      }
    };

    // Sync saved boot size to Swift immediately so window & canvas NEVER desync or crop!
    postHost({ type: "petReady", size: boot.petSize, gazeMode: boot.gazeMode });
    return () => {
      delete win.__visiCommand;
      delete win.__visiVoiceLevel;
      delete win.__visiGaze;
      delete win.__visiAppContext;
      delete win.__visiPower;
    };
  }, []);

  function onAvatarPointerDown(e: React.PointerEvent) {
    markAliveWake(2400);
    if (e.button === 2) {
      e.preventDefault();
      postHost({ type: "openContextMenu" });
      return;
    }
    if (e.button !== 0) return;
    e.currentTarget.setPointerCapture(e.pointerId);
    dragRef.current = { active: true, moved: false, startX: e.screenX, startY: e.screenY };
    setDragging(true);
    postHost({ type: "dragStart" });
  }

  function onAvatarPointerMove(e: React.PointerEvent) {
    if (!dragRef.current.active) return;
    if (Math.abs(e.screenX - dragRef.current.startX) > 4 || Math.abs(e.screenY - dragRef.current.startY) > 4) {
      dragRef.current.moved = true;
    }
    postHost({ type: "dragMove" });
  }

  function onAvatarPointerUp(e: React.PointerEvent) {
    if (!dragRef.current.active) return;
    const wasMoved = dragRef.current.moved;
    dragRef.current.active = false;
    setDragging(false);
    postHost({ type: "dragEnd" });
    if (e.currentTarget.hasPointerCapture(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
    if (wasMoved) return;

    if (clickTimerRef.current !== null) {
      window.clearTimeout(clickTimerRef.current);
      clickTimerRef.current = null;
      const v = visiRef.current;
      if (v.state.form !== "figure") v.form("figure");
      v.speak();
      v.feel("delighted", { hold: 2.4, over: 0.3 });
      v.accent("up-nod");
      if (speakEndTimerRef.current) window.clearTimeout(speakEndTimerRef.current);
      speakEndTimerRef.current = window.setTimeout(() => {
        if (visiRef.current.state.activity === "speaking") visiRef.current.idle();
      }, 1500);
    } else {
      clickTimerRef.current = window.setTimeout(() => {
        clickTimerRef.current = null;
        postHost({ type: "toggleGlass" });
      }, 200);
    }
  }

  // In page/wander mode: pass DOM RefObject (unlocks 120Hz spring smoothing + natural blinking, 100% cursor-free!)
  // In mouse/still mode: pass null (mouse uses followPointer; still looks calmly ahead while still blinking!)
  const visiTarget = gazeMode === "page" || gazeMode === "wander" ? gazeAnchorRef : null;

  const studyPct =
    studyBar && studyBar.totalSec > 0
      ? Math.max(2, Math.min(100, ((studyBar.totalSec - studyBar.remainingSec) / studyBar.totalSec) * 100))
      : 0;

  const hasBottomHud = Boolean(studyBar);
  const topThinkingLabel = thinkingBar || null;
  const topPillLabel = !topThinkingLabel && pill ? pill : null;
  const isListeningPill = Boolean(topPillLabel && topPillLabel.toLowerCase().startsWith("listening"));

  return (
    <div className={`stage-shell ${hasBottomHud ? "has-timer" : ""}`}>
      {topThinkingLabel ? (
        <button
          type="button"
          className="micro-pill is-thinking"
          onPointerDown={(e) => e.stopPropagation()}
          onClick={(e) => {
            e.stopPropagation();
            postHost({ type: "openGlass", tab: "chat" });
          }}
          title="Thinking — klik untuk buka chat"
        >
          <span className="pill-head-row">
            <span className="pill-pulse-bars" aria-hidden="true">
              <span />
              <span />
              <span />
            </span>
            <span className="pill-text">{topThinkingLabel}</span>
          </span>
          <span className="pill-loading-track" aria-hidden="true">
            <span className="pill-loading-sweep" />
          </span>
        </button>
      ) : topPillLabel ? (
        <div className={`micro-pill ${isListeningPill ? "is-listening" : ""}`}>
          {isListeningPill && (
            <span className="pill-pulse-bars is-voice" aria-hidden="true">
              <span />
              <span />
              <span />
            </span>
          )}
          <span className="pill-text">{topPillLabel}</span>
        </div>
      ) : null}
      <div
        className={`pet-avatar-wrap ${dragging ? "dragging" : ""} ${portalPhase !== "idle" ? `portal-${portalPhase}` : ""}`}
        style={auraHueDeg !== 0 ? { filter: `hue-rotate(${auraHueDeg}deg)` } : undefined}
        onPointerDown={onAvatarPointerDown}
        onPointerMove={onAvatarPointerMove}
        onPointerUp={onAvatarPointerUp}
        onContextMenu={(e) => {
          e.preventDefault();
          postHost({ type: "openContextMenu" });
        }}
      >
        {portalPhase !== "idle" && <TeleportParticles phase={portalPhase} />}
        <div ref={gazeAnchorRef} className="gaze-anchor" aria-hidden="true" />
        <Visi visi={visi} framing={framing} still={still} target={visiTarget} />
      </div>
      {studyBar && (
        <button
          type="button"
          className={`study-dock-below ${studyBar.phase === "break" ? "is-break" : ""} ${studyBar.paused ? "is-paused" : ""}`}
          onPointerDown={(e) => e.stopPropagation()}
          onClick={(e) => {
            e.stopPropagation();
            postHost({ type: "openFocus" });
          }}
          title={`${studyBar.track} (${formatTotalBadge(studyBar.totalSec)}) — klik untuk buka Focus Studio`}
        >
          <span className="study-dock-row">
            <span className="study-dock-label">
              {studyBar.paused
                ? "Paused"
                : studyBar.phase === "break"
                  ? "Break"
                  : shortTrackName(studyBar.track)}
            </span>
            <span className="study-dock-clock">
              <strong>{formatMiniClock(studyBar.remainingSec)}</strong>
              <span className="study-dock-total">/{formatTotalBadge(studyBar.totalSec)}</span>
            </span>
          </span>
          <span className="study-dock-track" aria-hidden="true">
            <span className="study-dock-fill" style={{ width: `${studyPct.toFixed(1)}%` }} />
          </span>
        </button>
      )}
    </div>
  );
}
