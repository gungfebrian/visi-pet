// Smooth WebGL FPS & DPR Performance Governor for visi-react.
// - Caps 120Hz ProMotion cleanly to 60 FPS active -> 30 FPS calm idle -> 0 FPS paused
// - Never snaps down to choppy 20 FPS!

export type QualityTier = "eco" | "balanced" | "sharp";

const QUALITY_PRESETS: Record<QualityTier, { dpr: number; idleFps: number }> = {
  eco: { dpr: 1.0, idleFps: 30 },
  balanced: { dpr: 1.5, idleFps: 32 },
  sharp: { dpr: 2.0, idleFps: 60 },
};

const nativeRaf = window.requestAnimationFrame.bind(window);
const nativeCancelRaf = window.cancelAnimationFrame.bind(window);

let installed = false;
let currentDprCap = QUALITY_PRESETS.balanced.dpr;
let idleTargetFps = QUALITY_PRESETS.balanced.idleFps;
let hardPaused = false;
let activeUntil = performance.now() + 2600;

let lastFrameAt = 0;
let frameCount = 0;
let fpsWindowStart = performance.now();
let measuredFps = 60;

let seq = 1;
const pending = new Map<number, FrameRequestCallback>();
let masterHandle = 0;

function tickMaster(now: number) {
  masterHandle = 0;
  if (pending.size === 0) return;

  if (hardPaused) {
    measuredFps = 0;
    (window as unknown as { __visiFps?: number }).__visiFps = 0;
    masterHandle = nativeRaf(tickMaster);
    return;
  }

  const effectiveFps = now < activeUntil ? 60 : idleTargetFps;
  // Slightly generous threshold (-2.5ms) prevents skipping from 30 -> 20fps on 60Hz clocks.
  const minInterval = effectiveFps >= 58 ? 14.5 : 1000 / effectiveFps - 2.5;

  if (now - lastFrameAt >= minInterval) {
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

  if (pending.size > 0) {
    masterHandle = nativeRaf(tickMaster);
  }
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
    if (!masterHandle) masterHandle = nativeRaf(tickMaster);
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

export function boostFps(durationMs = 2600) {
  activeUntil = Math.max(activeUntil, performance.now() + durationMs);
}

export function setSleepThrottle(sleeping: boolean) {
  if (sleeping) {
    idleTargetFps = 15;
  } else {
    idleTargetFps = currentDprCap >= 2 ? 60 : 32;
    boostFps(1800);
  }
}

export function setQualityTier(tier: QualityTier) {
  const preset = QUALITY_PRESETS[tier] ?? QUALITY_PRESETS.balanced;
  currentDprCap = preset.dpr;
  idleTargetFps = preset.idleFps;
  boostFps(1200);
}

export function setHardPaused(paused: boolean) {
  hardPaused = paused;
  if (!paused) boostFps(1400);
}

export function getMeasuredFps() {
  return measuredFps;
}
