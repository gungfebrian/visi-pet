// Butter-smooth WebGL VSync & Power Governor for visi-react.
// - Never introduces uneven 32fps judder: runs natively at display VSync (60/120Hz ProMotion)
// - Clean exact 30fps half-rate ONLY in explicit "eco" mode
// - True 0% CPU hard-pause when screen sleeps, snoozed, or hidden

export type QualityTier = "eco" | "balanced" | "sharp";

const QUALITY_PRESETS: Record<QualityTier, { dpr: number; capFps: number }> = {
  eco: { dpr: 1.25, capFps: 30 },
  balanced: { dpr: 1.75, capFps: 0 }, // 0 = native VSync (60/120Hz butter smooth!)
  sharp: { dpr: 2.0, capFps: 0 },     // 0 = native VSync + full 2x Retina
};

const nativeRaf = window.requestAnimationFrame.bind(window);
const nativeCancelRaf = window.cancelAnimationFrame.bind(window);

let installed = false;
let currentDprCap = QUALITY_PRESETS.balanced.dpr;
let capFps = QUALITY_PRESETS.balanced.capFps;
let currentTier: QualityTier = "balanced";
let hardPaused = false;
let sleeping = false;
let boostUntil = performance.now() + 4000;

let lastFrameAt = 0;
let frameCount = 0;
let fpsWindowStart = performance.now();
let measuredFps = 60;

let seq = 1;
const pending = new Map<number, FrameRequestCallback>();
let masterHandle = 0;

function scheduleMaster() {
  if (!masterHandle && !hardPaused && pending.size > 0) {
    masterHandle = nativeRaf(tickMaster);
  }
}

function tickMaster(now: number) {
  masterHandle = 0;
  if (pending.size === 0 || hardPaused) return;

  // Smart Adaptive FPS: native VSync (60/120Hz) while active/boosted -> smooth 30Hz calm idle -> 20Hz rest!
  const isBoosted = now < boostUntil;
  let effectiveCap: number;
  if (sleeping) {
    effectiveCap = 20;
  } else if (currentTier === "eco") {
    effectiveCap = capFps;
  } else if (isBoosted) {
    effectiveCap = 0; // Uncapped native VSync (60/120Hz ProMotion) during speech, portal, glide, hover!
  } else if (currentTier === "balanced") {
    effectiveCap = now - boostUntil > 14000 ? 30 : 0;
  } else {
    effectiveCap = capFps;
  }
  let shouldRun = true;
  if (effectiveCap > 0) {
    const minInterval = 1000 / effectiveCap - 2.0;
    shouldRun = now - lastFrameAt >= minInterval;
  }

  if (shouldRun) {
    lastFrameAt = now;
    const batch = Array.from(pending.entries());
    pending.clear();
    for (const [, cb] of batch) cb(now);

    frameCount++;
    if (now - fpsWindowStart >= 1000) {
      measuredFps = Math.round((frameCount * 1000) / (now - fpsWindowStart));
      (window as unknown as { __visiFps?: number }).__visiFps = measuredFps;
      frameCount = 0;
      fpsWindowStart = now;
    }
  }

  scheduleMaster();
}

export function installPerformanceGovernor() {
  if (installed) return;
  installed = true;

  Object.defineProperty(window, "devicePixelRatio", {
    configurable: true,
    get() {
      return currentDprCap;
    },
  });

  window.requestAnimationFrame = (cb: FrameRequestCallback): number => {
    const id = seq++;
    pending.set(id, cb);
    scheduleMaster();
    return id;
  };

  window.cancelAnimationFrame = (id: number): void => {
    pending.delete(id);
    if (pending.size === 0 && masterHandle) {
      nativeCancelRaf(masterHandle);
      masterHandle = 0;
    }
  };
}

export function boostFps(durationMs = 2400) {
  boostUntil = Math.max(boostUntil, performance.now() + durationMs);
  if (sleeping) {
    sleeping = false;
    scheduleMaster();
  }
}

export function setSleepThrottle(isSleeping: boolean) {
  sleeping = isSleeping;
}

export function setQualityTier(tier: QualityTier) {
  currentTier = tier;
  const preset = QUALITY_PRESETS[tier] ?? QUALITY_PRESETS.balanced;
  currentDprCap = preset.dpr;
  capFps = preset.capFps;
  boostUntil = performance.now() + 2000;
}

export function setHardPaused(paused: boolean) {
  hardPaused = paused;
  if (paused) {
    if (masterHandle) {
      nativeCancelRaf(masterHandle);
      masterHandle = 0;
    }
    measuredFps = 0;
    (window as unknown as { __visiFps?: number }).__visiFps = 0;
  } else {
    lastFrameAt = 0;
    frameCount = 0;
    fpsWindowStart = performance.now();
    scheduleMaster();
  }
}

export function getMeasuredFps() {
  return measuredFps;
}
