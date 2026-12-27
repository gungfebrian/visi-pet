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
import { loadAvatar, saveAvatar } from "./persistence";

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

// Zero-Idle-Cost Singularity Portal FX (Black-Hole implosion on depart -> White-Hole bloom on arrive).
// Mounted ONLY in the stage layer OUTSIDE the transforming avatar so the portal stays rock-steady while Visi
// gets sucked into / pops out of the singularity dot! Unmounts completely to 0% CPU when idle.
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
    const cy = h * 0.54;
    const maxR = Math.min(w, h) * 0.40;
    const count = phase === "depart" ? 26 : 24;

    type Mote = {
      angle: number;
      startR: number;
      endR: number;
      spin: number;
      size: number;
      delay: number;
      tint: string;
    };

    const palette = ["#ffffff", "#e6f3ff", "#c7f9e5", "#ffffff"];
    const motes: Mote[] = Array.from({ length: count }, (_, i) => {
      const a = (Math.PI * 2 * i) / count + (Math.random() - 0.5) * 0.28;
      if (phase === "depart") {
        // Spiral inward into the singularity dot (black-hole suction)
        return {
          angle: a,
          startR: maxR * (0.58 + Math.random() * 0.42),
          endR: 0,
          spin: -(3.6 + Math.random() * 2.4),
          size: 1.0 + Math.random() * 1.4,
          delay: Math.random() * 0.14,
          tint: palette[i % palette.length],
        };
      }
      // Radiate gently out from the white-hole pinprick and dissolve
      return {
        angle: a,
        startR: 2,
        endR: maxR * (0.46 + Math.random() * 0.46),
        spin: 2.1 + Math.random() * 1.6,
        size: 1.0 + Math.random() * 1.4,
        delay: Math.random() * 0.10,
        tint: palette[i % palette.length],
      };
    });

    const durationMs = phase === "depart" ? 290 : 390;
    const start = performance.now();
    let rafId = 0;

    const draw = (now: number) => {
      const elapsed = now - start;
      const t = Math.min(1, elapsed / durationMs);
      ctx.clearRect(0, 0, w, h);

      if (phase === "depart") {
        // Black-hole singularity dot: opens cleanly in the middle, sucks Visi + motes in, snaps shut!
        const holeOpen = t < 0.72 ? Math.sin((t / 0.72) * (Math.PI * 0.5)) : Math.max(0, 1 - (t - 0.72) / 0.28);
        const holeR = Math.max(1.2, maxR * 0.24 * holeOpen);

        // Subtle soft dark gravity well + razor-thin luminous event-horizon rim (NO big overlapping circle!)
        const well = ctx.createRadialGradient(cx, cy, holeR * 0.45, cx, cy, holeR * 2.4);
        well.addColorStop(0, `rgba(6, 7, 12, ${(0.92 * holeOpen).toFixed(3)})`);
        well.addColorStop(0.45, `rgba(10, 12, 20, ${(0.55 * holeOpen).toFixed(3)})`);
        well.addColorStop(1, "rgba(10, 12, 20, 0)");
        ctx.fillStyle = well;
        ctx.beginPath();
        ctx.arc(cx, cy, holeR * 2.4, 0, Math.PI * 2);
        ctx.fill();

        // Crisp dark singularity core
        ctx.fillStyle = `rgba(4, 5, 9, ${(0.96 * holeOpen).toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(cx, cy, holeR, 0, Math.PI * 2);
        ctx.fill();

        // Whisper-thin white event horizon shimmer right on the dot's edge
        ctx.strokeStyle = `rgba(255, 255, 255, ${(0.58 * holeOpen).toFixed(3)})`;
        ctx.lineWidth = 1.1;
        ctx.beginPath();
        ctx.arc(cx, cy, holeR + 0.6, 0, Math.PI * 2);
        ctx.stroke();

        // Final micro-flash pinprick right as the black hole snaps closed
        if (t > 0.74) {
          const flash = Math.sin(((t - 0.74) / 0.26) * Math.PI);
          const fGrad = ctx.createRadialGradient(cx, cy, 0, cx, cy, maxR * 0.36 * flash);
          fGrad.addColorStop(0, `rgba(255, 255, 255, ${(0.92 * flash).toFixed(3)})`);
          fGrad.addColorStop(1, "rgba(255, 255, 255, 0)");
          ctx.fillStyle = fGrad;
          ctx.beginPath();
          ctx.arc(cx, cy, maxR * 0.36 * flash, 0, Math.PI * 2);
          ctx.fill();
        }
      } else {
        // White-hole singularity bloom: bright pinpoint core appears, Visi emerges, hole collapses away cleanly!
        const bloom = Math.sin(Math.min(1, t / 0.55) * Math.PI);
        const coreR = Math.max(1.0, maxR * 0.34 * bloom);
        if (bloom > 0.02) {
          const glow = ctx.createRadialGradient(cx, cy, 0, cx, cy, coreR * 2.2);
          glow.addColorStop(0, `rgba(255, 255, 255, ${(0.95 * bloom).toFixed(3)})`);
          glow.addColorStop(0.4, `rgba(215, 250, 238, ${(0.45 * bloom).toFixed(3)})`);
          glow.addColorStop(1, "rgba(255, 255, 255, 0)");
          ctx.fillStyle = glow;
          ctx.beginPath();
          ctx.arc(cx, cy, coreR * 2.2, 0, Math.PI * 2);
          ctx.fill();
        }
      }

      // Fine curved accretion-spiral particle motes (delicate light dust, zero thick strokes)
      for (const m of motes) {
        const lt = Math.max(0, Math.min(1, (t - m.delay) / Math.max(0.15, 1 - m.delay)));
        if (lt <= 0 || lt >= 1) continue;

        const eased = phase === "depart" ? lt * lt * lt : 1 - Math.pow(1 - lt, 3);
        const r = m.startR + (m.endR - m.startR) * eased;
        const ang = m.angle + m.spin * eased;
        const x = cx + Math.cos(ang) * r;
        const y = cy + Math.sin(ang) * r;

        // Curved spiral tail segment
        const prevLt = Math.max(0, lt - 0.11);
        const prevEased = phase === "depart" ? prevLt * prevLt * prevLt : 1 - Math.pow(1 - prevLt, 3);
        const pr = m.startR + (m.endR - m.startR) * prevEased;
        const pAng = m.angle + m.spin * prevEased;
        const px = cx + Math.cos(pAng) * pr;
        const py = cy + Math.sin(pAng) * pr;

        const alpha = phase === "depart"
          ? Math.sin(lt * Math.PI) * 0.92
          : Math.pow(1 - lt, 1.45) * 0.88;
        if (alpha <= 0.02) continue;

        ctx.save();
        ctx.strokeStyle = m.tint;
        ctx.globalAlpha = alpha * 0.55;
        ctx.lineWidth = Math.max(0.7, m.size * 0.6);
        ctx.lineCap = "round";
        ctx.beginPath();
        ctx.moveTo(px, py);
        ctx.lineTo(x, y);
        ctx.stroke();

        ctx.globalAlpha = alpha;
        ctx.fillStyle = m.tint;
        ctx.beginPath();
        ctx.arc(x, y, Math.max(0.55, m.size * (phase === "depart" ? 1 - lt * 0.55 : 1 - lt * 0.45)), 0, Math.PI * 2);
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
  const avatar = useMemo(loadAvatar, []);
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
    const initial = buildStore({
      head: avatar.head, body: avatar.body,
      ballWhileWorking: boot.ballWhileWorking,
      followPointer: boot.gazeMode === "mouse",
      colours,
    });
    initial.setSpikiness(avatar.spikiness);
    initial.form(avatar.form);
    return initial;
  });

  const express = useMemo(() => expressTool(visi), [visi]);

  const [framing, setFraming] = useState<"bust" | "face">(avatar.framing);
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
  const [paused, setPaused] = useState(false);
  const [petHovered, setPetHovered] = useState(false);
  const [timerPlacement, setTimerPlacement] = useState<"left" | "below">("left");
  const [sttListening, setSttListening] = useState(false);
  const [sttText, setSttText] = useState("");
  const [sttLevel, setSttLevel] = useState(0);
  const [skydiveState, setSkydiveState] = useState<{ active: boolean; mode: string; muted: boolean }>({
    active: false,
    mode: "drive",
    muted: false,
  });
  const [nowPlaying, setNowPlaying] = useState<{ playing: boolean; app: string; title: string; artist: string }>({
    playing: false,
    app: "",
    title: "",
    artist: "",
  });
  const [manualGroove, setManualGroove] = useState(false);
  const [chatTyping, setChatTyping] = useState(false);
  const sttListeningRef = useRef(false);
  const typingTimerRef = useRef<number | null>(null);
  const grooveStepRef = useRef(0);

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
    const clean = text ? text.replace(/[\u{1F9E0}\u{1FA82}]\s*/gu, "").trim() : null;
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
    if (Object.entries(patch).every(([key, value]) => storeConfigRef.current[key as keyof typeof next] === value)) return;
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
    if (!glassOpen || paused) return;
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
  }, [glassOpen, paused]);

  const isVibing = (nowPlaying.playing || manualGroove) && !paused && !dragging && !sttListening;

  // Music Groove Choreography: organic 3D head sway ("geleng-geleng menikmati lagu") + rhythmic accents!
  useEffect(() => {
    if (!isVibing) return;
    markAliveWake(4000);
    const v = visiRef.current;
    if (v.state.activity === "idle" && v.state.form === "figure") {
      v.feel("delighted", { hold: 2.6, over: 0.4 });
      v.accent("up-nod");
    }

    // Rhythmic figure-8 gaze anchor sway (~116 BPM half-beat) drives visi-react's 120Hz spring head tracking!
    const swayPattern = [
      { x: -0.52, y: 0.14 },
      { x: 0.0, y: -0.18 },
      { x: 0.52, y: 0.14 },
      { x: 0.0, y: -0.14 },
    ];
    const swayTimer = window.setInterval(() => {
      if (sleepingRef.current) return;
      boostFps(1500);
      const step = grooveStepRef.current % swayPattern.length;
      grooveStepRef.current += 1;
      const pt = swayPattern[step];
      pageMicroRef.current = { x: pt.x, y: pt.y };
      wanderTargetRef.current = { x: pt.x, y: pt.y };
      syncGazeAnchor();
    }, 520);

    // Occasional expressive head-tilt / nod while vibing (never interrupts active speech/thinking!)
    const accentCycle: AccentName[] = ["tilt", "soft-nod", "up-nod", "tilt"];
    let accentIdx = 0;
    const accentTimer = window.setInterval(() => {
      const curr = visiRef.current;
      if (curr.state.activity === "idle" && curr.state.form === "figure" && !sleepingRef.current) {
        curr.feel(accentIdx % 2 === 0 ? "delighted" : "warm", { hold: 2.4, over: 0.45 });
        curr.accent(accentCycle[accentIdx % accentCycle.length]);
        accentIdx += 1;
      }
    }, 2400);

    return () => {
      window.clearInterval(swayTimer);
      window.clearInterval(accentTimer);
      pageMicroRef.current = { x: 0, y: 0 };
      syncGazeAnchor();
    };
  }, [isVibing]);

  // 3-Tier Organic Alive Engine (ZERO React re-renders on gaze ticks!)
  useEffect(() => {
    if (paused) return;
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
  }, [aliveEnabled, paused]);

  // Register Swift <-> PetStage hooks
  useEffect(() => {
    const win = window as HostWindow;

    let pendingConfig: Partial<typeof storeConfig> = {};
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

    win.__visiPower = ({ paused }) => { setHardPaused(paused); setPaused(paused); };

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
        const cleanTb = typeof tb === "string" ? tb.replace(/[\u{1F9E0}\u{1FA82}]\s*/gu, "").trim() : "";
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

      if (cmd.timerPlacement === "left" || cmd.timerPlacement === "below") {
        setTimerPlacement(cmd.timerPlacement);
        if (Object.keys(cmd).length === 1) return;
      }

      if (cmd.skydive && typeof cmd.skydive === "object") {
        const s = cmd.skydive as Record<string, unknown>;
        setSkydiveState((prev) => ({
          active: typeof s.active === "boolean" ? s.active : prev.active,
          mode: typeof s.mode === "string" ? s.mode : prev.mode,
          muted: typeof s.muted === "boolean" ? s.muted : prev.muted,
        }));
        if (s.active === true) markAliveWake(2400);
        if (Object.keys(cmd).length === 1) return;
      }

      if (cmd.nowPlaying && typeof cmd.nowPlaying === "object") {
        const np = cmd.nowPlaying as Record<string, unknown>;
        const nextPlaying = Boolean(np.playing);
        const nextTitle = typeof np.title === "string" ? np.title : "";
        const nextArtist = typeof np.artist === "string" ? np.artist : "";
        const nextApp = typeof np.app === "string" ? np.app : "";
        setNowPlaying((prev) => {
          if (nextPlaying && (!prev.playing || prev.title !== nextTitle) && nextTitle) {
            const shortSong = nextTitle.length > 18 ? `${nextTitle.slice(0, 17)}…` : nextTitle;
            showPill(`Vibing · ${shortSong}`, 2800);
          }
          return { playing: nextPlaying, app: nextApp, title: nextTitle, artist: nextArtist };
        });
        if (nextPlaying) markAliveWake(3000);
        if (Object.keys(cmd).length === 1) return;
      }

      if (typeof cmd.musicGroove === "boolean") {
        setManualGroove(cmd.musicGroove);
        if (cmd.musicGroove) markAliveWake(3000);
      }

      if (typeof cmd.chatTyping === "boolean") {
        if (typingTimerRef.current) {
          window.clearTimeout(typingTimerRef.current);
          typingTimerRef.current = null;
        }
        setChatTyping(cmd.chatTyping);
        if (cmd.chatTyping) {
          markAliveWake(2200);
          if (v.state.activity === "idle" && v.state.form === "figure") {
            v.feel("curious", { hold: 1.8, over: 0.35 });
          }
          typingTimerRef.current = window.setTimeout(() => setChatTyping(false), 1800);
        }
        if (Object.keys(cmd).length === 1) return;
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
            v.feel("delighted", { hold: 2.0, over: 0.28 });
            v.accent("up-nod");
            portalTimerRef.current = window.setTimeout(() => setPortalPhase("idle"), 410);
          } else {
            portalTimerRef.current = window.setTimeout(() => setPortalPhase("idle"), 320);
          }
          if (Object.keys(cmd).length === 1) return;
        }

        if (typeof cmd.hovered === "boolean") {
          setPetHovered(cmd.hovered);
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
          Object.assign(pendingConfig, patch);
          rebuildTimerRef.current = window.setTimeout(() => {
            rebuildVisi(pendingConfig);
            pendingConfig = {};
          }, 160);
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
          const wasListening = sttListeningRef.current;
          sttListeningRef.current = cmd.sttListening;
          setSttListening(cmd.sttListening);
          if (cmd.sttListening) {
            if (!wasListening) {
              v.listen();
              setThinkingBar(null);
              showPill(null);
            }
            if (typeof cmd.sttLevel === "number") {
              setSttLevel(cmd.sttLevel);
            }
            // Only update transcript when Swift actually sends text (NEVER wipe on 60ms mic-level ticks!)
            if (typeof cmd.sttText === "string") {
              setSttText(cmd.sttText.trim());
            }
          } else {
            setSttLevel(0);
            setSttText("");
            if (v.state.activity === "listening") v.idle();
            if (!("pill" in cmd)) showPill(null);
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

        if (cmd.saveAvatar === true && !saveAvatar(cmd, v.state)) showPill("Avatar belum tersimpan");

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
      for (const timer of [pillTimerRef, portalTimerRef, rebuildTimerRef, speakEndTimerRef, clickTimerRef, typingTimerRef]) {
        if (timer.current !== null) window.clearTimeout(timer.current);
      }
      if (speakChoreoTimerRef.current !== null) window.clearInterval(speakChoreoTimerRef.current);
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
    postHost({ type: "dragEnd", moved: wasMoved });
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

  // In page/wander mode OR while vibing to music: pass DOM RefObject (unlocks 120Hz spring head-sway + natural blinking!)
  const visiTarget = gazeMode === "page" || gazeMode === "wander" || isVibing ? gazeAnchorRef : null;

  const studyPct =
    studyBar && studyBar.totalSec > 0
      ? Math.max(2, Math.min(100, ((studyBar.totalSec - studyBar.remainingSec) / studyBar.totalSec) * 100))
      : 0;

  const hasBottomHud = Boolean(studyBar);
  const isSideTimer = Boolean(studyBar && timerPlacement === "left");
  const topThinkingLabel = !sttListening && thinkingBar ? thinkingBar : null;
  const topPillLabel = !sttListening && !topThinkingLabel && pill ? pill : null;
  const isLongCaption = sttText.length > 14;

  const liveModeKey =
    skydiveState.mode === "guide" || skydiveState.mode === "ghost" ? skydiveState.mode : "drive";
  const liveModeLabel =
    liveModeKey === "guide" ? "Guide" : liveModeKey === "ghost" ? "Ghost" : "Drive";
  const showGuideRings = skydiveState.active && !skydiveState.muted && liveModeKey === "guide";
  const liveBtnTitle = !skydiveState.active
    ? "Live Co-Pilot (⌃⌥D)"
    : skydiveState.muted
      ? "Live Co-Pilot · Mic Muted (⌃⌥D)"
      : `Live Co-Pilot · ${liveModeLabel} (⌃⌥D)`;
  const liveBtnAriaLabel = !skydiveState.active
    ? "Start Live Co-Pilot (⌃⌥D)"
    : skydiveState.muted
      ? "Stop Live Co-Pilot (Mic Muted)"
      : `Stop Live Co-Pilot (${liveModeLabel})`;

  return (
    <div
      className={`stage-shell ${hasBottomHud ? (isSideTimer ? "has-timer-left" : "has-timer") : ""} ${petHovered ? "is-hovered" : ""}`}
      onPointerEnter={() => setPetHovered(true)}
      onPointerLeave={() => setPetHovered(false)}
    >
      {sttListening ? (
        <div className="micro-pill is-listening">
          <button
            type="button"
            className="pill-main-btn"
            onPointerDown={(e) => e.stopPropagation()}
            onClick={(e) => {
              e.stopPropagation();
              postHost({ type: "stopListen" });
            }}
            title="Klik untuk langsung kirim (atau tekan tombol voice lagi)"
          >
            <span className="pill-voice-bars" aria-hidden="true">
              {[0.65, 1.0, 0.72].map((w, i) => (
                <span
                  key={i}
                  style={{
                    height: `${Math.max(3, Math.min(11, 3 + sttLevel * 9 * w))}px`,
                  }}
                />
              ))}
            </span>
            <span className={`pill-caption-wrap ${isLongCaption ? "is-tail" : ""}`}>
              <span className="pill-caption-inner">{sttText || "Listening..."}</span>
            </span>
          </button>
          <button
            type="button"
            className="pill-cancel-btn"
            onPointerDown={(e) => e.stopPropagation()}
            onClick={(e) => {
              e.stopPropagation();
              postHost({ type: "cancelListen" });
            }}
            title="Cancel voice (`)"
            aria-label="Cancel voice"
          >
            ×
          </button>
        </div>
      ) : topThinkingLabel ? (
        <div className="micro-pill is-thinking">
          <button
            type="button"
            className="pill-main-btn"
            onPointerDown={(e) => e.stopPropagation()}
            onClick={(e) => {
              e.stopPropagation();
              postHost({ type: "openGlass", tab: "tasks" });
            }}
            title="Klik untuk buka Task Pad"
          >
            <span className="pill-pulse-bars" aria-hidden="true">
              <span />
              <span />
              <span />
            </span>
            <span className="pill-text">{topThinkingLabel}</span>
          </button>
          <button
            type="button"
            className="pill-cancel-btn"
            onPointerDown={(e) => e.stopPropagation()}
            onClick={(e) => {
              e.stopPropagation();
              postHost({ type: "cancelBackgroundTask" });
            }}
            title="Stop background task (⌃⌥X)"
            aria-label="Stop background task"
          >
            ×
          </button>
        </div>
      ) : topPillLabel ? (
        <div className="micro-pill">
          <span className="pill-text">{topPillLabel}</span>
        </div>
      ) : null}
      {portalPhase !== "idle" && <TeleportParticles phase={portalPhase} />}
      {isVibing && (
        <div className="visi-music-notes" aria-hidden="true">
          <svg className="vnote vnote-1" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
            <path d="M9 18V5l12-2v13" />
            <circle cx="6" cy="18" r="3" />
            <circle cx="18" cy="16" r="3" />
          </svg>
          <svg className="vnote vnote-2" width="10" height="10" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.3" strokeLinecap="round" strokeLinejoin="round">
            <path d="M9 18V5l10-2v11" />
            <circle cx="6" cy="18" r="3" />
          </svg>
        </div>
      )}
      <div
        className={`pet-avatar-wrap ${dragging ? "dragging" : ""} ${portalPhase !== "idle" ? `portal-${portalPhase}` : ""} ${isVibing ? "is-vibing" : aliveEnabled && !paused && !dragging ? "is-alive-float" : ""} ${chatTyping && !isVibing ? "is-typing-react" : ""}`}
        style={auraHueDeg !== 0 ? { filter: `hue-rotate(${auraHueDeg}deg)` } : undefined}
        onPointerDown={onAvatarPointerDown}
        onPointerMove={onAvatarPointerMove}
        onPointerUp={onAvatarPointerUp}
        onContextMenu={(e) => {
          e.preventDefault();
          postHost({ type: "openContextMenu" });
        }}
      >
        <div ref={gazeAnchorRef} className="gaze-anchor" aria-hidden="true" />
        <Visi visi={visi} framing={framing} still={still} target={visiTarget} />
      </div>
      <button
        type="button"
        className={`skydive-float-btn ${skydiveState.active ? "is-active" : ""} mode-${liveModeKey} ${skydiveState.muted ? "is-muted" : ""}`}
        onPointerDown={(e) => e.stopPropagation()}
        onPointerUp={(e) => e.stopPropagation()}
        onClick={(e) => {
          e.stopPropagation();
          postHost({ type: "toggleSkydive" });
        }}
        title={liveBtnTitle}
        aria-label={liveBtnAriaLabel}
        aria-pressed={skydiveState.active}
      >
        {showGuideRings ? (
          <svg
            className="live-orb-svg is-guide-rings"
            width="15"
            height="15"
            viewBox="0 0 18 18"
            fill="none"
            aria-hidden="true"
          >
            <circle
              className="live-orb-ring ring-outer"
              cx="9"
              cy="9"
              r="6.8"
              stroke="currentColor"
              strokeWidth="1.3"
            />
            <circle
              className="live-orb-ring ring-inner"
              cx="9"
              cy="9"
              r="4.2"
              stroke="currentColor"
              strokeWidth="1.35"
            />
            <circle className="live-orb-core" cx="9" cy="9" r="1.9" fill="currentColor" />
          </svg>
        ) : (
          <svg
            className="live-orb-svg is-wave-bars"
            width="14"
            height="14"
            viewBox="0 0 18 18"
            fill="none"
            aria-hidden="true"
          >
            <rect className="live-orb-bar bar-1" x="3" y="6.5" width="1.8" height="5" rx="0.9" fill="currentColor" />
            <rect className="live-orb-bar bar-2" x="6.4" y="3.5" width="1.8" height="11" rx="0.9" fill="currentColor" />
            <rect className="live-orb-bar bar-3" x="9.8" y="5" width="1.8" height="8" rx="0.9" fill="currentColor" />
            <rect className="live-orb-bar bar-4" x="13.2" y="6.5" width="1.8" height="5" rx="0.9" fill="currentColor" />
          </svg>
        )}
      </button>
      {studyBar && (
        <div
          className={`study-dock-below ${isSideTimer ? "is-side-left" : ""} ${studyBar.phase === "break" ? "is-break" : ""} ${studyBar.paused ? "is-paused" : ""}`}
          onPointerDown={(e) => e.stopPropagation()}
          onClick={(e) => {
            e.stopPropagation();
            postHost({ type: "openFocus" });
          }}
          role="button"
          tabIndex={0}
          title={`${studyBar.track} (${formatTotalBadge(studyBar.totalSec)}) — hover untuk detail, klik untuk Timer`}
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
          <span className="study-dock-actions">
            <span className="study-dock-pct">{Math.round(studyPct)}%</span>
            <span className="study-dock-btns">
              <button
                type="button"
                className="dock-mini-btn"
                onPointerDown={(e) => e.stopPropagation()}
                onClick={(e) => {
                  e.stopPropagation();
                  postHost({ type: studyBar.paused ? "studyResume" : "studyPause" });
                }}
                title={studyBar.paused ? "Resume timer" : "Pause timer"}
              >
                {studyBar.paused ? "Resume" : "Pause"}
              </button>
              <button
                type="button"
                className="dock-mini-btn"
                onPointerDown={(e) => e.stopPropagation()}
                onClick={(e) => {
                  e.stopPropagation();
                  postHost({ type: "openFocus" });
                }}
                title="Open Timer"
              >
                Timer
              </button>
            </span>
          </span>
        </div>
      )}
    </div>
  );
}
