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

// Expressive 15-accent Disney-grade body-language choreography per persona (with wind-up anticipation!)
const SPEAK_CHOREOGRAPHY: Record<
  string,
  { intervalMs: number; opener: AccentName; accents: AccentName[]; aura?: FeelingName }
> = {
  rocky: {
    intervalMs: 1650,
    opener: "up-nod",
    accents: ["up-nod", "tilt", "body-lift", "glance", "small-beat", "lean-in", "take", "soft-nod"],
    aura: "warm",
  },
  "rocky-chords": {
    intervalMs: 1650,
    opener: "up-nod",
    accents: ["up-nod", "tilt", "body-lift", "glance", "small-beat", "lean-in", "take", "soft-nod"],
    aura: "warm",
  },
  jarvis: {
    intervalMs: 1950,
    opener: "eye-lead",
    accents: ["soft-nod", "lean-in", "glance", "small-beat", "hold", "tilt"],
    aura: "calm",
  },
  tars: {
    intervalMs: 2050,
    opener: "tilt",
    accents: ["tilt", "small-beat", "reverse", "soft-nod", "glance"],
  },
  baymax: {
    intervalMs: 2150,
    opener: "soft-nod",
    accents: ["soft-nod", "tilt", "hold", "lean-in"],
    aura: "warm",
  },
  coach: {
    intervalMs: 1600,
    opener: "hard-nod",
    accents: ["hard-nod", "body-lift", "lean-in", "up-nod", "eye-lead", "small-beat"],
    aura: "curious",
  },
  visi: {
    intervalMs: 1700,
    opener: "up-nod",
    accents: ["soft-nod", "tilt", "up-nod", "glance", "eye-lead", "small-beat", "lean-in", "body-lift", "take"],
    aura: "warm",
  },
};

type MusicGenreKey = "lofi" | "pop" | "hiphop" | "edm" | "rock" | "classical" | "talk";

type GenreChoreo = {
  mode: "speaking-beat" | "listening-sway";
  defaultBpm: number;
  path: { x: number; y: number }[];
  moods: { pleasure: number; arousal: number; dominance: number }[];
  accents: AccentName[];
  accentEveryBeats: number;
  accentSize: number;
  accentSpeed: number;
  voicePeak: number;
  cssClass: string;
};

const GENRE_CHOREO: Record<MusicGenreKey, GenreChoreo> = {
  lofi: {
    mode: "listening-sway",
    defaultBpm: 80,
    path: [
      { x: -0.58, y: 0.12 },
      { x: -0.18, y: -0.22 },
      { x: 0.58, y: 0.12 },
      { x: 0.18, y: -0.22 },
    ],
    moods: [
      { pleasure: 0.72, arousal: -0.15, dominance: 0.25 }, // warm chill smile
      { pleasure: 0.85, arousal: -0.45, dominance: -0.35 }, // dreamy docile sway
    ],
    accents: ["soft-nod", "tilt", "glance", "soft-nod"],
    accentEveryBeats: 4,
    accentSize: 1.35,
    accentSpeed: 0.85,
    voicePeak: 0,
    cssClass: "vibe-lofi",
  },
  pop: {
    mode: "speaking-beat",
    defaultBpm: 114,
    path: [
      { x: -0.76, y: 0.24 },
      { x: 0.0, y: -0.34 },
      { x: 0.76, y: 0.24 },
      { x: 0.0, y: -0.26 },
    ],
    moods: [
      { pleasure: 1.0, arousal: 0.88, dominance: 0.72 }, // delighted bounce
      { pleasure: 0.82, arousal: 0.42, dominance: 0.35 }, // warm joyful smile
    ],
    accents: ["up-nod", "tilt", "small-beat", "body-lift", "glance"],
    accentEveryBeats: 2,
    accentSize: 1.5,
    accentSpeed: 1.25,
    voicePeak: 0.68,
    cssClass: "vibe-pop",
  },
  hiphop: {
    mode: "speaking-beat",
    defaultBpm: 94,
    path: [
      { x: -0.38, y: -0.62 },
      { x: -0.22, y: 0.26 },
      { x: 0.38, y: -0.62 },
      { x: 0.22, y: 0.26 },
    ],
    moods: [
      { pleasure: 0.65, arousal: 0.62, dominance: 0.92 }, // confident swagger
      { pleasure: 0.88, arousal: 0.78, dominance: 0.85 },
    ],
    accents: ["hard-nod", "small-beat", "lean-in", "tilt"],
    accentEveryBeats: 2,
    accentSize: 1.65,
    accentSpeed: 1.1,
    voicePeak: 0.82,
    cssClass: "vibe-hiphop",
  },
  edm: {
    mode: "speaking-beat",
    defaultBpm: 128,
    path: [
      { x: -0.72, y: 0.34 },
      { x: 0.0, y: -0.64 },
      { x: 0.72, y: 0.34 },
      { x: 0.0, y: -0.64 },
    ],
    moods: [
      { pleasure: 1.0, arousal: 1.0, dominance: 1.0 }, // peak euphoric bounce + high swirl
      { pleasure: 0.95, arousal: 0.95, dominance: -0.5 }, // neon curious flash
    ],
    accents: ["body-lift", "hard-nod", "up-nod", "reverse", "small-beat"],
    accentEveryBeats: 2,
    accentSize: 1.75,
    accentSpeed: 1.45,
    voicePeak: 0.95,
    cssClass: "vibe-edm",
  },
  rock: {
    mode: "speaking-beat",
    defaultBpm: 136,
    path: [
      { x: -0.88, y: 0.38 },
      { x: 0.0, y: -0.82 },
      { x: 0.88, y: 0.38 },
      { x: 0.0, y: -0.82 },
    ],
    moods: [
      { pleasure: 0.35, arousal: 1.0, dominance: 0.95 }, // fierce electric energy + crown spikes!
      { pleasure: 0.9, arousal: 1.0, dominance: 0.9 },
    ],
    accents: ["hard-nod", "shake", "up-nod", "reverse"],
    accentEveryBeats: 2,
    accentSize: 1.95,
    accentSpeed: 1.55,
    voicePeak: 1.0,
    cssClass: "vibe-rock",
  },
  classical: {
    mode: "listening-sway",
    defaultBpm: 72,
    path: [
      { x: -0.74, y: 0.36 },
      { x: -0.25, y: -0.14 },
      { x: 0.74, y: 0.36 },
      { x: 0.25, y: 0.08 },
    ],
    moods: [
      { pleasure: 0.65, arousal: -0.4, dominance: 0.35 },
      { pleasure: 0.92, arousal: 0.25, dominance: -0.3 },
    ],
    accents: ["soft-nod", "tilt", "glance"],
    accentEveryBeats: 4,
    accentSize: 1.25,
    accentSpeed: 0.72,
    voicePeak: 0,
    cssClass: "vibe-classical",
  },
  talk: {
    mode: "listening-sway",
    defaultBpm: 72,
    path: [
      { x: -0.42, y: 0.08 },
      { x: -0.12, y: 0.14 },
      { x: 0.28, y: 0.04 },
      { x: 0.0, y: 0.1 },
    ],
    moods: [
      { pleasure: 0.88, arousal: 0.45, dominance: -0.55 }, // attentive curious companion watching with you!
      { pleasure: 0.65, arousal: 0.08, dominance: 0.25 },
    ],
    accents: ["soft-nod", "tilt", "glance"],
    accentEveryBeats: 5,
    accentSize: 1.15,
    accentSpeed: 0.9,
    voicePeak: 0,
    cssClass: "vibe-talk",
  },
};

function normalizeGenre(raw?: string): MusicGenreKey {
  if (raw === "lofi" || raw === "pop" || raw === "hiphop" || raw === "edm" || raw === "rock" || raw === "classical" || raw === "talk") {
    return raw;
  }
  return "pop";
}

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
    // Lively warm-alive resting PAD (NOT sleepy arousal:-1!) so eyes, colors & springs stay expressive!
    restingMood: { pleasure: 0.65, arousal: -0.15, dominance: 0.35 },
    spikiness: 0.34,
    ballWhileWorking: opts.ballWhileWorking,
    followPointer: true,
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
    tint: boot.tint,
    followPointer: true,
  }));

  const [visi, setVisi] = useState<VisiStore>(() => {
    setQualityTier(boot.quality);
    // Only tint requires WebGL store palette baking; hueTurn runs live at 60 FPS on GPU with ZERO rebuild!
    const colours: Colours | undefined = boot.tint ? { tint: boot.tint } : undefined;
    const initial = buildStore({
      head: avatar.head, body: avatar.body,
      ballWhileWorking: boot.ballWhileWorking,
      followPointer: true,
      colours,
    });
    initial.setSpikiness(avatar.spikiness);
    initial.form(avatar.form);
    return initial;
  });

  const express = useMemo(() => expressTool(visi), [visi]);

  const [framing, setFraming] = useState<"bust" | "face">(avatar.framing);
  const [isBallForm, setIsBallForm] = useState<boolean>(avatar.form === "ball");
  const [still, setStill] = useState(false);
  const [dragging, setDragging] = useState(false);
  const [aliveEnabled, setAliveEnabled] = useState(boot.aliveEnabled);
  const [gazeMode, setGazeMode] = useState<GazeMode>(boot.gazeMode);
  const [pill, setPill] = useState<string | null>(null);
  const [studyBar, setStudyBar] = useState<PetStudyBar | null>(null);
  const [thinkingBar, setThinkingBar] = useState<string | null>(null);
  const [portalPhase, setPortalPhase] = useState<"idle" | "depart" | "arrive">("idle");
  const [hueTurnDeg, setHueTurnDeg] = useState<number>(boot.hueTurn);
  const [auraHueDeg, setAuraHueDeg] = useState(0);
  const hueTurnRef = useRef<number>(boot.hueTurn);
  const auraHueRef = useRef<number>(0);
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
  const [nowPlaying, setNowPlaying] = useState<{
    playing: boolean;
    app: string;
    title: string;
    artist: string;
    genre: MusicGenreKey;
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
  const [manualGenre, setManualGenre] = useState<MusicGenreKey>("pop");
  const [manualBpm, setManualBpm] = useState(114);
  const [chatTyping, setChatTyping] = useState(false);
  const [roamState, setRoamState] = useState<
    "idle" | "look-left" | "look-right" | "move-left" | "move-right" | "hop-left" | "hop-right" | "land"
  >("idle");
  const [roamHopTick, setRoamHopTick] = useState(0);
  const roamResetTimerRef = useRef<number | null>(null);
  const isVibingRef = useRef(false);
  const chatTypingRef = useRef(false);
  chatTypingRef.current = chatTyping;
  const [mouseIdleAlive, setMouseIdleAlive] = useState(true);
  const mouseIdleTimerRef = useRef<number | null>(null);
  const sttListeningRef = useRef(false);
  const realSpeechActiveRef = useRef(false);
  const idleAnticActiveRef = useRef(false);
  const typingTimerRef = useRef<number | null>(null);
  const typingScanDirRef = useRef(1);
  const grooveStepRef = useRef(0);

  // Refs avoid ANY unnecessary React re-renders during idle gaze, animations, or IPC!
  const avatarWrapRef = useRef<HTMLDivElement>(null);
  const gazeAnchorRef = useRef<HTMLDivElement>(null);
  const directGazeRef = useRef<{ x: number; y: number } | null>(null);
  const visiRef = useRef(visi);
  const expressRef = useRef(express);
  const storeConfigRef = useRef(storeConfig);
  const petSizeRef = useRef(boot.petSize);
  const framingRef = useRef(framing);
  const isBallFormRef = useRef(isBallForm);
  isBallFormRef.current = isBallForm;

  // Keep isBallForm synced with live VisiStore (handles both manual Form->Ball AND work() auto-ball!)
  useEffect(() => {
    setIsBallForm(visi.state.form === "ball");
    return visi.subscribe(() => {
      const nextBall = visi.state.form === "ball";
      if (nextBall !== isBallFormRef.current) {
        isBallFormRef.current = nextBall;
        setIsBallForm(nextBall);
      }
    });
  }, [visi]);

  function applyLiveHueFilter(hueDeg: number, auraDeg: number) {
    const wrap = avatarWrapRef.current;
    if (!wrap) return;
    const total = ((hueDeg + auraDeg) % 360 + 360) % 360;
    wrap.style.filter = total !== 0 ? `hue-rotate(${total}deg)` : "";
  }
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

  // Exact headCentre viewport-coordinate positioning -> unlocks 100% FULL 3D yaw (±35°), pitch, head tilt & shoulder sway
  // with ZERO pitch skew and ZERO React re-renders!
  function syncGazeAnchor() {
    const el = gazeAnchorRef.current;
    const wrap = avatarWrapRef.current;
    if (!el || !wrap) return;
    let nx = 0;
    let ny = 0;
    if (directGazeRef.current) {
      nx = Math.max(-1, Math.min(1, directGazeRef.current.x));
      ny = Math.max(-1, Math.min(1, directGazeRef.current.y));
    } else if (gazeModeRef.current === "page") {
      nx = Math.max(-1, Math.min(1, pageTargetRef.current.x + pageMicroRef.current.x));
      ny = Math.max(-1, Math.min(1, pageTargetRef.current.y + pageMicroRef.current.y));
    } else if (gazeModeRef.current === "wander" || gazeModeRef.current === "mouse") {
      nx = Math.max(-1, Math.min(1, wanderTargetRef.current.x));
      ny = Math.max(-1, Math.min(1, wanderTargetRef.current.y));
    }
    const rect = wrap.getBoundingClientRect();
    const w = rect.width || 160;
    const h = rect.height || 160;
    const unitPx = Math.min(h * 0.92, w * 1.15);
    const lift = (isBallFormRef.current || framingRef.current === "face") ? 0 : 0.15;
    const cx = rect.left + w / 2;
    const cy = rect.top + h / 2 - lift * unitPx;
    const reach = Math.max(w, h) * 0.62;
    el.style.left = `${(cx + nx * reach).toFixed(1)}px`;
    el.style.top = `${(cy - ny * reach).toFixed(1)}px`;
  }

  useEffect(() => {
    syncGazeAnchor();
  }, [gazeMode, framing, isBallForm]);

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
    const colours: Colours | undefined = next.tint ? { tint: next.tint } : undefined;
    setVisi((prev) =>
      buildStore(
        {
          head: prev.state.head,
          body: prev.state.body,
          ballWhileWorking: next.ballWhileWorking,
          followPointer: true,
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
  isVibingRef.current = isVibing;
  const activeGenre: MusicGenreKey = nowPlaying.playing ? nowPlaying.genre : manualGenre;
  const activeBpm: number = nowPlaying.playing ? nowPlaying.bpm : manualBpm;
  const activeChoreo = GENRE_CHOREO[activeGenre] ?? GENRE_CHOREO.pop;

  // Genre-Adaptive Music Groove Engine:
  // - Fixes visi-react's silent-drop bug by entering `speaking` (with explicit beat voice 0..1 -> ZERO random babble!)
  //   or `listening` (for Lo-Fi/Classical/Talk -> zero hue shift, organic soft-nod & tilt!)
  // - Drives TRUE 3D head yaw/pitch/roll, shader spike waves, color-flow beat surges, and Disney accents at exact BPM!
  useEffect(() => {
    if (!isVibing) return;
    markAliveWake(4000);

    const choreo = GENRE_CHOREO[activeGenre] ?? GENRE_CHOREO.pop;
    const effBpm = Math.max(60, Math.min(165, activeBpm || choreo.defaultBpm));
    const beatMs = Math.round(60000 / effBpm);
    let ownedActivity: "speaking" | "listening" | null = null;
    let beatCount = 0;
    let moodIdx = 0;
    let voiceDecayTimer: number | null = null;

    const acquireGrooveActivity = () => {
      const curr = visiRef.current;
      if (realSpeechActiveRef.current || sttListeningRef.current) return false;
      if (curr.state.form !== "figure") return false;
      if (curr.state.activity === "thinking" || curr.state.activity === "working") return false;

      if (choreo.mode === "speaking-beat") {
        if (curr.state.activity !== "speaking") {
          curr.speak();
          curr.voice(0.0);
        }
        ownedActivity = "speaking";
        return true;
      } else {
        if (curr.state.activity !== "listening") {
          curr.listen();
        }
        ownedActivity = "listening";
        return true;
      }
    };

    const initialMood = choreo.moods[0];
    if (initialMood && !realSpeechActiveRef.current) {
      visiRef.current.feel(initialMood, { over: 0.45 });
    }
    if (acquireGrooveActivity()) {
      const opener = choreo.accents[0];
      if (opener) {
        visiRef.current.accent(opener, { size: choreo.accentSize, speed: choreo.accentSpeed, lead: 0.1 });
      }
    }

    const pulseBeat = () => {
      if (sleepingRef.current || realSpeechActiveRef.current || sttListeningRef.current) return;
      boostFps(beatMs * 3);

      // 1. Full-reach 3D gaze & head sway path synced to genre rhythm
      const pt = choreo.path[grooveStepRef.current % choreo.path.length];
      grooveStepRef.current += 1;
      directGazeRef.current = { x: pt.x, y: pt.y };
      syncGazeAnchor();

      // 2. Unlock WebGL 3D accents & shader beat pulse!
      const canAct = acquireGrooveActivity();
      if (canAct) {
        const curr = visiRef.current;
        if (choreo.mode === "speaking-beat" && choreo.voicePeak > 0) {
          // Kick/beat envelope: hits peak on downbeat, decays cleanly to 0.0 so Visi NEVER babbles!
          const peak = beatCount % 2 === 0 ? choreo.voicePeak : choreo.voicePeak * 0.58;
          curr.voice(peak);
          if (voiceDecayTimer) window.clearTimeout(voiceDecayTimer);
          let lvl = peak;
          const decayStep = () => {
            if (realSpeechActiveRef.current || !ownedActivity) return;
            lvl *= 0.42;
            if (lvl < 0.04) {
              curr.voice(0.0);
              voiceDecayTimer = null;
            } else {
              curr.voice(lvl);
              voiceDecayTimer = window.setTimeout(decayStep, Math.max(45, Math.round(beatMs * 0.16)));
            }
          };
          voiceDecayTimer = window.setTimeout(decayStep, Math.max(55, Math.round(beatMs * 0.18)));
        }

        if (beatCount % choreo.accentEveryBeats === 0) {
          const acc = choreo.accents[Math.floor(beatCount / choreo.accentEveryBeats) % choreo.accents.length];
          const side: "left" | "right" = (beatCount / choreo.accentEveryBeats) % 2 === 0 ? "left" : "right";
          try {
            curr.accent(acc, {
              size: choreo.accentSize,
              speed: choreo.accentSpeed,
              side,
              lead: Math.min(0.14, beatMs / 4500),
            });
          } catch {
            // ignore if activity changed mid-beat
          }
        }

        // Phrase-boundary emotional color & face shift (every 8 beats -> smooth breathing, never thrashing!)
        if (beatCount > 0 && beatCount % 8 === 0 && choreo.moods.length > 1) {
          moodIdx = (moodIdx + 1) % choreo.moods.length;
          curr.feel(choreo.moods[moodIdx], { over: 0.75 });
        }
      }

      beatCount += 1;
    };

    const beatTimer = window.setInterval(pulseBeat, beatMs);
    pulseBeat();

    return () => {
      window.clearInterval(beatTimer);
      if (voiceDecayTimer) window.clearTimeout(voiceDecayTimer);
      directGazeRef.current = null;
      syncGazeAnchor();
      const curr = visiRef.current;
      if (!realSpeechActiveRef.current && !sttListeningRef.current) {
        if (ownedActivity === "speaking" && curr.state.activity === "speaking") {
          curr.voice(null);
          curr.idle();
        } else if (ownedActivity === "listening" && curr.state.activity === "listening") {
          curr.idle();
        }
        curr.feel(null, { over: 0.7 });
      }
      ownedActivity = null;
    };
  }, [isVibing, activeGenre, activeBpm]);

  // 3-Layer Vector / Cozmo / EMO Organic Alive Engine (variable randomized timers, full 3D gaze freedom!)
  useEffect(() => {
    if (paused) return;
    if (!aliveEnabled) {
      pageMicroRef.current = { x: 0, y: 0 };
      directGazeRef.current = null;
      syncGazeAnchor();
      if (sleepingRef.current) {
        sleepingRef.current = false;
        setSleepThrottle(false);
      }
      return;
    }

    let cancelled = false;
    let saccadeTimer: number | null = null;
    let lifeTimer: number | null = null;
    let anticResetTimer: number | null = null;

    // Layer A: Organic Oculomotor Saccades & Curious 3D Look-Around (never rigid constant timer!)
    const scheduleSaccade = () => {
      const delayMs = 950 + Math.random() * 1750;
      saccadeTimer = window.setTimeout(() => {
        if (cancelled) return;
        const v = visiRef.current;
        if (!sleepingRef.current && !isVibing && !directGazeRef.current) {
          if (v.state.activity === "thinking") {
            // Authentic cognitive gaze aversion: look up-and-away thoughtfully!
            const side = Math.random() < 0.5 ? -1 : 1;
            pageMicroRef.current = { x: side * (0.68 + Math.random() * 0.28), y: 0.52 + Math.random() * 0.3 };
            wanderTargetRef.current = { ...pageMicroRef.current };
            syncGazeAnchor();
          } else if (gazeModeRef.current === "page" || gazeModeRef.current === "wander" || gazeModeRef.current === "mouse") {
            const roll = Math.random();
            if (roll < 0.24) {
              // Direct warm eye-contact with the user!
              pageMicroRef.current = {
                x: -pageTargetRef.current.x + (Math.random() * 0.14 - 0.07),
                y: -pageTargetRef.current.y + (0.04 + Math.random() * 0.1),
              };
              wanderTargetRef.current = { x: Math.random() * 0.14 - 0.07, y: 0.06 };
            } else if (roll < 0.56) {
              // Wide curious look around the desktop (full 3D head yaw + body follow!)
              const tx = (Math.random() < 0.5 ? -1 : 1) * (0.55 + Math.random() * 0.42);
              const ty = (Math.random() * 2 - 1) * 0.46;
              pageMicroRef.current = { x: tx - pageTargetRef.current.x * 0.4, y: ty };
              wanderTargetRef.current = { x: tx, y: ty };
            } else {
              // Crisp micro-saccade near current fixation
              pageMicroRef.current = {
                x: (Math.random() * 2 - 1) * 0.34,
                y: (Math.random() * 2 - 1) * 0.22,
              };
              wanderTargetRef.current = {
                x: Math.max(-0.92, Math.min(0.92, wanderTargetRef.current.x + (Math.random() * 2 - 1) * 0.35)),
                y: Math.max(-0.55, Math.min(0.55, wanderTargetRef.current.y + (Math.random() * 2 - 1) * 0.24)),
              };
            }
            syncGazeAnchor();
          }
        }
        scheduleSaccade();
      }, delayMs);
    };

    // Layer B: Living Micro-Emotions & Autonomous Companion Antics (every 5.5-11.5s!)
    const scheduleLife = () => {
      const delayMs = 5500 + Math.random() * 6000;
      lifeTimer = window.setTimeout(() => {
        if (cancelled) return;
        const v = visiRef.current;
        const idleSec = (Date.now() - lastActivityAtRef.current) / 1000;

        if (idleSec > 260 && v.state.activity === "idle" && !sleepingRef.current && !isVibing) {
          sleepingRef.current = true;
          setSleepThrottle(true);
          v.feel({ pleasure: 0.35, arousal: -1.0, dominance: -0.45 }, { over: 1.8 });
          pageMicroRef.current = { x: 0, y: -0.48 };
          wanderTargetRef.current = { x: 0, y: -0.48 };
          syncGazeAnchor();
          showPill("Resting...", 0);
          scheduleLife();
          return;
        }

        if (
          !sleepingRef.current &&
          !isVibing &&
          !realSpeechActiveRef.current &&
          !sttListeningRef.current &&
          v.state.activity === "idle" &&
          v.state.form === "figure"
        ) {
          // Stay at cinema-smooth 24Hz during passive idle antics (no unnecessary 60Hz GPU spikes!)
          const roll = Math.random();
          if (roll < 0.28) {
            // Curious head-tilt + uneven inquiring eyes + real WebGL `tilt` accent!
            v.feel({ pleasure: 0.92, arousal: 0.65, dominance: -0.68 }, { hold: 2.3, over: 0.42 });
            idleAnticActiveRef.current = true;
            v.listen();
            v.accent("tilt", { size: 1.35, speed: 0.95, side: Math.random() < 0.5 ? "left" : "right", lead: 0.14 });
            if (anticResetTimer) window.clearTimeout(anticResetTimer);
            anticResetTimer = window.setTimeout(() => {
              idleAnticActiveRef.current = false;
              if (visiRef.current.state.activity === "listening" && !sttListeningRef.current && !isVibing) {
                visiRef.current.idle();
              }
            }, 1150);
          } else if (roll < 0.52) {
            // Playful curious glance + smiling cheeks
            v.feel("warm", { hold: 2.5, over: 0.5 });
            idleAnticActiveRef.current = true;
            v.listen();
            v.accent("glance", { size: 1.45, speed: 1.05, side: Math.random() < 0.5 ? "left" : "right" });
            if (anticResetTimer) window.clearTimeout(anticResetTimer);
            anticResetTimer = window.setTimeout(() => {
              idleAnticActiveRef.current = false;
              if (visiRef.current.state.activity === "listening" && !sttListeningRef.current && !isVibing) {
                visiRef.current.idle();
              }
            }, 1050);
          } else if (roll < 0.72) {
            // Joyful delighted mini-perk & cheek bounce (NO settleMotion!)
            v.feel({ pleasure: 0.96, arousal: 0.62, dominance: 0.65 }, { hold: 2.0, over: 0.36 });
          } else if (roll < 0.86) {
            // Brief playful eye-dart curiosity (`unsure`-adjacent darting saccades!)
            v.feel({ pleasure: 0.05, arousal: 0.32, dominance: -0.35 }, { hold: 1.6, over: 0.42 });
          } else {
            // Soft affectionate nod & warm emotional breath
            v.feel({ pleasure: 0.72, arousal: 0.12, dominance: 0.28 }, { hold: 2.8, over: 0.7 });
            idleAnticActiveRef.current = true;
            v.listen();
            v.accent("soft-nod", { size: 1.25, speed: 0.9 });
            if (anticResetTimer) window.clearTimeout(anticResetTimer);
            anticResetTimer = window.setTimeout(() => {
              idleAnticActiveRef.current = false;
              if (visiRef.current.state.activity === "listening" && !sttListeningRef.current && !isVibing) {
                visiRef.current.idle();
              }
            }, 950);
          }
        }
        scheduleLife();
      }, delayMs);
    };

    scheduleSaccade();
    scheduleLife();

    return () => {
      cancelled = true;
      if (saccadeTimer) window.clearTimeout(saccadeTimer);
      if (lifeTimer) window.clearTimeout(lifeTimer);
      if (anticResetTimer) window.clearTimeout(anticResetTimer);
      if (idleAnticActiveRef.current && visiRef.current.state.activity === "listening" && !sttListeningRef.current) {
        idleAnticActiveRef.current = false;
        visiRef.current.idle();
      }
    };
  }, [aliveEnabled, paused, isVibing]);

  // Register Swift <-> PetStage hooks
  useEffect(() => {
    const win = window as HostWindow;

    let pendingConfig: Partial<typeof storeConfig> = {};
    win.__visiVoiceLevel = (level) => {
      if (level !== null && level > 0.02) boostFps(900);
      visiRef.current.voice(level);
    };

    // Only responds when gazeMode === "mouse": follows cursor live, then seamlessly hands back to 3D alive saccades after 2.2s stillness!
    win.__visiGaze = (clientX, clientY) => {
      if (gazeModeRef.current !== "mouse") return;
      markAliveWake(1800);
      setMouseIdleAlive(false);
      if (mouseIdleTimerRef.current) window.clearTimeout(mouseIdleTimerRef.current);
      mouseIdleTimerRef.current = window.setTimeout(() => {
        setMouseIdleAlive(true);
      }, 2200);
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
        const nextGenre = normalizeGenre(typeof np.genre === "string" ? np.genre : undefined);
        const nextGenreLabel = typeof np.genreLabel === "string" ? np.genreLabel : "";
        const nextBpm = typeof np.bpm === "number" && np.bpm >= 60 ? np.bpm : GENRE_CHOREO[nextGenre].defaultBpm;
        setNowPlaying((prev) => {
          if (nextPlaying && (!prev.playing || prev.title !== nextTitle) && nextTitle) {
            const shortSong = nextTitle.length > 16 ? `${nextTitle.slice(0, 15)}…` : nextTitle;
            const tag = nextGenre === "talk" ? "Watching" : (nextGenreLabel || "Vibing");
            showPill(`${tag} · ${shortSong}`, 2800);
          }
          return {
            playing: nextPlaying,
            app: nextApp,
            title: nextTitle,
            artist: nextArtist,
            genre: nextGenre,
            genreLabel: nextGenreLabel,
            bpm: nextBpm,
          };
        });
        if (nextPlaying) markAliveWake(3000);
        if (Object.keys(cmd).length === 1) return;
      }

      if (typeof cmd.musicGenre === "string") {
        const g = normalizeGenre(cmd.musicGenre);
        setManualGenre(g);
        if (typeof cmd.musicBpm === "number") setManualBpm(cmd.musicBpm);
        else setManualBpm(GENRE_CHOREO[g].defaultBpm);
      }

      if (typeof cmd.musicGroove === "boolean") {
        setManualGroove(cmd.musicGroove);
        if (cmd.musicGroove) markAliveWake(3000);
      }

      if (cmd.roamCue && typeof cmd.roamCue === "object") {
        const rc = cmd.roamCue as Record<string, unknown>;
        const phase = typeof rc.phase === "string" ? rc.phase : "";
        const dir = typeof rc.dir === "number" ? rc.dir : 1;
        const style = typeof rc.style === "string" ? rc.style : "swoop";
        if (roamResetTimerRef.current) {
          window.clearTimeout(roamResetTimerRef.current);
          roamResetTimerRef.current = null;
        }
        if (phase === "look") {
          boostFps(1700);
          setRoamState(dir < 0 ? "look-left" : "look-right");
          directGazeRef.current = { x: dir < 0 ? -0.95 : 0.95, y: style === "swoop" ? 0.22 : 0.08 };
          syncGazeAnchor();
          if (v.state.activity === "idle" && v.state.form === "figure") {
            v.feel(
              style === "peek"
                ? { pleasure: 0.9, arousal: 0.64, dominance: -0.68 }
                : { pleasure: 0.92, arousal: 0.56, dominance: -0.48 },
              { hold: 1.4, over: 0.26 },
            );
          }
        } else if (phase === "hop") {
          boostFps(1400);
          setRoamState(dir < 0 ? "hop-left" : "hop-right");
          setRoamHopTick((t) => t + 1);
          directGazeRef.current = { x: dir < 0 ? -0.84 : 0.84, y: 0.26 };
          syncGazeAnchor();
          if (v.state.activity === "idle" && v.state.form === "figure") {
            v.feel({ pleasure: 0.96, arousal: 0.68, dominance: 0.55 }, { hold: 1.6, over: 0.24 });
          }
        } else if (phase === "move") {
          boostFps(2600);
          setRoamState(dir < 0 ? "move-left" : "move-right");
          directGazeRef.current = {
            x: dir < 0 ? -0.84 : 0.84,
            y: style === "swoop" ? 0.26 : -0.02,
          };
          syncGazeAnchor();
          if (v.state.activity === "idle" && v.state.form === "figure") {
            v.feel(
              style === "peek"
                ? { pleasure: 0.85, arousal: 0.48, dominance: -0.35 }
                : { pleasure: 0.92, arousal: 0.52, dominance: 0.45 },
              { hold: 2.2, over: 0.32 },
            );
          }
        } else if (phase === "arrive") {
          setRoamState(dir !== 0 ? "land" : "idle");
          if (dir !== 0) {
            // Warmly glance back toward user/screen center right after soft landing!
            directGazeRef.current = { x: dir < 0 ? 0.22 : -0.22, y: 0.12 };
            syncGazeAnchor();
            if (v.state.activity === "idle" && v.state.form === "figure") {
              v.feel(style === "peek" ? "curious" : "warm", { hold: 1.9, over: 0.38 });
            }
            roamResetTimerRef.current = window.setTimeout(() => {
              setRoamState("idle");
              if (!isVibingRef.current && !chatTypingRef.current && !realSpeechActiveRef.current) {
                directGazeRef.current = null;
                syncGazeAnchor();
              }
            }, 640);
          } else {
            if (!isVibingRef.current && !chatTypingRef.current && !realSpeechActiveRef.current) {
              directGazeRef.current = null;
              syncGazeAnchor();
            }
          }
        }
        if (Object.keys(cmd).length === 1) return;
      }

      if (typeof cmd.chatTyping === "boolean") {
        if (typingTimerRef.current) {
          window.clearTimeout(typingTimerRef.current);
          typingTimerRef.current = null;
        }
        setChatTyping(cmd.chatTyping);
        if (cmd.chatTyping) {
          markAliveWake(2400);
          // Sweep eyes left-right "reading" as Gung types in Chat!
          typingScanDirRef.current *= -1;
          directGazeRef.current = { x: typingScanDirRef.current * 0.52, y: -0.18 };
          syncGazeAnchor();
          if (v.state.activity === "idle" && v.state.form === "figure") {
            v.feel({ pleasure: 0.9, arousal: 0.62, dominance: -0.58 }, { hold: 2.0, over: 0.3 });
          }
          typingTimerRef.current = window.setTimeout(() => {
            setChatTyping(false);
            directGazeRef.current = null;
            syncGazeAnchor();
          }, 1800);
        } else {
          directGazeRef.current = null;
          syncGazeAnchor();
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
          auraHueRef.current = cmd.auraHueDeg;
          applyLiveHueFilter(hueTurnRef.current, cmd.auraHueDeg);
          setAuraHueDeg(cmd.auraHueDeg);
        }

        if (typeof cmd.hueTurn === "number") {
          // 0ms live GPU hue rotation while scrubbing — NEVER destroys or rebuilds WebGL!
          hueTurnRef.current = cmd.hueTurn;
          applyLiveHueFilter(cmd.hueTurn, auraHueRef.current);
          setHueTurnDeg(cmd.hueTurn);
          if (Object.keys(cmd).length === 1) return;
        }

        if (
          typeof cmd.tint === "string" ||
          typeof cmd.ballWhileWorking === "boolean"
        ) {
          const patch = {
            ...(typeof cmd.tint === "string" ? { tint: cmd.tint } : {}),
            ...(typeof cmd.ballWhileWorking === "boolean"
              ? { ballWhileWorking: cmd.ballWhileWorking }
              : {}),
          };
          // Debounce WebGL rebuilds only for tint/ballWhileWorking
          if (rebuildTimerRef.current) window.clearTimeout(rebuildTimerRef.current);
          Object.assign(pendingConfig, patch);
          rebuildTimerRef.current = window.setTimeout(() => {
            rebuildVisi(pendingConfig);
            pendingConfig = {};
          }, 160);
        }

        if (typeof cmd.speechActive === "boolean") {
          realSpeechActiveRef.current = cmd.speechActive;
          if (speakChoreoTimerRef.current) {
            window.clearInterval(speakChoreoTimerRef.current);
            speakChoreoTimerRef.current = null;
          }
          if (cmd.speechActive) {
            // Snap eyes back to viewer right before speaking (authentic conversational eye-contact!)
            directGazeRef.current = { x: 0, y: 0.06 };
            syncGazeAnchor();
            if (v.state.form !== "figure") v.form("figure");
            v.speak();
            const choreo = SPEAK_CHOREOGRAPHY[personaIdRef.current] ?? SPEAK_CHOREOGRAPHY.visi;
            speakChoreoStepRef.current = 0;
            v.accent(choreo.opener, { size: 1.35, lead: 0.14 });
            if (choreo.aura && !v.state.feeling) {
              v.feel(choreo.aura, { hold: 2.8, over: 0.35 });
            }
            speakChoreoTimerRef.current = window.setInterval(() => {
              const curr = visiRef.current;
              if (curr.state.activity !== "speaking" || curr.state.form !== "figure") return;
              const c = SPEAK_CHOREOGRAPHY[personaIdRef.current] ?? SPEAK_CHOREOGRAPHY.visi;
              const pick = c.accents[speakChoreoStepRef.current % c.accents.length];
              speakChoreoStepRef.current += 1;
              curr.accent(pick, {
                size: 1.1 + Math.random() * 0.45,
                speed: 0.9 + Math.random() * 0.3,
                side: speakChoreoStepRef.current % 2 === 0 ? "left" : "right",
                lead: 0.12,
              });
            }, choreo.intervalMs);
          } else {
            directGazeRef.current = null;
            syncGazeAnchor();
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
      for (const timer of [pillTimerRef, portalTimerRef, rebuildTimerRef, speakEndTimerRef, clickTimerRef, typingTimerRef, mouseIdleTimerRef, roamResetTimerRef]) {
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
      v.voice(0.0);
      v.feel("delighted", { hold: 2.6, over: 0.24 });
      v.accent("up-nod", { size: 1.6, lead: 0.12 });
      window.setTimeout(() => {
        if (visiRef.current.state.activity === "speaking" && !realSpeechActiveRef.current) {
          visiRef.current.accent("body-lift", { size: 1.3 });
        }
      }, 420);
      if (speakEndTimerRef.current) window.clearTimeout(speakEndTimerRef.current);
      speakEndTimerRef.current = window.setTimeout(() => {
        if (visiRef.current.state.activity === "speaking" && !realSpeechActiveRef.current && !isVibing) {
          visiRef.current.voice(null);
          visiRef.current.idle();
        }
      }, 1550);
    } else {
      clickTimerRef.current = window.setTimeout(() => {
        clickTimerRef.current = null;
        postHost({ type: "toggleGlass" });
      }, 200);
    }
  }

  // Unlock full 120Hz spring head-turns & alive saccades in page, wander, vibing, typing, roaming, OR whenever cursor rests in mouse mode!
  const visiTarget =
    gazeMode === "page" ||
    gazeMode === "wander" ||
    isVibing ||
    chatTyping ||
    roamState !== "idle" ||
    (gazeMode === "mouse" && mouseIdleAlive)
      ? gazeAnchorRef
      : null;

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
      onPointerEnter={() => {
        setPetHovered(true);
        markAliveWake(2800);
        // Companion greeting on hover: direct eye contact + warm curious perk!
        if (!isVibing && !realSpeechActiveRef.current && !sttListeningRef.current) {
          directGazeRef.current = { x: 0, y: 0.08 };
          syncGazeAnchor();
          const v = visiRef.current;
          if (v.state.activity === "idle" && v.state.form === "figure") {
            v.feel("curious", { hold: 1.4, over: 0.28 });
          }
        }
      }}
      onPointerLeave={() => {
        setPetHovered(false);
        if (!isVibing && !chatTyping && !realSpeechActiveRef.current) {
          directGazeRef.current = null;
          syncGazeAnchor();
        }
      }}
    >
      {/* Gaze anchor lives OUTSIDE transforming .pet-avatar-wrap at exact viewport headCentre math! */}
      <div ref={gazeAnchorRef} className="gaze-anchor" aria-hidden="true" />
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
      {isVibing && activeGenre !== "talk" && (
        <div className={`visi-music-notes ${activeChoreo.cssClass}`} aria-hidden="true">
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
        ref={avatarWrapRef}
        className={`pet-avatar-wrap ${dragging ? "dragging" : ""} ${portalPhase !== "idle" ? `portal-${portalPhase}` : ""} ${roamState === "idle" ? "" : roamState === "hop-left" || roamState === "hop-right" ? `roam-${roamState}${roamHopTick % 2 === 1 ? "-b" : ""}` : `roam-${roamState}`} ${isVibing ? `is-vibing ${activeChoreo.cssClass}` : aliveEnabled && !paused && !dragging ? "is-alive-float" : ""} ${chatTyping && !isVibing ? "is-typing-react" : ""}`}
        style={
          ((hueTurnDeg + auraHueDeg) % 360 + 360) % 360 !== 0
            ? { filter: `hue-rotate(${(((hueTurnDeg + auraHueDeg) % 360) + 360) % 360}deg)` }
            : undefined
        }
        onPointerDown={onAvatarPointerDown}
        onPointerMove={onAvatarPointerMove}
        onPointerUp={onAvatarPointerUp}
        onContextMenu={(e) => {
          e.preventDefault();
          postHost({ type: "openContextMenu" });
        }}
      >
        <Visi visi={visi} framing={isBallForm ? "face" : framing} still={still} target={visiTarget} />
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
