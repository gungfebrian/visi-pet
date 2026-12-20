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
  repeatDays?: number[]; // 1=Sun, 2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri, 7=Sat
  sound?: string;
  speakAlert?: boolean;
  customMessage?: string;
  snoozeMin?: number;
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
  { name: "Deep Work", defaultMin: 90 },
];

const DURATION_OPTIONS: { min: number; label: string }[] = [
  { min: 25, label: "25m" },
  { min: 50, label: "50m" },
  { min: 60, label: "1h" },
  { min: 90, label: "1.5h" },
  { min: 120, label: "2h" },
];

const BREAK_OPTIONS: { min: number; label: string }[] = [
  { min: 5, label: "5m" },
  { min: 10, label: "10m" },
  { min: 15, label: "15m" },
  { min: 0, label: "Off" },
];

const ALARM_SOUNDS = ["Glass", "Hero", "Ping", "Purr", "Funk", "Submarine", "Silent"] as const;
const SNOOZE_OPTIONS = [5, 10, 15] as const;
// Calendar.current weekday indices: 1=Sun, 2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri, 7=Sat
const WEEKDAYS: { day: number; short: string; label: string }[] = [
  { day: 2, short: "M", label: "Mon" },
  { day: 3, short: "T", label: "Tue" },
  { day: 4, short: "W", label: "Wed" },
  { day: 5, short: "T", label: "Thu" },
  { day: 6, short: "F", label: "Fri" },
  { day: 7, short: "S", label: "Sat" },
  { day: 1, short: "S", label: "Sun" },
];

export function formatClock(totalSec: number): string {
  const s = Math.max(0, Math.floor(totalSec));
  const hrs = Math.floor(s / 3600);
  const mins = Math.floor((s % 3600) / 60);
  const secs = s % 60;
  if (hrs > 0) {
    return `${hrs}:${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
  }
  return `${String(mins).padStart(2, "0")}:${String(secs).padStart(2, "0")}`;
}

export function formatDurationShort(totalMin: number): string {
  const m = Math.max(0, Math.round(totalMin));
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  const rem = m % 60;
  return rem === 0 ? `${h}h` : `${h}h ${rem}m`;
}

function pad2(n: number): string {
  return String(Math.max(0, Math.floor(n))).padStart(2, "0");
}

function formatAlarmSchedule(alarm: AlarmItem): string {
  if (alarm.oneShotEpochMs) return "Timer";
  const days = (alarm.repeatDays ?? []).filter((d) => d >= 1 && d <= 7).sort((a, b) => a - b);
  if (days.length === 7 || alarm.repeatDaily) return "Daily";
  if (days.length === 5 && days.join(",") === "2,3,4,5,6") return "Mon–Fri";
  if (days.length === 2 && days.join(",") === "1,7") return "Weekend";
  if (days.length > 0) {
    const map: Record<number, string> = { 1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat" };
    return days.map((d) => map[d]).join(", ");
  }
  return "Once";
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
  Edit: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 20h9" />
      <path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5Z" />
    </svg>
  ),
  Play: () => (
    <svg width="10" height="10" viewBox="0 0 24 24" fill="currentColor">
      <path d="M7 5.5v13l11-6.5-11-6.5z" />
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

  // Idle timer configuration state (supports presets + custom hours/minutes up to 6h!)
  const [track, setTrack] = useState<string>(TRACK_PRESETS[0].name);
  const [objective, setObjective] = useState<string>("");
  const [plannedMin, setPlannedMin] = useState<number>(TRACK_PRESETS[0].defaultMin);
  const [customDurOpen, setCustomDurOpen] = useState<boolean>(false);
  const [customHours, setCustomHours] = useState<number>(1);
  const [customMins, setCustomMins] = useState<number>(30);
  const [breakMin, setBreakMin] = useState<number>(10);

  // Copy feedback state for Notion logs
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const copyTimerRef = useRef<number | null>(null);

  // Full Customizable Alarm Editor state (creates new OR edits any existing alarm!)
  const [editingId, setEditingId] = useState<string | null>(null);
  const [alarmTime, setAlarmTime] = useState<string>("23:00");
  const [alarmLabel, setAlarmLabel] = useState<string>("");
  const [repeatDaily, setRepeatDaily] = useState<boolean>(false);
  const [repeatDays, setRepeatDays] = useState<number[]>([]);
  const [alarmSound, setAlarmSound] = useState<string>("Glass");
  const [speakAlert, setSpeakAlert] = useState<boolean>(true);
  const [customMessage, setCustomMessage] = useState<string>("");
  const [snoozeMin, setSnoozeMin] = useState<number>(5);
  const [alarmOptionsOpen, setAlarmOptionsOpen] = useState<boolean>(false);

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
    const finalMin = customDurOpen
      ? Math.max(1, Math.min(360, customHours * 60 + customMins))
      : plannedMin;
    postHost({
      type: "studyStart",
      track,
      objective: objective.trim(),
      plannedMin: finalMin,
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

  function resetAlarmForm() {
    setEditingId(null);
    setAlarmTime("23:00");
    setAlarmLabel("");
    setRepeatDaily(false);
    setRepeatDays([]);
    setAlarmSound("Glass");
    setSpeakAlert(true);
    setCustomMessage("");
    setSnoozeMin(5);
    setAlarmOptionsOpen(false);
  }

  function startEditingAlarm(alarm: AlarmItem) {
    setEditingId(alarm.id);
    setAlarmTime(`${pad2(alarm.hour)}:${pad2(alarm.minute)}`);
    setAlarmLabel(alarm.label || "");
    const days = Array.isArray(alarm.repeatDays) ? alarm.repeatDays : [];
    setRepeatDays(days);
    setRepeatDaily(days.length === 0 && Boolean(alarm.repeatDaily));
    setAlarmSound(alarm.sound || "Glass");
    setSpeakAlert(alarm.speakAlert ?? true);
    setCustomMessage(alarm.customMessage || "");
    setSnoozeMin(alarm.snoozeMin || 5);
    setAlarmOptionsOpen(true);
  }

  function toggleWeekday(day: number) {
    setRepeatDaily(false);
    setRepeatDays((prev) =>
      prev.includes(day) ? prev.filter((d) => d !== day) : [...prev, day].sort((a, b) => a - b),
    );
  }

  function handleSaveAlarm(e: React.FormEvent) {
    e.preventDefault();
    const [hStr, mStr] = alarmTime.split(":");
    const hour = Math.max(0, Math.min(23, Number(hStr) || 0));
    const minute = Math.max(0, Math.min(59, Number(mStr) || 0));
    const isAllDays = repeatDays.length === 7;
    const effDaily = isAllDays || (repeatDays.length === 0 && repeatDaily);
    const effDays = isAllDays ? [] : repeatDays;

    if (editingId) {
      postHost({
        type: "alarmUpdate",
        alarmId: editingId,
        label: alarmLabel.trim() || `Alarm ${pad2(hour)}:${pad2(minute)}`,
        hour,
        minute,
        repeatDaily: effDaily,
        repeatDays: effDays,
        sound: alarmSound,
        speakAlert,
        customMessage: customMessage.trim(),
        snoozeMin,
      });
    } else {
      postHost({
        type: "alarmAdd",
        label: alarmLabel.trim() || `Alarm ${pad2(hour)}:${pad2(minute)}`,
        hour,
        minute,
        repeatDaily: effDaily,
        repeatDays: effDays,
        sound: alarmSound,
        speakAlert,
        customMessage: customMessage.trim(),
        snoozeMin,
      });
    }
    resetAlarmForm();
  }

  function handleQuickInMinutes(mins: number) {
    const target = new Date(Date.now() + mins * 60_000);
    postHost({
      type: "alarmAdd",
      label: `+${formatDurationShort(mins)} Timer`,
      hour: target.getHours(),
      minute: target.getMinutes(),
      repeatDaily: false,
      sound: alarmSound,
      speakAlert,
      snoozeMin,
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
      sound: "Glass",
      speakAlert: true,
      snoozeMin: 10,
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
      phaseLabel = active.phase === "break" ? "Paused · Break" : `Paused · Net ${formatDurationShort(netMin)}`;
    } else if (active.phase === "break") {
      phaseLabel = `Break · Net ${formatDurationShort(netMin)}`;
    } else {
      phaseLabel = `Study · Net ${formatDurationShort(netMin)}`;
    }
  }

  const effectivePreviewMin = customDurOpen
    ? Math.max(1, Math.min(360, customHours * 60 + customMins))
    : plannedMin;

  return (
    <div className="body-scroll">
      {/* Compact Stats Strip (Shows hours cleanly when >= 60m!) */}
      <div className="stat-grid focus-stats">
        <div className="stat-cell">
          <span>Today</span>
          <strong>{formatDurationShort(snapshot.todayNetMin)}</strong>
        </div>
        <div className="stat-cell">
          <span>Week</span>
          <strong>{formatDurationShort(snapshot.weekNetMin)}</strong>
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
            <span className="well-meta">{formatDurationShort(effectivePreviewMin)} block</span>
          </div>
          <div className="pill-wrap compact-gap">
            {TRACK_PRESETS.map((preset) => (
              <button
                key={preset.name}
                type="button"
                className={`gpill xs ${track === preset.name ? "active" : ""}`}
                onClick={() => {
                  setTrack(preset.name);
                  setPlannedMin(preset.defaultMin);
                  setCustomDurOpen(false);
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
            <div className="well-head">
              <label>Duration</label>
              <button
                type="button"
                className={`gpill xs ${customDurOpen ? "active" : ""}`}
                onClick={() => {
                  setCustomDurOpen((v) => {
                    if (!v) {
                      setCustomHours(Math.floor(plannedMin / 60));
                      setCustomMins(plannedMin % 60);
                    }
                    return !v;
                  });
                }}
              >
                Custom
              </button>
            </div>
            {!customDurOpen ? (
              <div className="seg-mini cols-5">
                {DURATION_OPTIONS.map((opt) => (
                  <button
                    key={opt.min}
                    type="button"
                    className={plannedMin === opt.min ? "active" : ""}
                    onClick={() => setPlannedMin(opt.min)}
                  >
                    {opt.label}
                  </button>
                ))}
              </div>
            ) : (
              <div className="custom-dur-row">
                <div className="custom-dur-unit">
                  <input
                    type="number"
                    min={0}
                    max={6}
                    className="focus-input"
                    value={customHours}
                    onChange={(e) => setCustomHours(Math.max(0, Math.min(6, Number(e.target.value) || 0)))}
                  />
                  <span>hr</span>
                </div>
                <div className="custom-dur-unit">
                  <input
                    type="number"
                    min={0}
                    max={59}
                    className="focus-input"
                    value={customMins}
                    onChange={(e) => setCustomMins(Math.max(0, Math.min(59, Number(e.target.value) || 0)))}
                  />
                  <span>min</span>
                </div>
              </div>
            )}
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
            Start {formatDurationShort(effectivePreviewMin)} Block
          </button>
        </form>
      )}

      {subView === "timer" && active && (
        <div className="well focus-active-well">
          <div className="well-head">
            <span className="meta-pill">{phaseLabel}</span>
            <span className="well-meta">
              {formatDurationShort(active.plannedMin)}
              {active.breakMin > 0 ? ` · ${active.breakMin}m brk` : ""}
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
                      <span>{formatDurationShort(block.netStudyMin)} net</span>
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

      {/* SUB-VIEW 3: FULLY CUSTOMIZABLE ALARMS */}
      {subView === "alarms" && (
        <>
          <form className="well" onSubmit={handleSaveAlarm}>
            <div className="well-head">
              <span className="well-title">{editingId ? "Edit Alarm" : "New Alarm"}</span>
              <div className="pill-wrap compact-gap">
                <button
                  type="button"
                  className={`gpill xs ${alarmOptionsOpen ? "active" : ""}`}
                  onClick={() => setAlarmOptionsOpen((v) => !v)}
                >
                  {alarmOptionsOpen ? "Hide Options" : "Customize"}
                </button>
                {editingId && (
                  <button type="button" className="gpill xs danger-hover" onClick={resetAlarmForm}>
                    Cancel
                  </button>
                )}
              </div>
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
                placeholder="Alarm label (e.g. Sleep Guard, TA)..."
              />
              <button type="submit" className="gpill sm emerald">
                {editingId ? "Save" : "Add"}
              </button>
            </div>

            {/* Repeat Schedule Presets + Custom Day Toggles */}
            <div className="alarm-sched-row">
              <div className="pill-wrap compact-gap">
                <button
                  type="button"
                  className={`gpill xs ${!repeatDaily && repeatDays.length === 0 ? "active" : ""}`}
                  onClick={() => {
                    setRepeatDaily(false);
                    setRepeatDays([]);
                  }}
                >
                  Once
                </button>
                <button
                  type="button"
                  className={`gpill xs ${repeatDaily && repeatDays.length === 0 ? "active" : ""}`}
                  onClick={() => {
                    setRepeatDaily(true);
                    setRepeatDays([]);
                  }}
                >
                  Daily
                </button>
                <button
                  type="button"
                  className={`gpill xs ${repeatDays.join(",") === "2,3,4,5,6" ? "active" : ""}`}
                  onClick={() => {
                    setRepeatDaily(false);
                    setRepeatDays([2, 3, 4, 5, 6]);
                  }}
                >
                  Mon–Fri
                </button>
              </div>
            </div>

            {alarmOptionsOpen && (
              <div className="alarm-custom-box">
                <div className="field">
                  <label>Custom Days</label>
                  <div className="weekday-row">
                    {WEEKDAYS.map((wd) => {
                      const on = repeatDaily || repeatDays.includes(wd.day);
                      return (
                        <button
                          key={wd.day}
                          type="button"
                          className={`weekday-pill ${on ? "active" : ""}`}
                          onClick={() => {
                            if (repeatDaily) {
                              setRepeatDaily(false);
                              setRepeatDays(WEEKDAYS.map((x) => x.day).filter((d) => d !== wd.day));
                            } else {
                              toggleWeekday(wd.day);
                            }
                          }}
                          title={wd.label}
                        >
                          {wd.short}
                        </button>
                      );
                    })}
                  </div>
                </div>

                <div className="grid-2">
                  <div className="field">
                    <label>Sound Chime</label>
                    <div className="sound-pick-row">
                      <select value={alarmSound} onChange={(e) => setAlarmSound(e.target.value)}>
                        {ALARM_SOUNDS.map((s) => (
                          <option key={s} value={s}>{s}</option>
                        ))}
                      </select>
                      <button
                        type="button"
                        className="micro-btn"
                        disabled={alarmSound === "Silent"}
                        onClick={() => postHost({ type: "previewAlarmSound", sound: alarmSound })}
                        title="Preview chime sound"
                      >
                        <StudioIcon.Play />
                      </button>
                    </div>
                  </div>
                  <div className="field">
                    <label>Snooze</label>
                    <div className="seg-mini cols-3">
                      {SNOOZE_OPTIONS.map((m) => (
                        <button
                          key={m}
                          type="button"
                          className={snoozeMin === m ? "active" : ""}
                          onClick={() => setSnoozeMin(m)}
                        >
                          {m}m
                        </button>
                      ))}
                    </div>
                  </div>
                </div>

                <div className="toggle-row">
                  <span className="toggle-label">Visi voice announcement</span>
                  <input
                    type="checkbox"
                    className="glass-switch"
                    checked={speakAlert}
                    onChange={(e) => setSpeakAlert(e.target.checked)}
                  />
                </div>

                {speakAlert && (
                  <div className="field">
                    <label>Custom Spoken Message (optional)</label>
                    <input
                      type="text"
                      className="focus-input"
                      value={customMessage}
                      onChange={(e) => setCustomMessage(e.target.value)}
                      placeholder="e.g. Waktunya minum dan stretching, Gung!"
                    />
                  </div>
                )}
              </div>
            )}

            {!editingId && (
              <div className="pill-wrap compact-gap">
                <button type="button" className="gpill xs" onClick={() => handleQuickInMinutes(10)}>
                  +10m
                </button>
                <button type="button" className="gpill xs" onClick={() => handleQuickInMinutes(30)}>
                  +30m
                </button>
                <button type="button" className="gpill xs" onClick={() => handleQuickInMinutes(60)}>
                  +1h
                </button>
                <button type="button" className="gpill xs" onClick={handleSleepGuardPreset}>
                  23:00 Sleep Guard
                </button>
              </div>
            )}
          </form>

          <div className="well">
            <div className="well-head">
              <span className="well-title">Scheduled</span>
              <span className="well-meta">{alarms.filter((a) => a.enabled).length} on</span>
            </div>

            {alarms.length === 0 ? (
              <span className="well-meta">No alarms set.</span>
            ) : (
              alarms.map((alarm) => {
                const isEditing = editingId === alarm.id;
                const soundTag = alarm.sound && alarm.sound !== "Silent" ? alarm.sound : "Silent";
                const voiceTag = alarm.speakAlert === false ? "" : " · Voice";
                return (
                  <div key={alarm.id} className={`alarm-row ${alarm.enabled ? "" : "off"} ${isEditing ? "editing" : ""}`}>
                    <div
                      className="alarm-info clickable"
                      onClick={() => startEditingAlarm(alarm)}
                      title="Click to customize alarm"
                    >
                      <div className="alarm-time">
                        {pad2(alarm.hour)}:{pad2(alarm.minute)}
                      </div>
                      <div className="alarm-sub">
                        {alarm.label || "Alarm"} · {formatAlarmSchedule(alarm)} · {soundTag}{voiceTag}
                      </div>
                    </div>
                    <div className="alarm-controls">
                      <button
                        type="button"
                        className={`micro-btn ${isEditing ? "active" : ""}`}
                        onClick={() => (isEditing ? resetAlarmForm() : startEditingAlarm(alarm))}
                        title="Customize alarm"
                        aria-label={`Edit ${alarm.label || "alarm"}`}
                      >
                        <StudioIcon.Edit />
                      </button>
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
                        onClick={() => {
                          if (isEditing) resetAlarmForm();
                          postHost({ type: "alarmDelete", id: alarm.id });
                        }}
                        aria-label={`Delete ${alarm.label || "alarm"}`}
                      >
                        <StudioIcon.Close />
                      </button>
                    </div>
                  </div>
                );
              })
            )}
          </div>
        </>
      )}
    </div>
  );
}
