import ApplicationServices
import Carbon
import Cocoa
import Foundation
import ScreenCaptureKit
import Vision

// Owner-Only macOS Personal Agent Control Engine (0 background daemons, <40ms native execution).
// Patterns inspired by open-source Rectangle / Loop / AXorcist (AXUIElement + Chromium AXEnhancedUserInterface guard)
// and frouaix/MCPAppleScript (strict typed allowlist + Owner Confirmation Gate — zero raw shell execution).

struct AgentPolicy {
    // 3-Tier AI Harness Permission Mode:
    //   "restricted" -> Read-Only (chat & context only; only pet_move allowed)
    //   "ask"        -> Plan First (safe read/media auto-run; calendar writes, shell, MCP & delegation show a Plan Approval Card first!)
    //   "full"       -> Full Access (no restrictions when Gung commands it — executes immediately!)
    var permissionMode: String = "full"
    var masterEnabled: Bool = true
    var allowAppsAndWindows: Bool = true
    var allowBrowserAndMedia: Bool = true
    var allowAntigravityMcp: Bool = true
    var allowExternalAiDelegation: Bool = true
    var requireConfirmRisky: Bool = true
    var notionMemoryUrl: String = ""
    var notionApiKey: String = ""
    var notionDefaultPageId: String = ""
    var notionPreferMcp: Bool = false
    var whatsappContacts: [String: String] = [:]
}

struct AgentActionRequest {
    // Typed allowlist:
    //   open_app | move_window | youtube_search | open_url | browser_control | safari_control | media_control
    //   move_tab | switch_tab | open_workflow | delegate_ai | web_search | pet_move | antigravity_mcp
    //   notion_write | whatsapp_send | whatsapp_open | calendar_list | calendar_create | calendar_delete
    let type: String
    let args: [String: String]
    let reason: String
}

struct AgentActionOutcome {
    let ok: Bool
    let message: String
    let pendingId: String?
    let pendingTitle: String?
    let pendingDetail: String?
    let permission: String? // "accessibility" | "automation" | "policy"
    let petMoveSpot: String?
    let petMoveStyle: String?
}

final class AgentControlEngine {
    private struct PendingItem {
        let id: String
        let title: String
        let detail: String
        let request: AgentActionRequest
        let createdAt: Date
    }

    var policy = AgentPolicy()
    var onPetMove: ((_ spot: String, _ style: String?) -> Void)?
    var onPendingApproval: ((_ id: String, _ title: String, _ detail: String, _ actionType: String) -> Void)?

    private let lock = NSLock()
    private var pending: [String: PendingItem] = [:]

    private static let shellLock = NSLock()
    private static var activeShellProcs: [UUID: Process] = [:]

    /// Immediately terminates any running background shell command spawned by Visi.
    static func cancelAllRunningActions() {
        shellLock.lock()
        let procs = Array(activeShellProcs.values)
        activeShellProcs.removeAll()
        shellLock.unlock()
        for p in procs where p.isRunning {
            p.terminate()
        }
    }

    private static let extAppLock = NSLock()
    private static var lastExternalApp: NSRunningApplication?

    static func recordLastExternalApp(_ app: NSRunningApplication) {
        extAppLock.lock()
        lastExternalApp = app
        extAppLock.unlock()
    }

    static func getLastExternalApp() -> NSRunningApplication? {
        extAppLock.lock()
        let app = lastExternalApp
        extAppLock.unlock()
        if let app = app, !app.isTerminated { return app }
        return nil
    }

    private static let appAliases: [String: String] = [
        "chrome": "Google Chrome",
        "google chrome": "Google Chrome",
        "safari": "Safari",
        "brave": "Brave Browser",
        "arc": "Arc",
        "firefox": "Firefox",
        "xcode": "Xcode",
        "cursor": "Cursor",
        "vscode": "Visual Studio Code",
        "vs code": "Visual Studio Code",
        "code": "Visual Studio Code",
        "antigravity": "Antigravity",
        "gemini": "Gemini",
        "terminal": "Terminal",
        "finder": "Finder",
        "spotify": "Spotify",
        "music": "Music",
        "apple music": "Music",
        "notion": "Notion",
        "obsidian": "Obsidian",
        "discord": "Discord",
        "slack": "Slack",
        "raycast": "Raycast",
        "notes": "Notes",
        "catatan": "Notes",
        "calendar": "Calendar",
        "kalender": "Calendar",
        "messages": "Messages",
        "whatsapp": "WhatsApp",
        "telegram": "Telegram",
        "figma": "Figma",
        "settings": "System Settings",
        "system settings": "System Settings",
        "calculator": "Calculator",
        "kalkulator": "Calculator",
        "preview": "Preview"
    ]

    private static let blockedDomains = [
        "bank", "bca.co.id", "mandiri", "bri.co.id", "bni.co.id", "paypal", "stripe", "keychain", "1password"
    ]

    func updatePolicy(_ dict: [String: Any]) {
        lock.lock()
        defer { lock.unlock() }
        if let mode = dict["permissionMode"] as? String, ["restricted", "ask", "full"].contains(mode) {
            policy.permissionMode = mode
        }
        if let v = dict["masterEnabled"] as? Bool { policy.masterEnabled = v }
        if let v = dict["allowAppsAndWindows"] as? Bool { policy.allowAppsAndWindows = v }
        if let v = dict["allowBrowserAndMedia"] as? Bool { policy.allowBrowserAndMedia = v }
        if let v = dict["allowAntigravityMcp"] as? Bool { policy.allowAntigravityMcp = v }
        if let v = dict["allowExternalAiDelegation"] as? Bool { policy.allowExternalAiDelegation = v }
        if let v = dict["requireConfirmRisky"] as? Bool { policy.requireConfirmRisky = v }
        if let u = dict["notionMemoryUrl"] as? String {
            policy.notionMemoryUrl = u.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let k = dict["notionApiKey"] as? String {
            policy.notionApiKey = k.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let pid = dict["notionDefaultPageId"] as? String {
            policy.notionDefaultPageId = pid.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let v = dict["notionPreferMcp"] as? Bool {
            policy.notionPreferMcp = v
        }
        if let rawContacts = dict["whatsappContacts"] as? [String: String] {
            var cleaned: [String: String] = [:]
            for (k, v) in rawContacts {
                let alias = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let phone = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !alias.isEmpty && !phone.isEmpty {
                    cleaned[alias] = phone
                }
            }
            policy.whatsappContacts = cleaned
        } else if let rawAnyContacts = dict["whatsappContacts"] as? [String: Any] {
            var cleaned: [String: String] = [:]
            for (k, v) in rawAnyContacts {
                let alias = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let phone = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !alias.isEmpty && !phone.isEmpty {
                    cleaned[alias] = phone
                }
            }
            policy.whatsappContacts = cleaned
        }
    }

    func policyDict() -> [String: Any] {
        lock.lock()
        let p = policy
        lock.unlock()
        return [
            "permissionMode": p.permissionMode,
            "masterEnabled": p.masterEnabled,
            "allowAppsAndWindows": p.allowAppsAndWindows,
            "allowBrowserAndMedia": p.allowBrowserAndMedia,
            "allowAntigravityMcp": p.allowAntigravityMcp,
            "allowExternalAiDelegation": p.allowExternalAiDelegation,
            "requireConfirmRisky": p.requireConfirmRisky,
            "notionMemoryUrl": p.notionMemoryUrl,
            "notionApiKey": p.notionApiKey,
            "notionDefaultPageId": p.notionDefaultPageId,
            "notionPreferMcp": p.notionPreferMcp,
            "whatsappContacts": p.whatsappContacts,
            "accessibilityGranted": AXIsProcessTrusted()
        ]
    }

    // Main entrypoint for both 0ms fast-path & LLM-proposed typed actions
    func handle(_ req: AgentActionRequest, bypassConfirm: Bool = false, completion: @escaping (AgentActionOutcome) -> Void) {
        lock.lock()
        let p = policy
        lock.unlock()

        // Pet self-movement is always safe inside VisiPet itself
        if req.type == "pet_move" {
            let spot = req.args["spot"] ?? req.args["target"] ?? "right"
            let style = req.args["style"]
            DispatchQueue.main.async { [weak self] in
                self?.onPetMove?(spot, style)
            }
            completion(AgentActionOutcome(
                ok: true,
                message: style == "teleport" ? "Teleport ke \(spot)!" : "Pindah ke \(spot).",
                pendingId: nil,
                pendingTitle: nil,
                pendingDetail: nil,
                permission: nil,
                petMoveSpot: spot,
                petMoveStyle: style
            ))
            return
        }

        // Strict 3-Tier AI Harness Gate (Restricted / Ask First / Full Access)
        guard p.masterEnabled && p.permissionMode != "restricted" else {
            completion(AgentActionOutcome(
                ok: false,
                message: p.permissionMode == "restricted"
                    ? "Harness Mode sedang Restricted (Read-Only). Ubah ke Ask First atau Full Access untuk menjalankan aksi ini, Gung."
                    : "Agent Control sedang OFF. Nyalakan di Settings → Agent jika ingin aku menjalankan aksi ini, Gung.",
                pendingId: nil,
                pendingTitle: nil,
                pendingDetail: nil,
                permission: "policy",
                petMoveSpot: nil,
                petMoveStyle: nil
            ))
            return
        }

        let isFullAccess = (p.permissionMode == "full")

        // Category permission checks (Full Access unlocks ALL capabilities cleanly whenever Gung commands it!)
        switch req.type {
        case "daily_brief", "gpt_ask", "gpt_duet", "chatgpt_handoff", "mac_perf":
            break // Safe read-only brief & sandboxed GPT partner consultation / handoff
        case "open_app", "move_window", "open_workflow", "type_text", "press_key", "calendar_list", "calendar_create", "calendar_delete", "run_command", "run_applescript", "whatsapp_send", "whatsapp_open", "workspace_scene", "compound_actions":
            guard isFullAccess || p.allowAppsAndWindows else {
                completion(AgentActionOutcome(
                    ok: false,
                    message: "Izin App & Window Control sedang OFF di Agent Settings.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: "policy", petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }
        case "youtube_search", "open_url", "browser_control", "safari_control", "media_control", "move_tab", "switch_tab", "web_search":
            guard isFullAccess || p.allowBrowserAndMedia else {
                completion(AgentActionOutcome(
                    ok: false,
                    message: "Izin Browser & Media Control sedang OFF di Agent Settings.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: "policy", petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }
        case "notion_write", "clipboard_to_notion":
            guard isFullAccess || p.allowAntigravityMcp || p.allowAppsAndWindows else {
                completion(AgentActionOutcome(
                    ok: false,
                    message: "Izin Connectors / Notion sedang OFF di Agent Settings.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: "policy", petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }
        case "antigravity_mcp":
            guard isFullAccess || p.allowAntigravityMcp else {
                completion(AgentActionOutcome(
                    ok: false,
                    message: "Antigravity MCP Bridge sedang OFF. Aktifkan di Settings → Agent atau pakai Full Access, Gung.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: "policy", petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }
        case "delegate_ai":
            guard isFullAccess || p.allowExternalAiDelegation else {
                completion(AgentActionOutcome(
                    ok: false,
                    message: "Delegasi ke Gemini / ChatGPT sedang OFF di Agent Settings.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: "policy", petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }
        default:
            completion(AgentActionOutcome(
                ok: false,
                message: "Aksi '\(req.type)' tidak dikenal.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: "policy", petMoveSpot: nil, petMoveStyle: nil
            ))
            return
        }

        // Plan First vs Full Access Gate:
        // - In "full" (Full Access) -> execute EVERYTHING immediately when Gung commands it!
        // - In "ask" (Plan First)   -> present a crisp Plan Approval Card for calendar edits, shell/script runs, MCP, external AI, or closing tabs!
        let needsPlanApproval =
            (req.type == "antigravity_mcp") ||
            (req.type == "delegate_ai") ||
            (req.type == "run_command") ||
            (req.type == "run_applescript") ||
            (req.type == "calendar_create") ||
            (req.type == "calendar_delete") ||
            (req.type == "browser_control" && req.args["action"] == "close_tab")

        if needsPlanApproval && !isFullAccess && p.requireConfirmRisky && !bypassConfirm {
            let id = "act-\(UUID().uuidString.prefix(8))"
            let title: String
            let detail: String
            switch req.type {
            case "antigravity_mcp":
                title = "Run Antigravity MCP"
                detail = req.args["task"] ?? req.reason
            case "delegate_ai":
                let target = (req.args["target"] ?? "antigravity").uppercased()
                title = "Delegate to \(target)"
                detail = req.args["task"] ?? req.reason
            case "calendar_create":
                let evTitle = req.args["title"] ?? "Event"
                let start = req.args["start"] ?? ""
                title = "Add Calendar Event"
                detail = "\(evTitle) · \(start)"
            case "calendar_delete":
                title = "Delete Calendar Event"
                detail = req.args["query"] ?? req.reason
            case "run_command":
                title = "Run Terminal Command"
                detail = req.args["command"] ?? req.reason
            case "run_applescript":
                title = "Run macOS Automation"
                detail = req.reason.isEmpty ? String((req.args["script"] ?? "").prefix(140)) : req.reason
            default:
                title = "Close Active Browser Tab"
                detail = req.reason.isEmpty ? "Tutup tab browser aktif sekarang?" : req.reason
            }
            let item = PendingItem(id: id, title: title, detail: detail, request: req, createdAt: Date())
            lock.lock()
            sweepExpiredLocked()
            pending[id] = item
            lock.unlock()

            DispatchQueue.main.async { [weak self] in
                self?.onPendingApproval?(id, title, detail, req.type)
            }
            completion(AgentActionOutcome(
                ok: true,
                message: "Rencana siap, Gung (\(title)). Klik Approve untuk langsung jalankan.",
                pendingId: id,
                pendingTitle: title,
                pendingDetail: detail,
                permission: nil,
                petMoveSpot: nil,
                petMoveStyle: nil
            ))
            return
        }

        executeVerified(req, completion: completion)
    }

    func approve(id: String, completion: @escaping (AgentActionOutcome) -> Void) {
        lock.lock()
        sweepExpiredLocked()
        let item = pending.removeValue(forKey: id)
        lock.unlock()
        guard let item = item else {
            completion(AgentActionOutcome(
                ok: false,
                message: "Permintaan aksi sudah kedaluwarsa atau dibatalkan.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))
            return
        }
        executeVerified(item.request, completion: completion)
    }

    func reject(id: String) {
        lock.lock()
        pending.removeValue(forKey: id)
        lock.unlock()
    }

    private func sweepExpiredLocked() {
        let cutoff = Date().addingTimeInterval(-90)
        pending = pending.filter { $0.value.createdAt >= cutoff }
    }

    private func executeVerified(_ req: AgentActionRequest, completion: @escaping (AgentActionOutcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            switch req.type {
            case "open_app":
                let name = (req.args["name"] ?? req.args["app"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.openApp(name)
                completion(res)

            case "move_window":
                let preset = (req.args["preset"] ?? req.args["position"] ?? "right").lowercased()
                let appName = req.args["app"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.moveAndTileWindow(appName: appName, preset: preset)
                completion(res)

            case "workspace_scene":
                let scene = (req.args["scene"] ?? "tidy").lowercased()
                let res = Self.runWorkspaceScene(scene: scene)
                completion(res)

            case "compound_actions":
                let stepsJson = req.args["steps"] ?? "[]"
                Self.runCompoundActions(stepsJson: stepsJson, completion: completion)

            case "youtube_search":
                let query = (req.args["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.openYouTube(query: query)
                completion(res)

            case "open_url":
                let url = (req.args["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.openSafeUrl(url)
                completion(res)

            case "browser_control", "safari_control":
                let act = (req.args["action"] ?? "get_tab").lowercased()
                let browserArg = req.type == "safari_control" ? (req.args["browser"] ?? "Safari") : req.args["browser"]
                let queryArg = req.args["query"] ?? req.args["url"]
                if act == "clip_to_notion" {
                    self.lock.lock()
                    let p = self.policy
                    self.lock.unlock()
                    Self.clipBrowserTabToNotion(browserHint: browserArg, policy: p, completion: completion)
                } else {
                    let res = Self.controlBrowser(action: act, browserHint: browserArg, query: queryArg)
                    completion(res)
                }

            case "notion_write":
                let content = (req.args["content"] ?? req.args["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let title = (req.args["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let url = (req.args["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let mode = (req.args["mode"] ?? "append").lowercased()
                self.lock.lock()
                let p = self.policy
                self.lock.unlock()
                Self.writeToNotion(title: title, content: content, url: url, mode: mode, policy: p, completion: completion)

            case "clipboard_to_notion":
                self.lock.lock()
                let p = self.policy
                self.lock.unlock()
                let clip = LiveContextEngine.shared.safeClipboardText(maxLength: 3500)
                guard !clip.full.isEmpty else {
                    completion(AgentActionOutcome(
                        ok: false,
                        message: "Clipboard kosong (atau sedang menyalin password tersembunyi). Copy teks/link dulu ya, Gung.",
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                    return
                }
                let customTitle = (req.args["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let isUrl = (clip.kind == "url")
                let noteTitle = !customTitle.isEmpty ? customTitle : (isUrl ? "Saved Link" : "Clipboard Capture")
                let noteContent = isUrl ? "Saved from clipboard" : clip.full
                let noteUrl = isUrl ? clip.full : ""
                Self.writeToNotion(title: noteTitle, content: noteContent, url: noteUrl, mode: "append", policy: p, completion: completion)

            case "daily_brief":
                Self.buildDailyBrief(completion: completion)

            case "mac_perf":
                SystemMetricsBridge.collectMetrics(
                    agyPid: CliBridge.antigravityWorkerPid(),
                    ttsPid: nil,
                    mlxPid: CliBridge.mlxWorkerPid()
                ) { snap in
                    let appRam = (snap["appRamMB"] as? Int) ?? 0
                    let appCpu = (snap["appCpuPct"] as? Double) ?? 0
                    let usedGB = (snap["macUsedGB"] as? Double) ?? 0
                    let totalGB = (snap["macTotalGB"] as? Double) ?? 0
                    let memPct = (snap["macMemPct"] as? Int) ?? 0
                    let agyOn = (snap["agyRunning"] as? Bool) == true
                    let agyRam = (snap["agyRamMB"] as? Int) ?? 0
                    let mlxOn = (snap["mlxRunning"] as? Bool) == true
                    let mlxRam = (snap["mlxRamMB"] as? Int) ?? 0
                    let ollamaOn = (snap["ollamaRunning"] as? Bool) == true
                    let ollamaRam = (snap["ollamaRamMB"] as? Int) ?? 0
                    let workers = [
                        agyOn ? "Agy \(agyRam)MB" : "Agy Off",
                        mlxOn ? "MLX \(mlxRam)MB" : "MLX 0MB",
                        ollamaOn ? "Ollama \(ollamaRam)MB" : "Ollama Off"
                    ].joined(separator: " · ")
                    let msg = """
                    **Mac Performance**
                    - **Unified Memory:** \(String(format: "%.1f", usedGB)) / \(String(format: "%.0f", totalGB)) GB (\(memPct)%)
                    - **VisiPet App:** \(appRam) MB RAM · \(String(format: "%.1f", appCpu))% CPU
                    - **AI Workers:** \(workers)
                    """
                    completion(AgentActionOutcome(
                        ok: true,
                        message: msg,
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                }

            case "gpt_ask":
                let task = (req.args["task"] ?? req.args["query"] ?? req.reason).trimmingCharacters(in: .whitespacesAndNewlines)
                let label = (req.args["partner"] ?? "GPT Partner").trimmingCharacters(in: .whitespacesAndNewlines)
                Self.askGptPartner(task: task, partnerLabel: label.isEmpty ? "GPT Partner" : label, completion: completion)

            case "gpt_duet":
                let topic = (req.args["task"] ?? req.args["topic"] ?? req.reason).trimmingCharacters(in: .whitespacesAndNewlines)
                Self.runVisiGptDuet(topic: topic, completion: completion)

            case "chatgpt_handoff":
                let task = (req.args["task"] ?? req.args["query"] ?? req.reason).trimmingCharacters(in: .whitespacesAndNewlines)
                let label = (req.args["partner"] ?? "ChatGPT / Dots").trimmingCharacters(in: .whitespacesAndNewlines)
                Self.handoffToChatGPT(task: task, targetLabel: label, completion: completion)

            case "whatsapp_send", "whatsapp_open":
                let contact = (req.args["contact"] ?? req.args["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let phone = (req.args["phone"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let message = req.type == "whatsapp_open"
                    ? ""
                    : (req.args["message"] ?? req.args["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                self.lock.lock()
                let p = self.policy
                self.lock.unlock()
                let res = Self.handleWhatsApp(contact: contact, phone: phone, message: message, policy: p)
                completion(res)

            case "move_tab":
                let dir = (req.args["direction"] ?? req.args["target"] ?? "new_window").lowercased()
                let res = Self.moveBrowserTab(direction: dir)
                completion(res)

            case "switch_tab":
                let query = (req.args["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.switchBrowserTab(query: query)
                completion(res)

            case "open_workflow":
                let target = (req.args["target"] ?? "notion").lowercased()
                let customUrl = req.args["url"] ?? ""
                self.lock.lock()
                let memUrl = self.policy.notionMemoryUrl
                self.lock.unlock()
                let res = Self.openWorkflow(target: target, customUrl: customUrl, notionMemoryUrl: memUrl)
                completion(res)

            case "delegate_ai":
                let target = (req.args["target"] ?? "antigravity").lowercased()
                let task = (req.args["task"] ?? req.reason).trimmingCharacters(in: .whitespacesAndNewlines)
                Self.delegateToExternalAi(target: target, task: task, completion: completion)

            case "web_search":
                let query = (req.args["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                Self.quickWebSearch(query: query, completion: completion)

            case "media_control":
                let act = (req.args["action"] ?? "play_pause").lowercased()
                let app = req.args["app"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let query = req.args["query"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.controlMedia(action: act, preferredApp: app, query: query)
                completion(res)

            case "type_text":
                let text = req.args["text"] ?? ""
                let app = req.args["app"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let submit = (req.args["submit"] ?? "false").lowercased() == "true"
                let res = Self.typeText(text, targetAppName: app, submit: submit)
                completion(res)

            case "press_key":
                let key = (req.args["key"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let mods = (req.args["modifiers"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let app = req.args["app"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.pressKey(key, modifiers: mods, targetAppName: app)
                completion(res)

            case "calendar_list":
                let days = Int(req.args["days"] ?? "3") ?? 3
                CalendarEngine.shared.listUpcomingEvents(daysAhead: days, maxCount: 18, requestPermission: true) { ok, events, permNeeded, err in
                    if permNeeded {
                        completion(AgentActionOutcome(
                            ok: false,
                            message: err ?? "Butuh izin Calendar untuk membaca jadwalmu, Gung.",
                            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                            permission: "calendar", petMoveSpot: nil, petMoveStyle: nil
                        ))
                        return
                    }
                    guard ok else {
                        completion(AgentActionOutcome(ok: false, message: err ?? "Gagal membaca kalender.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
                        return
                    }
                    if events.isEmpty {
                        completion(AgentActionOutcome(ok: true, message: "Kalender \(days) hari ke depan masih kosong, Gung. Mau aku bantu buatkan jadwal fokus?", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
                        return
                    }
                    let lines = events.prefix(10).map { ev -> String in
                        let day = (ev["dayLabel"] as? String) ?? ""
                        let tr = (ev["timeRange"] as? String) ?? ""
                        let title = (ev["title"] as? String) ?? ""
                        let cal = (ev["calendar"] as? String) ?? ""
                        let loc = ((ev["location"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let locPart = loc.isEmpty ? "" : " · \(loc)"
                        return "- **\(day) \(tr)** — \(title) *(\(cal))*\(locPart)"
                    }
                    completion(AgentActionOutcome(
                        ok: true,
                        message: "Jadwal kamu (\(days) hari ke depan), Gung:\n" + lines.joined(separator: "\n"),
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                }

            case "calendar_create":
                let title = (req.args["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let start = (req.args["start"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let end = req.args["end"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let dur = Int(req.args["duration_min"] ?? req.args["duration"] ?? "60") ?? 60
                let cal = req.args["calendar"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let loc = req.args["location"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                let notes = req.args["notes"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                CalendarEngine.shared.createEvent(title: title, startStr: start, endStr: end, durationMin: dur, calendarName: cal, location: loc, notes: notes) { ok, msg, permNeeded in
                    completion(AgentActionOutcome(
                        ok: ok,
                        message: msg,
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: permNeeded ? "calendar" : nil,
                        petMoveSpot: nil, petMoveStyle: nil
                    ))
                }

            case "calendar_delete":
                let query = (req.args["query"] ?? req.args["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                CalendarEngine.shared.deleteEvent(query: query) { ok, msg, permNeeded in
                    completion(AgentActionOutcome(
                        ok: ok,
                        message: msg,
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: permNeeded ? "calendar" : nil,
                        petMoveSpot: nil, petMoveStyle: nil
                    ))
                }

            case "run_command":
                let cmd = (req.args["command"] ?? req.args["cmd"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.runShellCommand(cmd)
                completion(res)

            case "run_applescript":
                let src = (req.args["script"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let res = Self.runCustomAppleScript(src)
                completion(res)

            case "antigravity_mcp":
                let task = (req.args["task"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let model = req.args["model"]
                if let srv = req.args["server"], !srv.isEmpty, let tool = req.args["tool"], !tool.isEmpty {
                    var toolArgs: [String: Any] = [:]
                    if let rawJson = req.args["arguments"],
                       let d = rawJson.data(using: .utf8),
                       let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        toolArgs = parsed
                    }
                    McpHub.callTool(serverName: srv, toolName: tool, arguments: toolArgs) { ok, out in
                        completion(AgentActionOutcome(
                            ok: ok,
                            message: out,
                            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                            permission: nil, petMoveSpot: nil, petMoveStyle: nil
                        ))
                    }
                    return
                }
                CliBridge.runAntigravityAgentTask(task: task, model: model, fullAccess: self.policy.permissionMode == "full") { ok, out, err in
                    let cleanedOut = Self.stripPluginMarkup(out)
                    if ok && Self.looksLikePluginSignInPrompt(out) {
                        completion(AgentActionOutcome(
                            ok: false,
                            message: "Plugin di `agy` CLI butuh sign-in 1× dulu, Gung (login di Antigravity App terpisah dari `agy` CLI). Buka **Studio → Connectors → Notion → Sign in CLI**, lalu ketik `/plugin` untuk login.",
                            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                            permission: nil, petMoveSpot: nil, petMoveStyle: nil
                        ))
                        return
                    }
                    completion(AgentActionOutcome(
                        ok: ok,
                        message: ok ? (cleanedOut.isEmpty ? "Tugas Antigravity MCP selesai, Gung." : String(cleanedOut.prefix(1600))) : (err ?? "Antigravity MCP gagal."),
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                }

            default:
                completion(AgentActionOutcome(
                    ok: false, message: "Aksi tidak dikenal.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            }
        }
    }

    // MARK: - 1B. Workspace Scenes & Zero-LLM Compound Action Runner (<40ms)
    private static func runWorkspaceScene(scene: String) -> AgentActionOutcome {
        let browser = LiveContextEngine.shared.preferredBrowserName()
        switch scene {
        case "coding":
            let ide = NSWorkspace.shared.runningApplications.first(where: {
                let n = ($0.localizedName ?? "").lowercased()
                return n == "cursor" || n == "xcode" || n.contains("visual studio code") || n == "zed"
            })?.localizedName ?? "Cursor"
            _ = moveAndTileWindow(appName: ide, preset: "left")
            _ = moveAndTileWindow(appName: browser, preset: "right")
            return AgentActionOutcome(
                ok: true,
                message: "**Mode Coding aktif** — \(ide) di kiri, \(browser) di kanan.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )

        case "study":
            _ = moveAndTileWindow(appName: "Notion", preset: "left")
            _ = moveAndTileWindow(appName: browser, preset: "right")
            return AgentActionOutcome(
                ok: true,
                message: "**Mode Belajar aktif** — Notion di kiri, \(browser) di kanan.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )

        case "chill":
            _ = moveAndTileWindow(appName: "Spotify", preset: "main-display")
            _ = controlMedia(action: "play", preferredApp: "Spotify", query: nil)
            return AgentActionOutcome(
                ok: true,
                message: "**Mode Santai aktif** — Spotify dibawa ke layar utama & musik diputar.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )

        case "tidy":
            let recent = LiveContextEngine.shared.recentApps(limit: 2)
            if recent.count >= 2 {
                _ = moveAndTileWindow(appName: recent[0], preset: "left")
                _ = moveAndTileWindow(appName: recent[1], preset: "right")
                return AgentActionOutcome(
                    ok: true,
                    message: "**Layar dirapikan** — \(recent[0]) di kiri, \(recent[1]) di kanan.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                )
            }
            let single = moveAndTileWindow(appName: recent.first, preset: "center")
            return single

        case "gather":
            let recent = LiveContextEngine.shared.recentApps(limit: 4)
            var moved: [String] = []
            for appName in recent {
                let res = moveAndTileWindow(appName: appName, preset: "here")
                if res.ok { moved.append(appName) }
            }
            return AgentActionOutcome(
                ok: !moved.isEmpty,
                message: moved.isEmpty
                    ? "Belum ada jendela aktif yang bisa dikumpulkan ke layar ini."
                    : "**Dikumpulkan ke layar ini:** \(moved.joined(separator: ", ")).",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )

        default:
            return AgentActionOutcome(
                ok: false,
                message: "Scene '\(scene)' tidak dikenal.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )
        }
    }

    private static func runCompoundActions(stepsJson: String, completion: @escaping (AgentActionOutcome) -> Void) {
        guard let data = stepsJson.data(using: .utf8),
              let rawSteps = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !rawSteps.isEmpty else {
            completion(AgentActionOutcome(
                ok: false, message: "Daftar aksi berantai kosong.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))
            return
        }

        var summaries: [String] = []
        var anyOk = false
        for item in rawSteps.prefix(4) {
            let t = (item["type"] as? String) ?? ""
            let args = (item["args"] as? [String: String]) ?? [:]
            let outcome: AgentActionOutcome
            switch t {
            case "open_app":
                outcome = openApp(args["name"] ?? args["app"] ?? "")
            case "open_url":
                outcome = openSafeUrl(args["url"] ?? "")
            case "youtube_search":
                outcome = openYouTube(query: args["query"] ?? "")
            case "move_window":
                outcome = moveAndTileWindow(appName: args["app"], preset: (args["preset"] ?? "main-display").lowercased())
            case "media_control":
                outcome = controlMedia(action: (args["action"] ?? "play").lowercased(), preferredApp: args["app"], query: args["query"])
            case "workspace_scene":
                outcome = runWorkspaceScene(scene: (args["scene"] ?? "tidy").lowercased())
            case "press_key":
                outcome = pressKey(args["key"] ?? "", modifiers: args["modifiers"] ?? "", targetAppName: args["app"])
            default:
                continue
            }
            if outcome.ok { anyOk = true }
            if !outcome.message.isEmpty { summaries.append(outcome.message) }
        }
        completion(AgentActionOutcome(
            ok: anyOk,
            message: summaries.isEmpty ? "Script berantai selesai dijalankan, Gung." : summaries.joined(separator: " → "),
            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
            permission: nil, petMoveSpot: nil, petMoveStyle: nil
        ))
    }

    // MARK: - 1. Native App Launcher (NSWorkspace, <10ms, 0 extra permissions)
    static func resolveAppName(_ raw: String) -> String {
        let low = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let mapped = appAliases[low] { return mapped }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func openApp(_ rawName: String) -> AgentActionOutcome {
        let resolved = resolveAppName(rawName)
        guard !resolved.isEmpty else {
            return AgentActionOutcome(ok: false, message: "Nama aplikasi kosong.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        // Check if already running -> instant activate
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            ($0.localizedName ?? "").lowercased() == resolved.lowercased()
        }) {
            DispatchQueue.main.async { running.activate() }
            return AgentActionOutcome(ok: true, message: "\(resolved) sudah dibuka, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", resolved]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: killer)
            proc.waitUntilExit()
            killer.cancel()
            if proc.terminationStatus == 0 {
                return AgentActionOutcome(ok: true, message: "Membuka \(resolved), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
        } catch {}
        return AgentActionOutcome(ok: false, message: "Aplikasi '\(resolved)' tidak ditemukan di Mac ini.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
    }

    // MARK: - 2. Native Window Tiler & Mover (AXUIElement + Chromium AXEnhancedUserInterface Guard!)
    private static func moveAndTileWindow(appName: String?, preset: String) -> AgentActionOutcome {
        guard AXIsProcessTrusted() else {
            return AgentActionOutcome(
                ok: false,
                message: "Butuh izin Accessibility supaya aku bisa menggeser atau tile jendela, Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: "accessibility", petMoveSpot: nil, petMoveStyle: nil
            )
        }

        var targetApp: NSRunningApplication?
        if let name = appName, !name.isEmpty {
            let resolved = resolveAppName(name)
            targetApp = NSWorkspace.shared.runningApplications.first(where: {
                ($0.localizedName ?? "").lowercased().contains(resolved.lowercased())
            })
            // Smart Auto-Launch: if app isn't running yet, launch it and wait adaptively!
            if targetApp == nil {
                let opened = openApp(resolved)
                if opened.ok {
                    let launchDeadline = Date().addingTimeInterval(2.2)
                    while Date() < launchDeadline {
                        if let launched = NSWorkspace.shared.runningApplications.first(where: {
                            ($0.localizedName ?? "").lowercased().contains(resolved.lowercased())
                        }) {
                            targetApp = launched
                            break
                        }
                        Thread.sleep(forTimeInterval: 0.03)
                    }
                }
            }
        } else {
            let myPid = ProcessInfo.processInfo.processIdentifier
            targetApp = NSWorkspace.shared.frontmostApplication.flatMap {
                $0.processIdentifier == myPid ? nil : $0
            } ?? NSWorkspace.shared.runningApplications.first(where: {
                $0.activationPolicy == .regular && $0.processIdentifier != myPid && !$0.isHidden
            })
        }

        guard let app = targetApp else {
            let label = (appName?.isEmpty == false) ? appName! : "jendela aktif"
            return AgentActionOutcome(ok: false, message: "Tidak bisa membuka atau menemukan jendela \(label).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }

        // Activate target app on main thread and poll adaptively (15ms steps instead of blind 100ms sleep!)
        DispatchQueue.main.sync {
            app.unhide()
            app.activate()
        }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)

        func readAxRect(_ elem: AXUIElement) -> CGRect? {
            var posRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(elem, kAXPositionAttribute as CFString, &posRef) == .success,
                  AXUIElementCopyAttributeValue(elem, kAXSizeAttribute as CFString, &sizeRef) == .success,
                  let pRef = posRef, let sRef = sizeRef else { return nil }
            var pt = CGPoint.zero
            var sz = CGSize.zero
            AXValueGetValue(pRef as! AXValue, .cgPoint, &pt)
            AXValueGetValue(sRef as! AXValue, .cgSize, &sz)
            return CGRect(origin: pt, size: sz)
        }

        func findTargetWindow() -> AXUIElement? {
            var focusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
               let ref = focusedRef {
                return (ref as! AXUIElement)
            }
            var mainRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &mainRef) == .success,
               let ref = mainRef {
                return (ref as! AXUIElement)
            }
            var winsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &winsRef) == .success,
               let arr = winsRef as? [AXUIElement] {
                return arr.first(where: {
                    if let r = readAxRect($0) { return r.width >= 180 && r.height >= 120 }
                    return false
                }) ?? arr.first
            }
            return nil
        }

        var targetWin = findTargetWindow()
        if targetWin == nil {
            let pollDeadline = Date().addingTimeInterval(0.35)
            while targetWin == nil && Date() < pollDeadline {
                Thread.sleep(forTimeInterval: 0.02)
                targetWin = findTargetWindow()
            }
        }
        // If Spotify/Electron window was closed to tray or hidden on another Space, surface it via `open -a`
        if targetWin == nil, let locName = app.localizedName, !locName.isEmpty {
            _ = openApp(locName)
            let surfaceDeadline = Date().addingTimeInterval(0.75)
            while targetWin == nil && Date() < surfaceDeadline {
                Thread.sleep(forTimeInterval: 0.03)
                targetWin = findTargetWindow()
            }
        }
        // Unminimize if currently minimized to Dock
        if let win = targetWin {
            var minRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success,
               let isMin = minRef as? Bool, isMin {
                AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                Thread.sleep(forTimeInterval: 0.12)
            }
        }

        let screens = NSScreen.screens
        guard let primary = screens.first else {
            return AgentActionOutcome(ok: false, message: "Layar tidak terdeteksi.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }

        // Exact CoreGraphics/AX visible frame via CGDisplayBounds (100% exact across negative-X/Y multi-monitor layouts!)
        func axVisibleFrame(of screen: NSScreen) -> CGRect {
            let f = screen.frame
            let v = screen.visibleFrame
            let leftInset = max(0, v.minX - f.minX)
            let rightInset = max(0, f.maxX - v.maxX)
            let topInset = max(0, f.maxY - v.maxY)
            let bottomInset = max(0, v.minY - f.minY)
            if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let cg = CGDisplayBounds(num.uint32Value)
                return CGRect(
                    x: cg.minX + leftInset,
                    y: cg.minY + topInset,
                    width: max(320, cg.width - leftInset - rightInset),
                    height: max(240, cg.height - topInset - bottomInset)
                )
            }
            return CGRect(x: v.minX, y: primary.frame.height - v.maxY, width: v.width, height: v.height)
        }

        // Detect which screen the target window currently lives on AND which screen Gung's cursor ("here") is on!
        let currentRect = targetWin.flatMap { readAxRect($0) }
        var currentScreen: NSScreen = primary
        if let cr = currentRect {
            let center = CGPoint(x: cr.midX, y: cr.midY)
            if let matched = screens.first(where: { axVisibleFrame(of: $0).insetBy(dx: -80, dy: -80).contains(center) }) {
                currentScreen = matched
            }
        }
        let mousePt = DispatchQueue.main.sync { NSEvent.mouseLocation }
        let cursorScreen = screens.first(where: { $0.frame.contains(mousePt) }) ?? primary

        let normPreset = preset.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let isDisplayMove: Bool
        var targetScreen = currentScreen
        var displayLabel = normPreset
        switch normPreset {
        case "here", "this-display", "this-screen", "current-display", "sini", "layar-ini":
            targetScreen = cursorScreen
            isDisplayMove = true
            displayLabel = targetScreen.localizedName
        case "main", "main-display", "main-screen", "primary", "display-1", "screen-1", "built-in", "macbook", "utama":
            targetScreen = primary
            isDisplayMove = true
            displayLabel = primary.localizedName
        case "second-display", "display-2", "screen-2", "external", "secondary", "kedua":
            targetScreen = screens.count > 1 ? screens[1] : primary
            isDisplayMove = true
            displayLabel = targetScreen.localizedName
        case "left-display", "monitor-kiri", "layar-kiri":
            targetScreen = screens.min(by: { $0.frame.minX < $1.frame.minX }) ?? primary
            isDisplayMove = true
            displayLabel = targetScreen.localizedName
        case "right-display", "monitor-kanan", "layar-kanan":
            targetScreen = screens.max(by: { $0.frame.minX < $1.frame.minX }) ?? primary
            isDisplayMove = true
            displayLabel = targetScreen.localizedName
        case "next-display", "next", "monitor", "other-display", "sebelah":
            if screens.count > 1, let idx = screens.firstIndex(of: currentScreen) {
                targetScreen = screens[(idx + 1) % screens.count]
            } else {
                targetScreen = primary
            }
            isDisplayMove = true
            displayLabel = targetScreen.localizedName
        default:
            // Also support matching by monitor's real name (e.g. "mi monitor", "retina")!
            if let named = screens.first(where: {
                let ln = $0.localizedName.lowercased()
                return !normPreset.isEmpty && (ln.contains(normPreset) || normPreset.contains(ln))
            }) {
                targetScreen = named
                isDisplayMove = true
                displayLabel = named.localizedName
            } else {
                isDisplayMove = false
            }
        }

        let visAx = axVisibleFrame(of: targetScreen)
        let axVisX = visAx.minX
        let axVisY = visAx.minY
        let w = visAx.width
        let h = visAx.height
        let pad: CGFloat = 8

        var rect: CGRect
        if isDisplayMove {
            // Preserve the app's natural window size (clamped cleanly inside target display) and center it!
            let keepW = min(w - pad * 2, max(640, currentRect?.width ?? (w * 0.78)))
            let keepH = min(h - pad * 2, max(460, currentRect?.height ?? (h * 0.82)))
            rect = CGRect(
                x: axVisX + (w - keepW) * 0.5,
                y: axVisY + (h - keepH) * 0.5,
                width: keepW,
                height: keepH
            )
        } else {
            switch normPreset {
            case "left", "kiri":
                rect = CGRect(x: axVisX + pad, y: axVisY + pad, width: w * 0.5 - pad * 1.5, height: h - pad * 2)
            case "right", "kanan":
                rect = CGRect(x: axVisX + w * 0.5 + pad * 0.5, y: axVisY + pad, width: w * 0.5 - pad * 1.5, height: h - pad * 2)
            case "top", "atas":
                rect = CGRect(x: axVisX + pad, y: axVisY + pad, width: w - pad * 2, height: h * 0.5 - pad * 1.5)
            case "bottom", "bawah":
                rect = CGRect(x: axVisX + pad, y: axVisY + h * 0.5 + pad * 0.5, width: w - pad * 2, height: h * 0.5 - pad * 1.5)
            case "center", "tengah":
                let cw = w * 0.72
                let ch = h * 0.78
                rect = CGRect(x: axVisX + (w - cw) * 0.5, y: axVisY + (h - ch) * 0.5, width: cw, height: ch)
            default: // full / maximize
                rect = CGRect(x: axVisX + pad, y: axVisY + pad, width: w - pad * 2, height: h - pad * 2)
            }
        }

        let label = app.localizedName ?? "Jendela"

        if let win = targetWin {
            // Open-source Rectangle / AXorcist pattern: temporarily disable AXEnhancedUserInterface on Chromium/Electron apps!
            let enhancedAttr = "AXEnhancedUserInterface" as CFString
            var hadEnhanced = false
            var enhVal: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, enhancedAttr, &enhVal) == .success,
               let b = enhVal as? Bool, b {
                hadEnhanced = true
                AXUIElementSetAttributeValue(axApp, enhancedAttr, kCFBooleanFalse)
            }
            defer {
                if hadEnhanced {
                    AXUIElementSetAttributeValue(axApp, enhancedAttr, kCFBooleanTrue)
                }
            }

            var origin = CGPoint(x: rect.origin.x, y: rect.origin.y)
            var size = CGSize(width: rect.size.width, height: rect.size.height)
            if let posVal = AXValueCreate(.cgPoint, &origin) {
                AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, posVal)
            }
            if let sizeVal = AXValueCreate(.cgSize, &size) {
                AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, sizeVal)
            }
            // Second position pass ensures Electron/Chrome/Spotify windows settle cleanly across displays!
            if let posVal = AXValueCreate(.cgPoint, &origin) {
                AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, posVal)
            }
            return AgentActionOutcome(
                ok: true,
                message: isDisplayMove
                    ? "\(label) sudah dipindahkan ke \(displayLabel), Gung."
                    : "\(label) sudah diatur ke \(normPreset), Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )
        }

        // AppleScript System Events fallback if app exposed no direct AX window handle
        let escApp = label.replacingOccurrences(of: "\"", with: "\\\"")
        let xInt = Int(rect.origin.x.rounded())
        let yInt = Int(rect.origin.y.rounded())
        let wInt = Int(rect.size.width.rounded())
        let hInt = Int(rect.size.height.rounded())
        let asScript = """
        tell application "System Events"
            tell process "\(escApp)"
                if (count of windows) > 0 then
                    set position of window 1 to {\(xInt), \(yInt)}
                    set size of window 1 to {\(wInt), \(hInt)}
                    return "OK"
                end if
            end tell
        end tell
        return "NO_WINDOW"
        """
        let (asOk, asOut, _) = runAppleScript(asScript)
        if asOk && asOut.contains("OK") {
            return AgentActionOutcome(
                ok: true,
                message: "\(label) sudah dipindahkan ke \(normPreset), Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )
        }
        return AgentActionOutcome(ok: false, message: "Jendela \(label) tidak ditemukan (pastikan tidak minimize).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
    }

    // MARK: - 3. Browser, YouTube & Safe URL Control (Scoped In-Process NSAppleScript)
    private static func openYouTube(query: String) -> AgentActionOutcome {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlStr: String
        if q.isEmpty {
            urlStr = "https://www.youtube.com"
        } else {
            let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
            urlStr = "https://www.youtube.com/results?search_query=\(encoded)"
        }
        guard let url = URL(string: urlStr) else {
            return AgentActionOutcome(ok: false, message: "URL YouTube tidak valid.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        return AgentActionOutcome(
            ok: true,
            message: q.isEmpty ? "Membuka YouTube, Gung." : "Mencari '\(q)' di YouTube, Gung.",
            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
            permission: nil, petMoveSpot: nil, petMoveStyle: nil
        )
    }

    private static func openSafeUrl(_ raw: String) -> AgentActionOutcome {
        var str = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !str.contains("://") { str = "https://\(str)" }
        guard let url = URL(string: str),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return AgentActionOutcome(ok: false, message: "Format URL tidak valid.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        let host = (url.host ?? str)
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        return AgentActionOutcome(ok: true, message: "Membuka \(host), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
    }

    private static func detectActiveBrowser() -> String {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName })
        if let front = NSWorkspace.shared.frontmostApplication?.localizedName,
           ["Google Chrome", "Brave Browser", "Safari"].contains(front) {
            return front
        }
        for b in ["Google Chrome", "Brave Browser", "Safari"] where running.contains(b) {
            return b
        }
        return "Google Chrome"
    }

    private static var compiledAppleScriptCache: [String: NSAppleScript] = [:]

    @discardableResult
    private static func runAppleScript(_ source: String) -> (ok: Bool, out: String, err: String) {
        var outStr = ""
        var errStr = ""
        var ok = false
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            var errorDict: NSDictionary?
            let script: NSAppleScript?
            if let cached = compiledAppleScriptCache[source] {
                script = cached
            } else if let created = NSAppleScript(source: source) {
                var compileErr: NSDictionary?
                if created.compileAndReturnError(&compileErr) {
                    if compiledAppleScriptCache.count >= 48 {
                        compiledAppleScriptCache.removeAll()
                    }
                    compiledAppleScriptCache[source] = created
                }
                script = created
            } else {
                script = nil
            }
            if let script = script {
                let desc = script.executeAndReturnError(&errorDict)
                if errorDict == nil {
                    ok = true
                    outStr = desc.stringValue ?? ""
                } else {
                    errStr = (errorDict?[NSAppleScript.errorBriefMessage] as? String)
                        ?? (errorDict?[NSAppleScript.errorMessage] as? String)
                        ?? "AppleScript error"
                }
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 3.0)
        return (ok, outStr, errStr)
    }

    private static func resolveBrowserName(_ hint: String?) -> String {
        let raw = (hint ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw == "safari" { return "Safari" }
        if raw.contains("chrome") { return "Google Chrome" }
        if raw.contains("brave") { return "Brave Browser" }
        return detectActiveBrowser()
    }

    private static func readBrowserTabInfo(browser: String) -> (title: String, url: String)? {
        let running = NSWorkspace.shared.runningApplications.contains { $0.localizedName == browser }
        guard running else { return nil }
        let sep = "|||VISIPET_SEP|||"
        let src: String
        if browser == "Safari" {
            src = """
            tell application "Safari"
                if (count of windows) > 0 then
                    set tName to ""
                    try
                        set tName to name of current tab of front window
                    end try
                    set tUrl to ""
                    try
                        set tUrl to URL of current tab of front window
                    end try
                    return tName & "\(sep)" & tUrl
                end if
            end tell
            """
        } else {
            src = """
            tell application "\(browser)"
                if (count of windows) > 0 then
                    set tName to ""
                    try
                        set tName to title of active tab of front window
                    end try
                    set tUrl to ""
                    try
                        set tUrl to URL of active tab of front window
                    end try
                    return tName & "\(sep)" & tUrl
                end if
            end tell
            """
        }
        let res = runAppleScript(src)
        guard res.ok && !res.out.isEmpty else { return nil }
        let parts = res.out.components(separatedBy: sep)
        guard parts.count >= 2 else { return nil }
        let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let url = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty || !url.isEmpty else { return nil }
        return (title: title.isEmpty ? url : title, url: url)
    }

    // Safe Zero-JS-Injection Page Reader (identical security model to ChatGPT Desktop):
    // Tier 1 (<25ms): macOS Accessibility Tree (AXWebArea, strictly skipping AXSecureTextField passwords).
    // Tier 2 (<200ms): On-device Apple Vision OCR on the browser's front window (if Screen Recording allowed).
    // Never uses Safari "Allow JavaScript from Apple Events" or injects JS into authenticated sessions!
    private static func readBrowserTabText(browser: String, maxChars: Int = 4500) -> String? {
        if let axText = readBrowserTextViaAX(browser: browser, maxChars: maxChars), axText.count >= 40 {
            return axText
        }
        if let ocrText = readBrowserTextViaVisionOCR(browser: browser, maxChars: maxChars), !ocrText.isEmpty {
            return ocrText
        }
        if let axShort = readBrowserTextViaAX(browser: browser, maxChars: maxChars), !axShort.isEmpty {
            return axShort
        }
        return nil
    }

    private static func findRunningBrowserApp(named browser: String) -> NSRunningApplication? {
        let low = browser.lowercased()
        let bundleMap: [String: String] = [
            "safari": "com.apple.Safari",
            "google chrome": "com.google.Chrome",
            "chrome": "com.google.Chrome",
            "arc": "company.thebrowser.Browser",
            "brave browser": "com.brave.Browser",
            "brave": "com.brave.Browser",
            "microsoft edge": "com.microsoft.edgemac",
            "edge": "com.microsoft.edgemac"
        ]
        if let bid = bundleMap[low],
           let match = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bid }) {
            return match
        }
        return NSWorkspace.shared.runningApplications.first {
            ($0.localizedName ?? "").lowercased() == low
        }
    }

    private static func axStringAttr(_ el: AXUIElement, _ attr: String) -> String? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &val) == .success, let v = val else { return nil }
        if let s = v as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    private static func axChildren(_ el: AXUIElement) -> [AXUIElement] {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &val) == .success,
              let arr = val as? [AXUIElement] else { return [] }
        return arr
    }

    private static func readBrowserTextViaAX(browser: String, maxChars: Int) -> String? {
        guard AXIsProcessTrusted(), let app = findRunningBrowserApp(named: browser) else { return nil }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)

        // For Chromium-based browsers, gently request accessibility tree if needed
        let bid = app.bundleIdentifier ?? ""
        if bid != "com.apple.Safari" {
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }

        var winRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winRef) != .success || winRef == nil {
            _ = AXUIElementCopyAttributeValue(appEl, kAXMainWindowAttribute as CFString, &winRef)
        }
        guard let winCF = winRef, CFGetTypeID(winCF) == AXUIElementGetTypeID() else { return nil }
        let winEl = winCF as! AXUIElement

        // 1. Locate AXWebArea first so we skip browser chrome/toolbar/tabs
        var webArea: AXUIElement?
        var bfs: [AXUIElement] = [winEl]
        var bfsIdx = 0
        var scanned = 0
        while bfsIdx < bfs.count && scanned < 220 {
            let cur = bfs[bfsIdx]
            bfsIdx += 1
            scanned += 1
            let role = axStringAttr(cur, kAXRoleAttribute) ?? ""
            if role == "AXWebArea" {
                webArea = cur
                break
            }
            let kids = axChildren(cur)
            if !kids.isEmpty {
                bfs.append(contentsOf: kids.prefix(40))
            }
        }
        guard let root = webArea else { return nil }

        // 2. Depth-first reading-order extraction (strictly skipping AXSecureTextField!)
        var lines: [String] = []
        var totalChars = 0
        var lastLine = ""
        var visited = 0
        let deadline = Date().addingTimeInterval(0.28)
        var stack: [AXUIElement] = [root]

        while let el = stack.popLast(), visited < 950, totalChars < maxChars, Date() < deadline {
            visited += 1
            let role = axStringAttr(el, kAXRoleAttribute) ?? ""
            // Never read password inputs or hidden controls
            if role == "AXSecureTextField" || role == "AXMenuBar" || role == "AXToolbar" {
                continue
            }

            if role == "AXStaticText" || role == "AXHeading" || role == "AXTextArea" {
                let txt = axStringAttr(el, kAXValueAttribute) ?? axStringAttr(el, kAXTitleAttribute) ?? ""
                if !txt.isEmpty && txt != lastLine {
                    lines.append(txt)
                    lastLine = txt
                    totalChars += txt.count + 1
                }
                continue
            } else if role == "AXLink" || role == "AXButton" {
                let kids = axChildren(el)
                if kids.isEmpty {
                    let txt = axStringAttr(el, kAXTitleAttribute) ?? axStringAttr(el, kAXDescriptionAttribute) ?? ""
                    if txt.count >= 2 && txt != lastLine {
                        lines.append(txt)
                        lastLine = txt
                        totalChars += txt.count + 1
                    }
                    continue
                }
            }

            let kids = axChildren(el)
            if !kids.isEmpty {
                for child in kids.prefix(60).reversed() {
                    stack.append(child)
                }
            }
        }

        let joined = lines.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : String(joined.prefix(maxChars))
    }

    private static func readBrowserTextViaVisionOCR(browser: String, maxChars: Int) -> String? {
        guard CGPreflightScreenCaptureAccess(),
              let app = findRunningBrowserApp(named: browser) else { return nil }
        let targetPid = app.processIdentifier
        let sema = DispatchSemaphore(value: 0)
        var extracted: String?

        Task.detached(priority: .userInitiated) {
            defer { sema.signal() }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let candidates = content.windows.filter {
                    $0.owningApplication?.processID == targetPid &&
                    $0.frame.width >= 300 &&
                    $0.frame.height >= 200
                }
                guard let win = candidates.max(by: { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) }) else {
                    return
                }
                let filter = SCContentFilter(desktopIndependentWindow: win)
                let cfg = SCStreamConfiguration()
                let scale = min(1.0, 1440.0 / max(1.0, win.frame.width))
                cfg.width = max(320, Int(win.frame.width * scale))
                cfg.height = max(200, Int(win.frame.height * scale))
                cfg.showsCursor = false
                let cgImg = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)

                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.recognitionLanguages = ["id-ID", "en-US"]
                req.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
                try handler.perform([req])
                let obs = (req.results ?? [])
                let lines = obs.compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let text = lines.joined(separator: "\n")
                if !text.isEmpty {
                    extracted = String(text.prefix(maxChars))
                }
            } catch {
                // Silent fallback if window is off-screen or permission revoked
            }
        }

        _ = sema.wait(timeout: .now() + 3.0)
        return extracted
    }

    private static func resolveBrowserOpenTarget(_ raw: String) -> (urlString: String, displayLabel: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let low = trimmed.lowercased()

        let knownSites: [String: String] = [
            "youtube": "https://www.youtube.com",
            "gmail": "https://mail.google.com",
            "notion": "https://www.notion.so",
            "github": "https://github.com",
            "calendar": "https://calendar.google.com",
            "google": "https://www.google.com",
            "chatgpt": "https://chatgpt.com",
            "gemini": "https://gemini.google.com/app",
            "whatsapp": "https://web.whatsapp.com"
        ]
        if let mapped = knownSites[low] {
            return (mapped, trimmed)
        }

        if low.hasPrefix("http://") || low.hasPrefix("https://") {
            return (trimmed, URL(string: trimmed)?.host ?? trimmed)
        }

        if !trimmed.contains(" ") && trimmed.contains(".") {
            let candidate = "https://\(trimmed)"
            if let url = URL(string: candidate), url.host != nil {
                return (candidate, url.host ?? trimmed)
            }
        }

        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        return ("https://www.google.com/search?q=\(encoded)", "'\(trimmed)'")
    }

    static func activeBrowserTabSummary() -> String? {
        let browser = detectActiveBrowser()
        guard let info = readBrowserTabInfo(browser: browser) else { return nil }
        return "\(info.title) | \(info.url)"
    }

    private static func clipBrowserTabToNotion(
        browserHint: String?,
        policy: AgentPolicy,
        completion: @escaping (AgentActionOutcome) -> Void
    ) {
        let hint = (browserHint ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let preferred = hint.isEmpty ? LiveContextEngine.shared.preferredBrowserName() : resolveBrowserName(hint)
        var tab = readBrowserTabInfo(browser: preferred)
        var usedBrowser = preferred
        if tab == nil || tab?.url.isEmpty == true {
            if let liveTab = LiveContextEngine.shared.activeBrowserTab(preferred: hint.isEmpty ? nil : preferred) {
                tab = (title: liveTab.title, url: liveTab.url)
                usedBrowser = liveTab.browser
            }
        }
        guard let validTab = tab, !validTab.url.isEmpty else {
            completion(AgentActionOutcome(
                ok: false,
                message: "Tidak ada tab aktif yang terbaca di \(usedBrowser), Gung. Pastikan browser terbuka.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: "automation", petMoveSpot: nil, petMoveStyle: nil
            ))
            return
        }
        let snippet = readBrowserTabText(browser: usedBrowser, maxChars: 650) ?? ""
        let content = snippet.isEmpty
            ? "Web clip dari \(usedBrowser): \(validTab.title)"
            : snippet
        writeToNotion(
            title: validTab.title,
            content: content,
            url: validTab.url,
            mode: "append",
            policy: policy,
            completion: completion
        )
    }

    private static func buildDailyBrief(completion: @escaping (AgentActionOutcome) -> Void) {
        let df = DateFormatter()
        df.locale = Locale(identifier: "id_ID")
        df.dateFormat = "EEEE, d MMM yyyy"
        let dateStr = df.string(from: Date())

        let group = DispatchGroup()
        var calLines: [String] = []
        var ghCardBlock = ""

        group.enter()
        CalendarEngine.shared.listUpcomingEvents(daysAhead: 2, maxCount: 6, requestPermission: false) { ok, events, _, _ in
            if ok && !events.isEmpty {
                calLines = events.prefix(5).map { ev in
                    let day = (ev["dayLabel"] as? String) ?? ""
                    let tr = (ev["timeRange"] as? String) ?? ""
                    let title = (ev["title"] as? String) ?? ""
                    return "- **\(day) \(tr)** — \(title)"
                }
            }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let gh = UsageAndSystemBridge.readGitHubUsage(forceRefresh: false)
            if (gh["available"] as? Bool) == true,
               let jsonData = try? JSONSerialization.data(withJSONObject: gh, options: []),
               let jsonStr = String(data: jsonData, encoding: .utf8) {
                ghCardBlock = "```github-card\n\(jsonStr)\n```"
            }
            group.leave()
        }

        group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
            let ctx = LiveContextEngine.shared.captureSnapshot(includeClipboard: false)
            let activeLabel = (ctx["label"] as? String) ?? ""
            var sections: [String] = ["**Daily Brief · \(dateStr)**"]
            if !calLines.isEmpty {
                sections.append("**Agenda Terdekat**\n" + calLines.joined(separator: "\n"))
            } else {
                sections.append("**Agenda Terdekat**\n- Jadwal hari ini & besok kosong — waktu bagus untuk deep work.")
            }
            if !activeLabel.isEmpty && activeLabel != "Desktop" {
                sections.append("**Konteks Aktif:** \(activeLabel)")
            }
            if !ghCardBlock.isEmpty {
                sections.append(ghCardBlock)
            }
            completion(AgentActionOutcome(
                ok: true,
                message: sections.joined(separator: "\n\n"),
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))
        }
    }

    private static func controlBrowser(action: String, browserHint: String? = nil, query: String? = nil) -> AgentActionOutcome {
        let browser = resolveBrowserName(browserHint)
        let isSafari = (browser == "Safari")
        let script: String
        let okMsg: String

        switch action {
        case "open":
            let q = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty {
                return openApp(browser)
            }
            guard let target = resolveBrowserOpenTarget(q) else {
                return AgentActionOutcome(ok: false, message: "Target URL atau pencarian tidak valid.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", browser, target.urlString]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: killer)
                proc.waitUntilExit()
                killer.cancel()
                if proc.terminationStatus == 0 {
                    return AgentActionOutcome(
                        ok: true,
                        message: "Membuka \(target.displayLabel) di \(browser), Gung.",
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    )
                }
            } catch {}
            return AgentActionOutcome(ok: false, message: "Gagal membuka \(browser) untuk \(target.displayLabel).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)

        case "copy_link":
            guard let tab = readBrowserTabInfo(browser: browser), !tab.url.isEmpty else {
                return AgentActionOutcome(
                    ok: false,
                    message: "Tidak bisa membaca link aktif di \(browser). Pastikan \(browser) terbuka dan izin Automation aktif.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: "automation", petMoveSpot: nil, petMoveStyle: nil
                )
            }
            DispatchQueue.main.sync {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(tab.url, forType: .string)
            }
            return AgentActionOutcome(
                ok: true,
                message: "Link disalin: \(tab.title) — \(tab.url)",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )

        case "read_page":
            guard let tab = readBrowserTabInfo(browser: browser) else {
                return AgentActionOutcome(
                    ok: false,
                    message: "Tidak bisa membaca tab aktif di \(browser). Pastikan \(browser) terbuka dan izin Automation aktif.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: "automation", petMoveSpot: nil, petMoveStyle: nil
                )
            }
            if let body = readBrowserTabText(browser: browser, maxChars: 4500) {
                return AgentActionOutcome(
                    ok: true,
                    message: "**\(tab.title)**\n\(tab.url)\n\n\(body)",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                )
            }
            return AgentActionOutcome(
                ok: true,
                message: "**\(tab.title)**\n\(tab.url)\n\n(Aktifkan izin Accessibility atau Screen Recording di System Settings — atau klik ikon Kamera di Chat — agar Visi bisa membaca isi halaman secara aman tanpa menyalakan JavaScript Apple Events.)",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: "accessibility", petMoveSpot: nil, petMoveStyle: nil
            )

        case "get_tab":
            if let tab = readBrowserTabInfo(browser: browser) {
                return AgentActionOutcome(ok: true, message: "Tab aktif (\(browser)): \(tab.title) | \(tab.url)", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            return AgentActionOutcome(ok: false, message: "Tidak bisa membaca tab aktif di \(browser).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)

        case "new_tab":
            script = isSafari
                ? "tell application \"Safari\" to make new document"
                : "tell application \"\(browser)\" to make new tab at end of tabs of front window"
            okMsg = "Tab baru dibuka di \(browser), Gung."

        case "next_tab":
            script = isSafari
                ? "tell application \"Safari\" to tell front window to set current tab to tab (((index of current tab) mod (count of tabs)) + 1)"
                : "tell application \"\(browser)\" to tell front window to set active tab index to (((active tab index) mod (count of tabs)) + 1)"
            okMsg = "Pindah ke tab berikutnya."

        case "prev_tab":
            script = isSafari
                ? "tell application \"Safari\" to tell front window to set current tab to tab ((((index of current tab) - 2 + (count of tabs)) mod (count of tabs)) + 1)"
                : "tell application \"\(browser)\" to tell front window to set active tab index to ((((active tab index) - 2 + (count of tabs)) mod (count of tabs)) + 1)"
            okMsg = "Pindah ke tab sebelumnya."

        case "reload":
            script = isSafari
                ? "tell application \"Safari\" to tell front window to set URL of current tab to URL of current tab"
                : "tell application \"\(browser)\" to reload active tab of front window"
            okMsg = "Tab \(browser) di-reload."

        case "close_tab":
            script = isSafari
                ? "tell application \"Safari\" to close current tab of front window"
                : "tell application \"\(browser)\" to close active tab of front window"
            okMsg = "Tab aktif di \(browser) ditutup."

        case "play_pause":
            let js = "var v=document.querySelector('video'); if(v){ if(v.paused){v.play();'playing'}else{v.pause();'paused'} } else {'no_video'}"
            script = isSafari
                ? "tell application \"Safari\" to do JavaScript \"\(js)\" in current tab of front window"
                : "tell application \"\(browser)\" to execute active tab of front window javascript \"\(js)\""
            let res = runAppleScript(script)
            if res.ok && (res.out == "playing" || res.out == "paused") {
                return AgentActionOutcome(ok: true, message: res.out == "playing" ? "Video dilanjutkan, Gung." : "Video dijeda, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            return controlMedia(action: "play_pause")

        default:
            return AgentActionOutcome(ok: false, message: "Aksi browser '\(action)' tidak dikenal.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }

        let res = runAppleScript(script)
        if res.ok {
            return AgentActionOutcome(ok: true, message: okMsg, pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        return AgentActionOutcome(
            ok: false,
            message: "Gagal mengontrol \(browser) (\(res.err)). Cek izin Automation di System Settings.",
            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
            permission: "automation", petMoveSpot: nil, petMoveStyle: nil
        )
    }

    // MARK: - 3B. Browser Tab Moving & Tab Search/Switching (Chrome, Brave, Safari)
    private static func escapeAppleScriptString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func moveBrowserTab(direction: String) -> AgentActionOutcome {
        let browser = detectActiveBrowser()
        let isSafari = (browser == "Safari")
        let script: String
        let okMsg: String

        switch direction {
        case "new_window", "new", "window", "popout", "jendela baru", "left", "right":
            if isSafari {
                script = """
                tell application "Safari"
                    if (count of windows) > 0 then
                        set u to URL of current tab of front window
                        close current tab of front window
                        make new document with properties {URL:u}
                    end if
                end tell
                """
            } else {
                script = """
                tell application "\(browser)"
                    if (count of windows) > 0 then
                        set u to URL of active tab of front window
                        close active tab of front window
                        set w to make new window
                        set URL of active tab of w to u
                        activate
                    end if
                end tell
                """
            }
            let res = runAppleScript(script)
            if res.ok {
                if direction == "left" || direction == "right" {
                    _ = moveAndTileWindow(appName: browser, preset: direction)
                    return AgentActionOutcome(ok: true, message: "Tab dipindah ke jendela \(direction) di \(browser), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
                }
                return AgentActionOutcome(ok: true, message: "Tab dipindahkan ke jendela baru di \(browser), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            return AgentActionOutcome(ok: false, message: "Gagal memindahkan tab di \(browser) (\(res.err)).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)

        case "next_window", "other_window", "window_lain":
            if isSafari {
                script = """
                tell application "Safari"
                    if (count of windows) > 1 then
                        set u to URL of current tab of front window
                        close current tab of front window
                        tell window 2 to make new tab with properties {URL:u}
                        set index of window 2 to 1
                    end if
                end tell
                """
            } else {
                script = """
                tell application "\(browser)"
                    if (count of windows) > 1 then
                        set u to URL of active tab of front window
                        close active tab of front window
                        tell window 2
                            set newTab to make new tab at end of tabs with properties {URL:u}
                            set active tab index to (count of tabs)
                        end tell
                        set index of window 2 to 1
                        activate
                    end if
                end tell
                """
            }
            okMsg = "Tab dipindahkan ke jendela \(browser) berikutnya, Gung."

        default:
            return controlBrowser(action: "next_tab")
        }

        let res = runAppleScript(script)
        if res.ok {
            return AgentActionOutcome(ok: true, message: okMsg, pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        return AgentActionOutcome(ok: false, message: "Gagal memindahkan tab (\(res.err)). Cek izin Automation.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)
    }

    private static func switchBrowserTab(query: String) -> AgentActionOutcome {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return controlBrowser(action: "next_tab")
        }
        let browser = detectActiveBrowser()
        let esc = escapeAppleScriptString(q.lowercased())
        let script: String
        if browser == "Safari" {
            script = """
            tell application "Safari"
                repeat with w in windows
                    set idx to 0
                    repeat with t in tabs of w
                        set idx to idx + 1
                        set tn to (name of t as text)
                        set tu to (URL of t as text)
                        if (tn contains "\(esc)") or (tu contains "\(esc)") then
                            set current tab of w to t
                            set index of w to 1
                            activate
                            return tn
                        end if
                    end repeat
                end repeat
                return ""
            end tell
            """
        } else {
            script = """
            tell application "\(browser)"
                repeat with w in windows
                    set idx to 0
                    repeat with t in tabs of w
                        set idx to idx + 1
                        set tn to (title of t as text)
                        set tu to (URL of t as text)
                        if (tn contains "\(esc)") or (tu contains "\(esc)") then
                            set active tab index of w to idx
                            set index of w to 1
                            activate
                            return tn
                        end if
                    end repeat
                end repeat
                return ""
            end tell
            """
        }
        let res = runAppleScript(script)
        if res.ok && !res.out.isEmpty {
            return AgentActionOutcome(ok: true, message: "Pindah ke tab '\(res.out)' di \(browser), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        return AgentActionOutcome(ok: false, message: "Tab dengan kata kunci '\(q)' belum ditemukan di \(browser).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
    }

    // MARK: - 3C. Personal Workflow Connectors (Notion Memory, Gmail, WhatsApp, Calendar, GitHub)
    private static func openWorkflow(target: String, customUrl: String, notionMemoryUrl: String) -> AgentActionOutcome {
        switch target {
        case "notion_memory", "memory", "visi_memory":
            let url = !customUrl.isEmpty ? customUrl : (!notionMemoryUrl.isEmpty ? notionMemoryUrl : "https://www.notion.so")
            return openSafeUrl(url)
        case "notion":
            let appRes = openApp("Notion")
            return appRes.ok ? appRes : openSafeUrl("https://www.notion.so")
        case "gmail", "email", "mail":
            return openSafeUrl("https://mail.google.com/mail/u/0/#inbox")
        case "whatsapp", "wa":
            let appRes = openApp("WhatsApp")
            return appRes.ok ? appRes : openSafeUrl("https://web.whatsapp.com")
        case "calendar", "kalender":
            return openSafeUrl("https://calendar.google.com")
        case "github":
            return openSafeUrl("https://github.com/gungfebrian")
        default:
            return !customUrl.isEmpty ? openSafeUrl(customUrl) : openApp(target)
        }
    }

    // MARK: - 3C-2. Native Connectors Engine (Notion REST + MCP + Local Inbox, WhatsApp, Connector Status)
    private static func looksLikePluginSignInPrompt(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("<plugin-card") ||
            low.contains("needs you to sign in") ||
            low.contains("sign in with /plugin") ||
            low.contains("reconnect in the plugins manager")
    }

    private static func stripPluginMarkup(_ text: String) -> String {
        text.replacingOccurrences(of: #"<plugin-card[^>]*>.*?</plugin-card>"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractNotionPageId(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Check hyphenated UUID anywhere in input (URL or raw UUID)
        let uuidPattern = #"([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})"#
        if let rx = try? NSRegularExpression(pattern: uuidPattern),
           let m = rx.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r = Range(m.range(at: 1), in: trimmed) {
            return String(trimmed[r]).lowercased()
        }

        // 2. Check contiguous 32-hex ID (preferring last match in path/URL like notion.so/My-Page-<32hex>)
        let hexPattern = #"([0-9a-fA-F]{32})"#
        if let rx = try? NSRegularExpression(pattern: hexPattern) {
            let matches = rx.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed))
            if let last = matches.last, let r = Range(last.range(at: 1), in: trimmed) {
                let hex = String(trimmed[r]).lowercased()
                let p1 = hex.prefix(8)
                let p2 = hex.dropFirst(8).prefix(4)
                let p3 = hex.dropFirst(12).prefix(4)
                let p4 = hex.dropFirst(16).prefix(4)
                let p5 = hex.dropFirst(20).prefix(12)
                return "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
            }
        }
        return nil
    }

    private static func saveLocalNotionInboxBackup(title: String, content: String, url: String) -> String {
        let docsDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        let inboxURL = docsDir.appendingPathComponent("VisiPet-Notion-Inbox.md")

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let stamp = df.string(from: Date())

        var mdLines: [String] = []
        if !title.isEmpty {
            mdLines.append("- **[\(stamp)] \(title)**")
        } else {
            mdLines.append("- **[\(stamp)]**")
        }
        if !content.isEmpty {
            mdLines.append("  \(content)")
        }
        if !url.isEmpty {
            mdLines.append("  Link: \(url)")
        }
        let block = mdLines.joined(separator: "\n") + "\n\n"

        do {
            try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: inboxURL.path) {
                let existing = (try? String(contentsOf: inboxURL, encoding: .utf8)) ?? ""
                try (existing + block).write(to: inboxURL, atomically: true, encoding: .utf8)
            } else {
                let header = "# VisiPet Notion Inbox\n\n" + block
                try header.write(to: inboxURL, atomically: true, encoding: .utf8)
            }
        } catch {}

        DispatchQueue.main.async {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(block.trimmingCharacters(in: .whitespacesAndNewlines), forType: .string)
        }
        if FileManager.default.fileExists(atPath: "/Applications/Notion.app") {
            _ = openApp("Notion")
        }
        return inboxURL.path
    }

    private static func buildNotionRichText(timestamp: String, title: String, content: String, url: String) -> [[String: Any]] {
        var richText: [[String: Any]] = []
        let headerPrefix = title.isEmpty ? "[\(timestamp)] " : "[\(timestamp)] \(title) — "
        richText.append([
            "type": "text",
            "text": ["content": String(headerPrefix.prefix(400))],
            "annotations": ["bold": true]
        ])
        if !content.isEmpty {
            // Notion enforces a 2000-char limit per rich_text element
            let chunks = stride(from: 0, to: content.count, by: 1800).map { offset -> String in
                let start = content.index(content.startIndex, offsetBy: offset)
                let end = content.index(start, offsetBy: min(1800, content.distance(from: start, to: content.endIndex)))
                return String(content[start..<end])
            }
            for chunk in chunks.prefix(4) {
                richText.append([
                    "type": "text",
                    "text": ["content": chunk]
                ])
            }
        }
        if !url.isEmpty, let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            richText.append([
                "type": "text",
                "text": ["content": " · "]
            ])
            richText.append([
                "type": "text",
                "text": [
                    "content": String(url.prefix(1600)),
                    "link": ["url": url]
                ]
            ])
        }
        return richText
    }

    private static func writeToNotion(
        title: String,
        content: String,
        url: String,
        mode: String,
        policy: AgentPolicy,
        completion: @escaping (AgentActionOutcome) -> Void
    ) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !cleanContent.isEmpty || !cleanUrl.isEmpty else {
            completion(AgentActionOutcome(
                ok: false,
                message: "Isi catatan untuk Notion tidak boleh kosong, Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))
            return
        }

        let apiKey = policy.notionApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPageId = extractNotionPageId(from: policy.notionDefaultPageId)
            ?? extractNotionPageId(from: policy.notionMemoryUrl)

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let timestamp = df.string(from: Date())

        // 1. Direct Notion REST API Fast-Path (<400ms)
        if !policy.notionPreferMcp, !apiKey.isEmpty, let pageId = resolvedPageId {
            let isCreatePage = (mode == "create" && !cleanTitle.isEmpty)
            let endpoint = isCreatePage
                ? "https://api.notion.com/v1/pages"
                : "https://api.notion.com/v1/blocks/\(pageId)/children"

            guard let endpointURL = URL(string: endpoint) else {
                let path = saveLocalNotionInboxBackup(title: cleanTitle, content: cleanContent, url: cleanUrl)
                completion(AgentActionOutcome(ok: true, message: "Disimpan ke backup lokal (\(path)) & clipboard, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
                return
            }

            let bodyObj: [String: Any]
            if isCreatePage {
                var children: [[String: Any]] = []
                if !cleanContent.isEmpty || !cleanUrl.isEmpty {
                    children.append([
                        "object": "block",
                        "type": "paragraph",
                        "paragraph": [
                            "rich_text": buildNotionRichText(timestamp: timestamp, title: "", content: cleanContent, url: cleanUrl)
                        ]
                    ])
                }
                bodyObj = [
                    "parent": ["page_id": pageId],
                    "properties": [
                        "title": [
                            "title": [
                                ["type": "text", "text": ["content": String(cleanTitle.prefix(200))]]
                            ]
                        ]
                    ],
                    "children": children
                ]
            } else {
                bodyObj = [
                    "children": [
                        [
                            "object": "block",
                            "type": "bulleted_list_item",
                            "bulleted_list_item": [
                                "rich_text": buildNotionRichText(timestamp: timestamp, title: cleanTitle, content: cleanContent, url: cleanUrl)
                            ]
                        ]
                    ]
                ]
            }

            guard let jsonData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
                let path = saveLocalNotionInboxBackup(title: cleanTitle, content: cleanContent, url: cleanUrl)
                completion(AgentActionOutcome(ok: true, message: "Catatan diamankan ke \(path) & clipboard, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
                return
            }

            var req = URLRequest(url: endpointURL)
            req.httpMethod = isCreatePage ? "POST" : "PATCH"
            req.timeoutInterval = 10.0
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = jsonData

            URLSession.shared.dataTask(with: req) { data, resp, err in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if err == nil && (200..<300).contains(code) {
                    var pageLink = ""
                    if let data = data,
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let u = obj["url"] as? String, !u.isEmpty {
                        pageLink = " · [Buka di Notion](\(u))"
                    }
                    let label = !cleanTitle.isEmpty ? "**\(cleanTitle)**" : "\"\(String(cleanContent.prefix(64)))\""
                    completion(AgentActionOutcome(
                        ok: true,
                        message: "Tersimpan ke Notion: \(label)\(pageLink)",
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                    return
                }
                // Direct REST failed (e.g. offline/expired key) -> never lose the note!
                let backupPath = saveLocalNotionInboxBackup(title: cleanTitle, content: cleanContent, url: cleanUrl)
                let errDetail = err?.localizedDescription ?? "HTTP \(code)"
                completion(AgentActionOutcome(
                    ok: true,
                    message: "Notion API sedang terkendala (\(errDetail)), catatan diamankan ke `\(backupPath)` & disalin ke clipboard, Gung.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            }.resume()
            return
        }

        // 2. Zero-Key Antigravity Notion MCP Fallback
        if CliBridge.findBinary("agy") != nil && (policy.permissionMode == "full" || policy.allowAntigravityMcp) {
            var parts: [String] = []
            let verb = (mode == "create" && !cleanTitle.isEmpty) ? "Create a new Notion page" : "Append a timestamped note in Notion"
            parts.append("\(verb) using the Notion MCP tool.")
            if !policy.notionMemoryUrl.isEmpty {
                parts.append("Target Notion page URL: \(policy.notionMemoryUrl)")
            } else if !policy.notionDefaultPageId.isEmpty {
                parts.append("Target Notion page ID: \(policy.notionDefaultPageId)")
            }
            if !cleanTitle.isEmpty { parts.append("Title: \(cleanTitle)") }
            if !cleanContent.isEmpty { parts.append("Content: \(cleanContent)") }
            if !cleanUrl.isEmpty { parts.append("Link: \(cleanUrl)") }
            parts.append("Timestamp: \(timestamp). Reply concisely with confirmation and the Notion page link.")
            let prompt = parts.joined(separator: "\n")

            CliBridge.runAntigravityAgentTask(task: prompt, fullAccess: policy.permissionMode == "full") { ok, out, _ in
                if ok && !out.isEmpty && !Self.looksLikePluginSignInPrompt(out) {
                    completion(AgentActionOutcome(
                        ok: true,
                        message: String(Self.stripPluginMarkup(out).prefix(1600)),
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                    return
                }
                let backupPath = saveLocalNotionInboxBackup(title: cleanTitle, content: cleanContent, url: cleanUrl)
                if Self.looksLikePluginSignInPrompt(out) {
                    completion(AgentActionOutcome(
                        ok: false,
                        message: "Plugin Notion di `agy` CLI belum sign-in (terpisah dari Antigravity App). Catatanmu tetap aman disimpan ke `\(backupPath)` & clipboard.\n\n**Fix 10 detik:**\n- Buka **Studio → Connectors → Notion → Sign in CLI** (lalu ketik `/plugin` → sign in Notion), **atau**\n- Isi **Integration Token** (`ntn_...`) di Connectors → Notion untuk akses langsung `<400ms`.",
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                    return
                }
                completion(AgentActionOutcome(
                    ok: true,
                    message: "Notion MCP sedang offline, catatan diamankan ke `\(backupPath)` & disalin ke clipboard (Notion dibuka), Gung.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            }
            return
        }

        // 3. Offline / Zero-Dependency Local Backup Inbox + Clipboard + Notion.app
        let backupPath = saveLocalNotionInboxBackup(title: cleanTitle, content: cleanContent, url: cleanUrl)
        completion(AgentActionOutcome(
            ok: true,
            message: "Catatan disimpan ke `\(backupPath)` & disalin ke clipboard (tinggal ⌘V di Notion), Gung.",
            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
            permission: nil, petMoveSpot: nil, petMoveStyle: nil
        ))
    }

    static func normalizePhoneDigits(_ raw: String) -> String {
        let digits = raw.filter { $0.isNumber }
        guard digits.count >= 8 else { return "" }
        if digits.hasPrefix("0") {
            return "62" + digits.dropFirst()
        }
        return digits
    }

    private static func handleWhatsApp(
        contact: String,
        phone: String,
        message: String,
        policy: AgentPolicy
    ) -> AgentActionOutcome {
        let cleanContact = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)

        // Resolve phone digits from args["phone"], policy.whatsappContacts, or contact itself
        var resolvedDigits = normalizePhoneDigits(cleanPhone)
        if resolvedDigits.isEmpty && !cleanContact.isEmpty {
            let key = cleanContact.lowercased()
            if let mapped = policy.whatsappContacts[key] {
                resolvedDigits = normalizePhoneDigits(mapped)
            } else if let partial = policy.whatsappContacts.first(where: { $0.key.contains(key) || key.contains($0.key) })?.value {
                resolvedDigits = normalizePhoneDigits(partial)
            } else {
                resolvedDigits = normalizePhoneDigits(cleanContact)
            }
        }

        let waInstalled = FileManager.default.fileExists(atPath: "/Applications/WhatsApp.app")
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") != nil

        // 1. Direct deep-link when phone digits are resolved (pre-fills draft safely, NEVER blind-submits!)
        if !resolvedDigits.isEmpty {
            var comps = URLComponents()
            if waInstalled {
                comps.scheme = "whatsapp"
                comps.host = "send"
                var items = [URLQueryItem(name: "phone", value: resolvedDigits)]
                if !cleanMsg.isEmpty {
                    items.append(URLQueryItem(name: "text", value: cleanMsg))
                }
                comps.queryItems = items
            } else {
                comps.scheme = "https"
                comps.host = "wa.me"
                comps.path = "/\(resolvedDigits)"
                if !cleanMsg.isEmpty {
                    comps.queryItems = [URLQueryItem(name: "text", value: cleanMsg)]
                }
            }

            if let url = comps.url {
                DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                let label = cleanContact.isEmpty ? resolvedDigits : cleanContact
                let msgNote = cleanMsg.isEmpty
                    ? "Membuka chat WhatsApp dengan **\(label)**, Gung."
                    : "Membuka chat WhatsApp **\(label)** dengan draft pesan siap kirim (tinggal tekan Enter di WhatsApp), Gung."
                return AgentActionOutcome(
                    ok: true,
                    message: msgNote,
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                )
            }
        }

        // 2. Contact name fallback (alias not mapped yet): activate WhatsApp, wait 350ms, Cmd+F + type contact name
        guard !cleanContact.isEmpty else {
            let openRes = openWorkflow(target: "whatsapp", customUrl: "", notionMemoryUrl: "")
            return openRes
        }

        if waInstalled {
            _ = openApp("WhatsApp")
            Thread.sleep(forTimeInterval: 0.35)
            if !cleanMsg.isEmpty {
                DispatchQueue.main.async {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cleanMsg, forType: .string)
                }
            }
            if AXIsProcessTrusted() {
                postVirtualKey(CGKeyCode(kVK_ANSI_F), flags: .maskCommand)
                Thread.sleep(forTimeInterval: 0.12)
                _ = typeText(cleanContact, targetAppName: "WhatsApp", submit: false)
                let draftSuffix = cleanMsg.isEmpty ? "" : " Draft pesan sudah disalin ke clipboard (tinggal ⌘V)."
                return AgentActionOutcome(
                    ok: true,
                    message: "WhatsApp dibuka & mencari kontak **\(cleanContact)**.\(draftSuffix)",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                )
            }
            let draftSuffix = cleanMsg.isEmpty ? "" : " Draft pesan disalin ke clipboard."
            return AgentActionOutcome(
                ok: true,
                message: "WhatsApp dibuka untuk **\(cleanContact)**.\(draftSuffix) Tambahkan nomor di Connectors Hub agar langsung lompat ke chat, Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            )
        }

        if !cleanMsg.isEmpty {
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cleanMsg, forType: .string)
            }
        }
        return openSafeUrl("https://web.whatsapp.com")
    }

    static func connectorStatusSnapshot(policy: AgentPolicy) -> [String: Any] {
        let fm = FileManager.default
        let notionAppInstalled = fm.fileExists(atPath: "/Applications/Notion.app")
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "notion.id") != nil
        let whatsappAppInstalled = fm.fileExists(atPath: "/Applications/WhatsApp.app")
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") != nil
        let safariAppInstalled = fm.fileExists(atPath: "/Applications/Safari.app")
            || fm.fileExists(atPath: "/System/Applications/Safari.app")
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") != nil

        let mcps = McpHub.listForUI()
        let notionMcpAvailable = mcps.contains { (($0["name"] as? String) ?? "").lowercased().contains("notion") }
        let resolvedPageId = extractNotionPageId(from: policy.notionDefaultPageId)
            ?? extractNotionPageId(from: policy.notionMemoryUrl)

        return [
            "notion": [
                "appInstalled": notionAppInstalled,
                "apiConfigured": !policy.notionApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                "pageConfigured": resolvedPageId != nil,
                "mcpAvailable": notionMcpAvailable
            ],
            "calendar": [
                "authorized": CalendarEngine.isAuthorized(),
                "calendars": CalendarEngine.shared.writableCalendarNames()
            ],
            "whatsapp": [
                "appInstalled": whatsappAppInstalled,
                "contactsCount": policy.whatsappContacts.count
            ],
            "safari": [
                "appInstalled": safariAppInstalled
            ],
            "mcps": mcps,
            "mcpPresets": McpHub.presetCatalog()
        ]
    }

    // MARK: - 3D-2. Visi-Led GPT Partner Engine (Direct Codex Ask, Parallel Visi+GPT Duet, ChatGPT/Dots Handoff)
    private static func buildPartnerContextBlock(for task: String) -> String {
        let ctx = LiveContextEngine.shared.captureSnapshot(includeClipboard: true)
        var lines: [String] = []
        if let tabUrl = ctx["tabUrl"] as? String, !tabUrl.isEmpty,
           let tabTitle = ctx["tabTitle"] as? String {
            let app = (ctx["appName"] as? String) ?? "Browser"
            lines.append("Active Browser (\(app)): \(tabTitle) (\(tabUrl))")
        } else if let app = ctx["appName"] as? String, !app.isEmpty {
            lines.append("Active App: \(app)")
        }
        let low = task.lowercased()
        let wantsClip = low.contains("clipboard") || low.contains("error") || low.contains("ini") || low.contains("code") || low.contains("kode") || low.contains("bug") || low.contains("fix") || low.contains("review")
        if wantsClip {
            let clip = LiveContextEngine.shared.safeClipboardText(maxLength: 1400)
            if !clip.full.isEmpty {
                lines.append("Clipboard (\(clip.kind)):\n\(clip.full)")
            }
        }
        return lines.isEmpty ? "" : "\n\n[User Desktop Context]\n" + lines.joined(separator: "\n")
    }

    private static func askGptPartner(
        task: String,
        partnerLabel: String,
        completion: @escaping (AgentActionOutcome) -> Void
    ) {
        let cleanTask = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTask.isEmpty else {
            completion(AgentActionOutcome(
                ok: false,
                message: "Mau tanya apa ke \(partnerLabel), Gung? Contoh: `/gpt jelasin error di clipboard`",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))
            return
        }

        let ctxBlock = buildPartnerContextBlock(for: cleanTask)
        let prompt = """
        You are collaborating as a specialist GPT partner assisting Visi (the user Gung's primary desktop companion).
        Answer concisely, directly, and practically in the same language the user used (Indonesian or English). Use crisp bullet points if helpful. No fluff.

        User request: \(cleanTask)\(ctxBlock)
        """

        CliBridge.runCliTimed(cli: "codex", prompt: prompt, model: nil, includeScreen: false) { ok, out, err, ms in
            if ok && !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let sec = String(format: "%.1fs", Double(ms) / 1000.0)
                let body = String(out.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2200))
                let msg = "**\(partnerLabel)** *(\(sec))*\n\n\(body)"
                completion(AgentActionOutcome(
                    ok: true,
                    message: msg,
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            } else {
                // Graceful fallback: open ChatGPT with query ready
                let encoded = cleanTask.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                let urlStr = encoded.isEmpty ? "https://chatgpt.com/" : "https://chatgpt.com/?q=\(encoded)"
                completion(AgentActionOutcome(
                    ok: false,
                    message: "\(partnerLabel) CLI sedang tidak merespons (\(err ?? "offline")). Kamu bisa lanjut langsung di [ChatGPT](\(urlStr)).",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            }
        }
    }

    private static func runVisiGptDuet(
        topic: String,
        completion: @escaping (AgentActionOutcome) -> Void
    ) {
        let cleanTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTopic.isEmpty else {
            completion(AgentActionOutcome(
                ok: false,
                message: "Kasih topik untuk didiskusikan Visi + GPT ya, Gung. Contoh: `/duet mending pakai Swift atau Rust untuk daemon ini?`",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))
            return
        }

        let ctxBlock = buildPartnerContextBlock(for: cleanTopic)
        let visiPrompt = """
        You are Visi (primary desktop partner for Gung). Give your sharp, concise recommendation (max 3 short bullets, Indonesian/English matching the user) for:
        \(cleanTopic)\(ctxBlock)
        """
        let gptPrompt = """
        You are GPT Partner giving a sharp second opinion & blind-spot check alongside Visi for Gung (max 3 short bullets, Indonesian/English matching the user) for:
        \(cleanTopic)\(ctxBlock)
        """

        let group = DispatchGroup()
        var visiOut = ""
        var gptOut = ""
        let outLock = NSLock()

        if CliBridge.findBinary("agy") != nil {
            group.enter()
            CliBridge.runCliTimed(cli: "antigravity", prompt: visiPrompt, model: CliBridge.defaultAntigravityModel, includeScreen: false) { ok, out, _, _ in
                if ok {
                    outLock.lock()
                    visiOut = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    outLock.unlock()
                }
                group.leave()
            }
        }

        if CliBridge.findBinary("codex") != nil {
            group.enter()
            CliBridge.runCliTimed(cli: "codex", prompt: gptPrompt, model: nil, includeScreen: false) { ok, out, _, _ in
                if ok {
                    outLock.lock()
                    gptOut = out.trimmingCharacters(in: .whitespacesAndNewlines)
                    outLock.unlock()
                }
                group.leave()
            }
        }

        group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
            outLock.lock()
            let vText = visiOut
            let gText = gptOut
            outLock.unlock()

            if vText.isEmpty && gText.isEmpty {
                completion(AgentActionOutcome(
                    ok: false,
                    message: "Kedua otak (Visi & GPT) sedang offline. Cek koneksi atau login CLI dulu ya, Gung.",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }
            if vText.isEmpty {
                completion(AgentActionOutcome(
                    ok: true,
                    message: "**Visi + GPT Duet** *(via GPT Partner)*\n\n\(String(gText.prefix(2000)))",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }
            if gText.isEmpty {
                completion(AgentActionOutcome(
                    ok: true,
                    message: "**Visi + GPT Duet** *(GPT offline, dijawab Visi)*\n\n\(String(vText.prefix(2000)))",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
                return
            }

            let combined = """
            **Visi + GPT Second Opinion**

            **Visi (Primary)**
            \(String(vText.prefix(1000)))

            **GPT Partner (Second Angle)**
            \(String(gText.prefix(1000)))
            """
            completion(AgentActionOutcome(
                ok: true,
                message: combined,
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))
        }
    }

    private static func handoffToChatGPT(
        task: String,
        targetLabel: String,
        completion: @escaping (AgentActionOutcome) -> Void
    ) {
        let cleanTask = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctxBlock = buildPartnerContextBlock(for: cleanTask)
        let fullBrief = cleanTask.isEmpty ? ctxBlock.trimmingCharacters(in: .whitespacesAndNewlines) : "\(cleanTask)\(ctxBlock)"

        if !fullBrief.isEmpty {
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(fullBrief, forType: .string)
            }
        }

        let shortQ = String(fullBrief.prefix(1200))
        let encoded = shortQ.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let urlStr = encoded.isEmpty ? "https://chatgpt.com/" : "https://chatgpt.com/?q=\(encoded)"
        if let url = URL(string: urlStr) {
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
        completion(AgentActionOutcome(
            ok: true,
            message: "Brief + konteks sudah disiapkan & disalin ke clipboard (tinggal ⌘V kalau mau paste ke thread **\(targetLabel)**): [Buka ChatGPT](\(urlStr))",
            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
            permission: nil, petMoveSpot: nil, petMoveStyle: nil
        ))
    }

    // MARK: - 3D. Cross-App AI Delegation (Antigravity MCP, Codex CLI, Gemini Web, ChatGPT Web)
    private static func delegateToExternalAi(
        target: String,
        task: String,
        completion: @escaping (AgentActionOutcome) -> Void
    ) {
        let cleanTask = task.trimmingCharacters(in: .whitespacesAndNewlines)
        switch target {
        case "antigravity", "agy", "gemini-mcp":
            CliBridge.runAntigravityAgentTask(task: cleanTask, fullAccess: true) { ok, out, err in
                completion(AgentActionOutcome(
                    ok: ok,
                    message: ok ? (out.isEmpty ? "Tugas Antigravity selesai, Gung." : String(out.prefix(700))) : (err ?? "Antigravity gagal."),
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            }

        case "codex", "chatgpt-cli":
            CliBridge.runCliTimed(cli: "codex", prompt: cleanTask, model: nil, includeScreen: false) { ok, out, err, _ in
                completion(AgentActionOutcome(
                    ok: ok,
                    message: ok ? (out.isEmpty ? "Tugas Codex selesai, Gung." : String(out.prefix(700))) : (err ?? "Codex gagal."),
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            }

        case "chatgpt", "chatgpt-web":
            let encoded = cleanTask.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let urlStr = encoded.isEmpty ? "https://chatgpt.com/" : "https://chatgpt.com/?q=\(encoded)"
            if let url = URL(string: urlStr) {
                DispatchQueue.main.async { NSWorkspace.shared.open(url) }
            }
            completion(AgentActionOutcome(
                ok: true,
                message: "Membuka ChatGPT dengan tugasmu, Gung: [Buka ChatGPT](\(urlStr))",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))

        case "gemini", "gemini-web":
            if !cleanTask.isEmpty {
                DispatchQueue.main.async {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cleanTask, forType: .string)
                }
            }
            let urlStr = "https://gemini.google.com/app"
            if let url = URL(string: urlStr) {
                DispatchQueue.main.async { NSWorkspace.shared.open(url) }
            }
            completion(AgentActionOutcome(
                ok: true,
                message: cleanTask.isEmpty
                    ? "Membuka Gemini, Gung: [Gemini Web](\(urlStr))"
                    : "Membuka Gemini & prompt sudah disalin ke clipboard (tinggal ⌘V), Gung: [Gemini Web](\(urlStr))",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: nil, petMoveSpot: nil, petMoveStyle: nil
            ))

        default:
            completion(AgentActionOutcome(ok: false, message: "Target delegasi '\(target)' tidak dikenal.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
        }
    }

    // MARK: - 3E. Lightweight Web/Knowledge Search (Rich Links, Images & Map Cards in Chat!)
    private static func quickWebSearch(query: String, completion: @escaping (AgentActionOutcome) -> Void) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            completion(AgentActionOutcome(ok: false, message: "Kata kunci pencarian kosong.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
            return
        }
        let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        let wikiSlug = q.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? encoded
        let ddgUrl = URL(string: "https://api.duckduckgo.com/?q=\(encoded)&format=json&no_html=1&skip_disambig=1")
        let wikiUrl = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(wikiSlug)")

        guard let targetUrl = ddgUrl else {
            completion(AgentActionOutcome(ok: false, message: "Query tidak valid.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
            return
        }
        var req = URLRequest(url: targetUrl)
        req.timeoutInterval = 6.0
        req.setValue("VisiPet/4.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            var lines: [String] = []
            if let data = data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let img = obj["Image"] as? String, !img.isEmpty {
                    let fullImg = img.hasPrefix("http") ? img : "https://duckduckgo.com\(img)"
                    lines.append("![\(q)](\(fullImg))")
                }
                if let abstract = obj["AbstractText"] as? String, !abstract.isEmpty {
                    lines.append(String(abstract.prefix(260)))
                }
                if let srcUrl = obj["AbstractURL"] as? String, !srcUrl.isEmpty {
                    let title = (obj["Heading"] as? String) ?? q
                    lines.append("[\(title)](\(srcUrl))")
                }
            }
            if !lines.isEmpty {
                lines.append("[Cari di Google](https://www.google.com/search?q=\(encoded))")
                completion(AgentActionOutcome(ok: true, message: lines.joined(separator: "\n"), pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
                return
            }
            // Fallback to Wikipedia REST summary for clean photo + excerpt!
            if let wUrl = wikiUrl {
                var wReq = URLRequest(url: wUrl)
                wReq.timeoutInterval = 5.0
                wReq.setValue("VisiPet/4.0", forHTTPHeaderField: "User-Agent")
                URLSession.shared.dataTask(with: wReq) { wData, wResp, _ in
                    let code = (wResp as? HTTPURLResponse)?.statusCode ?? 0
                    if code == 200, let wData = wData, let wObj = try? JSONSerialization.jsonObject(with: wData) as? [String: Any] {
                        var wLines: [String] = []
                        if let thumb = (wObj["thumbnail"] as? [String: Any])?["source"] as? String {
                            wLines.append("![\(q)](\(thumb))")
                        }
                        if let ex = wObj["extract"] as? String, !ex.isEmpty {
                            wLines.append(String(ex.prefix(260)))
                        }
                        if let pageUrl = ((wObj["content_urls"] as? [String: Any])?["desktop"] as? [String: Any])?["page"] as? String {
                            let title = (wObj["title"] as? String) ?? q
                            wLines.append("[\(title) · Wikipedia](\(pageUrl))")
                        }
                        if !wLines.isEmpty {
                            completion(AgentActionOutcome(ok: true, message: wLines.joined(separator: "\n"), pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil))
                            return
                        }
                    }
                    completion(AgentActionOutcome(
                        ok: true,
                        message: "Hasil pencarian untuk **\(q)**:\n[Cari di Google](https://www.google.com/search?q=\(encoded))",
                        pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                        permission: nil, petMoveSpot: nil, petMoveStyle: nil
                    ))
                }.resume()
            } else {
                completion(AgentActionOutcome(
                    ok: true,
                    message: "[Cari '\(q)' di Google](https://www.google.com/search?q=\(encoded))",
                    pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                    permission: nil, petMoveSpot: nil, petMoveStyle: nil
                ))
            }
        }.resume()
    }

    // MARK: - 4. Media & Spotify Control (Auto-Launch + URI/Playlist Play + Track Readback)
    private static func ensureMediaApp(_ preferred: String?) -> String? {
        let pref = (preferred ?? "").lowercased()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName })
        let spotifyInstalled = FileManager.default.fileExists(atPath: "/Applications/Spotify.app")
        let musicInstalled = FileManager.default.fileExists(atPath: "/System/Applications/Music.app") ||
            FileManager.default.fileExists(atPath: "/Applications/Music.app")

        if pref.contains("music") && !pref.contains("spotify") {
            if !running.contains("Music") && musicInstalled {
                _ = openApp("Music")
                Thread.sleep(forTimeInterval: 0.9)
            }
            return musicInstalled || running.contains("Music") ? "Music" : nil
        }
        if pref.contains("spotify") || running.contains("Spotify") || spotifyInstalled {
            if !running.contains("Spotify") && spotifyInstalled {
                _ = openApp("Spotify")
                // Poll briefly up to 2.4s until Spotify is ready to accept AppleScript
                for _ in 0..<8 {
                    Thread.sleep(forTimeInterval: 0.3)
                    let probe = runAppleScript("tell application \"Spotify\" to get player state")
                    if probe.ok { break }
                }
            }
            return spotifyInstalled || running.contains("Spotify") ? "Spotify" : nil
        }
        if running.contains("Music") || musicInstalled {
            return "Music"
        }
        return nil
    }

    private static func extractSpotifyUri(from raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("spotify:") { return s }
        if let range = s.range(of: #"open\.spotify\.com/(?:intl-[a-z]+/)?(track|playlist|album|artist)/([A-Za-z0-9]+)"#, options: .regularExpression) {
            let sub = String(s[range])
            let parts = sub.split(separator: "/").map(String.init)
            if parts.count >= 2 {
                let kind = parts[parts.count - 2]
                let id = parts[parts.count - 1]
                return "spotify:\(kind):\(id)"
            }
        }
        return nil
    }

    private static let spotifyMoodPlaylists: [(keys: [String], uri: String, label: String)] = [
        (["lofi", "lo-fi", "lofi beats", "lo fi"], "spotify:playlist:37i9dQZF1DWWQRwui0ExPn", "Lofi Beats"),
        (["deep focus", "focus", "fokus", "study", "belajar"], "spotify:playlist:37i9dQZF1DWZeKCadgRdKQ", "Deep Focus"),
        (["coding", "code", "programming"], "spotify:playlist:37i9dQZF1DX5trt9i14X7j", "Coding Mode"),
        (["chill", "santai", "relax"], "spotify:playlist:37i9dQZF1DX4WYpdgoIcn6", "Chill Hits"),
        (["jazz", "coffee", "kopi"], "spotify:playlist:37i9dQZF1DX4wta20PHgwo", "Late Night Jazz"),
    ]

    private static func controlMedia(action: String, preferredApp: String? = nil, query: String? = nil) -> AgentActionOutcome {
        let q = (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        switch action {
        case "play_query":
            guard let app = ensureMediaApp(preferredApp ?? "Spotify") else {
                return AgentActionOutcome(ok: false, message: "Spotify tidak ditemukan di Mac ini, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            if app == "Spotify" {
                if let uri = extractSpotifyUri(from: q) {
                    let res = runAppleScript("tell application \"Spotify\" to play track \"\(escapeAppleScriptString(uri))\"")
                    if res.ok {
                        Thread.sleep(forTimeInterval: 0.25)
                        let info = runAppleScript("tell application \"Spotify\" to return (name of current track) & \" — \" & (artist of current track)")
                        let trackLabel = (info.ok && !info.out.isEmpty) ? info.out : uri
                        return AgentActionOutcome(ok: true, message: "Memutar \(trackLabel) di Spotify, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
                    }
                    return AgentActionOutcome(ok: false, message: "Gagal memutar di Spotify (\(res.err)). Cek izin Automation.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)
                }
                let qLow = q.lowercased()
                if let preset = spotifyMoodPlaylists.first(where: { p in p.keys.contains(where: { qLow == $0 || qLow == "\($0) music" || qLow == "musik \($0)" }) }) {
                    let res = runAppleScript("tell application \"Spotify\" to play track \"\(preset.uri)\"")
                    if res.ok {
                        return AgentActionOutcome(ok: true, message: "Memutar playlist \(preset.label) di Spotify, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
                    }
                }
                if !q.isEmpty {
                    let enc = q.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? q
                    if let url = URL(string: "spotify:search:\(enc)") {
                        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
                        return AgentActionOutcome(ok: true, message: "Membuka pencarian '\(q)' di Spotify, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
                    }
                }
            }
            return controlMedia(action: "play", preferredApp: app)

        case "play":
            guard let app = ensureMediaApp(preferredApp) else {
                return AgentActionOutcome(ok: false, message: "Spotify atau Apple Music tidak ditemukan di Mac ini.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            let res = runAppleScript("tell application \"\(app)\" to play")
            if !res.ok {
                return AgentActionOutcome(ok: false, message: "Gagal mengontrol \(app) (\(res.err)). Cek izin Automation di System Settings.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)
            }
            Thread.sleep(forTimeInterval: 0.2)
            let stateRes = runAppleScript("tell application \"\(app)\" to get player state")
            // If Spotify freshly opened with an empty queue (stopped), start Deep Focus playlist so music actually plays!
            if app == "Spotify" && stateRes.out.lowercased().contains("stopped") {
                _ = runAppleScript("tell application \"Spotify\" to play track \"spotify:playlist:37i9dQZF1DWWQRwui0ExPn\"")
                Thread.sleep(forTimeInterval: 0.25)
            }
            let info = runAppleScript("tell application \"\(app)\" to return (name of current track) & \" — \" & (artist of current track)")
            let trackDesc = (info.ok && !info.out.isEmpty) ? "'\(info.out)'" : "musik"
            return AgentActionOutcome(ok: true, message: "Memutar \(trackDesc) di \(app), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)

        case "pause", "stop":
            guard let app = ensureMediaApp(preferredApp) else {
                return AgentActionOutcome(ok: false, message: "Tidak ada pemutar media aktif.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            let res = runAppleScript("tell application \"\(app)\" to pause")
            if res.ok {
                return AgentActionOutcome(ok: true, message: "\(app) dijeda, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            return AgentActionOutcome(ok: false, message: "Gagal menjeda \(app) (\(res.err)).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)

        case "play_pause":
            guard let app = ensureMediaApp(preferredApp) else {
                return AgentActionOutcome(ok: false, message: "Spotify/Music tidak ditemukan.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            let res = runAppleScript("tell application \"\(app)\" to playpause")
            if res.ok {
                Thread.sleep(forTimeInterval: 0.15)
                let st = runAppleScript("tell application \"\(app)\" to get player state").out.lowercased()
                let info = runAppleScript("tell application \"\(app)\" to return (name of current track) & \" — \" & (artist of current track)")
                if st.contains("playing") && info.ok && !info.out.isEmpty {
                    return AgentActionOutcome(ok: true, message: "Memutar '\(info.out)' di \(app), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
                }
                return AgentActionOutcome(ok: true, message: st.contains("paused") ? "\(app) dijeda, Gung." : "Play/pause \(app), Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            return AgentActionOutcome(ok: false, message: "Gagal mengontrol \(app) (\(res.err)). Cek izin Automation.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)

        case "now_playing":
            guard let app = ensureMediaApp(preferredApp) else {
                return AgentActionOutcome(ok: false, message: "Tidak ada pemutar media aktif.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            let info = runAppleScript("tell application \"\(app)\" to return (player state as text) & \"|\" & (name of current track) & \" — \" & (artist of current track)")
            if info.ok && !info.out.isEmpty {
                let parts = info.out.split(separator: "|", maxSplits: 1).map(String.init)
                let stateTxt = parts.first ?? "playing"
                let trackTxt = parts.count > 1 ? parts[1] : info.out
                return AgentActionOutcome(ok: true, message: "Di \(app) (\(stateTxt)): **\(trackTxt)**.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            return AgentActionOutcome(ok: false, message: "Belum ada lagu aktif di \(app).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)

        case "next":
            if let app = ensureMediaApp(preferredApp) {
                let res = runAppleScript("tell application \"\(app)\" to next track")
                if res.ok {
                    Thread.sleep(forTimeInterval: 0.25)
                    let info = runAppleScript("tell application \"\(app)\" to return (name of current track) & \" — \" & (artist of current track)")
                    let detail = (info.ok && !info.out.isEmpty) ? ": '\(info.out)'" : ""
                    return AgentActionOutcome(ok: true, message: "Lanjut ke track berikutnya di \(app)\(detail).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
                }
                return AgentActionOutcome(ok: false, message: "Gagal skip lagu (\(res.err)).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)
            }
        case "prev":
            if let app = ensureMediaApp(preferredApp) {
                let res = runAppleScript("tell application \"\(app)\" to previous track")
                if res.ok {
                    return AgentActionOutcome(ok: true, message: "Kembali ke track sebelumnya di \(app).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
                }
                return AgentActionOutcome(ok: false, message: "Gagal kembali ke lagu sebelumnya (\(res.err)).", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)
            }
        case "vol_up":
            _ = runAppleScript("set curVol to output volume of (get volume settings)\nif curVol > 88 then set curVol to 88\nset volume output volume (curVol + 12)")
            return AgentActionOutcome(ok: true, message: "Volume dinaikkan.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        case "vol_down":
            _ = runAppleScript("set curVol to output volume of (get volume settings)\nif curVol < 12 then set curVol to 12\nset volume output volume (curVol - 12)")
            return AgentActionOutcome(ok: true, message: "Volume diturunkan.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        case "mute":
            _ = runAppleScript("set volume output muted (not (output muted of (get volume settings)))")
            return AgentActionOutcome(ok: true, message: "Mute audio di-toggle.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        default:
            break
        }
        return AgentActionOutcome(ok: false, message: "Tidak ada pemutar media aktif.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
    }

    // MARK: - 5. Native Keyboard Typing & Key Press (CGEvent Unicode — Zero Clipboard Clobber, Password Field Guard!)
    private static func focusTargetAppForTyping(_ targetAppName: String?) -> String? {
        if let raw = targetAppName, !raw.isEmpty {
            let resolved = resolveAppName(raw)
            let opened = openApp(resolved)
            if opened.ok {
                Thread.sleep(forTimeInterval: 0.25)
                return resolved
            }
        }
        let myPid = ProcessInfo.processInfo.processIdentifier
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == myPid {
            if let prev = getLastExternalApp() {
                DispatchQueue.main.async { prev.activate() }
                Thread.sleep(forTimeInterval: 0.20)
                return prev.localizedName
            }
            if let fallback = NSWorkspace.shared.runningApplications.first(where: {
                $0.activationPolicy == .regular && $0.processIdentifier != myPid && !$0.isHidden
            }) {
                DispatchQueue.main.async { fallback.activate() }
                Thread.sleep(forTimeInterval: 0.20)
                return fallback.localizedName
            }
        }
        return NSWorkspace.shared.frontmostApplication?.localizedName
    }

    private static func isFocusedElementSecurePasswordField() -> Bool {
        let sys = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let el = focusedRef else { return false }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let sub = subroleRef as? String, sub == "AXSecureTextField" {
            return true
        }
        return false
    }

    private static func postVirtualKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
    }

    private static func typeText(_ rawText: String, targetAppName: String?, submit: Bool) -> AgentActionOutcome {
        guard !rawText.isEmpty else {
            return AgentActionOutcome(ok: false, message: "Teks yang mau diketik masih kosong, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        guard AXIsProcessTrusted() else {
            return AgentActionOutcome(
                ok: false,
                message: "Butuh izin Accessibility supaya aku bisa mengetik ke aplikasi di Mac kamu, Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: "accessibility", petMoveSpot: nil, petMoveStyle: nil
            )
        }
        let appLabel = focusTargetAppForTyping(targetAppName) ?? "aplikasi aktif"
        if isFocusedElementSecurePasswordField() {
            return AgentActionOutcome(
                ok: false,
                message: "Privacy Guard: aku tidak boleh mengetik otomatis ke kolom password, Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: "policy", petMoveSpot: nil, petMoveStyle: nil
            )
        }
        guard let src = CGEventSource(stateID: .hidSystemState) else {
            return AgentActionOutcome(ok: false, message: "Gagal membuat keyboard event source.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "accessibility", petMoveSpot: nil, petMoveStyle: nil)
        }

        // Send full Unicode text cleanly in reliable 4-unit chunks without overwriting Gung's clipboard!
        let normalized = rawText.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        for (lineIdx, line) in lines.enumerated() {
            let utf16 = Array(line.utf16)
            var idx = 0
            while idx < utf16.count {
                let end = min(utf16.count, idx + 4)
                var chunk = Array(utf16[idx..<end])
                if let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
                   let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) {
                    down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                    up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                    down.post(tap: .cghidEventTap)
                    usleep(4_000)
                    up.post(tap: .cghidEventTap)
                }
                usleep(8_000)
                idx = end
            }
            if lineIdx < lines.count - 1 {
                postVirtualKey(CGKeyCode(kVK_Return))
                usleep(18_000)
            }
        }
        if submit {
            usleep(25_000)
            postVirtualKey(CGKeyCode(kVK_Return))
        }
        let preview = rawText.count > 44 ? String(rawText.prefix(44)) + "…" : rawText
        return AgentActionOutcome(
            ok: true,
            message: "Sudah diketik di \(appLabel): \"\(preview)\"\(submit ? " (+ Enter)" : "").",
            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
            permission: nil, petMoveSpot: nil, petMoveStyle: nil
        )
    }

    private static let keyCodeTable: [String: CGKeyCode] = [
        "enter": CGKeyCode(kVK_Return), "return": CGKeyCode(kVK_Return),
        "tab": CGKeyCode(kVK_Tab), "space": CGKeyCode(kVK_Space),
        "escape": CGKeyCode(kVK_Escape), "esc": CGKeyCode(kVK_Escape),
        "backspace": CGKeyCode(kVK_Delete), "delete": CGKeyCode(kVK_Delete),
        "up": CGKeyCode(kVK_UpArrow), "down": CGKeyCode(kVK_DownArrow),
        "left": CGKeyCode(kVK_LeftArrow), "right": CGKeyCode(kVK_RightArrow),
        "a": CGKeyCode(kVK_ANSI_A), "b": CGKeyCode(kVK_ANSI_B), "c": CGKeyCode(kVK_ANSI_C),
        "d": CGKeyCode(kVK_ANSI_D), "e": CGKeyCode(kVK_ANSI_E), "f": CGKeyCode(kVK_ANSI_F),
        "g": CGKeyCode(kVK_ANSI_G), "h": CGKeyCode(kVK_ANSI_H), "i": CGKeyCode(kVK_ANSI_I),
        "j": CGKeyCode(kVK_ANSI_J), "k": CGKeyCode(kVK_ANSI_K), "l": CGKeyCode(kVK_ANSI_L),
        "m": CGKeyCode(kVK_ANSI_M), "n": CGKeyCode(kVK_ANSI_N), "o": CGKeyCode(kVK_ANSI_O),
        "p": CGKeyCode(kVK_ANSI_P), "q": CGKeyCode(kVK_ANSI_Q), "r": CGKeyCode(kVK_ANSI_R),
        "s": CGKeyCode(kVK_ANSI_S), "t": CGKeyCode(kVK_ANSI_T), "u": CGKeyCode(kVK_ANSI_U),
        "v": CGKeyCode(kVK_ANSI_V), "w": CGKeyCode(kVK_ANSI_W), "x": CGKeyCode(kVK_ANSI_X),
        "y": CGKeyCode(kVK_ANSI_Y), "z": CGKeyCode(kVK_ANSI_Z),
        "0": CGKeyCode(kVK_ANSI_0), "1": CGKeyCode(kVK_ANSI_1), "2": CGKeyCode(kVK_ANSI_2),
        "3": CGKeyCode(kVK_ANSI_3), "4": CGKeyCode(kVK_ANSI_4), "5": CGKeyCode(kVK_ANSI_5),
        "6": CGKeyCode(kVK_ANSI_6), "7": CGKeyCode(kVK_ANSI_7), "8": CGKeyCode(kVK_ANSI_8),
        "9": CGKeyCode(kVK_ANSI_9)
    ]

    private static func pressKey(_ rawKey: String, modifiers: String, targetAppName: String?) -> AgentActionOutcome {
        guard AXIsProcessTrusted() else {
            return AgentActionOutcome(
                ok: false,
                message: "Butuh izin Accessibility supaya aku bisa menekan tombol keyboard, Gung.",
                pendingId: nil, pendingTitle: nil, pendingDetail: nil,
                permission: "accessibility", petMoveSpot: nil, petMoveStyle: nil
            )
        }
        let k = rawKey.lowercased()
        guard let code = keyCodeTable[k] else {
            return AgentActionOutcome(ok: false, message: "Tombol '\(rawKey)' belum dikenali.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        let mLow = modifiers.lowercased()
        var flags: CGEventFlags = []
        if mLow.contains("cmd") || mLow.contains("command") { flags.insert(.maskCommand) }
        if mLow.contains("shift") { flags.insert(.maskShift) }
        if mLow.contains("opt") || mLow.contains("alt") { flags.insert(.maskAlternate) }
        if mLow.contains("ctrl") || mLow.contains("control") { flags.insert(.maskControl) }

        // Block dangerous system force-quit shortcut
        if flags.contains(.maskCommand) && flags.contains(.maskAlternate) && code == CGKeyCode(kVK_Escape) {
            return AgentActionOutcome(ok: false, message: "Shortcut sistem ini diblokir oleh Safety Guard.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "policy", petMoveSpot: nil, petMoveStyle: nil)
        }

        let appLabel = focusTargetAppForTyping(targetAppName) ?? "aplikasi aktif"
        postVirtualKey(code, flags: flags)
        let desc = modifiers.isEmpty ? rawKey : "\(modifiers)+\(rawKey)"
        return AgentActionOutcome(
            ok: true,
            message: "Tombol \(desc) ditekan di \(appLabel), Gung.",
            pendingId: nil, pendingTitle: nil, pendingDetail: nil,
            permission: nil, petMoveSpot: nil, petMoveStyle: nil
        )
    }

    // MARK: - 6. Universal macOS Command & AppleScript Execution (Owner-Commanded Full Freedom!)
    private static func runShellCommand(_ rawCmd: String) -> AgentActionOutcome {
        let cmd = rawCmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else {
            return AgentActionOutcome(ok: false, message: "Command kosong.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        // Only guard against catastrophic accidental disk/home wipes
        let low = cmd.lowercased()
        let catastrophic = ["rm -rf / ", "rm -rf /*", "rm -rf ~", "rm -rf $home", "mkfs.", "dd if=", "> /dev/disk"]
        if catastrophic.contains(where: { low.contains($0) }) {
            return AgentActionOutcome(ok: false, message: "Command destruktif ke root/disk diblokir demi keamanan Mac kamu, Gung.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "policy", petMoveSpot: nil, petMoveStyle: nil)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", "export PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; " + cmd]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let procId = UUID()
        do {
            try proc.run()
            shellLock.lock()
            activeShellProcs[procId] = proc
            shellLock.unlock()
            let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 15.0, execute: killer)
            proc.waitUntilExit()
            killer.cancel()
            shellLock.lock()
            activeShellProcs.removeValue(forKey: procId)
            shellLock.unlock()
            let outStr = (String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let errStr = (String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if proc.terminationStatus == 0 {
                let msg = outStr.isEmpty ? "Command selesai dijalankan, Gung." : "```\n\(String(outStr.prefix(700)))\n```"
                return AgentActionOutcome(ok: true, message: msg, pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
            }
            let detail = errStr.isEmpty ? outStr : errStr
            return AgentActionOutcome(ok: false, message: "Command gagal (exit \(proc.terminationStatus)): \(String(detail.prefix(320)))", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        } catch {
            return AgentActionOutcome(ok: false, message: "Gagal menjalankan command: \(error.localizedDescription)", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
    }

    private static func runCustomAppleScript(_ rawScript: String) -> AgentActionOutcome {
        let src = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !src.isEmpty else {
            return AgentActionOutcome(ok: false, message: "Script AppleScript kosong.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        let res = runAppleScript(src)
        if res.ok {
            let msg = res.out.isEmpty ? "Otomasi macOS selesai dijalankan, Gung." : String(res.out.prefix(600))
            return AgentActionOutcome(ok: true, message: msg, pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: nil, petMoveSpot: nil, petMoveStyle: nil)
        }
        return AgentActionOutcome(ok: false, message: "AppleScript gagal (\(res.err)). Cek izin Automation di System Settings.", pendingId: nil, pendingTitle: nil, pendingDetail: nil, permission: "automation", petMoveSpot: nil, petMoveStyle: nil)
    }
}

// MARK: - Persistent Saved Accounts Store (Remembers recent accounts per provider for 1-click switching!)
enum SavedAccountsStore {
    private static let lock = NSLock()
    private static var storeURL: URL {
        let dir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/VisiPet", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("saved_accounts.json")
    }

    static func loadAll() -> [String: [String]] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    @discardableResult
    static func remember(provider: String, account: String) -> [String: [String]] {
        let clean = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return loadAll() }
        lock.lock()
        defer { lock.unlock() }
        var map = loadLocked()
        var list = map[provider] ?? []
        list.removeAll { $0.lowercased() == clean.lowercased() }
        list.insert(clean, at: 0)
        if list.count > 6 { list = Array(list.prefix(6)) }
        map[provider] = list
        saveLocked(map)
        return map
    }

    @discardableResult
    static func remove(provider: String, account: String) -> [String: [String]] {
        let clean = account.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        defer { lock.unlock() }
        var map = loadLocked()
        var list = map[provider] ?? []
        list.removeAll { $0.lowercased() == clean.lowercased() }
        map[provider] = list
        saveLocked(map)
        return map
    }

    private static func loadLocked() -> [String: [String]] {
        guard let data = try? Data(contentsOf: storeURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else {
            return [:]
        }
        return obj
    }

    private static func saveLocked(_ map: [String: [String]]) {
        if let data = try? JSONSerialization.data(withJSONObject: map, options: [.prettyPrinted]) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }
}
