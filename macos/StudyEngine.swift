import Foundation

struct PauseSpan: Codable {
    var start: Int64
    var end: Int64
}

struct StudyBlockRecord: Codable {
    var id: String
    var date: String
    var track: String
    var objective: String
    var plannedMin: Int
    var breakMin: Int
    var startedAt: Int64
    var endedAt: Int64
    var wallMin: Int
    var excludedBreakMin: Int
    var netStudyMin: Int
    var pauses: [PauseSpan]
    var state: String // "completed" | "stopped" | "cancelled"
}

struct ActiveStudySession: Codable {
    var id: String
    var phase: String // "study" | "break"
    var track: String
    var objective: String
    var plannedMin: Int
    var breakMin: Int
    var startedAt: Int64
    var phaseStartedAt: Int64
    var paused: Bool
    var pausedAt: Int64?
    var excludedBreakMs: Int64
    var pauses: [PauseSpan]
    var halfwayNotified: Bool
}

struct AlarmItem: Codable {
    var id: String
    var label: String
    var hour: Int
    var minute: Int
    var enabled: Bool
    var repeatDaily: Bool
    var repeatDays: [Int]? // 1=Sun, 2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri, 7=Sat (empty/nil = Once or Daily)
    var sound: String? // "Glass" | "Hero" | "Ping" | "Purr" | "Funk" | "Submarine" | "Silent"
    var speakAlert: Bool? // Default true: speak alarm alert using active persona
    var customMessage: String? // Optional custom spoken message
    var snoozeMin: Int? // Default 5 (5 | 10 | 15)
    var oneShotEpochMs: Int64?
    var lastFiredDate: String?
}

struct WeeklyPillars: Codable {
    var weekKey: String
    var deepBlocks: Int
    var blankCoding: Int
    var gymSessions: Int
    var musicSessions: Int
    var sleepProtectedDays: Int
}

struct CustomGoal: Codable {
    var id: String
    var label: String
    var count: Int
    var goal: Int
}

struct TodoItem: Codable {
    var id: String
    var text: String
    var done: Bool
    var createdAt: Int64
}

private struct StudyStore: Codable {
    var active: ActiveStudySession?
    var blocks: [StudyBlockRecord]
    var alarms: [AlarmItem]
    var pillars: WeeklyPillars
    var customGoals: [CustomGoal]?
    var todos: [TodoItem]?
}

final class StudyEngine {
    var onStateChange: (([String: Any]) -> Void)?
    var onHalfway: ((_ track: String, _ elapsedMin: Int, _ remainingMin: Int) -> Void)?
    var onStudyPhaseComplete: ((_ record: StudyBlockRecord, _ breakMin: Int) -> Void)?
    var onBreakComplete: ((_ track: String) -> Void)?
    var onAlarmFired: ((_ alarm: AlarmItem) -> Void)?

    private let lock = NSRecursiveLock()
    private let storeURL: URL
    private var store: StudyStore
    private var timer: Timer?

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let isoWeekCal: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = .current
        return c
    }()

    init() {
        let appSupport = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/VisiPet", isDirectory: true)
        storeURL = appSupport.appendingPathComponent("study_store.json")

        let fm = FileManager.default
        if fm.fileExists(atPath: storeURL.path),
           let data = try? Data(contentsOf: storeURL),
           var decoded = try? JSONDecoder().decode(StudyStore.self, from: data) {
            if decoded.customGoals == nil {
                decoded.customGoals = Self.seedGoals(from: decoded.pillars)
            }
            if decoded.todos == nil {
                decoded.todos = []
            }
            store = decoded
            if rolloverWeekIfNeededLocked() {
                saveLocked()
            }
        } else {
            let emptyP = Self.emptyPillars(weekKey: Self.currentWeekKey())
            store = StudyStore(
                active: nil,
                blocks: [],
                alarms: [],
                pillars: emptyP,
                customGoals: Self.seedGoals(from: emptyP),
                todos: []
            )
            saveLocked()
        }

        startTimer()
    }

    deinit {
        stop()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func startTimer() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.timer?.invalidate()
            let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.tick()
            }
            RunLoop.main.add(t, forMode: .common)
            self.timer = t
        }
    }

    // MARK: - Public Study Controls

    func startBlock(track: String, objective: String, plannedMin: Int, breakMin: Int) {
        var snap: [String: Any] = [:]
        lock.lock()
        let now = Self.nowMs()
        if let existing = store.active {
            if existing.phase == "study" {
                let livePause = (existing.paused && existing.pausedAt != nil) ? max(0, now - existing.pausedAt!) : 0
                let netMs = max(0, (now - existing.startedAt) - (existing.excludedBreakMs + livePause))
                if netMs >= 30_000 {
                    _ = finishLocked(cancelled: false, now: now)
                } else {
                    store.active = nil
                }
            } else {
                store.active = nil
            }
        }

        let cleanTrack = track.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTrack = cleanTrack.isEmpty ? "Timer" : cleanTrack
        let cleanObjective = objective.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedPlan = max(1, min(360, plannedMin))
        let clampedBreak = max(0, min(60, breakMin))

        store.active = ActiveStudySession(
            id: UUID().uuidString,
            phase: "study",
            track: finalTrack,
            objective: cleanObjective,
            plannedMin: clampedPlan,
            breakMin: clampedBreak,
            startedAt: now,
            phaseStartedAt: now,
            paused: false,
            pausedAt: nil,
            excludedBreakMs: 0,
            pauses: [],
            halfwayNotified: false
        )
        _ = rolloverWeekIfNeededLocked()
        saveLocked()
        snap = snapshotDictLocked(now: now)
        lock.unlock()

        emitStateChange(snap)
    }

    func pause() {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if var s = store.active, !s.paused {
            let now = Self.nowMs()
            s.paused = true
            s.pausedAt = now
            store.active = s
            saveLocked()
            snap = snapshotDictLocked(now: now)
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func resume() {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if var s = store.active, s.paused {
            let now = Self.nowMs()
            if let pStart = s.pausedAt, now > pStart {
                s.pauses.append(PauseSpan(start: pStart, end: now))
                s.excludedBreakMs += (now - pStart)
            }
            s.paused = false
            s.pausedAt = nil
            store.active = s
            saveLocked()
            snap = snapshotDictLocked(now: now)
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    @discardableResult
    func finish(cancelled: Bool) -> StudyBlockRecord? {
        var record: StudyBlockRecord?
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if store.active != nil {
            let now = Self.nowMs()
            record = finishLocked(cancelled: cancelled, now: now)
            saveLocked()
            snap = snapshotDictLocked(now: now)
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
        return record
    }

    func skipBreak() {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if let s = store.active, s.phase == "break" {
            let now = Self.nowMs()
            store.active = nil
            saveLocked()
            snap = snapshotDictLocked(now: now)
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    /// Dynamically adds or subtracts minutes on the active timer (or break!) while running.
    func adjustActive(deltaMin: Int) {
        guard deltaMin != 0 else { return }
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if var s = store.active {
            let now = Self.nowMs()
            if s.phase == "break" {
                let nextBreak = max(1, min(120, s.breakMin + deltaMin))
                s.breakMin = nextBreak
            } else {
                let livePause = (s.paused && s.pausedAt != nil) ? max(0, now - s.pausedAt!) : 0
                let elapsedMin = Int(max(0, (now - s.startedAt) - (s.excludedBreakMs + livePause)) / 60_000)
                let minAllowed = max(1, elapsedMin + 1)
                let nextPlan = max(minAllowed, min(360, s.plannedMin + deltaMin))
                s.plannedMin = nextPlan
            }
            store.active = s
            saveLocked()
            snap = snapshotDictLocked(now: now)
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    // MARK: - Alarms & Weekly Pillars

    func addAlarm(
        label: String,
        hour: Int,
        minute: Int,
        repeatDaily: Bool,
        inMinutes: Int?,
        repeatDays: [Int]? = nil,
        sound: String? = nil,
        speakAlert: Bool? = nil,
        customMessage: String? = nil,
        snoozeMin: Int? = nil
    ) {
        var snap: [String: Any] = [:]
        lock.lock()
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDays = (repeatDays ?? []).filter { (1...7).contains($0) }.sorted()
        let effDays: [Int]? = cleanDays.isEmpty ? nil : Array(Set(cleanDays)).sorted()
        let effSound = (sound?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Glass"
        let effSpeak = speakAlert ?? true
        let cleanMsg = customMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effMsg: String? = (cleanMsg?.isEmpty == false) ? cleanMsg : nil
        let effSnooze = max(1, min(60, snoozeMin ?? 5))
        let nowDate = Date()
        let item: AlarmItem
        if let mins = inMinutes, mins > 0 {
            let target = nowDate.addingTimeInterval(Double(mins * 60))
            let comps = Calendar.current.dateComponents([.hour, .minute], from: target)
            let targetMs = Int64(target.timeIntervalSince1970 * 1000.0)
            let finalLabel = cleanLabel.isEmpty ? "Timer \(mins)m" : cleanLabel
            item = AlarmItem(
                id: UUID().uuidString,
                label: finalLabel,
                hour: comps.hour ?? max(0, min(23, hour)),
                minute: comps.minute ?? max(0, min(59, minute)),
                enabled: true,
                repeatDaily: false,
                repeatDays: nil,
                sound: effSound,
                speakAlert: effSpeak,
                customMessage: effMsg,
                snoozeMin: effSnooze,
                oneShotEpochMs: targetMs,
                lastFiredDate: nil
            )
        } else {
            let h = max(0, min(23, hour))
            let m = max(0, min(59, minute))
            let finalLabel = cleanLabel.isEmpty ? String(format: "Alarm %02d:%02d", h, m) : cleanLabel
            item = AlarmItem(
                id: UUID().uuidString,
                label: finalLabel,
                hour: h,
                minute: m,
                enabled: true,
                repeatDaily: effDays == nil ? repeatDaily : false,
                repeatDays: effDays,
                sound: effSound,
                speakAlert: effSpeak,
                customMessage: effMsg,
                snoozeMin: effSnooze,
                oneShotEpochMs: nil,
                lastFiredDate: nil
            )
        }
        store.alarms.append(item)
        store.alarms.sort { ($0.hour, $0.minute, $0.label) < ($1.hour, $1.minute, $1.label) }
        saveLocked()
        snap = snapshotDictLocked(now: Self.nowMs())
        lock.unlock()
        emitStateChange(snap)
    }

    func updateAlarm(
        id: String,
        label: String?,
        hour: Int?,
        minute: Int?,
        repeatDaily: Bool?,
        repeatDays: [Int]?,
        sound: String?,
        speakAlert: Bool?,
        customMessage: String?,
        snoozeMin: Int?,
        enabled: Bool?
    ) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if let idx = store.alarms.firstIndex(where: { $0.id == id }) {
            var item = store.alarms[idx]
            if let l = label {
                let c = l.trimmingCharacters(in: .whitespacesAndNewlines)
                if !c.isEmpty { item.label = c }
            }
            if let h = hour { item.hour = max(0, min(23, h)) }
            if let m = minute { item.minute = max(0, min(59, m)) }
            if let days = repeatDays {
                let cleanDays = Array(Set(days.filter { (1...7).contains($0) })).sorted()
                item.repeatDays = cleanDays.isEmpty ? nil : cleanDays
                if !cleanDays.isEmpty { item.repeatDaily = false }
            }
            if let rd = repeatDaily, item.repeatDays == nil {
                item.repeatDaily = rd
            }
            if let snd = sound {
                let c = snd.trimmingCharacters(in: .whitespacesAndNewlines)
                if !c.isEmpty { item.sound = c }
            }
            if let sp = speakAlert { item.speakAlert = sp }
            if let msg = customMessage {
                let c = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                item.customMessage = c.isEmpty ? nil : c
            }
            if let sn = snoozeMin { item.snoozeMin = max(1, min(60, sn)) }
            if let en = enabled { item.enabled = en }
            // Editing converts one-shot timers cleanly to scheduled alarm time
            item.oneShotEpochMs = nil
            item.lastFiredDate = nil
            store.alarms[idx] = item
            store.alarms.sort { ($0.hour, $0.minute, $0.label) < ($1.hour, $1.minute, $1.label) }
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func snoozeAlarm(label: String, minutes: Int, sound: String?, speakAlert: Bool?, customMessage: String?) {
        let mins = max(1, min(60, minutes))
        addAlarm(
            label: "\(label) (Snooze)",
            hour: 0,
            minute: 0,
            repeatDaily: false,
            inMinutes: mins,
            repeatDays: nil,
            sound: sound ?? "Glass",
            speakAlert: speakAlert ?? true,
            customMessage: customMessage,
            snoozeMin: mins
        )
    }

    func toggleAlarm(id: String, enabled: Bool) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if let idx = store.alarms.firstIndex(where: { $0.id == id }) {
            store.alarms[idx].enabled = enabled
            if enabled {
                let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
                if comps.hour != store.alarms[idx].hour || comps.minute != store.alarms[idx].minute {
                    store.alarms[idx].lastFiredDate = nil
                }
            }
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func deleteAlarm(id: String) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        let before = store.alarms.count
        store.alarms.removeAll { $0.id == id }
        if store.alarms.count != before {
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func deleteBlock(id: String) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        let before = store.blocks.count
        store.blocks.removeAll { $0.id == id }
        if store.blocks.count != before {
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func clearBlocks() {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        if !store.blocks.isEmpty {
            store.blocks.removeAll()
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    // MARK: - Customizable Weekly Goals
    private static func seedGoals(from p: WeeklyPillars) -> [CustomGoal] {
        [
            CustomGoal(id: "deepBlocks", label: "Deep blocks", count: p.deepBlocks, goal: 5),
            CustomGoal(id: "blankCoding", label: "Code from blank", count: p.blankCoding, goal: 3),
            CustomGoal(id: "gymSessions", label: "Gym / Easy run", count: p.gymSessions, goal: 4),
            CustomGoal(id: "musicSessions", label: "Guitar / Vocal", count: p.musicSessions, goal: 3),
            CustomGoal(id: "sleepProtectedDays", label: "7-8h Sleep", count: p.sleepProtectedDays, goal: 7)
        ]
    }

    func addGoal(label: String, target: Int) {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var snap: [String: Any] = [:]
        lock.lock()
        var list = store.customGoals ?? Self.seedGoals(from: store.pillars)
        list.append(CustomGoal(id: UUID().uuidString, label: String(clean.prefix(40)), count: 0, goal: max(1, min(30, target))))
        store.customGoals = list
        saveLocked()
        snap = snapshotDictLocked(now: Self.nowMs())
        lock.unlock()
        emitStateChange(snap)
    }

    func updateGoal(id: String, label: String?, target: Int?, delta: Int?) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        _ = rolloverWeekIfNeededLocked()
        var list = store.customGoals ?? Self.seedGoals(from: store.pillars)
        if let idx = list.firstIndex(where: { $0.id == id }) {
            if let l = label?.trimmingCharacters(in: .whitespacesAndNewlines), !l.isEmpty {
                list[idx].label = String(l.prefix(40))
                changed = true
            }
            if let t = target {
                list[idx].goal = max(1, min(30, t))
                changed = true
            }
            if let d = delta {
                list[idx].count = max(0, list[idx].count + d)
                changed = true
            }
            if changed {
                store.customGoals = list
                saveLocked()
                snap = snapshotDictLocked(now: Self.nowMs())
            }
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func deleteGoal(id: String) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        var list = store.customGoals ?? Self.seedGoals(from: store.pillars)
        let before = list.count
        list.removeAll { $0.id == id }
        if list.count != before {
            store.customGoals = list
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    // MARK: - Quick To-Do List
    func addTodo(text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var snap: [String: Any] = [:]
        lock.lock()
        var list = store.todos ?? []
        list.insert(TodoItem(id: UUID().uuidString, text: String(clean.prefix(120)), done: false, createdAt: Self.nowMs()), at: 0)
        if list.count > 40 { list = Array(list.prefix(40)) }
        store.todos = list
        saveLocked()
        snap = snapshotDictLocked(now: Self.nowMs())
        lock.unlock()
        emitStateChange(snap)
    }

    func toggleTodo(id: String) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        var list = store.todos ?? []
        if let idx = list.firstIndex(where: { $0.id == id }) {
            list[idx].done.toggle()
            store.todos = list
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func deleteTodo(id: String) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        var list = store.todos ?? []
        let before = list.count
        list.removeAll { $0.id == id }
        if list.count != before {
            store.todos = list
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func clearDoneTodos() {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        var list = store.todos ?? []
        let before = list.count
        list.removeAll { $0.done }
        if list.count != before {
            store.todos = list
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
            changed = true
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    func bumpPillar(key: String, delta: Int) {
        var changed = false
        var snap: [String: Any] = [:]
        lock.lock()
        _ = rolloverWeekIfNeededLocked()
        switch key {
        case "deepBlocks":
            store.pillars.deepBlocks = max(0, store.pillars.deepBlocks + delta)
            changed = true
        case "blankCoding":
            store.pillars.blankCoding = max(0, store.pillars.blankCoding + delta)
            changed = true
        case "gymSessions":
            store.pillars.gymSessions = max(0, store.pillars.gymSessions + delta)
            changed = true
        case "musicSessions":
            store.pillars.musicSessions = max(0, store.pillars.musicSessions + delta)
            changed = true
        case "sleepProtectedDays":
            store.pillars.sleepProtectedDays = max(0, store.pillars.sleepProtectedDays + delta)
            changed = true
        default:
            break
        }
        if changed {
            saveLocked()
            snap = snapshotDictLocked(now: Self.nowMs())
        }
        lock.unlock()
        if changed { emitStateChange(snap) }
    }

    // MARK: - Snapshot & Spoken Summary

    func snapshotDict() -> [String: Any] {
        lock.lock()
        if rolloverWeekIfNeededLocked() {
            saveLocked()
        }
        let snap = snapshotDictLocked(now: Self.nowMs())
        lock.unlock()
        return snap
    }

    func todaySummarySpoken() -> String {
        lock.lock()
        let now = Self.nowMs()
        let todayStr = Self.dateString(from: Date())
        let todayValid = store.blocks.filter { $0.date == todayStr && $0.state != "cancelled" }
        let todayNet = todayValid.reduce(0) { $0 + $1.netStudyMin }
        let completedCount = todayValid.filter { $0.state == "completed" }.count
        let blockCount = completedCount > 0 ? completedCount : todayValid.count
        let streak = computeStreakDaysLocked()
        let activeCopy = store.active
        let activeMetrics = activeCopy.map { computeActiveMetrics($0, now: now) }
        lock.unlock()

        if let s = activeCopy, let m = activeMetrics {
            let remMin = max(1, (m.remainingSec + 59) / 60)
            if s.phase == "break" {
                return "Kamu sedang istirahat \(remMin) menit setelah blok \(s.track). Hari ini tercatat \(todayNet) menit dari \(blockCount) blok, streak \(streak) hari."
            } else if s.paused {
                return "Blok \(s.track) sedang dijeda, sisa \(remMin) menit. Total hari ini \(todayNet) menit dari \(blockCount) blok, streak \(streak) hari."
            } else {
                return "Sedang fokus \(s.track), sisa \(remMin) menit. Total hari ini \(todayNet) menit dari \(blockCount) blok, streak \(streak) hari."
            }
        }

        if todayNet > 0 {
            return "Hari ini kamu sudah fokus \(todayNet) menit dari \(blockCount) blok, dengan streak \(streak) hari."
        }
        if streak > 0 {
            return "Hari ini belum ada blok belajar tercatat. Streak aktif \(streak) hari, ayo jaga ritmenya."
        }
        return "Hari ini belum ada blok belajar tercatat. Bilang mulai belajar kalau siap mulai."
    }

    // MARK: - 1-Second Drift-Free Tick

    private func tick() {
        var shouldEmitState = false
        var latestSnap: [String: Any]?
        var halfwayEvent: (String, Int, Int)?
        var studyCompleteEvent: (StudyBlockRecord, Int)?
        var breakCompleteTrack: String?
        var firedAlarms: [AlarmItem] = []

        lock.lock()
        let nowDate = Date()
        let now = Int64(nowDate.timeIntervalSince1970 * 1000.0)
        var dirty = rolloverWeekIfNeededLocked()

        // 1. Evaluate active study/break session using real wall clock timestamps
        if var s = store.active {
            shouldEmitState = true
            let metrics = computeActiveMetrics(s, now: now)

            if !s.paused {
                if s.phase == "study" {
                    let targetMs = Int64(max(1, s.plannedMin)) * 60_000
                    if metrics.remainingMs <= 0 {
                        // Study block completed!
                        let wallMs = max(0, now - s.startedAt)
                        let excludedMs = max(0, s.excludedBreakMs)
                        let netMs = max(0, wallMs - excludedMs)
                        let wallMin = max(0, Int(round(Double(wallMs) / 60_000.0)))
                        let excludedBreakMin = max(0, Int(round(Double(excludedMs) / 60_000.0)))
                        let netStudyMin = max(1, Int(round(Double(netMs) / 60_000.0)))

                        let record = StudyBlockRecord(
                            id: s.id,
                            date: Self.dateString(fromEpochMs: s.startedAt),
                            track: s.track,
                            objective: s.objective,
                            plannedMin: s.plannedMin,
                            breakMin: s.breakMin,
                            startedAt: s.startedAt,
                            endedAt: now,
                            wallMin: wallMin,
                            excludedBreakMin: excludedBreakMin,
                            netStudyMin: netStudyMin,
                            pauses: s.pauses,
                            state: "completed"
                        )
                        store.blocks.append(record)
                        if record.netStudyMin >= 20 {
                            store.pillars.deepBlocks += 1
                        }
                        if s.breakMin > 0 {
                            store.active = ActiveStudySession(
                                id: s.id,
                                phase: "break",
                                track: s.track,
                                objective: s.objective,
                                plannedMin: s.plannedMin,
                                breakMin: s.breakMin,
                                startedAt: s.startedAt,
                                phaseStartedAt: now,
                                paused: false,
                                pausedAt: nil,
                                excludedBreakMs: 0,
                                pauses: [],
                                halfwayNotified: true
                            )
                        } else {
                            store.active = nil
                        }
                        dirty = true
                        studyCompleteEvent = (record, s.breakMin)
                    } else if s.plannedMin >= 25 && !s.halfwayNotified && metrics.elapsedNetMs >= targetMs / 2 {
                        s.halfwayNotified = true
                        store.active = s
                        dirty = true
                        let elapsedMin = max(1, Int(round(Double(metrics.elapsedNetMs) / 60_000.0)))
                        let remainingMin = max(1, Int(round(Double(metrics.remainingMs) / 60_000.0)))
                        halfwayEvent = (s.track, elapsedMin, remainingMin)
                    }
                } else if s.phase == "break" {
                    if metrics.remainingMs <= 0 {
                        breakCompleteTrack = s.track
                        store.active = nil
                        dirty = true
                    }
                }
            }
        }

        // 2. Evaluate enabled alarms (supports Once, Daily, Custom Weekdays, and One-Shot countdowns!)
        let todayStr = Self.dateString(from: nowDate)
        let comps = Calendar.current.dateComponents([.hour, .minute, .weekday], from: nowDate)
        let curHour = comps.hour ?? 0
        let curMin = comps.minute ?? 0
        let curWeekday = comps.weekday ?? 1 // 1=Sun ... 7=Sat
        var removeIds = Set<String>()

        for i in store.alarms.indices {
            guard store.alarms[i].enabled else { continue }
            if let oneShot = store.alarms[i].oneShotEpochMs {
                if now >= oneShot {
                    firedAlarms.append(store.alarms[i])
                    removeIds.insert(store.alarms[i].id)
                    dirty = true
                    shouldEmitState = true
                }
            } else if store.alarms[i].hour == curHour &&
                      store.alarms[i].minute == curMin &&
                      store.alarms[i].lastFiredDate != todayStr {
                let customDays = store.alarms[i].repeatDays ?? []
                if !customDays.isEmpty && !customDays.contains(curWeekday) {
                    continue
                }
                store.alarms[i].lastFiredDate = todayStr
                if !store.alarms[i].repeatDaily && customDays.isEmpty {
                    store.alarms[i].enabled = false
                }
                firedAlarms.append(store.alarms[i])
                dirty = true
                shouldEmitState = true
            }
        }
        if !removeIds.isEmpty {
            store.alarms.removeAll { removeIds.contains($0.id) }
        }

        if dirty {
            saveLocked()
        }
        if shouldEmitState {
            latestSnap = snapshotDictLocked(now: now)
        }
        lock.unlock()

        // Fire callbacks outside the lock on main thread
        if let hw = halfwayEvent {
            onHalfway?(hw.0, hw.1, hw.2)
        }
        if let sc = studyCompleteEvent {
            onStudyPhaseComplete?(sc.0, sc.1)
        }
        if let bt = breakCompleteTrack {
            onBreakComplete?(bt)
        }
        for alarm in firedAlarms {
            onAlarmFired?(alarm)
        }
        if let snap = latestSnap {
            emitStateChange(snap)
        }
    }

    // MARK: - Internal Helpers (called under `lock`)

    private func finishLocked(cancelled: Bool, now: Int64) -> StudyBlockRecord? {
        guard var s = store.active else { return nil }
        if s.phase == "break" {
            store.active = nil
            return nil
        }

        if s.paused, let pStart = s.pausedAt, now > pStart {
            s.pauses.append(PauseSpan(start: pStart, end: now))
            s.excludedBreakMs += (now - pStart)
        }

        let wallMs = max(0, now - s.startedAt)
        let excludedMs = max(0, s.excludedBreakMs)
        let netMs = max(0, wallMs - excludedMs)

        let wallMin = max(0, Int(round(Double(wallMs) / 60_000.0)))
        let excludedBreakMin = max(0, Int(round(Double(excludedMs) / 60_000.0)))
        let netStudyMin = max(0, Int(round(Double(netMs) / 60_000.0)))

        let record = StudyBlockRecord(
            id: s.id,
            date: Self.dateString(fromEpochMs: s.startedAt),
            track: s.track,
            objective: s.objective,
            plannedMin: s.plannedMin,
            breakMin: s.breakMin,
            startedAt: s.startedAt,
            endedAt: now,
            wallMin: wallMin,
            excludedBreakMin: excludedBreakMin,
            netStudyMin: netStudyMin,
            pauses: s.pauses,
            state: cancelled ? "cancelled" : "stopped"
        )
        store.blocks.append(record)
        if !cancelled && record.netStudyMin >= 20 {
            _ = rolloverWeekIfNeededLocked()
            store.pillars.deepBlocks += 1
        }
        store.active = nil
        return record
    }

    private func computeActiveMetrics(_ s: ActiveStudySession, now: Int64) -> (elapsedNetMs: Int64, remainingMs: Int64, elapsedNetSec: Int, remainingSec: Int) {
        let targetMin = (s.phase == "break") ? max(1, s.breakMin) : max(1, s.plannedMin)
        let targetMs = Int64(targetMin) * 60_000
        let livePauseMs: Int64 = (s.paused && s.pausedAt != nil) ? max(0, now - s.pausedAt!) : 0
        let phaseWallMs = max(0, now - s.phaseStartedAt)
        let totalPausedMs = s.excludedBreakMs + livePauseMs
        let elapsedNetMs = max(0, phaseWallMs - totalPausedMs)
        let remainingMs = max(0, targetMs - elapsedNetMs)
        let elapsedNetSec = Int(elapsedNetMs / 1000)
        let remainingSec = Int((remainingMs + 999) / 1000)
        return (elapsedNetMs, remainingMs, elapsedNetSec, remainingSec)
    }

    private func snapshotDictLocked(now: Int64) -> [String: Any] {
        let todayStr = Self.dateString(from: Date())
        let curWeekKey = Self.currentWeekKey()

        var todayNetMin = 0
        var weekNetMin = 0
        for b in store.blocks where b.state != "cancelled" {
            if b.date == todayStr {
                todayNetMin += b.netStudyMin
            }
            if Self.weekKey(forDateString: b.date) == curWeekKey {
                weekNetMin += b.netStudyMin
            }
        }

        let activeVal: Any
        if let s = store.active {
            let m = computeActiveMetrics(s, now: now)
            activeVal = [
                "id": s.id,
                "phase": s.phase,
                "track": s.track,
                "objective": s.objective,
                "plannedMin": s.plannedMin,
                "breakMin": s.breakMin,
                "startedAt": s.startedAt,
                "phaseStartedAt": s.phaseStartedAt,
                "paused": s.paused,
                "pausedAt": s.pausedAt != nil ? s.pausedAt! : NSNull(),
                "excludedBreakMs": s.excludedBreakMs,
                "pauses": s.pauses.map { ["start": $0.start, "end": $0.end] },
                "halfwayNotified": s.halfwayNotified,
                "remainingSec": m.remainingSec,
                "elapsedNetSec": m.elapsedNetSec
            ] as [String: Any]
        } else {
            activeVal = NSNull()
        }

        let recentBlocks: [[String: Any]] = store.blocks.reversed().prefix(15).map { b in
            [
                "id": b.id,
                "date": b.date,
                "track": b.track,
                "objective": b.objective,
                "plannedMin": b.plannedMin,
                "breakMin": b.breakMin,
                "startedAt": b.startedAt,
                "endedAt": b.endedAt,
                "wallMin": b.wallMin,
                "excludedBreakMin": b.excludedBreakMin,
                "netStudyMin": b.netStudyMin,
                "pauses": b.pauses.map { ["start": $0.start, "end": $0.end] },
                "state": b.state,
                "notionLog": Self.formatNotionLog(b)
            ]
        }

        let alarmsList: [[String: Any]] = store.alarms.map { a in
            [
                "id": a.id,
                "label": a.label,
                "hour": a.hour,
                "minute": a.minute,
                "enabled": a.enabled,
                "repeatDaily": a.repeatDaily,
                "repeatDays": a.repeatDays ?? [],
                "sound": a.sound ?? "Glass",
                "speakAlert": a.speakAlert ?? true,
                "customMessage": a.customMessage ?? "",
                "snoozeMin": a.snoozeMin ?? 5,
                "oneShotEpochMs": a.oneShotEpochMs != nil ? a.oneShotEpochMs! : NSNull(),
                "lastFiredDate": a.lastFiredDate != nil ? a.lastFiredDate! : NSNull()
            ]
        }

        let pillarsDict: [String: Any] = [
            "weekKey": store.pillars.weekKey,
            "deepBlocks": store.pillars.deepBlocks,
            "deepBlocksGoal": 5,
            "blankCoding": store.pillars.blankCoding,
            "blankCodingGoal": 3,
            "gymSessions": store.pillars.gymSessions,
            "gymGoal": 4,
            "musicSessions": store.pillars.musicSessions,
            "musicGoal": 3,
            "sleepProtectedDays": store.pillars.sleepProtectedDays,
            "sleepGoal": 7
        ]

        let goalsList: [[String: Any]] = (store.customGoals ?? Self.seedGoals(from: store.pillars)).map { g in
            ["id": g.id, "label": g.label, "count": g.count, "goal": g.goal]
        }
        let todosList: [[String: Any]] = (store.todos ?? []).map { t in
            ["id": t.id, "text": t.text, "done": t.done, "createdAt": t.createdAt]
        }

        return [
            "ok": true,
            "active": activeVal,
            "todayNetMin": todayNetMin,
            "weekNetMin": weekNetMin,
            "streakDays": computeStreakDaysLocked(),
            "recentBlocks": recentBlocks,
            "alarms": alarmsList,
            "pillars": pillarsDict,
            "customGoals": goalsList,
            "todos": todosList
        ]
    }

    private func computeStreakDaysLocked() -> Int {
        var dailyNet: [String: Int] = [:]
        for b in store.blocks where b.state != "cancelled" && b.netStudyMin > 0 {
            dailyNet[b.date, default: 0] += b.netStudyMin
        }
        guard !dailyNet.isEmpty else { return 0 }

        let cal = Calendar.current
        var cursor = cal.startOfDay(for: Date())
        let todayKey = Self.dateString(from: cursor)
        if (dailyNet[todayKey] ?? 0) <= 0 {
            guard let yday = cal.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yday
        }

        var streak = 0
        while true {
            let key = Self.dateString(from: cursor)
            if (dailyNet[key] ?? 0) > 0 {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }

    private func rolloverWeekIfNeededLocked() -> Bool {
        let cur = Self.currentWeekKey()
        if store.pillars.weekKey != cur {
            store.pillars = Self.emptyPillars(weekKey: cur)
            if var list = store.customGoals {
                for i in list.indices { list[i].count = 0 }
                store.customGoals = list
            }
            return true
        }
        return false
    }

    private func saveLocked() {
        let dir = storeURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(store) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    private func emitStateChange(_ snap: [String: Any]) {
        if Thread.isMainThread {
            onStateChange?(snap)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onStateChange?(snap)
            }
        }
    }

    // MARK: - Date & Formatting Utilities

    private static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000.0)
    }

    private static func dateString(from date: Date) -> String {
        dateFmt.string(from: date)
    }

    private static func dateString(fromEpochMs ms: Int64) -> String {
        dateFmt.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }

    private static func timeString(fromEpochMs ms: Int64) -> String {
        timeFmt.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }

    private static func currentWeekKey() -> String {
        weekKey(for: Date())
    }

    private static func weekKey(for date: Date) -> String {
        let year = isoWeekCal.component(.yearForWeekOfYear, from: date)
        let week = isoWeekCal.component(.weekOfYear, from: date)
        return String(format: "%04d-W%02d", year, week)
    }

    private static func weekKey(forDateString dateStr: String) -> String {
        guard let d = dateFmt.date(from: dateStr) else { return "" }
        return weekKey(for: d)
    }

    private static func emptyPillars(weekKey: String) -> WeeklyPillars {
        WeeklyPillars(
            weekKey: weekKey,
            deepBlocks: 0,
            blankCoding: 0,
            gymSessions: 0,
            musicSessions: 0,
            sleepProtectedDays: 0
        )
    }

    private static func formatNotionLog(_ b: StudyBlockRecord) -> String {
        let startStr = timeString(fromEpochMs: b.startedAt)
        let endStr = timeString(fromEpochMs: b.endedAt)
        let obj = b.objective.trimmingCharacters(in: .whitespacesAndNewlines)
        let objText = obj.isEmpty ? "-" : obj
        return "Date: \(b.date); start \(startStr); end \(endStr); wall \(b.wallMin)m; breaks \(b.excludedBreakMin)m; study elapsed \(b.netStudyMin)m; Track: \(b.track); Objective: \(objText); State: \(b.state)"
    }
}
