import { useEffect, useMemo, useRef, useState } from "react";
import {
  Visi,
  createVisi,
  expressTool,
  useVisi,
  type AccentName,
  type Activity,
  type BodyName,
  type Colours,
  type FeelingName,
  type FigureName,
  type HeadName,
  type Vec,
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
        petSize: typeof s.petSize === "number" ? s.petSize : 180,
        ballWhileWorking: s.ballWhileWorking ?? true,
        hueTurn: typeof s.hueTurn === "number" ? s.hueTurn : 0,
        tint: typeof s.tint === "string" ? s.tint : "",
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
  };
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
  const state = useVisi(visi);

  const [petSize, setPetSize] = useState(boot.petSize);
  const [framing, setFraming] = useState<"bust" | "face">("bust");
  const [still, setStill] = useState(false);
  const [dragging, setDragging] = useState(false);
  const [aliveEnabled, setAliveEnabled] = useState(boot.aliveEnabled);
  const [appAdaptive, setAppAdaptive] = useState(boot.appAdaptive);
  const [gazeMode, setGazeMode] = useState<GazeMode>(boot.gazeMode);
  const [pageTarget, setPageTarget] = useState<Vec>({ x: -0.22, y: 0.06 });
  const [pageMicro, setPageMicro] = useState<Vec>({ x: 0, y: 0 });
  const [wanderTarget, setWanderTarget] = useState<Vec>({ x: 0, y: 0 });
  const [sleeping, setSleeping] = useState(false);
  const [pill, setPill] = useState<string | null>(null);
  const [glassOpen, setGlassOpen] = useState(false);

  const visiRef = useRef(visi);
  const expressRef = useRef(express);
  const storeConfigRef = useRef(storeConfig);
  const lastActivityAtRef = useRef(Date.now());
  const sleepingRef = useRef(false);
  const aliveRef = useRef(aliveEnabled);
  const appAdaptiveRef = useRef(appAdaptive);
  const gazeModeRef = useRef(gazeMode);
  const glassOpenRef = useRef(glassOpen);
  const pillTimerRef = useRef<number | null>(null);
  const speakEndTimerRef = useRef<number | null>(null);
  const dragRef = useRef({ active: false, moved: false, startX: 0, startY: 0 });
  const clickTimerRef = useRef<number | null>(null);

  visiRef.current = visi;
  expressRef.current = express;
  storeConfigRef.current = storeConfig;
  sleepingRef.current = sleeping;
  aliveRef.current = aliveEnabled;
  appAdaptiveRef.current = appAdaptive;
  gazeModeRef.current = gazeMode;
  glassOpenRef.current = glassOpen;
  (window as HostWindow).__visiGazeMode = gazeMode;

  function showPill(text: string | null, durationMs = 3000) {
    if (pillTimerRef.current) {
      window.clearTimeout(pillTimerRef.current);
      pillTimerRef.current = null;
    }
    setPill(text);
    if (text && durationMs > 0) {
      pillTimerRef.current = window.setTimeout(() => setPill(null), durationMs);
    }
  }

  function markAliveWake(boostMs = 2400) {
    lastActivityAtRef.current = Date.now();
    boostFps(boostMs);
    if (sleepingRef.current) {
      setSleeping(false);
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
    boostFps(2600);
  }

  // Only push state snapshots while GlassPanel is open (saves idle CPU/IPC!)
  useEffect(() => {
    if (!glassOpen) return;
    const publish = () => {
      postHost({
        type: "petState",
        state: {
          ...visiRef.current.state,
          fps: getMeasuredFps(),
          sleeping: sleepingRef.current,
          framing,
          petSize,
          pill,
        },
      });
    };
    publish();
    const timer = window.setInterval(publish, 750);
    return () => window.clearInterval(timer);
  }, [glassOpen, state, framing, petSize, sleeping, pill]);

  // 3-Tier Organic Alive Engine (never chases cursor in page/wander/still modes!)
  useEffect(() => {
    if (!aliveEnabled) {
      setPageMicro({ x: 0, y: 0 });
      if (sleepingRef.current) {
        setSleeping(false);
        setSleepThrottle(false);
      }
      return;
    }

    // Tier 1: Gentle reading micro-saccades for "page" mode & organic glances for "wander" mode
    const gazeTick = window.setInterval(() => {
      if (sleepingRef.current) return;
      if (gazeModeRef.current === "page") {
        // Subtle reading drift across the active page (never chasing mouse!)
        setPageMicro({
          x: (Math.random() * 2 - 1) * 0.14,
          y: (Math.random() * 2 - 1) * 0.08,
        });
        boostFps(900);
      } else if (gazeModeRef.current === "wander") {
        setWanderTarget({
          x: (Math.random() * 2 - 1) * 0.6,
          y: (Math.random() * 2 - 1) * 0.3,
        });
        boostFps(1200);
      }
    }, 3800);

    // Tier 2 & Tier 3: Spontaneous micro-mood + inactivity sleep
    const lifeTick = window.setInterval(() => {
      const v = visiRef.current;
      const idleSec = (Date.now() - lastActivityAtRef.current) / 1000;

      if (idleSec > 210 && v.state.activity === "idle" && !sleepingRef.current) {
        setSleeping(true);
        setSleepThrottle(true);
        v.feel("deflated", { over: 1.8 });
        showPill("Resting...", 0);
        return;
      }

      if (!sleepingRef.current && v.state.activity === "idle" && v.state.form === "figure") {
        const roll = Math.random();
        if (roll < 0.35) {
          boostFps(2600);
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
      boostFps(1800);
    };

    win.__visiCommand = (cmd) => {
      const v = visiRef.current;

      if (typeof cmd.glassOpen === "boolean") {
        setGlassOpen(cmd.glassOpen);
        if (cmd.glassOpen) boostFps(2600);
        return;
      }

      if (cmd.pageTarget && typeof cmd.pageTarget === "object") {
        const pt = cmd.pageTarget as { x?: number; y?: number };
        if (typeof pt.x === "number" && typeof pt.y === "number") {
          setPageTarget({ x: pt.x, y: pt.y });
          boostFps(1400);
        }
        return;
      }

      markAliveWake(2600);

      try {
        if (typeof cmd.size === "number") setPetSize(cmd.size);
        if (cmd.framing === "bust" || cmd.framing === "face") setFraming(cmd.framing);
        if (typeof cmd.still === "boolean") setStill(cmd.still);
        if (typeof cmd.aliveEnabled === "boolean") setAliveEnabled(cmd.aliveEnabled);
        if (typeof cmd.appAdaptive === "boolean") setAppAdaptive(cmd.appAdaptive);

        if (cmd.gazeMode === "page" || cmd.gazeMode === "mouse" || cmd.gazeMode === "wander" || cmd.gazeMode === "still") {
          setGazeMode(cmd.gazeMode);
          const wantFollow = cmd.gazeMode === "mouse";
          if (storeConfigRef.current.followPointer !== wantFollow) {
            rebuildVisi({ followPointer: wantFollow });
          }
        }

        if (cmd.quality === "eco" || cmd.quality === "balanced" || cmd.quality === "sharp") {
          setQualityTier(cmd.quality as QualityTier);
        }

        if (
          typeof cmd.hueTurn === "number" ||
          typeof cmd.tint === "string" ||
          typeof cmd.ballWhileWorking === "boolean"
        ) {
          rebuildVisi({
            ...(typeof cmd.hueTurn === "number" ? { hueTurn: cmd.hueTurn } : {}),
            ...(typeof cmd.tint === "string" ? { tint: cmd.tint } : {}),
            ...(typeof cmd.ballWhileWorking === "boolean"
              ? { ballWhileWorking: cmd.ballWhileWorking }
              : {}),
          });
          return;
        }

        if (typeof cmd.speechActive === "boolean") {
          if (cmd.speechActive) {
            v.speak();
            boostFps(5000);
          } else {
            v.voice(null);
            if (v.state.activity === "speaking") v.idle();
          }
        }
        if (typeof cmd.sttListening === "boolean") {
          if (cmd.sttListening) {
            v.listen();
            showPill("Listening...", 0);
            boostFps(4000);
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
          if (a === "idle") v.idle();
          else if (a === "listening") v.listen();
          else if (a === "thinking") v.think();
          else if (a === "speaking") v.speak();
          else if (a === "working") v.work();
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

    postHost({ type: "petReady" });
    return () => {
      delete win.__visiCommand;
      delete win.__visiVoiceLevel;
      delete win.__visiGaze;
      delete win.__visiAppContext;
      delete win.__visiPower;
    };
  }, []);

  function onAvatarPointerDown(e: React.PointerEvent) {
    markAliveWake(2600);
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

  // Strictly enforces cursor-free gaze unless gazeMode === "mouse"
  const gazeTarget: Vec | null =
    gazeMode === "mouse"
      ? null
      : gazeMode === "still"
        ? { x: 0, y: 0 }
        : gazeMode === "wander"
          ? wanderTarget
          : {
              x: Math.max(-0.85, Math.min(0.85, pageTarget.x + pageMicro.x)),
              y: Math.max(-0.6, Math.min(0.6, pageTarget.y + pageMicro.y)),
            };

  return (
    <div className="stage-shell">
      {pill && <div className="micro-pill">{pill}</div>}
      <div
        className={`pet-avatar-wrap ${dragging ? "dragging" : ""}`}
        style={{ width: petSize, height: petSize }}
        onPointerDown={onAvatarPointerDown}
        onPointerMove={onAvatarPointerMove}
        onPointerUp={onAvatarPointerUp}
        onContextMenu={(e) => {
          e.preventDefault();
          postHost({ type: "openContextMenu" });
        }}
      >
        <Visi visi={visi} framing={framing} still={still} target={gazeTarget} />
      </div>
    </div>
  );
}
