import EventKit
import Foundation

// Native macOS EventKit Calendar Engine (0 background daemons, <15ms queries, 2-way synced with Google/iCloud/Notion Calendar!).
final class CalendarEngine {
    static let shared = CalendarEngine()

    private let store = EKEventStore()
    private let cacheLock = NSLock()
    private var cachedContextSummary: String = ""
    private var cachedContextAt: Date = .distantPast

    private init() {}

    static func isAuthorized() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            return status == .fullAccess || status == .authorized
        }
        return status == .authorized
    }

    func requestAccessIfNeeded(completion: @escaping (Bool) -> Void) {
        if Self.isAuthorized() {
            completion(true)
            return
        }
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .denied || status == .restricted {
            completion(false)
            return
        }
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents { granted, _ in
                DispatchQueue.main.async { completion(granted) }
            }
        } else {
            store.requestAccess(to: .event) { granted, _ in
                DispatchQueue.main.async { completion(granted) }
            }
        }
    }

    func invalidateCache() {
        cacheLock.lock()
        cachedContextAt = .distantPast
        cacheLock.unlock()
    }

    func listCalendarNames() -> [String] {
        guard Self.isAuthorized() else { return [] }
        return store.calendars(for: .event).map { $0.title }
    }

    func writableCalendarNames() -> [String] {
        guard Self.isAuthorized() else { return [] }
        return store.calendars(for: .event)
            .filter { $0.allowsContentModifications }
            .map { $0.title }
    }

    func listUpcomingEvents(
        daysAhead: Int = 3,
        maxCount: Int = 20,
        requestPermission: Bool = true,
        completion: @escaping (_ ok: Bool, _ events: [[String: Any]], _ permissionNeeded: Bool, _ error: String?) -> Void
    ) {
        let fetchBlock: () -> Void = { [weak self] in
            guard let self = self else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let now = Date()
                let start = now.addingTimeInterval(-15 * 60)
                let end = Calendar.current.date(byAdding: .day, value: max(1, min(30, daysAhead)), to: now) ?? now.addingTimeInterval(86400 * 3)
                let predicate = self.store.predicateForEvents(withStart: start, end: end, calendars: nil)
                let raw = self.store.events(matching: predicate)
                    .sorted { $0.startDate < $1.startDate }

                let isoFmt = ISO8601DateFormatter()
                let timeFmt = DateFormatter()
                timeFmt.dateFormat = "HH:mm"
                let dayFmt = DateFormatter()
                dayFmt.dateFormat = "EEE, d MMM"

                let cal = Calendar.current
                var items: [[String: Any]] = []
                for ev in raw {
                    let calName = ev.calendar?.title ?? "Calendar"
                    let dayLabel: String
                    if cal.isDateInToday(ev.startDate) {
                        dayLabel = "Today"
                    } else if cal.isDateInTomorrow(ev.startDate) {
                        dayLabel = "Tomorrow"
                    } else {
                        dayLabel = dayFmt.string(from: ev.startDate)
                    }
                    let timeRange = ev.isAllDay
                        ? "All day"
                        : "\(timeFmt.string(from: ev.startDate))-\(timeFmt.string(from: ev.endDate))"
                    items.append([
                        "id": ev.eventIdentifier ?? UUID().uuidString,
                        "title": ev.title ?? "(Untitled)",
                        "startISO": isoFmt.string(from: ev.startDate),
                        "endISO": isoFmt.string(from: ev.endDate),
                        "dayLabel": dayLabel,
                        "timeRange": timeRange,
                        "calendar": calName,
                        "location": ev.location ?? "",
                        "notes": String((ev.notes ?? "").prefix(180)),
                        "isAllDay": ev.isAllDay
                    ])
                    if items.count >= maxCount { break }
                }
                completion(true, items, false, nil)
            }
        }

        if Self.isAuthorized() {
            fetchBlock()
            return
        }
        if !requestPermission {
            completion(false, [], true, nil)
            return
        }
        requestAccessIfNeeded { granted in
            if granted {
                fetchBlock()
            } else {
                completion(false, [], true, "Butuh izin Calendar supaya Visi bisa membaca dan menjadwalkan agenda di kalender kamu, Gung.")
            }
        }
    }

    // Ultra-fast 45s-cached schedule line injected into Visi's live context (never prompts if not yet granted!)
    func compactContextSummary(completion: @escaping (String) -> Void) {
        guard Self.isAuthorized() else {
            completion("")
            return
        }
        cacheLock.lock()
        if Date().timeIntervalSince(cachedContextAt) < 45 {
            let hit = cachedContextSummary
            cacheLock.unlock()
            completion(hit)
            return
        }
        cacheLock.unlock()

        listUpcomingEvents(daysAhead: 2, maxCount: 12, requestPermission: false) { [weak self] ok, events, _, _ in
            guard ok else {
                completion("")
                return
            }
            // Prefer real timed events over holiday clutter in compact prompt context
            let timed = events.filter {
                let cal = (($0["calendar"] as? String) ?? "").lowercased()
                let isHoliday = cal.contains("holiday") || cal.contains("hari libur") || cal.contains("birthday")
                return !(($0["isAllDay"] as? Bool) ?? false) || !isHoliday
            }
            let chosen = Array((timed.isEmpty ? events : timed).prefix(6))
            let summary: String
            if chosen.isEmpty {
                summary = "Calendar (next 48h): open/free (no events scheduled)"
            } else {
                let parts = chosen.map { ev -> String in
                    let d = (ev["dayLabel"] as? String) ?? ""
                    let t = (ev["timeRange"] as? String) ?? ""
                    let title = (ev["title"] as? String) ?? ""
                    let cal = (ev["calendar"] as? String) ?? ""
                    return "\(d) \(t) \(title) [\(cal)]"
                }
                summary = "Calendar (next 48h): " + parts.joined(separator: "; ")
            }
            if let self = self {
                self.cacheLock.lock()
                self.cachedContextSummary = summary
                self.cachedContextAt = Date()
                self.cacheLock.unlock()
            }
            completion(summary)
        }
    }

    private static func normalizeClockHour(_ rawHour: Int, period: String?) -> Int {
        guard let p = period?.lowercased(), !p.isEmpty else { return rawHour }
        switch p {
        case "am", "pagi", "subuh":
            return rawHour == 12 ? 0 : rawHour
        case "siang":
            // "jam 12 siang" -> 12:00, "jam 11 siang" -> 11:00, "jam 1-5 siang" -> 13:00-17:00
            if rawHour >= 1 && rawHour <= 5 { return rawHour + 12 }
            return rawHour
        case "sore", "petang":
            if rawHour >= 1 && rawHour <= 11 { return rawHour + 12 }
            return rawHour
        case "malam":
            if rawHour >= 1 && rawHour <= 11 { return rawHour + 12 }
            return rawHour == 12 ? 0 : rawHour
        case "pm":
            return rawHour < 12 ? rawHour + 12 : rawHour
        default:
            return rawHour
        }
    }

    static func parseFlexibleDate(_ raw: String, relativeTo base: Date = Date()) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        // 1. ISO-8601 (with or without fractional seconds / timezone)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }

        // 2. Common local date-time strings
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd HH.mm",
            "yyyy/MM/dd HH:mm",
            "dd-MM-yyyy HH:mm",
            "yyyy-MM-dd"
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        for f in formats {
            df.dateFormat = f
            if let d = df.date(from: s) { return d }
        }

        let low = s.lowercased()
        let cal = Calendar.current
        let fullNSRange = NSRange(low.startIndex..., in: low)

        // 3. Relative offset: "1 jam 30 menit lagi", "2 jam lagi", "30 menit lagi", "in 30m", "in 2h"
        if low.contains("in ") || low.contains("lagi") || low.contains("dalam ") {
            if let hmRx = try? NSRegularExpression(pattern: #"(\d+)\s*(?:h|hr|hrs|hour|hours|jam)\s+(\d+)\s*(?:m|min|mins|minute|minutes|menit|mnt)\b"#),
               let m = hmRx.firstMatch(in: low, range: fullNSRange),
               let rH = Range(m.range(at: 1), in: low),
               let rM = Range(m.range(at: 2), in: low),
               let hrs = Int(low[rH]), let mins = Int(low[rM]) {
                return base.addingTimeInterval(Double(hrs * 3600 + mins * 60))
            }
            if let hRx = try? NSRegularExpression(pattern: #"(\d+)\s*(?:h|hr|hrs|hour|hours|jam)\b"#),
               let m = hRx.firstMatch(in: low, range: fullNSRange),
               let rH = Range(m.range(at: 1), in: low),
               let hrs = Int(low[rH]) {
                return base.addingTimeInterval(Double(hrs * 3600))
            }
        }
        if let mRx = try? NSRegularExpression(pattern: #"(\d+)\s*(?:m|min|mins|minute|minutes|menit|mnt)\b"#),
           let m = mRx.firstMatch(in: low, range: fullNSRange),
           let rM = Range(m.range(at: 1), in: low),
           let mins = Int(low[rM]) {
            return base.addingTimeInterval(Double(mins * 60))
        }

        // 4. Day offset (Indonesian & English): "hari ini", "besok", "lusa", "minggu depan"
        var dayOffset = 0
        var explicitDay = false
        if low.contains("minggu depan") || low.contains("next week") {
            dayOffset = 7
            explicitDay = true
        } else if low.contains("lusa") || low.contains("day after tomorrow") {
            dayOffset = 2
            explicitDay = true
        } else if low.contains("tomorrow") || low.contains("besok") {
            dayOffset = 1
            explicitDay = true
        } else if low.contains("hari ini") || low.contains("today") {
            dayOffset = 0
            explicitDay = true
        }

        // 5. Clock time: "jam 9", "jam 9.30", "pukul 14.30", "pukul 14:00", "jam 9 pagi", "jam 2 siang",
        //    "jam 4 sore", "jam 8 malam", "9am", "15:00"
        let clockPattern = #"(?:\b(?:jam|pukul|at)\s+)?\b(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|pagi|siang|sore|petang|malam|subuh)?\b"#
        if let rx = try? NSRegularExpression(pattern: clockPattern),
           let m = rx.firstMatch(in: low, range: fullNSRange),
           let rH = Range(m.range(at: 1), in: low),
           let rawHour = Int(low[rH]) {
            let minute: Int
            if m.range(at: 2).location != NSNotFound, let rMin = Range(m.range(at: 2), in: low) {
                minute = Int(low[rMin]) ?? 0
            } else {
                minute = 0
            }
            let period: String?
            if m.range(at: 3).location != NSNotFound, let rPer = Range(m.range(at: 3), in: low) {
                period = String(low[rPer])
            } else {
                period = nil
            }
            let hour = normalizeClockHour(rawHour, period: period)
            if (0...23).contains(hour) && (0...59).contains(minute) {
                var targetDay = cal.date(byAdding: .day, value: dayOffset, to: base) ?? base
                var comps = cal.dateComponents([.year, .month, .day], from: targetDay)
                comps.hour = hour
                comps.minute = minute
                comps.second = 0
                if var candidate = cal.date(from: comps) {
                    if !explicitDay && dayOffset == 0 && candidate < base.addingTimeInterval(-300) {
                        // If user just said "09:00" and it's already past 09:00 today, assume tomorrow
                        targetDay = cal.date(byAdding: .day, value: 1, to: candidate) ?? candidate
                        candidate = targetDay
                    }
                    return candidate
                }
            }
        }

        // 6. Bare day keyword without explicit time ("besok", "lusa", "minggu depan") -> default 09:00
        if explicitDay {
            let targetDay = cal.date(byAdding: .day, value: dayOffset, to: base) ?? base
            var comps = cal.dateComponents([.year, .month, .day], from: targetDay)
            comps.hour = 9
            comps.minute = 0
            comps.second = 0
            return cal.date(from: comps)
        }
        return nil
    }

    /// Parses natural Indonesian + English calendar event phrases into (title, startSpec, durationMin).
    /// Example: "besok jam 9 pagi meeting dosen TA" -> ("Meeting dosen TA", "tomorrow 09:00", 60)
    static func parseNaturalEventPhrase(_ raw: String) -> (title: String, startSpec: String, durationMin: Int)? {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return nil }

        var durationMin = 60

        // 1. Optional explicit duration: "selama 90 menit", "durasi 2 jam", "for 45 minutes"
        let durPattern = #"(?i)\b(?:selama|durasi|for)\s+(\d+)\s*(jam|hr|hrs|hour|hours|menit|mnt|min|mins|minute|minutes)\b"#
        if let rx = try? NSRegularExpression(pattern: durPattern),
           let m = rx.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
           let rFull = Range(m.range(at: 0), in: working),
           let rNum = Range(m.range(at: 1), in: working),
           let rUnit = Range(m.range(at: 2), in: working),
           let val = Int(working[rNum]) {
            let unit = working[rUnit].lowercased()
            let mins = (unit.hasPrefix("j") || unit.hasPrefix("h")) ? val * 60 : val
            durationMin = max(10, min(720, mins))
            working.removeSubrange(rFull)
        }

        var startSpec: String? = nil

        // 2. Relative offset start: "30 menit lagi", "2 jam lagi", "in 30 minutes", "in 2 hours"
        let relPatterns: [(pattern: String, isHours: Bool)] = [
            (#"(?i)\b(?:dalam\s+|in\s+)?(\d+)\s*(?:jam|hr|hrs|hour|hours)\s+lagi\b"#, true),
            (#"(?i)\bin\s+(\d+)\s*(?:h|hr|hrs|hour|hours)\b"#, true),
            (#"(?i)\b(?:dalam\s+|in\s+)?(\d+)\s*(?:menit|mnt|min|mins|minute|minutes)\s+lagi\b"#, false),
            (#"(?i)\bin\s+(\d+)\s*(?:m|min|mins|minute|minutes)\b"#, false)
        ]
        for item in relPatterns {
            if let rx = try? NSRegularExpression(pattern: item.pattern),
               let m = rx.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
               let rFull = Range(m.range(at: 0), in: working),
               let rNum = Range(m.range(at: 1), in: working),
               let val = Int(working[rNum]), val > 0 {
                startSpec = item.isHours ? "\(val) jam lagi" : "\(val) menit lagi"
                working.removeSubrange(rFull)
                break
            }
        }

        // 3. Explicit YYYY-MM-DD (optional HH:mm)
        if startSpec == nil {
            let isoDatePattern = #"\b(\d{4}[-/]\d{2}[-/]\d{2})(?:[ T](\d{1,2})[:.](\d{2}))?\b"#
            if let rx = try? NSRegularExpression(pattern: isoDatePattern),
               let m = rx.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
               let rFull = Range(m.range(at: 0), in: working),
               let rDate = Range(m.range(at: 1), in: working) {
                let datePart = String(working[rDate]).replacingOccurrences(of: "/", with: "-")
                if m.range(at: 2).location != NSNotFound,
                   let rH = Range(m.range(at: 2), in: working),
                   let rMin = Range(m.range(at: 3), in: working),
                   let h = Int(working[rH]), let min = Int(working[rMin]),
                   (0...23).contains(h), (0...59).contains(min) {
                    startSpec = String(format: "%@ %02d:%02d", datePart, h, min)
                } else {
                    startSpec = "\(datePart) 09:00"
                }
                working.removeSubrange(rFull)
            }
        }

        // 4. Natural day keyword + clock time
        if startSpec == nil {
            var dayToken: String? = nil
            let dayPatterns: [(pattern: String, canonical: String)] = [
                (#"(?i)\b(?:minggu\s+depan|next\s+week)\b"#, "minggu depan"),
                (#"(?i)\b(?:day\s+after\s+tomorrow|lusa)\b"#, "lusa"),
                (#"(?i)\b(?:tomorrow|besok)\b"#, "tomorrow"),
                (#"(?i)\b(?:hari\s+ini|today)\b"#, "today")
            ]
            for dp in dayPatterns {
                if let rx = try? NSRegularExpression(pattern: dp.pattern),
                   let m = rx.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
                   let rFull = Range(m.range(at: 0), in: working) {
                    dayToken = dp.canonical
                    working.removeSubrange(rFull)
                    break
                }
            }

            var timeToken: String? = nil
            // Match explicit clock expressions:
            //  A) "jam 9", "jam 9.30", "pukul 14:00", "jam 9 pagi", "at 4pm"
            //  B) "14:30", "09.30 pagi"
            //  C) "9 pagi", "2 siang", "4 sore", "8 malam", "9am", "2pm"
            let timePatterns = [
                #"(?i)\b(?:pada\s+)?(?:jam|pukul|at)\s+(\d{1,2})(?:[:.](\d{2}))?(?:\s*(am|pm|pagi|siang|sore|petang|malam|subuh))?\b"#,
                #"(?i)\b(\d{1,2})[:.](\d{2})(?:\s*(am|pm|pagi|siang|sore|petang|malam|subuh))?\b"#,
                #"(?i)\b(\d{1,2})\s*(am|pm|pagi|siang|sore|petang|malam|subuh)\b"#
            ]
            for (idx, pat) in timePatterns.enumerated() {
                if let rx = try? NSRegularExpression(pattern: pat),
                   let m = rx.firstMatch(in: working, range: NSRange(working.startIndex..., in: working)),
                   let rFull = Range(m.range(at: 0), in: working),
                   let rH = Range(m.range(at: 1), in: working),
                   let rawHour = Int(working[rH]) {
                    var minute = 0
                    var period: String? = nil
                    if idx == 2 {
                        if let rP = Range(m.range(at: 2), in: working) {
                            period = String(working[rP])
                        }
                    } else {
                        if m.range(at: 2).location != NSNotFound, let rMin = Range(m.range(at: 2), in: working) {
                            minute = Int(working[rMin]) ?? 0
                        }
                        if m.range(at: 3).location != NSNotFound, let rP = Range(m.range(at: 3), in: working) {
                            period = String(working[rP])
                        }
                    }
                    let hour = normalizeClockHour(rawHour, period: period)
                    if (0...23).contains(hour) && (0...59).contains(minute) {
                        timeToken = String(format: "%02d:%02d", hour, minute)
                        working.removeSubrange(rFull)
                        break
                    }
                }
            }

            if let d = dayToken, let t = timeToken {
                startSpec = "\(d) \(t)"
            } else if let t = timeToken {
                startSpec = t
            } else if let d = dayToken {
                startSpec = "\(d) 09:00"
            }
        }

        guard let finalStartSpec = startSpec else { return nil }

        // 5. Clean leftover title cleanly while preserving interior capitalization (e.g. "TA", "UI")
        var title = working
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,:-;")))
        title = title.replacingOccurrences(
            of: #"^(?:untuk|buat|soal|tentang|pada|di|ke)\s+"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        title = title.replacingOccurrences(
            of: #"\s+(?:pada|di|untuk|buat)$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        title = title.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,:-;")))

        guard !title.isEmpty else { return nil }
        let formattedTitle = String(title.prefix(1)).uppercased() + title.dropFirst()
        return (title: formattedTitle, startSpec: finalStartSpec, durationMin: durationMin)
    }

    private func pickWritableCalendar(preferredName: String?) -> EKCalendar? {
        let writable = store.calendars(for: .event).filter { $0.allowsContentModifications }
        if let name = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            let low = name.lowercased()
            if let exact = writable.first(where: { $0.title.lowercased() == low }) { return exact }
            if let partial = writable.first(where: { $0.title.lowercased().contains(low) }) { return partial }
        }
        // Prefer primary Google / email calendar if synced, otherwise macOS default calendar
        if let primaryEmail = writable.first(where: { $0.title.contains("@gmail.com") }) {
            return primaryEmail
        }
        if let def = store.defaultCalendarForNewEvents, def.allowsContentModifications {
            return def
        }
        return writable.first
    }

    func createEvent(
        title: String,
        startStr: String,
        endStr: String?,
        durationMin: Int = 60,
        calendarName: String? = nil,
        location: String? = nil,
        notes: String? = nil,
        completion: @escaping (_ ok: Bool, _ message: String, _ permissionNeeded: Bool) -> Void
    ) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            completion(false, "Judul jadwal tidak boleh kosong, Gung.", false)
            return
        }
        requestAccessIfNeeded { [weak self] granted in
            guard let self = self else { return }
            guard granted else {
                completion(false, "Butuh izin Calendar untuk menambahkan jadwal ke kalender kamu, Gung.", true)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                guard let startDate = Self.parseFlexibleDate(startStr) else {
                    completion(false, "Format waktu '\(startStr)' belum terbaca. Contoh: '2026-12-20 14:00' atau 'tomorrow 09:00'.", false)
                    return
                }
                let dur = max(10, min(720, durationMin))
                let endDate: Date
                if let es = endStr, !es.isEmpty, let parsedEnd = Self.parseFlexibleDate(es, relativeTo: startDate), parsedEnd > startDate {
                    endDate = parsedEnd
                } else {
                    endDate = startDate.addingTimeInterval(Double(dur * 60))
                }
                guard let targetCal = self.pickWritableCalendar(preferredName: calendarName) else {
                    completion(false, "Tidak ada kalender yang bisa ditulis di macOS Calendar.", false)
                    return
                }
                let ev = EKEvent(eventStore: self.store)
                ev.title = cleanTitle
                ev.startDate = startDate
                ev.endDate = endDate
                ev.calendar = targetCal
                if let loc = location, !loc.isEmpty { ev.location = loc }
                if let n = notes, !n.isEmpty { ev.notes = n }
                ev.addAlarm(EKAlarm(relativeOffset: -10 * 60)) // 10 min heads-up

                do {
                    try self.store.save(ev, span: .thisEvent, commit: true)
                    self.invalidateCache()
                    let df = DateFormatter()
                    df.dateFormat = "EEE, d MMM · HH:mm"
                    let tf = DateFormatter()
                    tf.dateFormat = "HH:mm"
                    completion(
                        true,
                        "Jadwal **\(cleanTitle)** ditambahkan (\(df.string(from: startDate))–\(tf.string(from: endDate)) di *\(targetCal.title)*), Gung.",
                        false
                    )
                } catch {
                    completion(false, "Gagal menyimpan jadwal ke Calendar: \(error.localizedDescription)", false)
                }
            }
        }
    }

    func deleteEvent(
        query: String,
        daysAhead: Int = 14,
        completion: @escaping (_ ok: Bool, _ message: String, _ permissionNeeded: Bool) -> Void
    ) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else {
            completion(false, "Sebutkan judul event yang ingin dihapus, Gung.", false)
            return
        }
        requestAccessIfNeeded { [weak self] granted in
            guard let self = self else { return }
            guard granted else {
                completion(false, "Butuh izin Calendar untuk menghapus jadwal, Gung.", true)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let now = Date()
                let end = Calendar.current.date(byAdding: .day, value: max(1, daysAhead), to: now) ?? now.addingTimeInterval(86400 * 14)
                let pred = self.store.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: end, calendars: nil)
                let matches = self.store.events(matching: pred)
                    .filter { ($0.title ?? "").lowercased().contains(q) && ($0.calendar?.allowsContentModifications ?? false) }
                    .sorted { $0.startDate < $1.startDate }

                guard let target = matches.first else {
                    completion(false, "Jadwal '\(query)' tidak ditemukan di kalender yang bisa diedit.", false)
                    return
                }
                let title = target.title ?? query
                do {
                    try self.store.remove(target, span: .thisEvent, commit: true)
                    self.invalidateCache()
                    completion(true, "Jadwal **\(title)** sudah dihapus dari Calendar, Gung.", false)
                } catch {
                    completion(false, "Gagal menghapus jadwal '\(title)': \(error.localizedDescription)", false)
                }
            }
        }
    }
}
