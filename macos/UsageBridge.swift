import Foundation

// Reads local read-only usage/session logs (Codex rate limits & tokens, Antigravity sessions, Claude history)
// and manages macOS LaunchAgent for "Open at Login". Zero credential scraping.
enum UsageAndSystemBridge {
    private static let launchAgentLabel = "local.visi.pet"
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
    static func collectUsage(completion: @escaping ([String: Any]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let codex = readCodexUsage()
            let antigravity = readAntigravityUsage()
            let claude = readClaudeUsage()
            completion([
                "ok": true,
                "updatedAt": Int(Date().timeIntervalSince1970 * 1000),
                "codex": codex,
                "antigravity": antigravity,
                "claude": claude
            ])
        }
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

        // Scan most recent 6 files for the latest rate_limits & token_count entry
        for (url, _) in files.prefix(6) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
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
                if let rl = payload["rate_limits"] as? [String: Any] {
                    latestRate = rl
                    if let p = rl["plan_type"] as? String { planType = p }
                    break
                }
            }
            if latestRate != nil { break }
        }

        guard let rl = latestRate else {
            return [
                "available": !files.isEmpty,
                "sessions7d": files.count,
                "sessionsToday": sessionsToday,
                "plan": planType
            ]
        }

        let primary = rl["primary"] as? [String: Any]
        let secondary = rl["secondary"] as? [String: Any]
        return [
            "available": true,
            "plan": planType,
            "primaryPct": (primary?["used_percent"] as? Double) ?? 0,
            "primaryResetAt": (primary?["resets_at"] as? Int) ?? 0,
            "secondaryPct": (secondary?["used_percent"] as? Double) ?? 0,
            "secondaryResetAt": (secondary?["resets_at"] as? Int) ?? 0,
            "lastSessionTokens": latestTokens,
            "sessionsToday": sessionsToday,
            "sessions7d": files.count
        ]
    }

    private static func readAntigravityUsage() -> [String: Any] {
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
        return [
            "available": true,
            "today": today,
            "week": week,
            "total": items.count,
            "hooksActive": CliBridge.antigravityHooksInstalled()
        ]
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
