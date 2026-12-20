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
  repeatDays?: number[];
  sound?: string;
  speakAlert?: boolean;
  customMessage?: string;
  snoozeMin?: number;
  oneShotEpochMs?: number | null;
};

export type CustomGoal = {
  id: string;
  label: string;
  count: number;
  goal: number;
};

export type TodoItem = {
  id: string;
  text: string;
  done: boolean;
  createdAt: number;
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
  customGoals?: CustomGoal[];
  todos?: TodoItem[];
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
  customGoals: [],
  todos: [],
};

type SubView = "timer" | "plan";

const LABEL_PRESETS: string[] = ["Timer", "Study", "Work", "Coding", "Break", "Workout"];

const ADD_MIN_STEPS: { delta: number; label: string }[] = [
  { delta: 1, label: "+1m" },
  { delta: 2, label: "+2m" },
  { delta: 5, label: "+5m" },
  { delta: 10, label: "+10m" },
  { delta: 35, label: "+35m" },
  { delta: 60, label: "+1h" },
];

const SUB_MIN_STEPS: { delta: number; label: string }[] = [
  { delta: -1, label: "-1m" },
  { delta: -5, label: "-5m" },
  { delta: -10, label: "-10m" },
];

const LIVE_ADJUST_STEPS: { delta: number; label: string }[] = [
  { delta: -5, label: "-5m" },
  { delta: -1, label: "-1m" },
  { delta: 1, label: "+1m" },
  { delta: 5, label: "+5m" },
  { delta: 10, label: "+10m" },
];

const VISIBILITY_KEY = "visipet_focus_visibility_v1";
type HiddenSections = { todo: boolean; goals: boolean; blocks: boolean };

function loadHiddenSections(): HiddenSections {
  try {
    const raw = localStorage.getItem(VISIBILITY_KEY);
    if (raw) return { todo: false, goals: false, blocks: false, ...JSON.parse(raw) };
  } catch {
    // ignore
  }
  return { todo: false, goals: false, blocks: false };
}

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
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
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
  Chevron: () => (
    <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
      <path d="M6 9l6 6 6-6" />
    </svg>
  ),
};

export function FocusStudio({ snapshot }: { snapshot: StudySnapshot }) {
  const [subView, setSubView] = useState<SubView>("timer");

  // Flexible additive/subtractive Timer builder (works for anything, not just Deep Work!)
  const [track, setTrack] = useState<string>("Timer");
  const [objective, setObjective] = useState<string>("");
  const [plannedMin, setPlannedMin] = useState<number>(25);
  const [breakMin, setBreakMin] = useState<number>(5);
  const [detailsOpen, setDetailsOpen] = useState<boolean>(false);

  // Plan Tab: Hideable sections, To-Do, Customizable Weekly Goals, Clearable Recent Blocks
  const [hidden, setHidden] = useState<HiddenSections>(() => loadHiddenSections());
  const [todoInput, setTodoInput] = useState<string>("");
  const [editingGoals, setEditingGoals] = useState<boolean>(false);
  const [newGoalLabel, setNewGoalLabel] = useState<string>("");
  const [newGoalTarget, setNewGoalTarget] = useState<number>(5);
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const copyTimerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
    };
  }, []);

  function toggleHidden(key: keyof HiddenSections) {
    setHidden((prev) => {
      const next = { ...prev, [key]: !prev[key] };
      try {
        localStorage.setItem(VISIBILITY_KEY, JSON.stringify(next));
      } catch {
        // ignore
      }
      return next;
    });
  }

  const active = snapshot.active;
  const recentBlocks = snapshot.recentBlocks ?? [];
  const activeReminders = (snapshot.alarms ?? []).filter((a) => a.enabled);
  const goals = snapshot.customGoals ?? [];
  const todos = snapshot.todos ?? [];

  const effectivePreviewMin = Math.max(1, Math.min(360, plannedMin));

  function adjustPlanned(delta: number) {
    setPlannedMin((prev) => Math.max(1, Math.min(360, prev + delta)));
  }

  function adjustBreak(delta: number) {
    setBreakMin((prev) => Math.max(0, Math.min(60, prev + delta)));
  }

  function handleStartBlock(e?: React.FormEvent) {
    if (e) e.preventDefault();
    postHost({
      type: "studyStart",
      track: track.trim() || "Timer",
      objective: objective.trim(),
      plannedMin: effectivePreviewMin,
      breakMin,
    });
    setObjective("");
    setDetailsOpen(false);
  }

  function handleCopyNotion(block: StudyBlockRecord) {
    const text = block.notionLog?.trim() || buildFallbackNotionLog(block);
    postHost({ type: "copyText", text });
    setCopiedId(block.id);
    if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
    copyTimerRef.current = window.setTimeout(() => setCopiedId(null), 1600);
  }

  function handleAddTodo(e: React.FormEvent) {
    e.preventDefault();
    const clean = todoInput.trim();
    if (!clean) return;
    postHost({ type: "todoAdd", text: clean });
    setTodoInput("");
  }

  function handleAddGoal(e: React.FormEvent) {
    e.preventDefault();
    const clean = newGoalLabel.trim();
    if (!clean) return;
    postHost({ type: "goalAdd", label: clean, goal: newGoalTarget });
    setNewGoalLabel("");
    setNewGoalTarget(5);
  }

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
      phaseLabel = active.phase === "break" ? "Paused · Break" : `Paused · ${formatDurationShort(netMin)}`;
    } else if (active.phase === "break") {
      phaseLabel = `Break · ${formatDurationShort(netMin)}`;
    } else {
      phaseLabel = `Running · ${formatDurationShort(netMin)}`;
    }
  }

  return (
    <div className="body-scroll">
      {/* Compact 1-Row Stats Bar */}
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

      {/* 2 Clean Sub-Views: Timer (Obvious) vs Plan & To-Do */}
      <div className="seg-mini cols-2">
        <button
          type="button"
          className={subView === "timer" ? "active" : ""}
          onClick={() => setSubView("timer")}
        >
          Timer
        </button>
        <button
          type="button"
          className={subView === "plan" ? "active" : ""}
          onClick={() => setSubView("plan")}
        >
          Plan &amp; To-Do{todos.filter((t) => !t.done).length > 0 ? ` (${todos.filter((t) => !t.done).length})` : ""}
        </button>
      </div>

      {/* SUB-VIEW 1: GENERAL-PURPOSE ADDITIVE TIMER */}
      {subView === "timer" && !active && (
        <form className="well focus-hero-well" onSubmit={handleStartBlock}>
          <div className="focus-hero-top">
            <span className="focus-hero-track">{track.trim() || "Timer"}</span>
            <div className="pill-wrap compact-gap">
              <button
                type="button"
                className="gpill xs"
                onClick={() => setPlannedMin(1)}
                title="Reset to 1m so you can stack exact minutes"
              >
                1m
              </button>
              <button
                type="button"
                className="gpill xs"
                onClick={() => setPlannedMin(25)}
                title="Reset to 25m"
              >
                Reset
              </button>
            </div>
          </div>

          <div className="focus-clock idle">{formatDurationShort(effectivePreviewMin)}</div>

          {/* Additive time builder: tap to stack any combination (+1m, +2m, +5m, +10m, +35m, +1h) */}
          <div className="timer-step-grid cols-6">
            {ADD_MIN_STEPS.map((s) => (
              <button
                key={s.label}
                type="button"
                className="gpill xs"
                onClick={() => adjustPlanned(s.delta)}
              >
                {s.label}
              </button>
            ))}
          </div>

          <div className="timer-sub-row">
            <div className="pill-wrap compact-gap">
              {SUB_MIN_STEPS.map((s) => (
                <button
                  key={s.label}
                  type="button"
                  className="gpill xs"
                  disabled={plannedMin <= 1}
                  onClick={() => adjustPlanned(s.delta)}
                >
                  {s.label}
                </button>
              ))}
            </div>
            <div className="timer-exact-wrap">
              <input
                type="number"
                min={1}
                max={360}
                className="timer-exact-input"
                value={plannedMin}
                onChange={(e) => setPlannedMin(Math.max(1, Math.min(360, Number(e.target.value) || 1)))}
                title="Exact minutes (1-360)"
              />
              <span className="well-meta">min</span>
            </div>
          </div>

          {/* Break adjustment row: easily add, subtract, or turn off */}
          <div className="timer-break-bar">
            <span className="well-meta">Break · <strong>{breakMin > 0 ? `${breakMin}m` : "Off"}</strong></span>
            <div className="pill-wrap compact-gap">
              <button type="button" className="gpill xs" disabled={breakMin <= 0} onClick={() => adjustBreak(-5)}>-5</button>
              <button type="button" className="gpill xs" disabled={breakMin <= 0} onClick={() => adjustBreak(-1)}>-1</button>
              <button type="button" className="gpill xs" disabled={breakMin >= 60} onClick={() => adjustBreak(1)}>+1</button>
              <button type="button" className="gpill xs" disabled={breakMin >= 60} onClick={() => adjustBreak(5)}>+5</button>
              {breakMin > 0 && (
                <button type="button" className="gpill xs" onClick={() => setBreakMin(0)}>Off</button>
              )}
            </div>
          </div>

          {/* UNIMPORTANT: Collapsed optional label & note */}
          <div className="persona-disclosure">
            <button
              type="button"
              className="persona-summary compact"
              onClick={() => setDetailsOpen((v) => !v)}
              aria-expanded={detailsOpen}
            >
              <span className="persona-kicker">
                {objective.trim() ? `Note: ${objective.trim()}` : "Optional: label & note"}
              </span>
              <span className={`persona-chev ${detailsOpen ? "open" : ""}`}>
                <StudioIcon.Chevron />
              </span>
            </button>
            {detailsOpen && (
              <div className="persona-drawer">
                <div className="pill-wrap compact-gap">
                  {LABEL_PRESETS.map((lbl) => (
                    <button
                      key={lbl}
                      type="button"
                      className={`gpill xs ${track === lbl ? "active" : ""}`}
                      onClick={() => setTrack(lbl)}
                    >
                      {lbl}
                    </button>
                  ))}
                </div>
                <input
                  type="text"
                  className="focus-input"
                  value={track}
                  onChange={(e) => setTrack(e.target.value.slice(0, 28))}
                  placeholder="Timer label (e.g. Timer, Study, Laundry...)"
                />
                <input
                  type="text"
                  className="focus-input"
                  value={objective}
                  onChange={(e) => setObjective(e.target.value)}
                  placeholder="Optional note..."
                />
              </div>
            )}
          </div>

          <button type="submit" className="gpill emerald focus-cta">
            Start {formatDurationShort(effectivePreviewMin)} Timer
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
            <div
              className={`focus-progress-fill ${active.phase === "break" ? "is-break" : ""}`}
              style={{ width: `${Math.max(2, progressPct)}%` }}
            />
          </div>

          {/* Live +/- adjustment while timer or break is running! */}
          <div className="timer-step-grid cols-5">
            {LIVE_ADJUST_STEPS.map((s) => (
              <button
                key={s.label}
                type="button"
                className="gpill xs"
                onClick={() => postHost({ type: "studyAdjust", deltaMin: s.delta })}
                title={`${s.label} on active ${active.phase === "break" ? "break" : "timer"}`}
              >
                {s.label}
              </button>
            ))}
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
                Done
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

      {/* Voice/Chat Reminders Strip (ONLY shown when you told Visi "remind me..." — zero clutter when empty!) */}
      {subView === "timer" && activeReminders.length > 0 && (
        <div className="well compact-reminders">
          <div className="well-head">
            <span className="well-title">Active Reminders</span>
            <span className="well-meta">Say &quot;remind me...&quot;</span>
          </div>
          {activeReminders.map((rem) => (
            <div key={rem.id} className="reminder-chip-row">
              <span className="reminder-chip-time">{pad2(rem.hour)}:{pad2(rem.minute)}</span>
              <span className="reminder-chip-label">{rem.label}</span>
              <button
                type="button"
                className="micro-btn danger-hover"
                onClick={() => postHost({ type: "alarmDelete", id: rem.id })}
                title="Remove reminder"
              >
                <StudioIcon.Close />
              </button>
            </div>
          ))}
        </div>
      )}

      {/* SUB-VIEW 2: PLAN (Customizable To-Do, Editable/Hideable Weekly Goals, Clearable/Hideable Recent Blocks) */}
      {subView === "plan" && (
        <>
          {/* 1. Quick To-Do List */}
          <div className="well">
            <div className="well-head">
              <span className="well-title">To-Do</span>
              <div className="pill-wrap compact-gap">
                {!hidden.todo && todos.some((t) => t.done) && (
                  <button
                    type="button"
                    className="gpill xs"
                    onClick={() => postHost({ type: "todoClearDone" })}
                  >
                    Clear Done
                  </button>
                )}
                <button
                  type="button"
                  className="gpill xs"
                  onClick={() => toggleHidden("todo")}
                >
                  {hidden.todo ? "Show" : "Hide"}
                </button>
              </div>
            </div>

            {!hidden.todo && (
              <>
                <form className="alarm-add-row" onSubmit={handleAddTodo}>
                  <input
                    type="text"
                    className="focus-input"
                    value={todoInput}
                    onChange={(e) => setTodoInput(e.target.value)}
                    placeholder="Add a task for today..."
                  />
                  <button type="submit" className="gpill xs active" disabled={!todoInput.trim()}>
                    Add
                  </button>
                </form>

                {todos.length === 0 ? (
                  <span className="well-meta">No tasks yet.</span>
                ) : (
                  <div className="todo-list">
                    {todos.map((item) => (
                      <div key={item.id} className={`todo-row ${item.done ? "done" : ""}`}>
                        <button
                          type="button"
                          className={`todo-check ${item.done ? "checked" : ""}`}
                          onClick={() => postHost({ type: "todoToggle", todoId: item.id })}
                          aria-label={item.done ? "Mark incomplete" : "Mark done"}
                        >
                          {item.done && <StudioIcon.Check />}
                        </button>
                        <span
                          className="todo-text"
                          onClick={() => postHost({ type: "todoToggle", todoId: item.id })}
                        >
                          {item.text}
                        </span>
                        <button
                          type="button"
                          className="micro-btn danger-hover"
                          onClick={() => postHost({ type: "todoDelete", todoId: item.id })}
                          title="Delete task"
                        >
                          <StudioIcon.Close />
                        </button>
                      </div>
                    ))}
                  </div>
                )}
              </>
            )}
          </div>

          {/* 2. Customizable Weekly Goals (Editable, Deletable & Hideable!) */}
          <div className="well">
            <div className="well-head">
              <span className="well-title">Weekly Goals</span>
              <div className="pill-wrap compact-gap">
                {!hidden.goals && (
                  <button
                    type="button"
                    className={`gpill xs ${editingGoals ? "active" : ""}`}
                    onClick={() => setEditingGoals((v) => !v)}
                  >
                    {editingGoals ? "Done" : "Edit"}
                  </button>
                )}
                <button
                  type="button"
                  className="gpill xs"
                  onClick={() => toggleHidden("goals")}
                >
                  {hidden.goals ? "Show" : "Hide"}
                </button>
              </div>
            </div>

            {!hidden.goals && (
              <>
                {goals.length === 0 ? (
                  <span className="well-meta">No weekly goals. Click Edit to add one.</span>
                ) : (
                  goals.map((row) => {
                    const pct = Math.min(100, Math.round((row.count / Math.max(1, row.goal)) * 100));
                    return (
                      <div key={row.id} className="pillar-row">
                        <div className="pillar-top">
                          {editingGoals ? (
                            <input
                              type="text"
                              className="goal-inline-input"
                              defaultValue={row.label}
                              onBlur={(e) => {
                                const val = e.target.value.trim();
                                if (val && val !== row.label) {
                                  postHost({ type: "goalUpdate", goalId: row.id, label: val });
                                }
                              }}
                            />
                          ) : (
                            <span className="pillar-label">{row.label}</span>
                          )}
                          <div className="pillar-ctrl">
                            {editingGoals ? (
                              <>
                                <input
                                  type="number"
                                  min={1}
                                  max={30}
                                  className="goal-target-input"
                                  defaultValue={row.goal}
                                  onBlur={(e) => {
                                    const n = Math.max(1, Math.min(30, Number(e.target.value) || 1));
                                    if (n !== row.goal) {
                                      postHost({ type: "goalUpdate", goalId: row.id, goal: n });
                                    }
                                  }}
                                  title="Weekly target"
                                />
                                <button
                                  type="button"
                                  className="micro-btn danger-hover"
                                  onClick={() => postHost({ type: "goalDelete", goalId: row.id })}
                                  title="Delete goal"
                                >
                                  <StudioIcon.Close />
                                </button>
                              </>
                            ) : (
                              <>
                                <span className="pillar-count">
                                  {row.count} / {row.goal}
                                </span>
                                <button
                                  type="button"
                                  className="micro-btn"
                                  disabled={row.count <= 0}
                                  onClick={() => postHost({ type: "goalUpdate", goalId: row.id, delta: -1 })}
                                >
                                  <StudioIcon.Minus />
                                </button>
                                <button
                                  type="button"
                                  className="micro-btn"
                                  onClick={() => postHost({ type: "goalUpdate", goalId: row.id, delta: 1 })}
                                >
                                  <StudioIcon.Plus />
                                </button>
                              </>
                            )}
                          </div>
                        </div>
                        <div className="usage-track thin">
                          <div className="usage-fill" style={{ width: `${pct}%` }} />
                        </div>
                      </div>
                    );
                  })
                )}

                {editingGoals && (
                  <form className="alarm-add-row" onSubmit={handleAddGoal}>
                    <input
                      type="text"
                      className="focus-input"
                      value={newGoalLabel}
                      onChange={(e) => setNewGoalLabel(e.target.value)}
                      placeholder="New goal (e.g. DSA Practice)..."
                    />
                    <input
                      type="number"
                      min={1}
                      max={30}
                      className="goal-target-input"
                      value={newGoalTarget}
                      onChange={(e) => setNewGoalTarget(Math.max(1, Math.min(30, Number(e.target.value) || 1)))}
                      title="Weekly target"
                    />
                    <button type="submit" className="gpill xs active" disabled={!newGoalLabel.trim()}>
                      Add
                    </button>
                  </form>
                )}
              </>
            )}
          </div>

          {/* 3. Recent Blocks (Individual Delete, Clear All & Hide!) */}
          <div className="well">
            <div className="well-head">
              <span className="well-title">Recent Blocks ({recentBlocks.length})</span>
              <div className="pill-wrap compact-gap">
                {!hidden.blocks && recentBlocks.length > 0 && (
                  <button
                    type="button"
                    className="gpill xs danger-hover"
                    onClick={() => postHost({ type: "blockClear" })}
                  >
                    Clear
                  </button>
                )}
                <button
                  type="button"
                  className="gpill xs"
                  onClick={() => toggleHidden("blocks")}
                >
                  {hidden.blocks ? "Show" : "Hide"}
                </button>
              </div>
            </div>

            {!hidden.blocks && (
              recentBlocks.length === 0 ? (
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
                        <div className="pill-wrap compact-gap">
                          <button
                            type="button"
                            className={`gpill xs block-copy ${isCopied ? "active" : ""}`}
                            onClick={() => handleCopyNotion(block)}
                            title="Copy Notion log"
                          >
                            {isCopied ? <StudioIcon.Check /> : <StudioIcon.Copy />}
                            <span>{isCopied ? "Copied" : "Copy"}</span>
                          </button>
                          <button
                            type="button"
                            className="micro-btn danger-hover"
                            onClick={() => postHost({ type: "blockDelete", blockId: block.id })}
                            title="Delete block"
                          >
                            <StudioIcon.Close />
                          </button>
                        </div>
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
              )
            )}
          </div>
        </>
      )}
    </div>
  );
}
