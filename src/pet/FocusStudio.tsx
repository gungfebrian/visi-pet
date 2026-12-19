import { useEffect, useRef, useState } from "react";
import { postHost } from "./llm";

export type StudyBlockRecord = {
  id: string;
  date: string;
  track: string;
  objective: string;
  plannedMin: number;
  breakMin: number;
  startedAt: number;
  endedAt: number;
  wallMin: number;
  excludedBreakMin: number;
  netStudyMin: number;
  state: "completed" | "stopped" | "cancelled";
  notionLog?: string;
};

export type ActiveStudySession = {
  id: string;
  phase: "study" | "break";
  track: string;
  objective: string;
  plannedMin: number;
  breakMin: number;
  startedAt: number;
  paused: boolean;
  excludedBreakMs: number;
  remainingSec: number;
  elapsedNetSec: number;
};

export type AlarmItem = {
  id: string;
  label: string;
  hour: number;
  minute: number;
  enabled: boolean;
  repeatDaily: boolean;
  oneShotEpochMs?: number | null;
};

export type WeeklyPillars = {
  weekKey: string;
  deepBlocks: number;
  deepBlocksGoal: number;
  blankCoding: number;
  blankCodingGoal: number;
  gymSessions: number;
  gymGoal: number;
  musicSessions: number;
  musicGoal: number;
  sleepProtectedDays: number;
  sleepGoal: number;
};

export type StudySnapshot = {
  ok?: boolean;
  active: ActiveStudySession | null;
  todayNetMin: number;
  weekNetMin: number;
  streakDays: number;
  recentBlocks: StudyBlockRecord[];
  alarms: AlarmItem[];
  pillars: WeeklyPillars;
};

export const DEFAULT_STUDY_SNAPSHOT: StudySnapshot = {
  active: null,
  todayNetMin: 0,
  weekNetMin: 0,
  streakDays: 0,
  recentBlocks: [],
  alarms: [],
  pillars: {
    weekKey: "",
    deepBlocks: 0,
    deepBlocksGoal: 5,
    blankCoding: 0,
    blankCodingGoal: 3,
    gymSessions: 0,
    gymGoal: 4,
    musicSessions: 0,
    musicGoal: 3,
    sleepProtectedDays: 0,
    sleepGoal: 7,
  },
};

type SubView = "timer" | "blocks" | "alarms";
type PillarKey =
  | "deepBlocks"
  | "blankCoding"
  | "gymSessions"
  | "musicSessions"
  | "sleepProtectedDays";

const TRACK_PRESETS: { name: string; defaultMin: number }[] = [
  { name: "Go · HyperDispatch", defaultMin: 60 },
  { name: "Swift DSA", defaultMin: 50 },
  { name: "TA · Avatar", defaultMin: 50 },
  { name: "iOS · Swift", defaultMin: 50 },
  { name: "Deep Work", defaultMin: 60 },
];

const DURATION_OPTIONS = [25, 50, 60, 90] as const;
const BREAK_OPTIONS: { min: number; label: string }[] = [
  { min: 5, label: "5m" },
  { min: 10, label: "10m" },
  { min: 15, label: "15m" },
  { min: 0, label: "Off" },
];

export function formatClock(totalSec: number): string {
  const s = Math.max(0, Math.floor(totalSec));
  const mins = Math.floor(s / 60);
  const secs = s % 60;
  return `${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
}

function pad2(n: number): string {
  return String(Math.max(0, Math.floor(n))).padStart(2, "0");
}

function toEpochMs(ts: number): number {
  if (!ts) return 0;
  return ts < 1e12 ? ts * 1000 : ts;
}

function formatTimeRange(startedAt: number, endedAt: number): string {
  const s = toEpochMs(startedAt);
  const e = toEpochMs(endedAt);
  if (!s || !e) return "";
  const ds = new Date(s);
  const de = new Date(e);
  return `${pad2(ds.getHours())}:${pad2(ds.getMinutes())}-${pad2(de.getHours())}:${pad2(de.getMinutes())}`;
}

function buildFallbackNotionLog(b: StudyBlockRecord): string {
  const range = formatTimeRange(b.startedAt, b.endedAt);
  const parts = [
    `Date: ${b.date}`,
    `Track: ${b.track}`,
    b.objective ? `Objective: ${b.objective}` : null,
    `Net: ${b.netStudyMin}m (Wall: ${b.wallMin}m, Break: ${b.excludedBreakMin}m)`,
    range ? `Time: ${range}` : null,
    `State: ${b.state}`,
  ].filter(Boolean);
  return parts.join(" | ");
}

const StudioIcon = {
  Copy: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">
      <rect x="9" y="9" width="12" height="12" rx="2.5" />
      <path d="M5 15H4.5A2.5 2.5 0 0 1 2 12.5v-8A2.5 2.5 0 0 1 4.5 2h8A2.5 2.5 0 0 1 15 4.5V5" />
    </svg>
  ),
  Check: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M5 12.5l4.5 4.5L19 7.5" />
    </svg>
  ),
  Close: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round">
      <path d="M6 6l12 12M18 6L6 18" />
    </svg>
  ),
  Minus: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round">
      <path d="M5 12h14" />
    </svg>
  ),
  Plus: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round">
      <path d="M12 5v14M5 12h14" />
    </svg>
  ),
};

export function FocusStudio({ snapshot }: { snapshot: StudySnapshot }) {
  const [subView, setSubView] = useState<SubView>("timer");

  // Idle timer configuration state
  const [track, setTrack] = useState<string>(TRACK_PRESETS[0].name);
  const [objective, setObjective] = useState<string>("");
  const [plannedMin, setPlannedMin] = useState<number>(TRACK_PRESETS[0].defaultMin);
  const [breakMin, setBreakMin] = useState<number>(10);

  // Copy feedback state for Notion logs
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const copyTimerRef = useRef<number | null>(null);

  // Alarm creator state
  const [alarmTime, setAlarmTime] = useState<string>("23:00");
  const [alarmLabel, setAlarmLabel] = useState<string>("");
  const [repeatDaily, setRepeatDaily] = useState<boolean>(false);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
    };
  }, []);

  const active = snapshot.active;
  const pillars = snapshot.pillars ?? DEFAULT_STUDY_SNAPSHOT.pillars;
  const recentBlocks = snapshot.recentBlocks ?? [];
  const alarms = snapshot.alarms ?? [];

  function handleStartBlock(e?: React.FormEvent) {
    if (e) e.preventDefault();
    postHost({
      type: "studyStart",
      track,
      objective: objective.trim(),
      plannedMin,
      breakMin,
    });
    setObjective("");
  }

  function handleCopyNotion(block: StudyBlockRecord) {
    const text = block.notionLog?.trim() || buildFallbackNotionLog(block);
    postHost({ type: "copyText", text });
    setCopiedId(block.id);
    if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
    copyTimerRef.current = window.setTimeout(() => setCopiedId(null), 1600);
  }

  function handleAddAlarm(e: React.FormEvent) {
    e.preventDefault();
    const [hStr, mStr] = alarmTime.split(":");
    const hour = Math.max(0, Math.min(23, Number(hStr) || 0));
    const minute = Math.max(0, Math.min(59, Number(mStr) || 0));
    postHost({
      type: "alarmAdd",
      label: alarmLabel.trim() || "Alarm",
      hour,
      minute,
      repeatDaily,
    });
    setAlarmLabel("");
  }

  function handleQuickInMinutes(mins: number) {
    const target = new Date(Date.now() + mins * 60_000);
    postHost({
      type: "alarmAdd",
      label: `+${mins}m Timer`,
      hour: target.getHours(),
      minute: target.getMinutes(),
      repeatDaily: false,
      inMinutes: mins,
    });
  }

  function handleSleepGuardPreset() {
    postHost({
      type: "alarmAdd",
      label: "Sleep Guard",
      hour: 23,
      minute: 0,
      repeatDaily: true,
    });
  }

  const pillarRows: { key: PillarKey; label: string; value: number; goal: number }[] = [
    { key: "deepBlocks", label: "Deep blocks", value: pillars.deepBlocks, goal: pillars.deepBlocksGoal || 5 },
    { key: "blankCoding", label: "Code from blank", value: pillars.blankCoding, goal: pillars.blankCodingGoal || 3 },
    { key: "gymSessions", label: "Gym / Easy run", value: pillars.gymSessions, goal: pillars.gymGoal || 4 },
    { key: "musicSessions", label: "Guitar / Vocal", value: pillars.musicSessions, goal: pillars.musicGoal || 3 },
    { key: "sleepProtectedDays", label: "7-8h Sleep", value: pillars.sleepProtectedDays, goal: pillars.sleepGoal || 7 },
  ];

  // Progress computation for active session
  let progressPct = 0;
  let phaseLabel = "";
  if (active) {
    const totalPhaseSec = Math.max(
      1,
      (active.phase === "study" ? active.plannedMin : Math.max(1, active.breakMin)) * 60,
    );
    const elapsedInPhase = Math.max(0, totalPhaseSec - active.remainingSec);
    progressPct = Math.min(100, Math.max(0, (elapsedInPhase / totalPhaseSec) * 100));
    const netMin = Math.floor(active.elapsedNetSec / 60);
    if (active.paused) {
      phaseLabel = active.phase === "break" ? "Paused · Break" : `Paused · Net ${netMin}m`;
    } else if (active.phase === "break") {
      phaseLabel = `Break · Net ${netMin}m`;
    } else {
      phaseLabel = `Study · Net ${netMin}m`;
    }
  }

  return (
    <div className="body-scroll">
      {/* Compact Stats Strip (Always Visible) */}
      <div className="stat-grid focus-stats">
        <div className="stat-cell">
          <span>Today</span>
          <strong>{snapshot.todayNetMin}m</strong>
        </div>
        <div className="stat-cell">
          <span>Week</span>
          <strong>{snapshot.weekNetMin}m</strong>
        </div>
        <div className="stat-cell">
          <span>Streak</span>
          <strong>{snapshot.streakDays}d</strong>
        </div>
      </div>

      {/* 3-Pill Mini Switcher */}
      <div className="seg-mini cols-3">
        {(
          [
            ["timer", "Timer"],
            ["blocks", "Blocks"],
            ["alarms", "Alarms"],
          ] as const
        ).map(([id, label]) => (
          <button
            key={id}
            type="button"
            className={subView === id ? "active" : ""}
            onClick={() => setSubView(id)}
          >
            {label}
          </button>
        ))}
      </div>

      {/* SUB-VIEW 1: TIMER */}
      {subView === "timer" && !active && (
        <form className="well" onSubmit={handleStartBlock}>
          <div className="well-head">
            <span className="well-title">Track</span>
            <span className="well-meta">{plannedMin}m block</span>
          </div>
          <div className="pill-wrap">
            {TRACK_PRESETS.map((preset) => (
              <button
                key={preset.name}
                type="button"
                className={`gpill sm ${track === preset.name ? "active" : ""}`}
                onClick={() => {
                  setTrack(preset.name);
                  setPlannedMin(preset.defaultMin);
                }}
              >
                {preset.name}
              </button>
            ))}
          </div>

          <div className="field">
            <label>Objective</label>
            <input
              type="text"
              className="focus-input"
              value={objective}
              onChange={(e) => setObjective(e.target.value)}
              placeholder="One clear objective for this block..."
            />
          </div>

          <div className="field">
            <label>Duration</label>
            <div className="seg-mini cols-4">
              {DURATION_OPTIONS.map((min) => (
                <button
                  key={min}
                  type="button"
                  className={plannedMin === min ? "active" : ""}
                  onClick={() => setPlannedMin(min)}
                >
                  {min}m
                </button>
              ))}
            </div>
          </div>

          <div className="field">
            <label>Break</label>
            <div className="seg-mini cols-4">
              {BREAK_OPTIONS.map((opt) => (
                <button
                  key={opt.min}
                  type="button"
                  className={breakMin === opt.min ? "active" : ""}
                  onClick={() => setBreakMin(opt.min)}
                >
                  {opt.label}
                </button>
              ))}
            </div>
          </div>

          <button type="submit" className="gpill emerald focus-cta">
            Start Study Block
          </button>
        </form>
      )}

      {subView === "timer" && active && (
        <div className="well focus-active-well">
          <div className="well-head">
            <span className="meta-pill">{phaseLabel}</span>
            <span className="well-meta">
              {active.plannedMin}m{active.breakMin > 0 ? ` · ${active.breakMin}m brk` : ""}
            </span>
          </div>

          <div className="focus-clock">{formatClock(active.remainingSec)}</div>

          <div className="focus-progress">
            <div className="focus-progress-fill" style={{ width: `${progressPct}%` }} />
          </div>

          <div className="focus-session-meta">
            <strong>{active.track}</strong>
            {active.objective && <span>{active.objective}</span>}
          </div>

          <div className="focus-actions">
            <button
              type="button"
              className="gpill sm"
              onClick={() => postHost({ type: active.paused ? "studyResume" : "studyPause" })}
            >
              {active.paused ? "Resume" : "Pause"}
            </button>

            {active.phase === "study" ? (
              <button
                type="button"
                className="gpill sm emerald"
                onClick={() => postHost({ type: "studyFinish", cancelled: false })}
              >
                Finish &amp; Log
              </button>
            ) : (
              <button
                type="button"
                className="gpill sm emerald"
                onClick={() => postHost({ type: "studySkipBreak" })}
              >
                Skip Break
              </button>
            )}

            <button
              type="button"
              className="gpill sm danger-hover"
              onClick={() => postHost({ type: "studyFinish", cancelled: true })}
              title="Discard session without logging"
            >
              Cancel
            </button>
          </div>
        </div>
      )}

      {/* SUB-VIEW 2: BLOCKS (Weekly Five Things + Recent Logged Blocks) */}
      {subView === "blocks" && (
        <>
          <div className="well">
            <div className="well-head">
              <span className="well-title">Weekly Five Things</span>
              <span className="well-meta">{pillars.weekKey || "This week"}</span>
            </div>

            {pillarRows.map((row) => {
              const pct = Math.min(100, Math.round((row.value / Math.max(1, row.goal)) * 100));
              return (
                <div key={row.key} className="pillar-row">
                  <div className="pillar-top">
                    <span className="pillar-label">{row.label}</span>
                    <div className="pillar-ctrl">
                      <span className="pillar-count">
                        {row.value} / {row.goal}
                      </span>
                      <button
                        type="button"
                        className="micro-btn"
                        disabled={row.value <= 0}
                        onClick={() => postHost({ type: "pillarBump", key: row.key, delta: -1 })}
                        aria-label={`Decrease ${row.label}`}
                      >
                        <StudioIcon.Minus />
                      </button>
                      <button
                        type="button"
                        className="micro-btn"
                        onClick={() => postHost({ type: "pillarBump", key: row.key, delta: 1 })}
                        aria-label={`Increase ${row.label}`}
                      >
                        <StudioIcon.Plus />
                      </button>
                    </div>
                  </div>
                  <div className="usage-track thin">
                    <div className="usage-fill" style={{ width: `${pct}%` }} />
                  </div>
                </div>
              );
            })}
          </div>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Recent Blocks</span>
              <span className="well-meta">{recentBlocks.length}</span>
            </div>

            {recentBlocks.length === 0 ? (
              <span className="well-meta">No study blocks logged yet.</span>
            ) : (
              recentBlocks.map((block) => {
                const range = formatTimeRange(block.startedAt, block.endedAt);
                const isCopied = copiedId === block.id;
                return (
                  <div key={block.id} className="block-card">
                    <div className="block-top">
                      <div className="block-title-wrap">
                        <strong>{block.track}</strong>
                        <span className="meta-pill">{block.state}</span>
                      </div>
                      <button
                        type="button"
                        className={`gpill sm block-copy ${isCopied ? "active" : ""}`}
                        onClick={() => handleCopyNotion(block)}
                        title="Copy Notion Learning Sessions log"
                      >
                        {isCopied ? <StudioIcon.Check /> : <StudioIcon.Copy />}
                        <span>{isCopied ? "Copied" : "Copy"}</span>
                      </button>
                    </div>
                    {block.objective && <div className="block-obj">{block.objective}</div>}
                    <div className="block-meta">
                      <span>{block.netStudyMin}m net</span>
                      {block.excludedBreakMin > 0 && <span>· {block.excludedBreakMin}m brk</span>}
                      {range && <span>· {range}</span>}
                    </div>
                  </div>
                );
              })
            )}
          </div>
        </>
      )}

      {/* SUB-VIEW 3: ALARMS */}
      {subView === "alarms" && (
        <>
          <form className="well" onSubmit={handleAddAlarm}>
            <div className="well-head">
              <span className="well-title">New Alarm</span>
              <button
                type="button"
                className={`gpill sm ${repeatDaily ? "active" : ""}`}
                onClick={() => setRepeatDaily((v) => !v)}
              >
                Daily
              </button>
            </div>

            <div className="alarm-add-row">
              <input
                type="time"
                className="alarm-time-input"
                value={alarmTime}
                onChange={(e) => setAlarmTime(e.target.value)}
                required
              />
              <input
                type="text"
                className="focus-input"
                value={alarmLabel}
                onChange={(e) => setAlarmLabel(e.target.value)}
                placeholder="Label..."
              />
              <button type="submit" className="gpill sm emerald">
                Add
              </button>
            </div>

            <div className="pill-wrap">
              <button type="button" className="gpill sm" onClick={() => handleQuickInMinutes(10)}>
                +10m
              </button>
              <button type="button" className="gpill sm" onClick={() => handleQuickInMinutes(30)}>
                +30m
              </button>
              <button type="button" className="gpill sm" onClick={handleSleepGuardPreset}>
                23:00 Sleep Guard
              </button>
            </div>
          </form>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Scheduled</span>
              <span className="well-meta">{alarms.filter((a) => a.enabled).length} on</span>
            </div>

            {alarms.length === 0 ? (
              <span className="well-meta">No alarms set.</span>
            ) : (
              alarms.map((alarm) => (
                <div key={alarm.id} className={`alarm-row ${alarm.enabled ? "" : "off"}`}>
                  <div className="alarm-info">
                    <div className="alarm-time">
                      {pad2(alarm.hour)}:{pad2(alarm.minute)}
                    </div>
                    <div className="alarm-sub">
                      {alarm.label || "Alarm"} · {alarm.repeatDaily ? "Daily" : "Once"}
                    </div>
                  </div>
                  <div className="alarm-controls">
                    <input
                      type="checkbox"
                      className="glass-switch"
                      checked={alarm.enabled}
                      onChange={(e) =>
                        postHost({ type: "alarmToggle", id: alarm.id, enabled: e.target.checked })
                      }
                      aria-label={`Toggle ${alarm.label || "alarm"}`}
                    />
                    <button
                      type="button"
                      className="micro-btn danger-hover"
                      onClick={() => postHost({ type: "alarmDelete", id: alarm.id })}
                      aria-label={`Delete ${alarm.label || "alarm"}`}
                    >
                      <StudioIcon.Close />
                    </button>
                  </div>
                </div>
              ))
            )}
          </div>
        </>
      )}
    </div>
  );
}
