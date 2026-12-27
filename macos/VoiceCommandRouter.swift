import Cocoa
import Foundation

struct VoiceCommandResult {
    let handled: Bool
    let reply: String
    let visiCmd: [String: Any]?
    let openTab: String?
    let startFocusMinutes: Int?
    let stopFocus: Bool
    let snooze: Bool
    let studyStart: (track: String, objective: String, minutes: Int, breakMin: Int)?
    let studyAction: String?
    let alarmAdd: (label: String, hour: Int, minute: Int, inMinutes: Int?)?
    let openFocus: Bool
    let setPersonaId: String?
    let setVoiceMuted: Bool?
    let agentAction: AgentActionRequest?

    init(
        handled: Bool,
        reply: String,
        visiCmd: [String: Any]? = nil,
        openTab: String? = nil,
        startFocusMinutes: Int? = nil,
        stopFocus: Bool = false,
        snooze: Bool = false,
        studyStart: (track: String, objective: String, minutes: Int, breakMin: Int)? = nil,
        studyAction: String? = nil,
        alarmAdd: (label: String, hour: Int, minute: Int, inMinutes: Int?)? = nil,
        openFocus: Bool = false,
        setPersonaId: String? = nil,
        setVoiceMuted: Bool? = nil,
        agentAction: AgentActionRequest? = nil
    ) {
        self.handled = handled
        self.reply = reply
        self.visiCmd = visiCmd
        self.openTab = openTab
        self.startFocusMinutes = startFocusMinutes
        self.stopFocus = stopFocus
        self.snooze = snooze
        self.studyStart = studyStart
        self.studyAction = studyAction
        self.alarmAdd = alarmAdd
        self.openFocus = openFocus
        self.setPersonaId = setPersonaId
        self.setVoiceMuted = setVoiceMuted
        self.agentAction = agentAction
    }
}

// Instant personalized local voice/text command router for macOS.
// Executes zero-latency OS & Visi commands before falling back to the AI brain.
enum VoiceCommandRouter {
    private static let appAliases: [String: String] = [
        "chrome": "Google Chrome",
        "google chrome": "Google Chrome",
        "safari": "Safari",
        "arc": "Arc",
        "vscode": "Visual Studio Code",
        "vs code": "Visual Studio Code",
        "code": "Visual Studio Code",
        "cursor": "Cursor",
        "xcode": "Xcode",
        "terminal": "Terminal",
        "iterm": "iTerm",
        "ghostty": "Ghostty",
        "warp": "Warp",
        "finder": "Finder",
        "spotify": "Spotify",
        "music": "Music",
        "figma": "Figma",
        "notion": "Notion",
        "slack": "Slack",
        "discord": "Discord",
        "whatsapp": "WhatsApp",
        "telegram": "Telegram",
        "notes": "Notes",
        "catatan": "Notes",
        "calendar": "Calendar",
        "kalender": "Calendar",
        "claude": "Claude",
        "antigravity": "Antigravity",
        "settings": "System Settings",
        "pengaturan": "System Settings"
    ]

    static func tryHandle(_ rawText: String) -> VoiceCommandResult? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard !lower.isEmpty else { return nil }

        // Strip optional polite wake prefixes once for all fast-path matchers (<1ms)
        let cmdTrim = trimmed
            .replacingOccurrences(of: #"^(?:hey\s+visi|visi|tolong|coba|please|can\s+you|bisa\s+tolong|bisa)\s*,?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cmdLow = cmdTrim.lowercased()

        // 0-CHAIN. Zero-LLM Compound Script Engine ("buka spotify lalu bawa ke layar utama terus putar musik")
        let freeformPrefixes = [
            "catat", "tulis", "write", "/notion", "/gpt", "/duet", "/chatgpt", "/mcp", "/docs",
            "tanya ", "ask ", "minta bantu", "diskusi ", "second opinion", "kirim wa", "whatsapp",
            "type ", "ketik ", "cari di google", "googling ", "/g ", "/search "
        ]
        let isFreeform = freeformPrefixes.contains { cmdLow.hasPrefix($0) }
        if !isFreeform,
           let sepRx = try? NSRegularExpression(pattern: #"(?:\s+(?:lalu|terus|kemudian|and\s+then)\s+|\s*;\s*)"#, options: [.caseInsensitive]),
           sepRx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)) != nil {
            let sentinel = "\u{001F}"
            let marked = sepRx.stringByReplacingMatches(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim), withTemplate: sentinel)
            let clauses = marked.components(separatedBy: sentinel)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if clauses.count >= 2 && clauses.count <= 4 {
                var chainSteps: [[String: Any]] = []
                var lastApp: String?
                var allMatched = true
                for clause in clauses {
                    if let sub = tryHandleSingle(clause, deferSideEffects: true),
                       let act = sub.agentAction {
                        var args = act.args
                        if act.type == "open_app", let app = args["name"], !app.isEmpty {
                            lastApp = app
                        } else if act.type == "move_window" {
                            if (args["app"] ?? "").isEmpty, let inherited = lastApp {
                                args["app"] = inherited
                            } else if let explicit = args["app"], !explicit.isEmpty {
                                lastApp = explicit
                            }
                        } else if act.type == "media_control", (args["app"] ?? "").isEmpty, let inherited = lastApp {
                            args["app"] = inherited
                        }
                        chainSteps.append(["type": act.type, "args": args])
                    } else {
                        allMatched = false
                        break
                    }
                }
                if allMatched && chainSteps.count >= 2,
                   let jsonData = try? JSONSerialization.data(withJSONObject: chainSteps),
                   let jsonStr = String(data: jsonData, encoding: .utf8) {
                    return VoiceCommandResult(
                        handled: true,
                        reply: "Menjalankan \(chainSteps.count) langkah cepat...",
                        visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod", "pill": "Fast Chain", "pillDuration": 2000],
                        agentAction: AgentActionRequest(type: "compound_actions", args: ["steps": jsonStr], reason: "Fast compound script")
                    )
                }
            }
        }

        return tryHandleSingle(rawText, deferSideEffects: false)
    }

    private static func tryHandleSingle(_ rawText: String, deferSideEffects: Bool) -> VoiceCommandResult? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard !lower.isEmpty else { return nil }

        // Strip optional polite wake prefixes once for all fast-path matchers (<1ms)
        let cmdTrim = trimmed
            .replacingOccurrences(of: #"^(?:hey\s+visi|visi|tolong|coba|please|can\s+you|bisa\s+tolong|bisa)\s*,?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cmdLow = cmdTrim.lowercased()

        // 0-SCENE. 1-Word Instant Workspace Scenes (<40ms, Zero LLM!)
        if cmdLow == "/coding" || cmdLow == "mode coding" || cmdLow == "coding mode" || cmdLow == "setup coding" {
            return VoiceCommandResult(
                handled: true,
                reply: "Menyiapkan Mode Coding, Gung.",
                visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod", "pill": "Mode Coding", "pillDuration": 2200],
                agentAction: AgentActionRequest(type: "workspace_scene", args: ["scene": "coding"], reason: "Coding workspace scene")
            )
        }
        if cmdLow == "/study" || cmdLow == "mode belajar" || cmdLow == "study mode" || cmdLow == "setup belajar" {
            return VoiceCommandResult(
                handled: true,
                reply: "Menyiapkan Mode Belajar, Gung.",
                visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod", "pill": "Mode Belajar", "pillDuration": 2200],
                agentAction: AgentActionRequest(type: "workspace_scene", args: ["scene": "study"], reason: "Study workspace scene")
            )
        }
        if cmdLow == "/chill" || cmdLow == "mode santai" || cmdLow == "mode chill" || cmdLow == "chill mode" {
            return VoiceCommandResult(
                handled: true,
                reply: "Menyiapkan Mode Santai, Gung.",
                visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod", "pill": "Mode Santai", "pillDuration": 2200],
                agentAction: AgentActionRequest(type: "workspace_scene", args: ["scene": "chill"], reason: "Chill workspace scene")
            )
        }
        if cmdLow == "/tidy" || cmdLow == "rapikan layar" || cmdLow == "rapiin layar" || cmdLow == "tidy screen" || cmdLow == "split screen" || cmdLow == "bagi layar" {
            return VoiceCommandResult(
                handled: true,
                reply: "Merapikan 2 jendela terakhir kiri–kanan, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod", "pill": "Rapikan Layar", "pillDuration": 2000],
                agentAction: AgentActionRequest(type: "workspace_scene", args: ["scene": "tidy"], reason: "Tidy split screen")
            )
        }
        if cmdLow == "/gather" || cmdLow == "bawa semua ke sini" || cmdLow == "bawa semua kesini" || cmdLow == "kumpulkan layar" || cmdLow == "gather windows" {
            return VoiceCommandResult(
                handled: true,
                reply: "Mengumpulkan jendela ke layar ini, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod", "pill": "Gather", "pillDuration": 2000],
                agentAction: AgentActionRequest(type: "workspace_scene", args: ["scene": "gather"], reason: "Gather windows to current screen")
            )
        }

        // 0-VIBE. Instant Genre-Adaptive Music Groove / Dance Reactivity ("joget", "visi joget rock/lofi/edm/hiphop/pop")
        if cmdLow == "joget" || cmdLow.hasPrefix("joget ") || cmdLow == "visi joget" || cmdLow.hasPrefix("visi joget ") || cmdLow == "dance" || cmdLow.hasPrefix("dance ") || cmdLow == "vibe" || cmdLow.hasPrefix("vibe ") || cmdLow == "mode musik" || cmdLow == "nikmatin lagu" || cmdLow == "enjoy lagu" || cmdLow == "geleng geleng" {
            let genre: String
            let label: String
            let bpm: Int
            if cmdLow.contains("rock") || cmdLow.contains("metal") || cmdLow.contains("headbang") {
                genre = "rock"; label = "Rock"; bpm = 136
            } else if cmdLow.contains("edm") || cmdLow.contains("house") || cmdLow.contains("techno") || cmdLow.contains("dj") {
                genre = "edm"; label = "EDM"; bpm = 128
            } else if cmdLow.contains("hiphop") || cmdLow.contains("hip hop") || cmdLow.contains("rap") || cmdLow.contains("trap") {
                genre = "hiphop"; label = "Hip-Hop"; bpm = 94
            } else if cmdLow.contains("lofi") || cmdLow.contains("lo-fi") || cmdLow.contains("chill") || cmdLow.contains("jazz") {
                genre = "lofi"; label = "Lo-Fi · Chill"; bpm = 80
            } else if cmdLow.contains("klasik") || cmdLow.contains("classical") || cmdLow.contains("piano") {
                genre = "classical"; label = "Classical"; bpm = 72
            } else {
                genre = "pop"; label = "Pop · Vibe"; bpm = 114
            }
            return VoiceCommandResult(
                handled: true,
                reply: "Ayo vibing mode **\(label)** bareng, Gung!",
                visiCmd: ["musicGroove": true, "musicGenre": genre, "musicBpm": bpm, "feeling": "delighted", "hold": 4.0, "accent": "up-nod", "pill": "Vibing · \(label)", "pillDuration": 2400]
            )
        }
        if cmdLow == "berhenti joget" || cmdLow == "stop joget" || cmdLow == "stop dance" || cmdLow == "stop vibe" || cmdLow == "diam joget" {
            return VoiceCommandResult(
                handled: true,
                reply: "Oke, aku tenang lagi ya, Gung.",
                visiCmd: ["musicGroove": false, "feeling": "calm", "hold": 2.0, "pill": "Calm", "pillDuration": 1600]
            )
        }

        // 0-CONN. 1-Command Connectors Fast-Path (<15ms: Notion, Calendar, WhatsApp, Safari)

        // 0-CONN-A. Daily Cognitive-Load Slash & One-Shot Workflows (/brief, /perf, /clip, /clipnote, /yt, /g, /gh, /map, /docs, /mcp)
        if cmdLow == "/perf" || cmdLow == "cek performa" || cmdLow == "cek performa mac" || cmdLow == "performa mac" || cmdLow == "mac performance" || cmdLow == "cek ram" || cmdLow == "cek cpu" {
            return VoiceCommandResult(
                handled: true,
                reply: "Mengecek performa Mac kamu, Gung...",
                visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod", "pill": "Mac Perf", "pillDuration": 1800],
                agentAction: AgentActionRequest(type: "mac_perf", args: [:], reason: "Check Mac performance")
            )
        }

        if cmdLow == "/brief" || cmdLow == "brief hari ini" || cmdLow == "daily brief" || cmdLow == "morning brief" || cmdLow == "ringkasan hari ini" || cmdLow == "briefing hari ini" {
            return VoiceCommandResult(
                handled: true,
                reply: "Menyiapkan Daily Brief kamu, Gung...",
                visiCmd: ["activity": "working", "feeling": "curious", "pill": "Daily Brief", "pillDuration": 2400],
                agentAction: AgentActionRequest(type: "daily_brief", args: [:], reason: "Daily Brief")
            )
        }

        if cmdLow == "/clipnote" || cmdLow == "simpan clipboard ke notion" || cmdLow == "catat clipboard ke notion" || cmdLow == "save clipboard to notion" || cmdLow == "clipboard ke notion" {
            return VoiceCommandResult(
                handled: true,
                reply: "Menyimpan isi clipboard ke Notion, Gung.",
                visiCmd: ["feeling": "delighted", "hold": 2.4, "accent": "up-nod", "pill": "Clipboard → Notion", "pillDuration": 2200],
                agentAction: AgentActionRequest(type: "clipboard_to_notion", args: [:], reason: "Save clipboard to Notion")
            )
        }

        if cmdLow == "/clip" || cmdLow == "simpan tab ini ke notion" || cmdLow == "simpan halaman ini ke notion" || cmdLow == "simpan link ini ke notion" || cmdLow == "simpan safari ke notion" || cmdLow == "catat safari ke notion" || cmdLow == "clip to notion" || cmdLow == "clip ke notion" || cmdLow == "clip safari to notion" || cmdLow == "save page to notion" || cmdLow == "save tab to notion" {
            let browserArg = cmdLow.contains("safari") ? "Safari" : ""
            return VoiceCommandResult(
                handled: true,
                reply: "Menyimpan halaman browser aktif ke Notion, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.4, "accent": "up-nod"],
                agentAction: AgentActionRequest(
                    type: "browser_control",
                    args: browserArg.isEmpty ? ["action": "clip_to_notion"] : ["browser": browserArg, "action": "clip_to_notion"],
                    reason: "Clip active browser tab to Notion"
                )
            )
        }

        if cmdLow.hasPrefix("/notion ") {
            let body = String(cmdTrim.dropFirst("/notion ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Menyimpan catatan ke Notion, Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.4, "accent": "soft-nod"],
                    agentAction: AgentActionRequest(type: "notion_write", args: ["content": body, "title": "Quick Note"], reason: "Write note to Notion")
                )
            }
        }

        // Instant YouTube open or search ("/yt ...", "buka youtube ...", "cari di youtube ...", "youtube ...")
        if cmdLow == "/yt" || cmdLow == "buka youtube" || cmdLow == "open youtube" || cmdLow == "youtube" {
            return VoiceCommandResult(
                handled: true,
                reply: "Membuka YouTube, Gung.",
                visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod", "pill": "YouTube", "pillDuration": 1800],
                agentAction: AgentActionRequest(type: "open_url", args: ["url": "https://www.youtube.com"], reason: "Open YouTube")
            )
        }
        if let rx = try? NSRegularExpression(pattern: #"^(?:/yt|buka\s+youtube|open\s+youtube|cari\s+(?:di\s+)?youtube|search\s+(?:on\s+)?youtube|putar\s+(?:di\s+)?youtube|play\s+(?:on\s+)?youtube|youtube)\s+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rQ = Range(m.range(at: 1), in: cmdTrim) {
            let q = String(cmdTrim[rQ]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Mencari **\(q)** di YouTube, Gung.",
                    visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod", "pill": "YouTube", "pillDuration": 2000],
                    agentAction: AgentActionRequest(type: "youtube_search", args: ["query": q], reason: "YouTube search: \(q)")
                )
            }
        }

        // Instant Google / Web Search ("/g ...", "/search ...", "cari di google ...", "googling ...", "search google ...")
        if let rx = try? NSRegularExpression(pattern: #"^(?:/g|/search|cari\s+(?:di\s+)?google|search\s+(?:on\s+)?google|googling|google)\s+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rQ = Range(m.range(at: 1), in: cmdTrim) {
            let q = String(cmdTrim[rQ]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty, let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Mencari **\(q)** di Google, Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.2, "accent": "soft-nod", "pill": "Google", "pillDuration": 1800],
                    agentAction: AgentActionRequest(type: "open_url", args: ["url": "https://www.google.com/search?q=\(enc)"], reason: "Google search: \(q)")
                )
            }
        }

        // Instant GitHub Card or Repo Search ("/gh", "/gh <query>", "cari di github <query>", "search github <query>")
        if cmdLow == "/gh" {
            let cardReply = UsageAndSystemBridge.quickGitHubChatCard()
            return VoiceCommandResult(handled: true, reply: cardReply, visiCmd: ["feeling": "curious", "hold": 2.6, "accent": "soft-nod"])
        }
        if let rx = try? NSRegularExpression(pattern: #"^(?:/gh|cari\s+(?:di\s+)?github|search\s+(?:on\s+)?github)\s+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rQ = Range(m.range(at: 1), in: cmdTrim) {
            let q = String(cmdTrim[rQ]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty, let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Mencari **\(q)** di GitHub, Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.2, "accent": "soft-nod", "pill": "GitHub", "pillDuration": 1800],
                    agentAction: AgentActionRequest(type: "open_url", args: ["url": "https://github.com/search?q=\(enc)"], reason: "GitHub search: \(q)")
                )
            }
        }

        // Instant Interactive Map Pin Card ("/map <place>", "cari di maps <place>", "rute ke <place>")
        if let rx = try? NSRegularExpression(pattern: #"^(?:/map|cari\s+(?:di\s+)?maps?|buka\s+maps?|rute\s+ke|lokasi)\s+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rQ = Range(m.range(at: 1), in: cmdTrim) {
            let place = String(cmdTrim[rQ]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !place.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Ini pin lokasi untuk **\(place)**, Gung.\n[[map:\(place)]]",
                    visiCmd: ["feeling": "curious", "hold": 2.4, "accent": "soft-nod", "pill": "Maps", "pillDuration": 2000]
                )
            }
        }

        // Instant Calendar Slash ("/cal" or "/cal <event>")
        if cmdLow == "/cal" {
            return VoiceCommandResult(
                handled: true,
                reply: "Mengecek kalender kamu, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.2, "accent": "soft-nod"],
                agentAction: AgentActionRequest(type: "calendar_list", args: ["days": "3"], reason: "Check calendar schedule")
            )
        }
        if cmdLow.hasPrefix("/cal ") {
            let phrase = String(cmdTrim.dropFirst("/cal ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = CalendarEngine.parseNaturalEventPhrase(phrase) {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Menambahkan jadwal '\(parsed.title)' (\(parsed.startSpec)), Gung.",
                    visiCmd: ["feeling": "delighted", "hold": 2.4, "accent": "up-nod"],
                    agentAction: AgentActionRequest(
                        type: "calendar_create",
                        args: ["title": parsed.title, "start": parsed.startSpec, "duration_min": "\(parsed.durationMin)"],
                        reason: "Create calendar event"
                    )
                )
            }
        }

        // Instant Docs / Context7 Lookup ("/docs <query>", "cari docs <query>")
        if cmdLow.hasPrefix("/docs ") || cmdLow.hasPrefix("cari docs ") {
            let q = cmdTrim
                .replacingOccurrences(of: #"^(?:/docs|cari\s+docs)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Mencari dokumentasi terbaru untuk **\(q)**...",
                    visiCmd: ["activity": "working", "feeling": "curious", "pill": "Docs MCP", "pillDuration": 2600],
                    agentAction: AgentActionRequest(
                        type: "antigravity_mcp",
                        args: ["task": "Look up up-to-date official documentation (use context7 or find-docs if available) and answer concisely with code example for: \(q)"],
                        reason: "Docs lookup: \(q)"
                    )
                )
            }
        }

        // Instant Visi ↔ GPT Partner Commands (/gpt, /duet, /chatgpt + natural Indonesian/English!)
        if let rx = try? NSRegularExpression(pattern: #"^(?:/duet|duet|second\s+opinion|diskusi\s+(?:sama|dengan)\s+(?:gpt|chatgpt|doritos|dots)|kolaborasi\s+(?:sama|dengan)\s+(?:gpt|chatgpt|doritos|dots)|visi\s*\+\s*gpt|tanya\s+berdua)[\s:,-]+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rT = Range(m.range(at: 1), in: cmdTrim) {
            let topic = String(cmdTrim[rT]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !topic.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Visi & GPT sedang diskusi bareng untuk kamu, Gung...",
                    visiCmd: ["activity": "working", "feeling": "curious", "pill": "Visi + GPT", "pillDuration": 3200],
                    agentAction: AgentActionRequest(type: "gpt_duet", args: ["topic": topic], reason: "Visi + GPT Duet")
                )
            }
        }

        if let rx = try? NSRegularExpression(pattern: #"^(?:/chatgpt|lempar\s+ke\s+(?:chatgpt|dots|doritos)|kirim\s+ke\s+(?:chatgpt|dots|doritos)|handoff\s+(?:chatgpt|dots|doritos))[\s:,-]*(.*)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rT = Range(m.range(at: 1), in: cmdTrim) {
            let task = String(cmdTrim[rT]).trimmingCharacters(in: .whitespacesAndNewlines)
            let targetLabel = cmdLow.contains("doritos") ? "Doritos" : (cmdLow.contains("dots") ? "Dots" : "ChatGPT / Dots")
            return VoiceCommandResult(
                handled: true,
                reply: "Menyiapkan handoff konteks ke \(targetLabel)...",
                visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod", "pill": targetLabel, "pillDuration": 2200],
                agentAction: AgentActionRequest(type: "chatgpt_handoff", args: ["task": task, "partner": targetLabel], reason: "Handoff to \(targetLabel)")
            )
        }

        if let rx = try? NSRegularExpression(pattern: #"^(?:/gpt|tanya\s+(?:gpt|chatgpt|codex|doritos|dots)|ask\s+(?:gpt|chatgpt|codex|doritos|dots)|minta\s+bantu\s+(?:gpt|chatgpt|codex|doritos|dots)|suruh\s+(?:gpt|codex|doritos|dots)|gpt)[\s:,-]+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rT = Range(m.range(at: 1), in: cmdTrim) {
            let task = String(cmdTrim[rT]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !task.isEmpty {
                let partnerLabel = cmdLow.contains("doritos") ? "GPT · Doritos" : (cmdLow.contains("dots") ? "GPT · Dots" : "GPT Partner")
                return VoiceCommandResult(
                    handled: true,
                    reply: "Visi sedang menghubungi \(partnerLabel)...",
                    visiCmd: ["activity": "working", "feeling": "curious", "pill": partnerLabel, "pillDuration": 3000],
                    agentAction: AgentActionRequest(type: "gpt_ask", args: ["task": task, "partner": partnerLabel], reason: "Ask \(partnerLabel)")
                )
            }
        }

        // Instant Generic MCP Slash ("/mcp <task>")
        if cmdLow.hasPrefix("/mcp ") {
            let task = String(cmdTrim.dropFirst("/mcp ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !task.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Menjalankan MCP task...",
                    visiCmd: ["activity": "working", "feeling": "curious", "pill": "MCP", "pillDuration": 2600],
                    agentAction: AgentActionRequest(type: "antigravity_mcp", args: ["task": task], reason: "MCP task")
                )
            }
        }

        // 0-CONN-B. Notion Direct Note Write (supports space, colon, comma, or dash after keyword!)
        if let rx = try? NSRegularExpression(pattern: #"^(?:catat\s+(?:di\s+|ke\s+)?notion|tulis\s+(?:di\s+)?notion|writing\s+(?:in\s+|to\s+)?notion|write\s+(?:in\s+|to\s+)?notion|simpan\s+(?:di\s+|ke\s+)?notion|note\s+to\s+notion)[\s:,-]+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rBody = Range(m.range(at: 1), in: cmdTrim) {
            let body = String(cmdTrim[rBody]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                var title = ""
                var content = body
                if let colonIdx = body.firstIndex(of: ":") {
                    let left = String(body[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let right = String(body[body.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !left.isEmpty && !right.isEmpty && left.count <= 64 && !left.lowercased().hasPrefix("http") {
                        title = left
                        content = right
                    }
                }
                return VoiceCommandResult(
                    handled: true,
                    reply: title.isEmpty ? "Menyimpan catatan ke Notion, Gung." : "Menyimpan '\(title)' ke Notion, Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.4, "accent": "soft-nod"],
                    agentAction: AgentActionRequest(
                        type: "notion_write",
                        args: ["content": content, "title": title],
                        reason: "Write note to Notion"
                    )
                )
            }
        }

        // 0-CONN-B2. Antigravity Connected MCPs & Plugins (Google Calendar, Google Drive, Google Docs, Notion Search, Canva, Generic MCP)
        if cmdLow.contains("google calendar") || cmdLow.contains("gcalendar") || cmdLow.contains("kalender google") {
            return VoiceCommandResult(
                handled: true,
                reply: "Menjalankan Google Calendar lewat Antigravity...",
                visiCmd: ["activity": "working", "feeling": "curious", "pill": "Google Calendar", "pillDuration": 2800],
                agentAction: AgentActionRequest(
                    type: "antigravity_mcp",
                    args: ["task": "Use the gcalendar plugin/CLI to handle this user request concisely in Indonesian/English: \(cmdTrim)"],
                    reason: "Google Calendar (Antigravity)"
                )
            )
        }

        if cmdLow.contains("google drive") || cmdLow.contains("gdrive") {
            return VoiceCommandResult(
                handled: true,
                reply: "Mengecek Google Drive lewat Antigravity...",
                visiCmd: ["activity": "working", "feeling": "curious", "pill": "Google Drive", "pillDuration": 2800],
                agentAction: AgentActionRequest(
                    type: "antigravity_mcp",
                    args: ["task": "Use the gdrive plugin/CLI to handle this user request concisely in Indonesian/English: \(cmdTrim)"],
                    reason: "Google Drive (Antigravity)"
                )
            )
        }

        if cmdLow.contains("google docs") || cmdLow.contains("google doc") || cmdLow.contains("gdocs") {
            return VoiceCommandResult(
                handled: true,
                reply: "Menjalankan Google Docs lewat Antigravity...",
                visiCmd: ["activity": "working", "feeling": "curious", "pill": "Google Docs", "pillDuration": 2800],
                agentAction: AgentActionRequest(
                    type: "antigravity_mcp",
                    args: ["task": "Use the gdocs plugin/CLI to handle this user request concisely in Indonesian/English: \(cmdTrim)"],
                    reason: "Google Docs (Antigravity)"
                )
            )
        }

        if cmdLow.contains("cari di notion") || cmdLow.contains("search notion") || cmdLow.contains("cek notion") || cmdLow.contains("baca notion") || cmdLow.contains("find in notion") {
            return VoiceCommandResult(
                handled: true,
                reply: "Mencari di Notion lewat Antigravity MCP...",
                visiCmd: ["activity": "working", "feeling": "curious", "pill": "Notion MCP", "pillDuration": 2800],
                agentAction: AgentActionRequest(
                    type: "antigravity_mcp",
                    args: ["task": "Use the Notion MCP tools to handle this user request concisely in Indonesian/English: \(cmdTrim)"],
                    reason: "Notion MCP (Antigravity)"
                )
            )
        }

        if cmdLow.hasPrefix("canva ") || cmdLow.contains("di canva") || cmdLow.contains("canva design") || cmdLow.contains("desain canva") {
            return VoiceCommandResult(
                handled: true,
                reply: "Menjalankan Canva lewat Antigravity MCP...",
                visiCmd: ["activity": "working", "feeling": "curious", "pill": "Canva MCP", "pillDuration": 2800],
                agentAction: AgentActionRequest(
                    type: "antigravity_mcp",
                    args: ["task": "Use the Canva MCP tools to handle this user request concisely in Indonesian/English: \(cmdTrim)"],
                    reason: "Canva MCP (Antigravity)"
                )
            )
        }

        if cmdLow.hasPrefix("pakai mcp ") || cmdLow.hasPrefix("use mcp ") || cmdLow.hasPrefix("jalankan mcp ") || cmdLow.hasPrefix("run mcp ") || cmdLow.hasPrefix("mcp ") {
            return VoiceCommandResult(
                handled: true,
                reply: "Menjalankan Antigravity MCP...",
                visiCmd: ["activity": "working", "feeling": "curious", "pill": "Antigravity MCP", "pillDuration": 2800],
                agentAction: AgentActionRequest(
                    type: "antigravity_mcp",
                    args: ["task": cmdTrim],
                    reason: "Antigravity MCP"
                )
            )
        }

        // 0-CONN-C. Natural Indonesian + English Calendar Create & Delete
        if let rx = try? NSRegularExpression(pattern: #"^(?:catat\s+(?:di\s+)?(?:kalender|jadwal)|bikin\s+(?:kalender|jadwal)|tambah\s+(?:kalender|jadwal)|jadwalkan|schedule)[\s:,-]+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let rPhrase = Range(m.range(at: 1), in: cmdTrim) {
            let phrase = String(cmdTrim[rPhrase]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = CalendarEngine.parseNaturalEventPhrase(phrase) {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Menambahkan jadwal '\(parsed.title)' (\(parsed.startSpec)), Gung.",
                    visiCmd: ["feeling": "delighted", "hold": 2.4, "accent": "up-nod"],
                    agentAction: AgentActionRequest(
                        type: "calendar_create",
                        args: [
                            "title": parsed.title,
                            "start": parsed.startSpec,
                            "duration_min": "\(parsed.durationMin)"
                        ],
                        reason: "Create calendar event"
                    )
                )
            }
        }
        let calDeletePrefixes = [
            "hapus jadwal ",
            "batalkan jadwal "
        ]
        if let matchedPrefix = calDeletePrefixes.first(where: { cmdLow.hasPrefix($0) }) {
            let query = String(cmdTrim.dropFirst(matchedPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Menghapus jadwal '\(query)', Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.2, "accent": "soft-nod"],
                    agentAction: AgentActionRequest(
                        type: "calendar_delete",
                        args: ["query": query],
                        reason: "Delete calendar event"
                    )
                )
            }
        }

        // 0-CONN-D. WhatsApp Send Draft & Open Chat
        let waSendPrefixes = [
            "kirim whatsapp ke ",
            "kirim wa ke ",
            "chat whatsapp ke ",
            "chat whatsapp ",
            "chat wa ke ",
            "chat wa "
        ]
        if let matchedPrefix = waSendPrefixes.first(where: { cmdLow.hasPrefix($0) }) {
            let rest = String(cmdTrim.dropFirst(matchedPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = parseWhatsAppTargetAndMessage(rest) {
                return VoiceCommandResult(
                    handled: true,
                    reply: parsed.message.isEmpty
                        ? "Membuka WhatsApp untuk \(parsed.contact), Gung."
                        : "Menyiapkan draft WhatsApp ke \(parsed.contact), Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.2, "accent": "soft-nod"],
                    agentAction: AgentActionRequest(
                        type: parsed.message.isEmpty ? "whatsapp_open" : "whatsapp_send",
                        args: ["contact": parsed.contact, "message": parsed.message],
                        reason: "WhatsApp draft"
                    )
                )
            }
        }
        if cmdLow.hasPrefix("buka wa ") || cmdLow.hasPrefix("buka whatsapp ") {
            let contact = cmdTrim
                .replacingOccurrences(of: #"^buka\s+(?:whatsapp|wa)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !contact.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Membuka chat WhatsApp \(contact), Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod"],
                    agentAction: AgentActionRequest(
                        type: "whatsapp_open",
                        args: ["contact": contact],
                        reason: "Open WhatsApp chat"
                    )
                )
            }
        }

        // 0-CONN-E. Safari Direct Controls (Copy Link, Open in Safari, Read Page)
        if cmdLow == "ambil link safari" || cmdLow == "copy link safari" || cmdLow == "salin url safari" || cmdLow == "salin link safari" {
            return VoiceCommandResult(
                handled: true,
                reply: "Menyalin link tab Safari aktif, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod"],
                agentAction: AgentActionRequest(
                    type: "browser_control",
                    args: ["browser": "Safari", "action": "copy_link"],
                    reason: "Copy Safari active link"
                )
            )
        }
        if cmdLow == "baca safari" || cmdLow == "rangkum safari" || cmdLow == "baca tab safari" || cmdLow == "baca halaman safari" {
            return VoiceCommandResult(
                handled: true,
                reply: "Membaca halaman Safari aktif, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.4, "accent": "soft-nod"],
                agentAction: AgentActionRequest(
                    type: "browser_control",
                    args: ["browser": "Safari", "action": "read_page"],
                    reason: "Read active Safari page"
                )
            )
        }
        if let rx = try? NSRegularExpression(pattern: #"^(?:buka|open)\s+(.+?)\s+(?:di|in|on)\s+safari$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
           let r = Range(m.range(at: 1), in: cmdTrim) {
            let query = String(cmdTrim[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Membuka \(query) di Safari, Gung.",
                    visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod"],
                    agentAction: AgentActionRequest(
                        type: "browser_control",
                        args: ["browser": "Safari", "action": "open", "query": query],
                        reason: "Open query in Safari"
                    )
                )
            }
        }

        // 0A. Instant YouTube Search / Play (Owner-gated through AgentControlEngine!)
        if lower.hasPrefix("youtube ") || lower.hasPrefix("cari youtube ") || lower.hasPrefix("buka youtube ") || lower.hasPrefix("open youtube ") || lower.hasPrefix("play youtube ") || lower == "youtube" || lower == "buka youtube" || lower == "open youtube" {
            let q = trimmed
                .replacingOccurrences(of: "^(cari|buka|open|play)?\\s*youtube\\s*", with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return VoiceCommandResult(
                handled: true,
                reply: q.isEmpty ? "Membuka YouTube, Gung." : "Mencari '\(q)' di YouTube, Gung.",
                visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod"],
                agentAction: AgentActionRequest(type: "youtube_search", args: ["query": q], reason: "YouTube request")
            )
        }

        // 0B. Instant Window & Multi-Display Move / Tile
        // Handles polite prefixes ("tolong pindahin spotify ke sini", "please move spotify to main screen", "move spotify to mi monitor", etc.)
        let isMoveVerb = cmdLow.hasPrefix("move ") || cmdLow.hasPrefix("pindah") || cmdLow.hasPrefix("geser ") || cmdLow.hasPrefix("tile ") || cmdLow.hasPrefix("snap ") || cmdLow.hasPrefix("bawa ") || cmdLow.hasPrefix("tarik ") || cmdLow.hasPrefix("taruh ") || cmdLow.hasPrefix("letak") || cmdLow.hasPrefix("maximize ") || cmdLow.hasPrefix("center ")
        let mentionsDisplay = cmdLow.contains("ke sini") || cmdLow.contains("kesini") || cmdLow.contains("to here") || cmdLow.hasSuffix(" here") || cmdLow.contains("layar ini") || cmdLow.contains("screen ini") || cmdLow.contains("this screen") || cmdLow.contains("this display") || cmdLow.contains("mi monitor") || cmdLow.contains("main screen") || cmdLow.contains("main display") || cmdLow.contains("layar utama") || cmdLow.contains("monitor utama") || cmdLow.contains("primary screen") || cmdLow.contains("primary display") || cmdLow.contains("display 1") || cmdLow.contains("display 2") || cmdLow.contains("monitor 1") || cmdLow.contains("monitor 2") || cmdLow.contains("layar 1") || cmdLow.contains("layar 2") || cmdLow.contains("external") || cmdLow.contains("next display") || cmdLow.contains("other display") || cmdLow.contains("layar sebelah") || cmdLow.contains("monitor sebelah") || cmdLow.contains("display sebelah") || cmdLow.contains("layar kiri") || cmdLow.contains("layar kanan") || cmdLow.contains(" kiri") || cmdLow.contains(" kanan") || cmdLow.contains(" tengah") || cmdLow.contains(" left") || cmdLow.contains(" right") || cmdLow.contains(" center") || cmdLow.contains(" full") || cmdLow.contains(" max") || cmdLow.hasPrefix("maximize ") || cmdLow.hasPrefix("center ")
        let isPetSelfMove = cmdLow.hasPrefix("move to ") || cmdLow.hasPrefix("pindah ke ") || cmdLow.hasPrefix("geser ke ") || cmdLow.hasPrefix("teleport")
        if (cmdLow.contains("jendela") || cmdLow.contains("window") || cmdLow.hasPrefix("tile ") || cmdLow.hasPrefix("snap ") || (isMoveVerb && mentionsDisplay && !isPetSelfMove)) {
            var preset = ""
            if cmdLow.contains("ke sini") || cmdLow.contains("kesini") || cmdLow.contains("to here") || cmdLow.hasSuffix(" here") || cmdLow.contains("layar ini") || cmdLow.contains("screen ini") || cmdLow.contains("this screen") || cmdLow.contains("this display") {
                preset = "here"
            } else if cmdLow.contains("mi monitor") {
                preset = "mi monitor"
            } else if cmdLow.contains("main screen") || cmdLow.contains("main display") || cmdLow.contains("layar utama") || cmdLow.contains("monitor utama") || cmdLow.contains("primary") || cmdLow.contains("display 1") || cmdLow.contains("monitor 1") || cmdLow.contains("layar 1") || cmdLow.contains("macbook") {
                preset = "main-display"
            } else if cmdLow.contains("display 2") || cmdLow.contains("monitor 2") || cmdLow.contains("layar 2") || cmdLow.contains("external") || cmdLow.contains("kedua") || cmdLow.contains("second display") {
                preset = "second-display"
            } else if cmdLow.contains("left display") || cmdLow.contains("layar kiri") || cmdLow.contains("monitor kiri") {
                preset = "left-display"
            } else if cmdLow.contains("right display") || cmdLow.contains("layar kanan") || cmdLow.contains("monitor kanan") {
                preset = "right-display"
            } else if cmdLow.contains("monitor") || cmdLow.contains("display") || cmdLow.contains("layar") || cmdLow.contains("screen") {
                preset = "next-display"
            } else if cmdLow.contains("kiri") || cmdLow.contains("left") { preset = "left" }
            else if cmdLow.contains("kanan") || cmdLow.contains("right") { preset = "right" }
            else if cmdLow.contains("tengah") || cmdLow.contains("center") { preset = "center" }
            else if cmdLow.contains("penuh") || cmdLow.contains("full") || cmdLow.contains("max") { preset = "full" }
            else if cmdLow.contains("atas") || cmdLow.contains("top") { preset = "top" }
            else if cmdLow.contains("bawah") || cmdLow.contains("bottom") { preset = "bottom" }

            // Extract optional target app name (e.g. "pindahin spotify ke sini" or "move spotify here")
            var extractedApp = ""
            let appPatterns = [
                #"^(?:move|pindah[a-z]*|geser|bawa|tarik|taruh|letak[a-z]*|tile|snap)\s+(?:the\s+|aplikasi\s+|app\s+)?([a-z0-9 .+_-]{2,28}?)\s+(?:to|ke|kesini|on|di|here|kiri|kanan|tengah|left|right|center|full|max)\b"#,
                #"^(?:maximize|center)\s+(?:the\s+|aplikasi\s+|app\s+)?([a-z0-9 .+_-]{2,28})$"#,
            ]
            for pat in appPatterns {
                if let rx = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                   let m = rx.firstMatch(in: cmdTrim, range: NSRange(cmdTrim.startIndex..., in: cmdTrim)),
                   let r = Range(m.range(at: 1), in: cmdTrim) {
                    let cand = String(cmdTrim[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let cl = cand.lowercased()
                    if cl != "window" && cl != "jendela" && cl != "this" && cl != "ini" && cl != "visi" && cl != "display" && cl != "screen" {
                        extractedApp = cand
                        break
                    }
                }
            }

            if !preset.isEmpty {
                var args: [String: String] = ["preset": preset]
                if !extractedApp.isEmpty { args["app"] = extractedApp }
                let targetLabel = extractedApp.isEmpty ? "jendela" : extractedApp
                let destLabel = preset == "here" ? "layar ini" : (preset == "main-display" ? "layar utama" : preset)
                return VoiceCommandResult(
                    handled: true,
                    reply: "Memindahkan \(targetLabel) ke \(destLabel), Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod"],
                    agentAction: AgentActionRequest(type: "move_window", args: args, reason: "Move/tile window")
                )
            }
        }

        // 0C. Instant Pet Teleport / Move ("teleport ke kiri", "pindah ke kanan/tengah/notch")
        if lower.hasPrefix("teleport") || lower.hasPrefix("pindah ke ") || lower.hasPrefix("geser ke ") || lower.hasPrefix("move to ") {
            let isTeleport = lower.hasPrefix("teleport")
            var spot = "right"
            if lower.contains("notch") || lower.contains("atas") { spot = "notch" }
            else if lower.contains("kiri atas") || lower.contains("top left") { spot = "top-left" }
            else if lower.contains("kanan atas") || lower.contains("top right") { spot = "top-right" }
            else if lower.contains("kiri") || lower.contains("left") { spot = "left" }
            else if lower.contains("kanan") || lower.contains("right") { spot = "right" }
            else if lower.contains("tengah") || lower.contains("center") { spot = "center" }
            else if lower.contains("monitor") || lower.contains("display") { spot = "next-display" }
            return VoiceCommandResult(
                handled: true,
                reply: isTeleport ? "Teleport ke \(spot), Gung." : "Pindah ke \(spot), Gung.",
                agentAction: AgentActionRequest(
                    type: "pet_move",
                    args: ["spot": spot, "style": isTeleport ? "teleport" : "glide"],
                    reason: "Move companion"
                )
            )
        }

        // 0D. Instant Browser Tab Moving, Tab Search, Video/Spotify & Workflow Controls
        if lower.contains("pindah tab") || lower.contains("move tab") || lower.contains("popout tab") || lower.contains("tab ke jendela") || lower.contains("tab ke window") {
            let dir: String
            if lower.contains("kiri") || lower.contains("left") { dir = "left" }
            else if lower.contains("kanan") || lower.contains("right") { dir = "right" }
            else if lower.contains("lain") || lower.contains("next window") || lower.contains("berikutnya") { dir = "next_window" }
            else { dir = "new_window" }
            return VoiceCommandResult(
                handled: true,
                reply: "Memindahkan tab browser, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod"],
                agentAction: AgentActionRequest(type: "move_tab", args: ["direction": dir], reason: "Move browser tab")
            )
        }
        if lower.hasPrefix("cari tab ") || lower.hasPrefix("switch tab ") || lower.hasPrefix("pindah ke tab ") {
            let q = trimmed
                .replacingOccurrences(of: "^(cari tab|switch tab|pindah ke tab)\\s+", with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !q.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Mencari tab '\(q)' di browser, Gung.",
                    agentAction: AgentActionRequest(type: "switch_tab", args: ["query": q], reason: "Switch browser tab")
                )
            }
        }
        if lower == "buka gmail" || lower == "open gmail" || lower == "buka email" || lower == "cek email" {
            return VoiceCommandResult(handled: true, reply: "Membuka Gmail, Gung.", agentAction: AgentActionRequest(type: "open_workflow", args: ["target": "gmail"], reason: "Open Gmail"))
        }
        if lower == "buka whatsapp" || lower == "open whatsapp" || lower == "buka wa" || lower == "cek wa" {
            return VoiceCommandResult(handled: true, reply: "Membuka WhatsApp, Gung.", agentAction: AgentActionRequest(type: "open_workflow", args: ["target": "whatsapp"], reason: "Open WhatsApp"))
        }
        if lower.contains("memori notion") || lower.contains("notion visi") || lower == "open memory" {
            return VoiceCommandResult(handled: true, reply: "Membuka halaman Memori Visi di Notion, Gung.", agentAction: AgentActionRequest(type: "open_workflow", args: ["target": "notion_memory"], reason: "Open Visi Notion Memory"))
        }
        if lower == "tab baru" || lower == "new tab" {
            return VoiceCommandResult(handled: true, reply: "Membuka tab baru.", agentAction: AgentActionRequest(type: "browser_control", args: ["action": "new_tab"], reason: "New tab"))
        }
        if lower == "next tab" || lower == "tab selanjutnya" || lower == "tab berikutnya" {
            return VoiceCommandResult(handled: true, reply: "Pindah ke tab berikutnya.", agentAction: AgentActionRequest(type: "browser_control", args: ["action": "next_tab"], reason: "Next tab"))
        }
        if lower == "prev tab" || lower == "previous tab" || lower == "tab sebelumnya" {
            return VoiceCommandResult(handled: true, reply: "Pindah ke tab sebelumnya.", agentAction: AgentActionRequest(type: "browser_control", args: ["action": "prev_tab"], reason: "Previous tab"))
        }
        if lower == "tutup tab" || lower == "close tab" {
            return VoiceCommandResult(handled: true, reply: "Meminta izin tutup tab.", agentAction: AgentActionRequest(type: "browser_control", args: ["action": "close_tab"], reason: "Close active browser tab"))
        }
        if lower == "pause video" || lower == "play video" || lower == "pause youtube" || lower == "play youtube" {
            return VoiceCommandResult(handled: true, reply: "Mengontrol video.", agentAction: AgentActionRequest(type: "browser_control", args: ["action": "play_pause"], reason: "Toggle video"))
        }

        // 0E. Natural Spotify & Music Controls (EN + ID — plays immediately, launches Spotify if closed, supports song/playlist queries!)
        if lower.contains("pause spotify") || lower.contains("pause music") || lower.contains("pause the music") || lower.contains("stop music") || lower.contains("stop the music") || lower.contains("stop spotify") || lower.contains("pause musik") || lower.contains("jeda musik") || lower.contains("matikan musik") || lower.contains("matikan spotify") || lower.contains("pause lagu") {
            return VoiceCommandResult(
                handled: true,
                reply: "Menjeda musik.",
                visiCmd: ["feeling": "calm", "hold": 2.0, "accent": "soft-nod"],
                agentAction: AgentActionRequest(type: "media_control", args: ["action": "pause", "app": lower.contains("apple music") ? "Music" : "Spotify"], reason: "Pause music")
            )
        }
        if lower.contains("next lagu") || lower.contains("next song") || lower.contains("next track") || lower.contains("skip lagu") || lower.contains("skip song") || lower.contains("skip track") || lower.contains("lagu selanjutnya") || lower.contains("lagu berikutnya") || lower.contains("ganti lagu") {
            return VoiceCommandResult(
                handled: true,
                reply: "Skip ke lagu berikutnya.",
                visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "up-nod"],
                agentAction: AgentActionRequest(type: "media_control", args: ["action": "next"], reason: "Next track")
            )
        }
        if lower.contains("previous song") || lower.contains("prev song") || lower.contains("previous track") || lower.contains("prev track") || lower.contains("lagu sebelumnya") {
            return VoiceCommandResult(
                handled: true,
                reply: "Kembali ke lagu sebelumnya.",
                agentAction: AgentActionRequest(type: "media_control", args: ["action": "prev"], reason: "Previous track")
            )
        }
        if lower.contains("what song") || lower.contains("what's playing") || lower.contains("whats playing") || lower.contains("lagu apa") {
            return VoiceCommandResult(
                handled: true,
                reply: "Cek lagu yang sedang diputar.",
                agentAction: AgentActionRequest(type: "media_control", args: ["action": "now_playing"], reason: "Now playing")
            )
        }
        if lower.contains("volume up") || lower.contains("turn up volume") || lower.contains("turn up the volume") || lower.contains("naikkan volume") || lower.contains("besarin suara") || lower.contains("kerasin suara") {
            return VoiceCommandResult(handled: true, reply: "Volume dinaikkan.", agentAction: AgentActionRequest(type: "media_control", args: ["action": "vol_up"], reason: "Volume up"))
        }
        if lower.contains("volume down") || lower.contains("turn down volume") || lower.contains("turn down the volume") || lower.contains("turunkan volume") || lower.contains("kecilin suara") || lower.contains("pelanin suara") {
            return VoiceCommandResult(handled: true, reply: "Volume diturunkan.", agentAction: AgentActionRequest(type: "media_control", args: ["action": "vol_down"], reason: "Volume down"))
        }

        // 0E-1. Instant Visi / Companion Voice Mute & Unmute (0 MB RAM when muted!)
        //   - "mute", "be quiet", "diam", "matikan suara", "shut up", "silent mode", "mute visi/rocky/voice" -> mutes Visi's voice immediately!
        //   - "unmute", "speak", "nyalakan suara", "voice on", "unmute visi/rocky/voice" -> turns Visi's voice back ON!
        //   - "mute mac" / "mute system" / "mute audio" -> still toggles macOS system audio!
        if lower == "mute mac" || lower == "unmute mac" || lower == "mute system" || lower == "unmute system" || lower == "mute audio" || lower == "unmute audio" || lower == "mute computer" || lower == "bisukan mac" {
            return VoiceCommandResult(handled: true, reply: "Toggle mute audio Mac.", agentAction: AgentActionRequest(type: "media_control", args: ["action": "mute"], reason: "Mute Mac system audio"))
        }
        let isUnmuteVisi =
            lower == "unmute" ||
            lower == "voice on" ||
            lower == "unmute voice" ||
            lower == "unmute yourself" ||
            lower == "unmute visi" ||
            lower == "unmute rocky" ||
            lower == "turn on voice" ||
            lower == "turn your voice on" ||
            lower == "speak again" ||
            lower == "you can talk" ||
            lower == "talk to me" ||
            lower == "nyalakan suara" ||
            lower == "nyalain suara" ||
            lower == "aktifkan suara" ||
            lower == "buka suara" ||
            lower == "suara nyala" ||
            lower == "suara on" ||
            lower.hasPrefix("unmute ")
        if isUnmuteVisi {
            return VoiceCommandResult(
                handled: true,
                reply: "Suara aktif lagi, Gung.",
                visiCmd: ["feeling": "warm", "hold": 2.0, "accent": "soft-nod", "pill": "Voice On", "pillDuration": 1800],
                setVoiceMuted: false
            )
        }
        let isMuteVisi =
            lower == "mute" ||
            lower == "silent" ||
            lower == "quiet" ||
            lower == "be quiet" ||
            lower == "shut up" ||
            lower == "stop talking" ||
            lower == "stop speaking" ||
            lower == "voice off" ||
            lower == "silent mode" ||
            lower == "mute voice" ||
            lower == "mute yourself" ||
            lower == "mute visi" ||
            lower == "mute rocky" ||
            lower == "turn off voice" ||
            lower == "turn your voice off" ||
            lower == "diam" ||
            lower == "diem" ||
            lower == "bisukan" ||
            lower == "matikan suara" ||
            lower == "matiin suara" ||
            lower == "suara mati" ||
            lower == "suara off" ||
            lower == "jangan ngomong" ||
            lower.hasPrefix("mute ")
        if isMuteVisi {
            return VoiceCommandResult(
                handled: true,
                reply: "Muted, Gung. Tinggal bilang \"unmute\" atau tekan ⌃⌥S kapan pun mau nyalain suara lagi.",
                visiCmd: ["feeling": "calm", "hold": 1.8, "accent": "soft-nod", "pill": "Muted", "pillDuration": 1800],
                setVoiceMuted: true
            )
        }
        // Play specific song/playlist on Spotify OR general "play the music on Spotify" / "putar musik di Spotify"
        if lower.contains("spotify") && (lower.contains("play") || lower.contains("putar") || lower.contains("nyala") || lower.contains("dengar") || lower.contains("resume")) {
            let cleaned = trimmed
                .replacingOccurrences(of: #"^(?:please\s+|tolong\s+|coba\s+)?"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"(?:on|in|di)\s+spotify\.?$"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"^(?:play|putar|putarkan|nyalakan|nyalain|resume|start)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"^(?:the\s+|some\s+)?(?:music|song|songs|musik|lagu|spotify)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.isEmpty || cleaned.lowercased() == "spotify" {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Memutar musik di Spotify, Gung.",
                    visiCmd: ["feeling": "delighted", "hold": 2.4, "accent": "up-nod"],
                    agentAction: AgentActionRequest(type: "media_control", args: ["action": "play", "app": "Spotify"], reason: "Play Spotify")
                )
            } else {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Memutar '\(cleaned)' di Spotify, Gung.",
                    visiCmd: ["feeling": "delighted", "hold": 2.4, "accent": "up-nod"],
                    agentAction: AgentActionRequest(type: "media_control", args: ["action": "play_query", "app": "Spotify", "query": cleaned], reason: "Play query on Spotify")
                )
            }
        }
        if lower == "play music" || lower == "play the music" || lower == "play some music" || lower == "resume music" || lower == "play musik" || lower == "putar musik" || lower == "putar lagu" || lower == "nyalain musik" {
            return VoiceCommandResult(
                handled: true,
                reply: "Memutar musik di Spotify, Gung.",
                visiCmd: ["feeling": "delighted", "hold": 2.2, "accent": "up-nod"],
                agentAction: AgentActionRequest(type: "media_control", args: ["action": "play", "app": "Spotify"], reason: "Play music")
            )
        }

        // 0F. Native Keyboard Typing & Key Press ("type ...", "ketik ...", "tolong ketik ...", "press enter")
        if cmdLow.hasPrefix("type ") || cmdLow.hasPrefix("ketik ") || cmdLow.hasPrefix("ketikkan ") || cmdLow.hasPrefix("tuliskan ") {
            var body = cmdTrim
                .replacingOccurrences(of: #"^(?:type|ketikkan|ketik|tuliskan)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var submit = false
            if body.range(of: #"\s+(?:and\s+press\s+enter|and\s+enter|lalu\s+enter|terus\s+enter)$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                submit = true
                body = body.replacingOccurrences(of: #"\s+(?:and\s+press\s+enter|and\s+enter|lalu\s+enter|terus\s+enter)$"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !body.isEmpty {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Mengetik teks, Gung.",
                    visiCmd: ["feeling": "curious", "hold": 2.0, "accent": "soft-nod"],
                    agentAction: AgentActionRequest(type: "type_text", args: ["text": body, "submit": submit ? "true" : "false"], reason: "Type text")
                )
            }
        }
        if lower == "press enter" || lower == "tekan enter" || lower == "hit enter" {
            return VoiceCommandResult(handled: true, reply: "Menekan Enter.", agentAction: AgentActionRequest(type: "press_key", args: ["key": "enter"], reason: "Press enter"))
        }
        if lower == "press escape" || lower == "press esc" || lower == "tekan escape" || lower == "tekan esc" {
            return VoiceCommandResult(handled: true, reply: "Menekan Escape.", agentAction: AgentActionRequest(type: "press_key", args: ["key": "escape"], reason: "Press escape"))
        }
        if lower == "press space" || lower == "tekan spasi" {
            return VoiceCommandResult(handled: true, reply: "Menekan Space.", agentAction: AgentActionRequest(type: "press_key", args: ["key": "space"], reason: "Press space"))
        }

        // 0G. Instant Calendar Schedule Check ("cek kalender", "what's on my calendar", "jadwal hari ini/besok")
        if lower == "cek kalender" || lower == "check calendar" || lower == "cek jadwal" || lower == "check my schedule" || lower == "what's on my calendar" || lower == "whats on my calendar" || lower == "what is on my calendar" || lower == "jadwal hari ini" || lower == "jadwal besok" || lower == "jadwal minggu ini" || lower == "apa jadwalku" || lower == "apa jadwalku hari ini" {
            let days = lower.contains("minggu") || lower.contains("week") ? "7" : (lower.contains("besok") || lower.contains("tomorrow") ? "2" : "3")
            return VoiceCommandResult(
                handled: true,
                reply: "Mengecek kalender kamu, Gung.",
                visiCmd: ["feeling": "curious", "hold": 2.2, "accent": "soft-nod"],
                agentAction: AgentActionRequest(type: "calendar_list", args: ["days": days], reason: "Check calendar schedule")
            )
        }

        // 1. Open personal project folders & macOS apps: "buka <target>" / "open <target>"
        if lower.hasPrefix("buka ") || lower.hasPrefix("open ") {
            let target = lower
                .replacingOccurrences(of: "^(buka|open)\\s+", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if target == "focus" || target == "focus studio" || target == "belajar" || target == "study" {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Membuka Focus Studio.",
                    visiCmd: ["feeling": "curious", "hold": 2.2, "accent": "soft-nod"],
                    openFocus: true
                )
            }

            if target.contains("hyperdispatch") || target == "grab" {
                let path = NSHomeDirectory() + "/Documents/CodingProject/grab-hyperdispatch-go"
                let res = openProjectFolder(at: path)
                return VoiceCommandResult(
                    handled: true,
                    reply: res.ok ? "Membuka HyperDispatch di \(res.via)." : "Folder HyperDispatch tidak ditemukan.",
                    visiCmd: ["feeling": res.ok ? "delighted" : "unsure", "hold": 2.5, "accent": res.ok ? "up-nod" : "tilt"]
                )
            }

            if target == "ta" || target == "tugas akhir" || target == "kiosk" || target.contains("tugas akhir") || target.hasPrefix("ta ") {
                let path = NSHomeDirectory() + "/Documents/CodingProject/TugasAkhirKIOSK"
                let res = openProjectFolder(at: path)
                return VoiceCommandResult(
                    handled: true,
                    reply: res.ok ? "Membuka TugasAkhirKIOSK di \(res.via)." : "Folder TugasAkhirKIOSK tidak ditemukan.",
                    visiCmd: ["feeling": res.ok ? "delighted" : "unsure", "hold": 2.5, "accent": res.ok ? "up-nod" : "tilt"]
                )
            }

            if target.contains("portfolio") || target == "porto" || target.contains("gungporto") {
                let path = NSHomeDirectory() + "/Documents/CodingProject/gungporto"
                let res = openProjectFolder(at: path)
                return VoiceCommandResult(
                    handled: true,
                    reply: res.ok ? "Membuka portfolio di \(res.via)." : "Folder gungporto tidak ditemukan.",
                    visiCmd: ["feeling": res.ok ? "delighted" : "unsure", "hold": 2.5, "accent": res.ok ? "up-nod" : "tilt"]
                )
            }

            if target == "notion" || target.contains("notion") {
                if deferSideEffects {
                    return VoiceCommandResult(
                        handled: true,
                        reply: "Membuka Notion.",
                        agentAction: AgentActionRequest(type: "open_app", args: ["name": "Notion"], reason: "Open Notion")
                    )
                }
                let openedApp = openApp(named: "Notion")
                let ok = openedApp || openURL("https://www.notion.so")
                return VoiceCommandResult(
                    handled: true,
                    reply: ok ? "Membuka Notion." : "Gagal membuka Notion.",
                    visiCmd: ["feeling": ok ? "delighted" : "unsure", "hold": 2.5, "accent": ok ? "up-nod" : "tilt"]
                )
            }

            // Popular everyday websites ("buka gmail", "buka github", "buka figma", "buka chatgpt", etc.)
            let quickSites: [(keys: [String], label: String, url: String)] = [
                (["youtube", "yt"], "YouTube", "https://www.youtube.com"),
                (["gmail", "email", "mail google"], "Gmail", "https://mail.google.com"),
                (["google drive", "gdrive", "drive"], "Google Drive", "https://drive.google.com"),
                (["google calendar", "gcalendar", "kalender google"], "Google Calendar", "https://calendar.google.com"),
                (["google docs", "gdocs", "docs"], "Google Docs", "https://docs.google.com"),
                (["google sheets", "gsheets", "sheets"], "Google Sheets", "https://sheets.google.com"),
                (["github", "gh"], "GitHub", "https://github.com"),
                (["chatgpt"], "ChatGPT", "https://chatgpt.com"),
                (["claude"], "Claude", "https://claude.ai"),
                (["gemini"], "Gemini", "https://gemini.google.com"),
                (["perplexity"], "Perplexity", "https://www.perplexity.ai"),
                (["figma"], "Figma", "https://www.figma.com"),
                (["canva"], "Canva", "https://www.canva.com"),
                (["linear"], "Linear", "https://linear.app"),
                (["vercel"], "Vercel", "https://vercel.com"),
                (["cloudflare"], "Cloudflare", "https://dash.cloudflare.com"),
                (["netflix"], "Netflix", "https://www.netflix.com"),
                (["twitter", "x.com", "x"], "X", "https://x.com"),
                (["reddit"], "Reddit", "https://www.reddit.com"),
                (["instagram", "ig"], "Instagram", "https://www.instagram.com"),
                (["linkedin"], "LinkedIn", "https://www.linkedin.com"),
                (["whatsapp web", "wa web"], "WhatsApp Web", "https://web.whatsapp.com"),
                (["shopee"], "Shopee", "https://shopee.co.id"),
                (["tokopedia", "tokped"], "Tokopedia", "https://www.tokopedia.com"),
                (["maps", "google maps"], "Google Maps", "https://maps.google.com")
            ]
            for site in quickSites {
                if site.keys.contains(target) {
                    if deferSideEffects {
                        return VoiceCommandResult(
                            handled: true,
                            reply: "Membuka \(site.label).",
                            agentAction: AgentActionRequest(type: "open_url", args: ["url": site.url], reason: "Open \(site.label)")
                        )
                    }
                    let ok = openURL(site.url)
                    return VoiceCommandResult(
                        handled: true,
                        reply: ok ? "Membuka \(site.label)." : "Gagal membuka \(site.label).",
                        visiCmd: ["feeling": ok ? "delighted" : "unsure", "hold": 2.2, "accent": ok ? "up-nod" : "tilt", "pill": site.label, "pillDuration": 1800]
                    )
                }
            }

            if let appName = appAliases[target] ?? appAliases.first(where: { target.contains($0.key) })?.value {
                if deferSideEffects {
                    return VoiceCommandResult(
                        handled: true,
                        reply: "Membuka \(appName).",
                        agentAction: AgentActionRequest(type: "open_app", args: ["name": appName], reason: "Open \(appName)")
                    )
                }
                let ok = openApp(named: appName)
                return VoiceCommandResult(
                    handled: true,
                    reply: ok ? "Membuka \(appName)." : "Aplikasi \(appName) tidak ditemukan.",
                    visiCmd: ["feeling": ok ? "delighted" : "unsure", "hold": 2.5, "accent": ok ? "up-nod" : "tilt"]
                )
            }

            // Direct domain launcher ("buka hackernews.com", "open docs.swift.org")
            if !target.contains(" ") && target.range(of: #"^[a-z0-9.-]+\.(com|id|dev|io|ai|org|net|app|co|me|gg|tv)(/.*)?$"#, options: .regularExpression) != nil {
                let urlStr = target.hasPrefix("http") ? target : "https://\(target)"
                let ok = openURL(urlStr)
                return VoiceCommandResult(
                    handled: true,
                    reply: ok ? "Membuka \(target)." : "Gagal membuka \(target).",
                    visiCmd: ["feeling": ok ? "delighted" : "unsure", "hold": 2.2, "accent": ok ? "up-nod" : "tilt"]
                )
            }
        }

        // 2. Voice Persona Switcher (Rocky, JARVIS, TARS, Baymax, Coach, Visi)
        if lower.contains("suara ") || lower.contains("mode ") || lower.contains("persona ") || lower.contains("voice ") || lower.contains("jadi ") {
            let personaMatches: [(keys: [String], id: String, reply: String)] = [
                (["rocky", "eridian", "hail mary"], "rocky", "Oke Gung, suara Rocky aktif. Santai aja, kita ngobrol."),
                (["jarvis"], "jarvis", "Suara Jarvis aktif, Gung. Siap bantu."),
                (["tars"], "tars", "Suara Tars aktif, Gung."),
                (["baymax"], "baymax", "Halo Gung, suara Baymax aktif."),
                (["coach", "mentor", "chris"], "coach", "Mode Coach aktif, Gung."),
                (["warren", "buffett", "buffet"], "warren", "Mode Warren aktif, Gung."),
                (["visi", "default", "normal"], "visi", "Kembali ke suara Visi default.")
            ]
            for pm in personaMatches {
                if pm.keys.contains(where: { lower.contains($0) }) {
                    return VoiceCommandResult(
                        handled: true,
                        reply: pm.reply,
                        visiCmd: ["feeling": "delighted", "hold": 3.0, "accent": "up-nod", "pill": pm.id.capitalized, "pillDuration": 2600],
                        setPersonaId: pm.id
                    )
                }
            }
        }

        // 2b. GitHub Activity & Usage (renders rich inline GitHub Card right in Chat!)
        let isGitHubQuery =
            lower == "github" ||
            lower.contains("cek github") ||
            lower.contains("check github") ||
            lower.contains("my github") ||
            lower.contains("github status") ||
            lower.contains("status github") ||
            lower.contains("github saya") ||
            lower.contains("github aku") ||
            lower.contains("github ku") ||
            lower.contains("githubku") ||
            lower.contains("kontribusi github") ||
            lower.contains("github contribution") ||
            lower.contains("commit hari ini") ||
            lower.contains("latest commit") ||
            lower.contains("commit terakhir") ||
            lower.contains("streak github") ||
            lower.contains("aktivitas github") ||
            lower.contains("github activity")
        if isGitHubQuery {
            let cardReply = UsageAndSystemBridge.quickGitHubChatCard()
            return VoiceCommandResult(
                handled: true,
                reply: cardReply,
                visiCmd: ["feeling": "curious", "hold": 2.8, "accent": "soft-nod"]
            )
        }

        if lower.contains("cek usage") || lower.contains("check usage") || lower.contains("cek kuota") || lower.contains("sisa kuota") {
            return VoiceCommandResult(
                handled: true,
                reply: "Ini ringkasan usage AI kamu.",
                visiCmd: ["feeling": "curious", "hold": 2.5, "accent": "soft-nod"],
                openTab: "usage"
            )
        }

        // 3. Study Block Timer Controls (Pause / Resume / Finish / Cancel / Status)
        if lower.contains("pause timer") || lower.contains("jeda belajar") || lower.contains("jeda timer") || lower.contains("pause belajar") {
            return VoiceCommandResult(
                handled: true,
                reply: "Timer dijeda. Waktu jeda tidak masuk durasi fokus.",
                visiCmd: ["activity": "idle", "feeling": "calm", "hold": 2.2, "pill": "Timer dijeda", "pillDuration": 2500],
                studyAction: "pause"
            )
        }
        if lower.contains("lanjut belajar") || lower.contains("resume timer") || lower.contains("lanjutkan belajar") || lower.contains("resume belajar") {
            return VoiceCommandResult(
                handled: true,
                reply: "Blok belajar dilanjutkan.",
                visiCmd: ["activity": "working", "feeling": "calm", "pill": "Lanjut fokus", "pillDuration": 2500],
                studyAction: "resume"
            )
        }
        if lower.contains("batal belajar") || lower.contains("batalkan belajar") || lower.contains("cancel study") {
            return VoiceCommandResult(
                handled: true,
                reply: "Blok belajar dibatalkan.",
                visiCmd: ["activity": "idle", "feeling": "calm", "hold": 2.2, "pill": "Block dibatalkan", "pillDuration": 2500],
                studyAction: "cancel"
            )
        }
        if lower.contains("selesai belajar") || lower.contains("stop belajar") || lower.contains("akhiri belajar") || lower.contains("finish study") {
            return VoiceCommandResult(
                handled: true,
                reply: "Blok belajar dihentikan dan dicatat.",
                visiCmd: ["activity": "idle", "feeling": "delighted", "hold": 3.0, "accent": "up-nod"],
                studyAction: "finish"
            )
        }
        if lower.contains("cek belajar") || lower.contains("berapa lama belajar") || lower.contains("status belajar") || lower.contains("progres belajar") {
            return VoiceCommandResult(
                handled: true,
                reply: "",
                visiCmd: ["feeling": "curious", "hold": 2.5, "accent": "soft-nod"],
                studyAction: "status",
                openFocus: true
            )
        }

        // 4. Personalized Study Block Start: "mulai belajar [go/dsa/swift/ta/ios/deep] [N] menit"
        if lower.contains("mulai belajar") || lower.contains("start study") || lower.contains("mulai blok") ||
            (lower.hasPrefix("belajar ") && (lower.contains("menit") || extractFirstInt(in: lower) != nil)) {
            let parsed = parseStudyBlockRequest(lower)
            return VoiceCommandResult(
                handled: true,
                reply: "Blok \(parsed.track) \(parsed.minutes) menit dimulai. Break \(parsed.breakMin) menit setelahnya.",
                visiCmd: ["activity": "working", "feeling": "calm", "pill": "\(parsed.track) · \(parsed.minutes)m", "pillDuration": 3200],
                studyStart: (track: parsed.track, objective: "", minutes: parsed.minutes, breakMin: parsed.breakMin),
                openFocus: true
            )
        }

        // 5. Natural Voice/Chat Reminders (EN & ID):
        //    "remind me in 15 minutes to drink water", "remind me at 23:00 sleep",
        //    "ingatkan aku 10 menit lagi minum", "ingatkan jam 22:30 tidur"
        if lower.contains("remind me") || lower.hasPrefix("remind ") || lower.contains("reminder") ||
            lower.contains("alarm") || lower.hasPrefix("ingatkan") || lower.contains("ingatkan ") {
            if let parsed = parseAlarmRequest(rawText: rawText, lower: lower) {
                let replyText: String
                if let inMin = parsed.inMinutes {
                    replyText = "Siap Gung, aku ingatkan '\(parsed.label)' dalam \(inMin) menit lagi."
                } else {
                    replyText = String(format: "Siap Gung, aku ingatkan '%@' jam %02d:%02d.", parsed.label, parsed.hour, parsed.minute)
                }
                return VoiceCommandResult(
                    handled: true,
                    reply: replyText,
                    visiCmd: ["feeling": "delighted", "hold": 2.5, "accent": "soft-nod", "pill": "Reminder set", "pillDuration": 2800],
                    alarmAdd: parsed,
                    openFocus: false
                )
            }
        }

        // 6. Legacy Focus / Pomodoro timer: "mulai fokus" / "pomodoro" / "stop fokus"
        if lower.contains("stop fokus") || lower.contains("berhenti fokus") || lower.contains("stop focus") {
            return VoiceCommandResult(
                handled: true,
                reply: "Sesi fokus dihentikan.",
                visiCmd: ["activity": "idle", "feeling": "calm", "hold": 2.5],
                stopFocus: true
            )
        }
        if lower.contains("mulai fokus") || lower.contains("start focus") || lower.contains("pomodoro") {
            let mins = max(1, min(180, extractFirstInt(in: lower) ?? 25))
            let brk = mins >= 45 ? 10 : 5
            return VoiceCommandResult(
                handled: true,
                reply: "Fokus \(mins) menit dimulai. Semangat!",
                visiCmd: ["activity": "working", "feeling": "calm", "pill": "Focus · \(mins)m", "pillDuration": 3000],
                startFocusMinutes: mins,
                studyStart: (track: "Pomodoro", objective: "", minutes: mins, breakMin: brk),
                openFocus: true
            )
        }

        // 4. Visi character & form controls
        for fig in ["visitor", "keeper", "sprout", "sentinel", "lantern", "flame", "warden"] {
            if (lower.contains("ganti") || lower.contains("pakai") || lower.contains("ubah") || lower.contains("switch") || lower.contains("karakter")) && lower.contains(fig) {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Karakter diganti ke \(fig).",
                    visiCmd: ["saveAvatar": true, "figure": fig, "feeling": "delighted", "hold": 2.4, "accent": "up-nod"],
                    openTab: nil,
                    startFocusMinutes: nil,
                    stopFocus: false,
                    snooze: false
                )
            }
        }
        if lower.contains("jadi bola") || lower.contains("mode bola") || lower == "ball" {
            return VoiceCommandResult(
                handled: true,
                reply: "Menggulung jadi bola.",
                visiCmd: ["saveAvatar": true, "form": "ball"],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: false
            )
        }
        if lower.contains("kembali normal") || lower.contains("jadi figur") || lower.contains("keluar bola") {
            return VoiceCommandResult(
                handled: true,
                reply: "Kembali ke wujud figur.",
                visiCmd: ["saveAvatar": true, "form": "figure", "activity": "idle"],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: false
            )
        }

        // 5. Gaze & Movement voice controls
        if lower.contains("jangan lihat kursor") || lower.contains("fokus halaman") || lower.contains("mode page") {
            return VoiceCommandResult(
                handled: true,
                reply: "Oke, aku fokus ke halaman aktif saja.",
                visiCmd: ["gazeMode": "page", "feeling": "calm", "hold": 2.0],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: false
            )
        }
        if lower.contains("ikuti kursor") || lower.contains("lihat kursor") || lower.contains("follow cursor") {
            return VoiceCommandResult(
                handled: true,
                reply: "Oke, aku ikuti kursor kamu.",
                visiCmd: ["gazeMode": "mouse", "feeling": "curious", "hold": 2.0],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: false
            )
        }
        if lower.contains("tidur dulu") || lower.contains("sembunyi") || lower == "snooze" || lower == "hide" {
            return VoiceCommandResult(
                handled: true,
                reply: "Oke, aku istirahat dulu. Panggil lagi dengan Control Option V.",
                visiCmd: ["feeling": "calm"],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: true
            )
        }

        // 6. Quick macOS utility commands (Time, Battery, Volume)
        if lower.contains("jam berapa") || lower.contains("what time") {
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm"
            let nowStr = fmt.string(from: Date())
            return VoiceCommandResult(
                handled: true,
                reply: "Sekarang jam \(nowStr).",
                visiCmd: ["feeling": "warm", "hold": 2.5, "accent": "soft-nod"],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: false
            )
        }
        if lower.contains("cek baterai") || lower.contains("battery") || lower.contains("sisa baterai") {
            let info = readBatterySummary()
            return VoiceCommandResult(
                handled: true,
                reply: info,
                visiCmd: ["feeling": "warm", "hold": 2.5, "accent": "soft-nod"],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: false
            )
        }
        if lower.contains("volume naik") || lower.contains("besarkan suara") || lower.contains("volume up") {
            runOsascript("set volume output volume ((output volume of (get volume settings)) + 15)")
            return VoiceCommandResult(handled: true, reply: "Volume dinaikkan.", visiCmd: ["accent": "up-nod"], openTab: nil, startFocusMinutes: nil, stopFocus: false, snooze: false)
        }
        if lower.contains("volume turun") || lower.contains("kecilkan suara") || lower.contains("volume down") {
            runOsascript("set volume output volume ((output volume of (get volume settings)) - 15)")
            return VoiceCommandResult(handled: true, reply: "Volume diturunkan.", visiCmd: ["accent": "soft-nod"], openTab: nil, startFocusMinutes: nil, stopFocus: false, snooze: false)
        }
        if lower == "mute" || lower.contains("bisukan") {
            runOsascript("set volume with output muted")
            return VoiceCommandResult(handled: true, reply: "Suara Mac dibisukan.", visiCmd: ["feeling": "calm", "hold": 2.0], openTab: nil, startFocusMinutes: nil, stopFocus: false, snooze: false)
        }

        return nil
    }

    // Keeps local command replies clean, natural, and understated (no forced catchphrase spam!)
    static func stylizeReply(_ base: String, personaId: String, alreadyStyled: Bool = false) -> String {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !alreadyStyled else { return clean }
        let hour = Calendar.current.component(.hour, from: Date())
        let isLate = hour >= 23 || hour < 5
        if isLate && clean.lowercased().contains("jam ") {
            return "\(clean) Udah cukup larut nih, Gung."
        }
        return clean
    }

    private static func parseWhatsAppTargetAndMessage(_ rest: String) -> (contact: String, message: String)? {
        let trimmed = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Explicit colon delimiter: "Budi: Halo apa kabar"
        if let colon = trimmed.firstIndex(of: ":") {
            let contact = String(trimmed[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !contact.isEmpty {
                return (contact: contact, message: msg)
            }
        }

        // 2. Explicit comma delimiter: "Budi, aku otw"
        if let comma = trimmed.firstIndex(of: ",") {
            let contact = String(trimmed[..<comma]).trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = String(trimmed[trimmed.index(after: comma)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !contact.isEmpty {
                return (contact: contact, message: msg)
            }
        }

        // 3. Natural Indonesian bridge word: "Budi bilang aku telat" / "Budi pesan sudah sampai"
        if let rx = try? NSRegularExpression(pattern: #"^(.+?)\s+(?:bilang|pesan|isi|katakan|tanya)\s+(.+)$"#, options: [.caseInsensitive]),
           let m = rx.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let rC = Range(m.range(at: 1), in: trimmed),
           let rM = Range(m.range(at: 2), in: trimmed) {
            let contact = String(trimmed[rC]).trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = String(trimmed[rM]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !contact.isEmpty {
                return (contact: contact, message: msg)
            }
        }

        // 4. First token as contact, remainder as message: "budi halo apa kabar"
        let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return nil }
        let contact = String(first)
        let msg = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return (contact: contact, message: msg)
    }

    private static func extractFirstInt(in text: String) -> Int? {
        guard let match = text.range(of: "\\d+", options: .regularExpression) else { return nil }
        return Int(text[match])
    }

    private static func matchesWord(_ word: String, in text: String) -> Bool {
        text.range(of: "\\b\(word)\\b", options: .regularExpression) != nil
    }

    private static func parseStudyBlockRequest(_ lower: String) -> (track: String, minutes: Int, breakMin: Int) {
        var track = "Deep Work"
        var defaultMin = 50

        if matchesWord("go", in: lower) || lower.contains("golang") || lower.contains("backend") || lower.contains("hyperdispatch") {
            track = "Go Backend"
            defaultMin = 60
        } else if matchesWord("dsa", in: lower) || lower.contains("algo") || lower.contains("leetcode") || lower.contains("blank") {
            track = "DSA"
            defaultMin = 50
        } else if matchesWord("ta", in: lower) || lower.contains("tugas akhir") || lower.contains("kiosk") || lower.contains("skripsi") {
            track = "TA KIOSK"
            defaultMin = 50
        } else if lower.contains("swift") || matchesWord("ios", in: lower) || lower.contains("macos") {
            track = "Swift / iOS"
            defaultMin = 50
        } else if lower.contains("deep") {
            track = "Deep Work"
            defaultMin = 50
        }

        let mins = max(5, min(180, extractFirstInt(in: lower) ?? defaultMin))
        return (track: track, minutes: mins, breakMin: 10)
    }

    private static func parseAlarmRequest(rawText: String, lower: String) -> (label: String, hour: Int, minute: Int, inMinutes: Int?)? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullNSRange = NSRange(trimmed.startIndex..., in: trimmed)

        // Case A1: Relative hours: "remind me in 2 hours ...", "ingatkan 1 jam lagi ..."
        if let hrRegex = try? NSRegularExpression(pattern: "(\\d+)\\s*(?:hours?|hrs?|jam)\\b(?!\\s*\\d)", options: .caseInsensitive),
           let match = hrRegex.firstMatch(in: trimmed, range: fullNSRange),
           let numRange = Range(match.range(at: 1), in: trimmed),
           let hrsRaw = Int(trimmed[numRange]), hrsRaw > 0, hrsRaw <= 12,
           !(lower.contains("jam \(hrsRaw):") || lower.contains("jam \(hrsRaw).") || lower.contains("pukul \(hrsRaw)")) {
            let mins = hrsRaw * 60
            let targetDate = Date().addingTimeInterval(Double(mins * 60))
            let comps = Calendar.current.dateComponents([.hour, .minute], from: targetDate)
            var cleaned = trimmed
            if let fullRange = Range(match.range(at: 0), in: cleaned) { cleaned.removeSubrange(fullRange) }
            let label = cleanAlarmLabel(cleaned, fallback: "Reminder \(hrsRaw)h")
            return (label: label, hour: comps.hour ?? 0, minute: comps.minute ?? 0, inMinutes: mins)
        }

        // Case A2: Relative minutes: "remind me in 15 minutes ...", "ingatkan 10 menit ..."
        if let relRegex = try? NSRegularExpression(pattern: "(\\d+)\\s*(?:minutes?|mins?|menit|mnt)\\b", options: .caseInsensitive),
           let match = relRegex.firstMatch(in: trimmed, range: fullNSRange),
           let numRange = Range(match.range(at: 1), in: trimmed),
           let minsRaw = Int(trimmed[numRange]), minsRaw > 0 {
            let mins = max(1, min(720, minsRaw))
            let targetDate = Date().addingTimeInterval(Double(mins * 60))
            let comps = Calendar.current.dateComponents([.hour, .minute], from: targetDate)
            let h = comps.hour ?? 0
            let m = comps.minute ?? 0

            var cleaned = trimmed
            if let fullRange = Range(match.range(at: 0), in: cleaned) {
                cleaned.removeSubrange(fullRange)
            }
            let label = cleanAlarmLabel(cleaned, fallback: "Reminder \(mins)m")
            return (label: label, hour: h, minute: m, inMinutes: mins)
        }

        // Case B: Clock time HH:MM or HH.MM: "remind me at 23:00 ...", "ingatkan jam 22.30 ..."
        if let hmRegex = try? NSRegularExpression(pattern: "\\b(\\d{1,2})[:.](\\d{2})\\b"),
           let match = hmRegex.firstMatch(in: trimmed, range: fullNSRange),
           let hRange = Range(match.range(at: 1), in: trimmed),
           let mRange = Range(match.range(at: 2), in: trimmed),
           let h = Int(trimmed[hRange]),
           let m = Int(trimmed[mRange]),
           (0...23).contains(h), (0...59).contains(m) {
            var cleaned = trimmed
            if let fullRange = Range(match.range(at: 0), in: cleaned) {
                cleaned.removeSubrange(fullRange)
            }
            let fallback = String(format: "Reminder %02d:%02d", h, m)
            let label = cleanAlarmLabel(cleaned, fallback: fallback)
            return (label: label, hour: h, minute: m, inMinutes: nil)
        }

        // Case C: Clock hour only: "remind me at 23 ...", "ingatkan jam 23 ..."
        if let hRegex = try? NSRegularExpression(pattern: "\\b(?:jam|pukul|at)\\s+(\\d{1,2})\\b", options: .caseInsensitive),
           let match = hRegex.firstMatch(in: trimmed, range: fullNSRange),
           let hRange = Range(match.range(at: 1), in: trimmed),
           let h = Int(trimmed[hRange]),
           (0...23).contains(h) {
            var cleaned = trimmed
            if let fullRange = Range(match.range(at: 0), in: cleaned) {
                cleaned.removeSubrange(fullRange)
            }
            let fallback = String(format: "Reminder %02d:00", h)
            let label = cleanAlarmLabel(cleaned, fallback: fallback)
            return (label: label, hour: h, minute: 0, inMinutes: nil)
        }

        return nil
    }

    private static func cleanAlarmLabel(_ raw: String, fallback: String) -> String {
        var s = raw
        let stripPatterns = [
            "(?i)\\b(pasang|set|buat|tambah)\\s+(alarm|reminder)\\b",
            "(?i)\\bremind\\s+me\\b",
            "(?i)\\b(remind|reminder|alarm|ingatkan)\\b",
            "(?i)\\b(aku|saya|gue|untuk|buat|pada|jam|pukul|dalam|lagi|nanti|in|at|to|that|about)\\b"
        ]
        for pat in stripPatterns {
            s = s.replacingOccurrences(of: pat, with: " ", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,:-;")))
        guard !s.isEmpty else { return fallback }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    private static func openProjectFolder(at path: String) -> (ok: Bool, via: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            return (false, "")
        }
        if openTarget(path, withApp: "Cursor") { return (true, "Cursor") }
        if openTarget(path, withApp: "Visual Studio Code") { return (true, "VS Code") }
        if openTarget(path, withApp: nil) { return (true, "Finder") }
        return (false, "")
    }

    private static func openTarget(_ path: String, withApp app: String?) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let app = app {
            proc.arguments = ["-a", app, path]
        } else {
            proc.arguments = [path]
        }
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func openURL(_ urlStr: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = [urlStr]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func openApp(named name: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", name]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func runOsascript(_ script: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
    }

    private static func readBatterySummary() -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["-g", "batt"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if let pctRange = text.range(of: "\\d+%", options: .regularExpression) {
                let pct = String(text[pctRange])
                let charging = text.lowercased().contains("charging") && !text.lowercased().contains("discharging")
                return charging ? "Baterai Mac di \(pct), sedang mengisi daya." : "Baterai Mac sekarang \(pct)."
            }
        } catch {}
        return "Baterai Mac tidak terbaca."
    }
}
