import Foundation

// Reads local read-only usage/session logs (Codex rate limits & tokens, Antigravity `agy usage` + sessions, Claude history)
// and manages macOS LaunchAgent for "Open at Login". Zero credential scraping.
enum UsageAndSystemBridge {
    private static let launchAgentLabel = "local.visi.pet"
    private static var cachedAgyQuota: [String: Any] = [:]
    private static var cachedAgyAt: Date = .distantPast
    private static var cachedGitHub: [String: Any] = [:]
    private static var cachedGitHubAt: Date = .distantPast
    private static let cacheLock = NSLock()

    private static var launchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    static func isLaunchAtLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    static func setLaunchAtLogin(_ enabled: Bool) -> Bool {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(at: launchAgentURL)
            return false
        }
        let installedAppExec = "/Applications/VisiPet.app/Contents/MacOS/VisiPet"
        let execPath = fm.isExecutableFile(atPath: installedAppExec)
            ? installedAppExec
            : (Bundle.main.executablePath ?? installedAppExec)

        let dir = launchAgentURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "Label": launchAgentLabel,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: launchAgentURL, options: .atomic)
            return true
        }
        return false
    }

    // Collects safe local usage snapshot asynchronously
    static func collectUsage(forceRefresh: Bool = false, completion: @escaping ([String: Any]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let group = DispatchGroup()
            var codex: [String: Any] = [:]
            var antigravity: [String: Any] = [:]
            var claude: [String: Any] = [:]
            var github: [String: Any] = [:]

            group.enter()
            DispatchQueue.global(qos: .utility).async {
                codex = readCodexUsage()
                claude = readClaudeUsage()
                group.leave()
            }

            group.enter()
            DispatchQueue.global(qos: .utility).async {
                antigravity = readAntigravityUsage(forceRefresh: forceRefresh)
                group.leave()
            }

            group.enter()
            DispatchQueue.global(qos: .utility).async {
                github = readGitHubUsage(forceRefresh: forceRefresh)
                group.leave()
            }

            group.wait()
            completion([
                "ok": true,
                "updatedAt": Int(Date().timeIntervalSince1970 * 1000),
                "codex": codex,
                "antigravity": antigravity,
                "claude": claude,
                "github": github
            ])
        }
    }

    static func quickGitHubSummary() -> String {
        let gh = readGitHubUsage(forceRefresh: false)
        guard (gh["available"] as? Bool) == true else {
            return "Data GitHub belum tersedia. Pastikan gh CLI sudah login."
        }
        let user = (gh["username"] as? String) ?? "GitHub"
        let today = (gh["todayCommits"] as? Int) ?? 0
        let week = (gh["weekCommits"] as? Int) ?? 0
        let streak = (gh["streakDays"] as? Int) ?? 0
        return "GitHub \(user): hari ini \(today) kontribusi, 7 hari terakhir \(week), streak \(streak) hari."
    }

    static func quickGitHubChatCard() -> String {
        let gh = readGitHubUsage(forceRefresh: false)
        guard (gh["available"] as? Bool) == true else {
            return "Data GitHub belum tersedia. Pastikan `gh` CLI sudah login (`gh auth login`)."
        }
        let user = (gh["username"] as? String) ?? "GitHub"
        let today = (gh["todayCommits"] as? Int) ?? 0
        let week = (gh["weekCommits"] as? Int) ?? 0
        let streak = (gh["streakDays"] as? Int) ?? 0
        let summary = "Ini status GitHub **@\(user)** — hari ini **\(today)** kontribusi, 7 hari terakhir **\(week)**, streak **\(streak) hari**."

        guard let jsonData = try? JSONSerialization.data(withJSONObject: gh, options: []),
              let jsonStr = String(data: jsonData, encoding: .utf8) else {
            return summary
        }
        return "\(summary)\n```github-card\n\(jsonStr)\n```"
    }

    static func readGitHubUsage(forceRefresh: Bool) -> [String: Any] {
        cacheLock.lock()
        if !forceRefresh && !cachedGitHub.isEmpty && Date().timeIntervalSince(cachedGitHubAt) < 300 {
            let copy = cachedGitHub
            cacheLock.unlock()
            return copy
        }
        let staleCopy = cachedGitHub
        cacheLock.unlock()

        guard let ghPath = CliBridge.findBinary("gh") else {
            return ["available": false]
        }

        let query = """
        { viewer { login name url contributionsCollection { contributionCalendar { totalContributions weeks { contributionDays { date contributionCount } } } } repositories(first: 4, orderBy: {field: PUSHED_AT, direction: DESC}, ownerAffiliations: OWNER) { nodes { name nameWithOwner url pushedAt primaryLanguage { name } defaultBranchRef { target { ... on Commit { messageHeadline committedDate } } } } } } }
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ghPath)
        proc.arguments = [
            "api", "graphql",
            "-f", "query=\(query)"
        ]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()

        do {
            try proc.run()
        } catch {
            return staleCopy.isEmpty ? ["available": false] : staleCopy
        }

        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 7, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killer.cancel()

        guard proc.terminationStatus == 0,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let viewer = dataObj["viewer"] as? [String: Any],
              let contrib = viewer["contributionsCollection"] as? [String: Any],
              let calendar = contrib["contributionCalendar"] as? [String: Any],
              let weeks = calendar["weeks"] as? [[String: Any]] else {
            return staleCopy.isEmpty ? ["available": false] : staleCopy
        }

        let username = (viewer["login"] as? String) ?? ""
        let displayName = (viewer["name"] as? String) ?? username
        let profileUrl = (viewer["url"] as? String) ?? "https://github.com/\(username)"
        let totalYear = (calendar["totalContributions"] as? Int) ?? 0

        var days: [(date: String, count: Int)] = []
        for week in weeks {
            guard let weekDays = week["contributionDays"] as? [[String: Any]] else { continue }
            for day in weekDays {
                if let date = day["date"] as? String {
                    let count = (day["contributionCount"] as? Int) ?? 0
                    days.append((date: date, count: count))
                }
            }
        }
        days.sort { $0.date < $1.date }

        let todayCommits = days.last?.count ?? 0
        let weekCommits = days.suffix(7).reduce(0) { $0 + $1.count }

        var streakDays = 0
        var idx = days.count - 1
        if idx >= 0 && days[idx].count == 0 {
            idx -= 1
        }
        while idx >= 0 && days[idx].count > 0 {
            streakDays += 1
            idx -= 1
        }

        let last14: [[String: Any]] = days.suffix(14).map { d in
            ["date": d.date, "count": d.count]
        }
        let last35: [[String: Any]] = days.suffix(35).map { d in
            ["date": d.date, "count": d.count]
        }

        var recent: [[String: Any]] = []
        if let reposObj = viewer["repositories"] as? [String: Any],
           let nodes = reposObj["nodes"] as? [[String: Any]] {
            for node in nodes.prefix(4) {
                let repoName = (node["name"] as? String) ?? (node["nameWithOwner"] as? String) ?? "repo"
                let repoUrl = (node["url"] as? String) ?? profileUrl
                let pushedAt = (node["pushedAt"] as? String) ?? ""
                let lang = ((node["primaryLanguage"] as? [String: Any])?["name"] as? String) ?? ""
                var message = ""
                var committedDate = pushedAt
                if let branchRef = node["defaultBranchRef"] as? [String: Any],
                   let target = branchRef["target"] as? [String: Any] {
                    message = (target["messageHeadline"] as? String) ?? ""
                    if let cd = target["committedDate"] as? String, !cd.isEmpty {
                        committedDate = cd
                    }
                }
                recent.append([
                    "repo": repoName,
                    "url": repoUrl,
                    "message": message,
                    "pushedAt": committedDate,
                    "lang": lang
                ])
            }
        }

        let out: [String: Any] = [
            "available": true,
            "username": username,
            "name": displayName,
            "profileUrl": profileUrl,
            "todayCommits": todayCommits,
            "weekCommits": weekCommits,
            "streakDays": streakDays,
            "totalYear": totalYear,
            "last14": last14,
            "last35": last35,
            "recent": recent
        ]

        cacheLock.lock()
        cachedGitHub = out
        cachedGitHubAt = Date()
        cacheLock.unlock()
        return out
    }

    private static func readTailUTF8(of url: URL, maxBytes: UInt64 = 1_572_864) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        let offset = fileSize > maxBytes ? (fileSize - maxBytes) : 0
        try? fh.seek(toOffset: offset)
        guard let data = try? fh.readToEnd(), !data.isEmpty else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func readCodexUsage() -> [String: Any] {
        let root = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/sessions")
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ["available": false]
        }

        var files: [(URL, Date)] = []
        let weekAgo = Date().addingTimeInterval(-7 * 86400)
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
               let mod = vals.contentModificationDate,
               mod >= weekAgo {
                files.append((url, mod))
            }
        }
        files.sort { $0.1 > $1.1 }

        var latestRate: [String: Any]?
        var latestTokens: Int = 0
        var planType = "plus"
        var sessionsToday = 0
        let startOfToday = Calendar.current.startOfDay(for: Date())

        for (_, mod) in files where mod >= startOfToday {
            sessionsToday += 1
        }

        // Fast tail scan (<2ms, <1.5MB RAM even on 30MB rollout files!)
        // Skips null/non-codex entries like {"limit_id":"premium","primary":null} that previously zeroed out real 5h limits!
        for (url, _) in files.prefix(12) {
            guard let text = readTailUTF8(of: url) else { continue }
            for line in text.split(separator: "\n").reversed() {
                if !line.contains("\"token_count\"") { continue }
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let payload = obj["payload"] as? [String: Any] else { continue }

                if let info = payload["info"] as? [String: Any],
                   let total = info["total_token_usage"] as? [String: Any],
                   let tok = total["total_tokens"] as? Int,
                   latestTokens == 0 {
                    latestTokens = tok
                }
                if let rl = payload["rate_limits"] as? [String: Any],
                   let primary = rl["primary"] as? [String: Any],
                   primary["used_percent"] != nil {
                    let limitId = (rl["limit_id"] as? String)?.lowercased() ?? "codex"
                    if limitId == "codex" || latestRate == nil {
                        latestRate = rl
                        if let p = rl["plan_type"] as? String, !p.isEmpty { planType = p }
                        if limitId == "codex" { break }
                    }
                }
            }
            if let rl = latestRate, ((rl["limit_id"] as? String)?.lowercased() ?? "codex") == "codex" {
                break
            }
        }

        guard let rl = latestRate else {
            return [
                "available": !files.isEmpty,
                "sessions7d": files.count,
                "sessionsToday": sessionsToday,
                "plan": planType
            ]
        }

        let nowEpoch = Int(Date().timeIntervalSince1970)
        let primary = rl["primary"] as? [String: Any]
        let secondary = rl["secondary"] as? [String: Any]
        let pReset = (primary?["resets_at"] as? Int) ?? 0
        let sReset = (secondary?["resets_at"] as? Int) ?? 0
        let rawPrimaryPct = (primary?["used_percent"] as? Double) ?? Double((primary?["used_percent"] as? Int) ?? 0)
        let rawSecondaryPct = (secondary?["used_percent"] as? Double) ?? Double((secondary?["used_percent"] as? Int) ?? 0)
        // Automatically clear stale percentage once reset window has elapsed!
        let effPrimaryPct = (pReset > 0 && nowEpoch >= pReset) ? 0.0 : rawPrimaryPct
        let effSecondaryPct = (sReset > 0 && nowEpoch >= sReset) ? 0.0 : rawSecondaryPct

        return [
            "available": true,
            "plan": planType,
            "primaryPct": effPrimaryPct,
            "primaryResetAt": (pReset > nowEpoch) ? pReset : 0,
            "secondaryPct": effSecondaryPct,
            "secondaryResetAt": (sReset > nowEpoch) ? sReset : 0,
            "lastSessionTokens": latestTokens,
            "sessionsToday": sessionsToday,
            "sessions7d": files.count
        ]
    }

    private static func fetchAgyQuota(forceRefresh: Bool) -> [String: Any] {
        cacheLock.lock()
        if !forceRefresh && !cachedAgyQuota.isEmpty && Date().timeIntervalSince(cachedAgyAt) < 45 {
            let copy = cachedAgyQuota
            cacheLock.unlock()
            return copy
        }
        cacheLock.unlock()

        guard let agyPath = CliBridge.findBinary("agy") else { return [:] }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: agyPath)
        proc.arguments = ["usage"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return [:]
        }
        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 7, execute: killer)
        let rawData = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killer.cancel()

        guard proc.terminationStatus == 0 else { return [:] }
        let text = String(data: rawData, encoding: .utf8) ?? ""
        var out: [String: Any] = ["cliConnected": true]
        let iso = ISO8601DateFormatter()

        for rawLine in text.split(separator: "\n") {
            let cols = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 3 else { continue }
            let group = cols[0].lowercased()
            let kind = cols[1].lowercased()
            let pctStr = cols[2].replacingOccurrences(of: "%", with: "")
            let remaining = Double(pctStr) ?? 0
            let resetEpoch: Int = (cols.count >= 4 && !cols[3].isEmpty)
                ? Int(iso.date(from: cols[3])?.timeIntervalSince1970 ?? 0)
                : 0

            if group.contains("gemini") && kind.contains("five hour") {
                out["gemini5hRemaining"] = remaining
                if resetEpoch > 0 { out["gemini5hResetAt"] = resetEpoch }
            } else if group.contains("gemini") && kind.contains("weekly") {
                out["geminiWeekRemaining"] = remaining
                if resetEpoch > 0 { out["geminiWeekResetAt"] = resetEpoch }
            } else if (group.contains("claude") || group.contains("gpt")) && kind.contains("five hour") {
                out["partner5hRemaining"] = remaining
                if resetEpoch > 0 { out["partner5hResetAt"] = resetEpoch }
            } else if (group.contains("claude") || group.contains("gpt")) && kind.contains("weekly") {
                out["partnerWeekRemaining"] = remaining
                if resetEpoch > 0 { out["partnerWeekResetAt"] = resetEpoch }
            }
        }

        cacheLock.lock()
        cachedAgyQuota = out
        cachedAgyAt = Date()
        cacheLock.unlock()
        return out
    }

    static func clearAntigravityCache() {
        cacheLock.lock()
        cachedAgyQuota = [:]
        cachedAgyAt = .distantPast
        cacheLock.unlock()
    }

    private static func readAntigravityUsage(forceRefresh: Bool) -> [String: Any] {
        let brainRoot = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gemini/antigravity/brain")
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: brainRoot, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        let startOfToday = Calendar.current.startOfDay(for: Date())
        let weekAgo = Date().addingTimeInterval(-7 * 86400)
        var today = 0
        var week = 0
        for url in items {
            if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
               let mod = vals.contentModificationDate {
                if mod >= startOfToday { today += 1 }
                if mod >= weekAgo { week += 1 }
            }
        }
        var result: [String: Any] = [
            "available": true,
            "today": today,
            "week": week,
            "total": items.count,
            "hooksActive": CliBridge.antigravityHooksInstalled(),
            "cliConnected": CliBridge.findBinary("agy") != nil,
            "account": CliBridge.antigravityAccountEmail()
        ]
        for (k, v) in fetchAgyQuota(forceRefresh: forceRefresh) {
            result[k] = v
        }
        return result
    }

    private static func readClaudeUsage() -> [String: Any] {
        let histURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/history.jsonl")
        guard let text = try? String(contentsOf: histURL, encoding: .utf8) else {
            return ["available": false, "today": 0, "week": 0]
        }
        let startOfTodayMs = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000
        let weekAgoMs = Date().addingTimeInterval(-7 * 86400).timeIntervalSince1970 * 1000
        var today = 0
        var week = 0
        var total = 0
        for line in text.split(separator: "\n").reversed().prefix(400) {
            total += 1
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let ts = obj["timestamp"] as? Double {
                if ts >= startOfTodayMs { today += 1 }
                if ts >= weekAgoMs { week += 1 }
            }
        }
        return [
            "available": total > 0,
            "today": today,
            "week": week
        ]
    }
}
