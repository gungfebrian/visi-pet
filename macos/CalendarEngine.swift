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

        // 3. Relative offset: "in 30m", "in 2h", "30 menit lagi"
        if let mRange = low.range(of: #"(\d+)\s*(?:m|min|mins|minute|minutes|menit)"#, options: .regularExpression) {
            let numStr = low[mRange].components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            if let mins = Int(numStr) {
                return base.addingTimeInterval(Double(mins * 60))
            }
        }
        if let hRange = low.range(of: #"(\d+)\s*(?:h|hr|hrs|hour|hours|jam)"#, options: .regularExpression),
           low.contains("in ") || low.contains("lagi") {
            let numStr = low[hRange].components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
            if let hrs = Int(numStr) {
                return base.addingTimeInterval(Double(hrs * 3600))
            }
        }

        // 4. "today 14:30", "tomorrow 9am", "besok 19:00", "15:00"
        var dayOffset = 0
        if low.contains("tomorrow") || low.contains("besok") { dayOffset = 1 }
        else if low.contains("lusa") { dayOffset = 2 }

        if let tRange = low.range(of: #"\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b"#, options: .regularExpression) {
            let token = String(low[tRange]).trimmingCharacters(in: .whitespaces)
            let isPM = token.contains("pm")
            let isAM = token.contains("am")
            let clean = token.replacingOccurrences(of: "am", with: "").replacingOccurrences(of: "pm", with: "").trimmingCharacters(in: .whitespaces)
            let parts = clean.split(separator: ":").map(String.init)
            if var hour = Int(parts[0]) {
                let minute = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
                if isPM && hour < 12 { hour += 12 }
                if isAM && hour == 12 { hour = 0 }
                if hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59 {
                    var targetDay = cal.date(byAdding: .day, value: dayOffset, to: base) ?? base
                    var comps = cal.dateComponents([.year, .month, .day], from: targetDay)
                    comps.hour = hour
                    comps.minute = minute
                    comps.second = 0
                    if var candidate = cal.date(from: comps) {
                        if dayOffset == 0 && candidate < base.addingTimeInterval(-300) {
                            // If user just said "09:00" and it's already past 09:00 today, assume tomorrow
                            targetDay = cal.date(byAdding: .day, value: 1, to: candidate) ?? candidate
                            candidate = targetDay
                        }
                        return candidate
                    }
                }
            }
        }
        return nil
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
