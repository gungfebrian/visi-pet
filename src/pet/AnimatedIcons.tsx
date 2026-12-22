import {
  BookOpen,
  Calendar,
  Cloud,
  Compass,
  Cpu,
  Crosshair,
  Layers,
  MessageCircle,
  MousePointer2,
  PlugZap,
  Sparkles,
  Zap,
} from "lucide-react";
import type { SkydiveMode } from "./persistence";

export type LivePulseIconProps = {
  active: boolean;
  muted?: boolean;
  mode: SkydiveMode;
  size?: number;
};

/**
 * Dynamic animated Live Co-Pilot emblem:
 * - Idle: balanced minimalist 4-bar waveform glyph
 * - Active + Muted: paused calm bars with amber mute slash
 * - Active + Drive: 4-bar fluid dancing audio waveform
 * - Active + Guide: concentric pulsing coach target rings
 * - Active + Ghost: floating layered orbital shimmer
 */
export function LivePulseIcon({
  active,
  muted = false,
  mode,
  size = 16,
}: LivePulseIconProps) {
  if (active && !muted && mode === "guide") {
    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 24 24"
        fill="none"
        className="vp-icon vp-live-guide"
        aria-hidden="true"
      >
        <circle
          cx="12"
          cy="12"
          r="9"
          stroke="currentColor"
          strokeWidth="1.5"
          className="vp-live-ring vp-live-ring-outer"
        />
        <circle
          cx="12"
          cy="12"
          r="5.5"
          stroke="currentColor"
          strokeWidth="1.65"
          className="vp-live-ring vp-live-ring-inner"
        />
        <circle cx="12" cy="12" r="2.2" fill="currentColor" />
      </svg>
    );
  }

  if (active && !muted && mode === "ghost") {
    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 24 24"
        fill="none"
        className="vp-icon vp-live-ghost"
        aria-hidden="true"
      >
        <path
          d="M12 4L4.5 8.5L12 13L19.5 8.5L12 4Z"
          stroke="currentColor"
          strokeWidth="1.75"
          strokeLinecap="round"
          strokeLinejoin="round"
          className="vp-ghost-top"
        />
        <path
          d="M4.5 13L12 17.5L19.5 13"
          stroke="currentColor"
          strokeWidth="1.65"
          strokeLinecap="round"
          strokeLinejoin="round"
          className="vp-ghost-mid"
        />
        <path
          d="M6.5 17.2L12 20.5L17.5 17.2"
          stroke="currentColor"
          strokeWidth="1.5"
          strokeLinecap="round"
          strokeLinejoin="round"
          className="vp-ghost-bot"
        />
      </svg>
    );
  }

  const stateClass = !active
    ? "is-idle"
    : muted
      ? "is-muted"
      : "is-live";

  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      className={`vp-icon vp-live-bars ${stateClass}`}
      aria-hidden="true"
    >
      <rect x="3.5" y="9" width="2.4" height="6" rx="1.2" fill="currentColor" className="vp-bar vp-bar-1" />
      <rect x="8.3" y="5.5" width="2.4" height="13" rx="1.2" fill="currentColor" className="vp-bar vp-bar-2" />
      <rect x="13.1" y="7.5" width="2.4" height="9" rx="1.2" fill="currentColor" className="vp-bar vp-bar-3" />
      <rect x="17.9" y="10" width="2.4" height="4" rx="1.2" fill="currentColor" className="vp-bar vp-bar-4" />
      {active && muted && (
        <path
          d="M4 20L20 4"
          stroke="currentColor"
          strokeWidth="1.85"
          strokeLinecap="round"
          className="vp-mute-slash"
        />
      )}
    </svg>
  );
}

export type DynamicVoiceIconProps = {
  speaking: boolean;
  muted: boolean;
  size?: number;
};

/**
 * Dynamic animated speaker icon:
 * - speaking: sound-wave arcs animate outward sequentially
 * - muted: clean slash morph
 * - idle: calm monochrome speaker with static arcs
 */
export function DynamicVoiceIcon({
  speaking,
  muted,
  size = 15,
}: DynamicVoiceIconProps) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.75"
      strokeLinecap="round"
      strokeLinejoin="round"
      className={`vp-icon vp-voice-icon ${speaking && !muted ? "is-speaking" : ""} ${muted ? "is-muted" : ""}`}
      aria-hidden="true"
    >
      <path d="M11 5L6 9H3v6h3l5 4V5Z" />
      {muted ? (
        <>
          <path d="M21 9.5l-5 5" className="vp-voice-slash" />
          <path d="M16 9.5l5 5" className="vp-voice-slash" />
        </>
      ) : (
        <>
          <path d="M15.4 8.6a4.8 4.8 0 0 1 0 6.8" className="vp-voice-arc vp-voice-arc-1" />
          <path d="M18.6 5.4a9.2 9.2 0 0 1 0 13.2" className="vp-voice-arc vp-voice-arc-2" />
        </>
      )}
    </svg>
  );
}

export type BrainSourceIconProps = {
  onDevice: boolean;
  active?: boolean;
  size?: number;
};

/**
 * Unified Cloud vs On-Device brain emblem using Lucide Cloud/Sparkles vs Cpu.
 */
export function BrainSourceIcon({
  onDevice,
  active = false,
  size = 13,
}: BrainSourceIconProps) {
  return (
    <span className={`vp-brain-glyph ${onDevice ? "is-local" : "is-cloud"} ${active ? "is-active" : ""}`} aria-hidden="true">
      {onDevice ? (
        <Cpu size={size} strokeWidth={1.75} className="vp-brain-svg" />
      ) : (
        <span className="vp-cloud-stack">
          <Cloud size={size} strokeWidth={1.75} className="vp-brain-svg" />
          <Sparkles size={Math.max(7, Math.round(size * 0.56))} strokeWidth={2} className="vp-cloud-spark" />
        </span>
      )}
    </span>
  );
}

export type ModeMotionIconProps = {
  mode: SkydiveMode;
  active?: boolean;
  size?: number;
};

/**
 * Animated execution mode icons:
 * - drive: cursor pointer with subtle glide motion
 * - guide: coach target crosshair with gentle ring pulse
 * - ghost: translucent layered background spark with soft float
 */
export function ModeMotionIcon({
  mode,
  active = false,
  size = 13,
}: ModeMotionIconProps) {
  if (mode === "drive") {
    return (
      <span className={`vp-mode-glyph mode-drive ${active ? "is-active" : ""}`} aria-hidden="true">
        <MousePointer2 size={size} strokeWidth={1.75} className="vp-mode-svg" />
      </span>
    );
  }
  if (mode === "guide") {
    return (
      <span className={`vp-mode-glyph mode-guide ${active ? "is-active" : ""}`} aria-hidden="true">
        <Crosshair size={size} strokeWidth={1.75} className="vp-mode-svg" />
      </span>
    );
  }
  return (
    <span className={`vp-mode-glyph mode-ghost ${active ? "is-active" : ""}`} aria-hidden="true">
      <Layers size={size} strokeWidth={1.75} className="vp-mode-svg" />
    </span>
  );
}

export type ConnectorKind =
  | "notion"
  | "calendar"
  | "whatsapp"
  | "safari"
  | "mcp"
  | "shortcut";

export type ConnectorGlyphProps = {
  kind: ConnectorKind;
  connected?: boolean;
  statusTone?: "emerald" | "amber" | "muted";
  size?: number;
};

/**
 * Crisp Apple-native connector icon tile with breathing emerald/amber status dot.
 */
export function ConnectorGlyph({
  kind,
  connected = false,
  statusTone,
  size = 15,
}: ConnectorGlyphProps) {
  const tone = statusTone ?? (connected ? "emerald" : "muted");

  const renderGlyph = () => {
    switch (kind) {
      case "notion":
        return <BookOpen size={size} strokeWidth={1.75} />;
      case "calendar":
        return <Calendar size={size} strokeWidth={1.75} />;
      case "whatsapp":
        return <MessageCircle size={size} strokeWidth={1.75} />;
      case "safari":
        return <Compass size={size} strokeWidth={1.75} />;
      case "mcp":
        return <PlugZap size={size} strokeWidth={1.75} />;
      case "shortcut":
        return <Zap size={size} strokeWidth={1.75} />;
    }
  };

  return (
    <span className={`vp-conn-glyph kind-${kind} ${connected ? "is-connected" : ""}`} aria-hidden="true">
      {renderGlyph()}
      <span className={`vp-conn-dot tone-${tone}`} />
    </span>
  );
}
