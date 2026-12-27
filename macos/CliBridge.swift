import Cocoa
import CoreGraphics
import Foundation

// Runs official locally-logged-in AI CLIs (Antigravity `agy` via pre-warmed stream-json worker,
// plus codex, gemini, claude), account switchers, and opt-in screen capture safely.
enum CliBridge {
    private static let procLock = NSLock()
    private static var activeProcs: [String: Process] = [:]

    // Persistent pre-warmed Antigravity `agy` worker (cuts turn latency from ~7.3s cold to ~1.9-2.2s warm!)
    private static let agyQueue = DispatchQueue(label: "visipet.agy.worker", qos: .userInitiated)
    private static let agyStateLock = NSLock()
    private static var agyProc: Process?
    private static var agyStdin: FileHandle?
    private static var agyStdout: FileHandle?
    private static var agyModel: String = ""
    private static var agyLineBuf = Data()
    private static var agyWarmFlag = false
    private static var agyLastUsedAt: Date = .distantPast

    private static let modelsCacheLock = NSLock()
    private static var cachedAgyModels: [[String: String]] = []
    private static var cachedAgyModelsAt: Date = .distantPast
    private static var cachedAgyEmail: String? = nil
    private static var cachedAgyEmailAt: Date = .distantPast
    private static let agyNotSignedInMessage = "Sesi Antigravity belum login, Gung. Klik **Sign in** di Studio → Brain (atau jalankan `agy login` di Terminal) — aku nggak buka browser otomatis biar nggak ganggu."

    // On-Demand Apple Silicon M5 Native MLX Local LLM (`mlx_lm server`, 0 MB RAM until started!)
    private static let mlxLock = NSLock()
    private static var mlxLaunchID = UUID()
    private static var mlxProc: Process?
    private static var mlxModelId: String = ""
    private static var mlxLastUsedAt: Date = .distantPast
    static let mlxPort: Int = 11435

    static let defaultAntigravityModel = "gemini-helium-low"

    private static let searchPaths = [
        "/Applications/Gemini.app/Contents/Helpers",
        "/Applications/Antigravity.app/Contents/Resources/bin",
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS",
        "/Applications/Codex.app/Contents/Resources",
        NSHomeDirectory() + "/.codex/bin",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        NSHomeDirectory() + "/.local/bin",
        NSHomeDirectory() + "/.gemini/antigravity/bin",
        "/usr/bin",
        "/bin"
    ]

    static func findBinary(_ name: String) -> String? {
        let fm = FileManager.default
        for dir in searchPaths {
            let full = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    static func installedClis() -> [String: Bool] {
        [
            "antigravity": findBinary("agy") != nil,
            "codex": findBinary("codex") != nil,
            "gemini": findBinary("gemini") != nil,
            "claude": findBinary("claude") != nil
        ]
    }

    static func antigravityHooksInstalled() -> Bool {
        let path = NSHomeDirectory() + "/.gemini/config/hooks.json"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return text.contains("visipet")
    }

    static func isAntigravityWarm() -> Bool {
        agyStateLock.lock()
        defer { agyStateLock.unlock() }
        return agyWarmFlag && (agyProc?.isRunning == true)
    }

    static func antigravityWorkerPid() -> Int32? {
        agyStateLock.lock()
        defer { agyStateLock.unlock() }
        guard let p = agyProc, p.isRunning else { return nil }
        return p.processIdentifier
    }

    static func reclaimIdleAntigravity(maxIdleSec: TimeInterval = 480) {
        agyStateLock.lock()
        let running = agyProc?.isRunning == true
        let idle = Date().timeIntervalSince(agyLastUsedAt)
        agyStateLock.unlock()
        if running && idle >= maxIdleSec {
            resetAntigravityWorker(rewarm: false)
        }
    }

    static func fetchAntigravityModels(forceRefresh: Bool = false) -> [[String: String]] {
        modelsCacheLock.lock()
        let fresh = !forceRefresh && !cachedAgyModels.isEmpty && Date().timeIntervalSince(cachedAgyModelsAt) < 600
        let snap = cachedAgyModels
        modelsCacheLock.unlock()
        if fresh { return snap }

        guard let binPath = findBinary("agy") else { return snap }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binPath)
        proc.arguments = ["models"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
        env["NO_COLOR"] = "1"
        env["VISIPET_INTERNAL_AGY"] = "1"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return snap
        }
        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: killer)
        let rawData = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killer.cancel()

        let raw = String(data: rawData, encoding: .utf8) ?? ""
        var parsed: [[String: String]] = []
        var seen = Set<String>()
        for lineSub in raw.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = lineSub.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.contains("\t") else { continue }
            let cols = line.split(separator: "\t", maxSplits: 1)
            guard cols.count == 2 else { continue }
            let id = cols[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let label = cols[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !id.contains(" "), !seen.contains(id) else { continue }
            seen.insert(id)

            var family = label
            var tier = "Default"
            if let open = label.lastIndex(of: "("), let close = label.lastIndex(of: ")"), close > open {
                family = String(label[..<open]).trimmingCharacters(in: .whitespaces)
                tier = String(label[label.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
            }
            if family.hasPrefix("Gemini ") {
                family = String(family.dropFirst("Gemini ".count))
            }
            parsed.append([
                "id": id,
                "label": label,
                "family": family,
                "tier": tier
            ])
        }

        if !parsed.isEmpty {
            modelsCacheLock.lock()
            cachedAgyModels = parsed
            cachedAgyModelsAt = Date()
            modelsCacheLock.unlock()
            return parsed
        }
        return snap
    }

    /// Dynamically reads Gung's live Codex models (e.g. gpt-6.3-astra, gpt-6.2-sol, gpt-6.1-terra, gpt-6-luna)
    /// directly from `~/.codex/models_cache.json` + `~/.codex/config.toml` so new OpenAI/Codex releases appear automatically!
    static func fetchCodexModels() -> [[String: String]] {
        let cachePath = NSHomeDirectory() + "/.codex/models_cache.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: cachePath)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["models"] as? [[String: Any]] else {
            return []
        }

        let allowedEfforts: [(key: String, label: String)] = [
            ("low", "Low"),
            ("medium", "Medium"),
            ("high", "High"),
            ("xhigh", "XHigh")
        ]

        var out: [[String: String]] = []
        var seen = Set<String>()

        for entry in list {
            guard let slug = entry["slug"] as? String, !slug.isEmpty else { continue }
            let visibility = (entry["visibility"] as? String) ?? "list"
            guard visibility == "list" else { continue }

            let rawName = ((entry["display_name"] as? String) ?? slug).trimmingCharacters(in: .whitespacesAndNewlines)
            // Compact clean family badge: "GPT-6.3-Astra" -> "Astra 6.3", "GPT-6.2-Sol" -> "Sol 6.2"
            let family: String
            if let rx = try? NSRegularExpression(pattern: #"^gpt-([0-9.]+)-([a-z0-9]+)$"#, options: [.caseInsensitive]),
               let m = rx.firstMatch(in: slug, range: NSRange(slug.startIndex..., in: slug)),
               let rVer = Range(m.range(at: 1), in: slug),
               let rName = Range(m.range(at: 2), in: slug) {
                let ver = String(slug[rVer])
                let nm = String(slug[rName]).capitalized
                family = "\(nm) \(ver)"
            } else {
                family = rawName.replacingOccurrences(of: "GPT-", with: "").replacingOccurrences(of: "-", with: " ")
            }

            let supported = (entry["supported_reasoning_levels"] as? [[String: Any]])?
                .compactMap { ($0["effort"] as? String)?.lowercased() } ?? []
            let matchingEfforts = allowedEfforts.filter { supported.contains($0.key) }

            if matchingEfforts.isEmpty {
                if !seen.contains(slug) {
                    seen.insert(slug)
                    out.append(["id": slug, "label": rawName, "family": family, "tier": "Auto"])
                }
            } else {
                for eff in matchingEfforts {
                    let fullId = "\(slug):\(eff.key)"
                    guard !seen.contains(fullId) else { continue }
                    seen.insert(fullId)
                    out.append([
                        "id": fullId,
                        "label": "\(rawName) (\(eff.label))",
                        "family": family,
                        "tier": eff.label
                    ])
                }
            }
        }
        return out
    }

    // MARK: - On-Demand Apple Silicon M5 Native MLX Local LLM (`mlx_lm server`, 0 MB idle!)
    private static var voiceLabVenvBin: String {
        let base = ProcessInfo.processInfo.environment["VISIPET_VOICE_LAB"]
            ?? (NSHomeDirectory() + "/Documents/CodingProject/TugasAkhirKIOSK/voice-lab")
        return base + "/.venv/bin"
    }

    static func findMlxBinary() -> String? {
        let fm = FileManager.default
        let candidates = [
            voiceLabVenvBin + "/mlx_lm",
            "/opt/homebrew/bin/mlx_lm",
            "/usr/local/bin/mlx_lm",
            NSHomeDirectory() + "/.local/bin/mlx_lm"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func cachedMlxModels() -> [String] {
        let fm = FileManager.default
        let hub = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".cache/huggingface/hub")
        guard let entries = try? fm.contentsOfDirectory(atPath: hub.path) else { return [] }
        let skipHints = ["omnivoice", "irodori", "tts", "whisper", "stt", "embed", "megadescriptor", "miewid"]
        var found: [String] = []
        for name in entries where name.hasPrefix("models--") {
            let low = name.lowercased()
            if skipHints.contains(where: { low.contains($0) }) { continue }
            guard low.contains("mlx") || low.contains("qwen") || low.contains("gemma") || low.contains("llama") else { continue }
            let parts = name.dropFirst("models--".count).components(separatedBy: "--")
            guard parts.count >= 2 else { continue }
            let repoId = parts[0] + "/" + parts.dropFirst().joined(separator: "--")
            // Verify snapshots dir has files
            let snapDir = hub.appendingPathComponent(name).appendingPathComponent("snapshots")
            if let snaps = try? fm.contentsOfDirectory(atPath: snapDir.path), !snaps.isEmpty {
                found.append(repoId)
            }
        }
        // Prefer clean Qwen3 / Gemma / Llama ordering (fast 4B/8B first for M5!)
        return found.sorted { a, b in
            let rank: (String) -> Int = { s in
                let l = s.lowercased()
                if l.contains("qwen3.5-4b") { return 0 }
                if l.contains("qwen3-4b") && !l.contains("abliterated") { return 1 }
                if l.contains("qwen3.5-9b") { return 2 }
                if l.contains("qwen3-8b") && !l.contains("abliterated") { return 3 }
                if l.contains("llama-3.2-3b") { return 4 }
                if l.contains("gemma-3-12b") { return 5 }
                if l.contains("qwen3-14b") { return 6 }
                return 10
            }
            let ra = rank(a), rb = rank(b)
            return ra != rb ? ra < rb : a < b
        }
    }

    static func mlxWorkerPid() -> Int32? {
        mlxLock.lock()
        defer { mlxLock.unlock() }
        guard let p = mlxProc, p.isRunning else { return nil }
        return p.processIdentifier
    }

    static func touchMlxActivity() {
        mlxLock.lock()
        mlxLastUsedAt = Date()
        mlxLock.unlock()
    }

    static func activeMlxEndpoint() -> (baseUrl: String, model: String)? {
        mlxLock.lock()
        defer { mlxLock.unlock() }
        guard let p = mlxProc, p.isRunning, !mlxModelId.isEmpty else { return nil }
        mlxLastUsedAt = Date()
        return ("http://127.0.0.1:\(mlxPort)", mlxModelId)
    }

    static func reclaimIdleMlx(maxIdleSec: TimeInterval = 360) {
        mlxLock.lock()
        let running = mlxProc?.isRunning == true
        let idle = Date().timeIntervalSince(mlxLastUsedAt)
        mlxLock.unlock()
        if running && idle >= maxIdleSec {
            stopMlxServer { _ in }
        }
    }

    static func checkMlxStatus(completion: @escaping ([String: Any]) -> Void) {
        let installed = findMlxBinary() != nil
        let models = cachedMlxModels()
        let baseUrl = "http://127.0.0.1:\(mlxPort)"
        mlxLock.lock()
        let managedRunning = mlxProc?.isRunning == true
        let activeModel = mlxModelId
        mlxLock.unlock()

        guard let url = URL(string: "\(baseUrl)/v1/models") else {
            completion(["ok": true, "installed": installed, "running": false, "activeModel": "", "models": models, "baseUrl": baseUrl])
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.2
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let reachable = err == nil && (200..<300).contains(code)
            var liveModel = activeModel
            if reachable, let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arr = obj["data"] as? [[String: Any]],
               let firstId = arr.first?["id"] as? String, !firstId.isEmpty {
                liveModel = firstId
            }
            completion([
                "ok": true,
                "installed": installed,
                "running": reachable,
                "starting": managedRunning && !reachable,
                "activeModel": liveModel,
                "models": models,
                "baseUrl": baseUrl
            ])
        }.resume()
    }

    static func startMlxServer(model: String, completion: @escaping ([String: Any]) -> Void) {
        guard let bin = findMlxBinary() else {
            completion(["ok": false, "installed": false, "running": false, "models": cachedMlxModels(), "error": "mlx_lm tidak ditemukan di Mac ini."])
            return
        }
        let targetModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (cachedMlxModels().first ?? "mlx-community/Qwen3-4B-4bit")
            : model.trimmingCharacters(in: .whitespacesAndNewlines)

        mlxLock.lock()
        if let p = mlxProc, p.isRunning, mlxModelId == targetModel {
            mlxLastUsedAt = Date()
            mlxLock.unlock()
            checkMlxStatus(completion: completion)
            return
        }
        if let old = mlxProc, old.isRunning { old.terminate() }
        mlxProc = nil
        mlxModelId = ""
        let launchID = UUID()
        mlxLaunchID = launchID
        mlxLock.unlock()

        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["server", "--model", targetModel, "--host", "127.0.0.1", "--port", "\(mlxPort)"]
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = voiceLabVenvBin + ":" + searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
            proc.environment = env
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            // Stop or a newer start invalidates queued launches before they acquire a process.
            mlxLock.lock()
            guard mlxLaunchID == launchID else {
                mlxLock.unlock()
                completion(["ok": false, "running": false, "error": "Start MLX dibatalkan."])
                return
            }
            do {
                try proc.run()
            } catch {
                mlxLock.unlock()
                completion(["ok": false, "installed": true, "running": false, "models": cachedMlxModels(), "error": "Gagal start MLX server: \(error.localizedDescription)"])
                return
            }

            mlxProc = proc
            mlxModelId = targetModel
            mlxLastUsedAt = Date()
            mlxLock.unlock()

            // Poll /v1/models gently up to 22s until MLX finishes mapping Metal 4 weights into unified memory
            let deadline = Date().addingTimeInterval(22.0)
            func waitReady() {
                checkMlxStatus { res in
                    if (res["running"] as? Bool) == true || Date() >= deadline || !proc.isRunning {
                        completion(res)
                    } else {
                        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.7) {
                            waitReady()
                        }
                    }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                waitReady()
            }
        }
    }

    static func stopMlxServer(completion: @escaping ([String: Any]) -> Void) {
        mlxLock.lock()
        let p = mlxProc
        mlxLaunchID = UUID()
        mlxProc = nil
        mlxModelId = ""
        mlxLock.unlock()
        if let p = p, p.isRunning {
            p.terminate()
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35) {
            checkMlxStatus(completion: completion)
        }
    }

    // MARK: - Owner-Gated Antigravity MCP Delegation & MCP Discovery
    static func listAntigravityMcps() -> [[String: String]] {
        var list: [[String: String]] = []
        var seen = Set<String>()

        if let bin = findBinary("agy") {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["mcp", "list"]
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
            env["NO_COLOR"] = "1"
            env["VISIPET_INTERNAL_AGY"] = "1"
            proc.environment = env
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            proc.standardInput = FileHandle.nullDevice
            if (try? proc.run()) != nil {
                let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: killer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                killer.cancel()

                let rawText = String(data: data, encoding: .utf8) ?? ""
                // Strip any residual ANSI escape sequences
                let text = rawText.replacingOccurrences(
                    of: #"\u{001B}\[[0-9;]*[A-Za-z]"#,
                    with: "",
                    options: .regularExpression
                )
                for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                    let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if line.isEmpty || line.hasPrefix("NAME") || line.hasPrefix("---") { continue }
                    let cols = line.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
                    guard cols.count >= 3 else { continue }
                    let name = String(cols[0])
                    let key = name.lowercased()
                    guard !seen.contains(key) else { continue }
                    seen.insert(key)
                    list.append([
                        "name": name,
                        "type": String(cols[1]),
                        "status": String(cols[2]),
                        "source": "agy"
                    ])
                }
            }
        }

        // Enrich/merge with installed plugin metadata from ~/.gemini/config/plugins/ (folder names ONLY — never read secret tokens!)
        let pluginsDir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".gemini/config/plugins", isDirectory: true)
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(atPath: pluginsDir.path) {
            for entry in entries.sorted() {
                guard !entry.hasPrefix(".") else { continue }
                var isDir: ObjCBool = false
                let fullPath = pluginsDir.appendingPathComponent(entry).path
                guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { continue }
                let key = entry.lowercased()
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                list.append([
                    "name": entry,
                    "type": "plugin",
                    "status": "installed",
                    "source": "gemini-plugin"
                ])
            }
        }

        // Also merge cached Antigravity MCP server directories from ~/.gemini/antigravity/mcp/
        let mcpDir = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".gemini/antigravity/mcp", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(atPath: mcpDir.path) {
            for entry in entries.sorted() {
                guard !entry.hasPrefix(".") else { continue }
                var isDir: ObjCBool = false
                let fullPath = mcpDir.appendingPathComponent(entry).path
                guard fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue else { continue }
                // Normalize "notion_notion" -> "notion", "canva_canva" -> "canva" for deduping
                let parts = entry.split(separator: "_")
                let canonical = (parts.count == 2 && parts[0].lowercased() == parts[1].lowercased())
                    ? String(parts[0])
                    : entry
                let key = canonical.lowercased()
                guard !seen.contains(key) && !seen.contains(entry.lowercased()) else { continue }
                seen.insert(key)
                seen.insert(entry.lowercased())
                list.append([
                    "name": canonical,
                    "type": "mcp",
                    "status": "connected",
                    "source": "antigravity-mcp"
                ])
            }
        }

        return list
    }

    static func runAntigravityAgentTask(
        task: String,
        model: String? = nil,
        fullAccess: Bool = false,
        completion: @escaping (_ ok: Bool, _ output: String, _ error: String?) -> Void
    ) {
        guard let binPath = findBinary("agy") else {
            completion(false, "", "Antigravity CLI (agy) tidak ditemukan.")
            return
        }
        guard isAntigravityAuthenticated() else {
            completion(false, "", agyNotSignedInMessage)
            return
        }
        let effModel = cleanAgyModel(model)
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binPath)
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
            env["NO_COLOR"] = "1"
        env["VISIPET_INTERNAL_AGY"] = "1"
            proc.environment = env
            var args = ["--model", effModel]
            if fullAccess {
                args.append("--dangerously-skip-permissions")
            } else {
                args.append(contentsOf: ["--mode", "accept-edits"])
            }
            args.append(contentsOf: [
                "--print-timeout", "60s",
                "--output-format", "text",
                "--print=\(task)"
            ])
            proc.arguments = args
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            proc.standardInput = FileHandle.nullDevice
            let runKey = UUID().uuidString
            do {
                try proc.run()
                procLock.lock()
                activeProcs[runKey] = proc
                procLock.unlock()
            } catch {
                completion(false, "", "Gagal menjalankan agy MCP: \(error.localizedDescription)")
                return
            }
            let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 65, execute: killer)
            // Drain stdout & stderr concurrently to avoid any 64KB pipe-buffer deadlock!
            let drainGroup = DispatchGroup()
            var outData = Data()
            var errData = Data()
            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                drainGroup.leave()
            }
            drainGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                drainGroup.leave()
            }
            proc.waitUntilExit()
            drainGroup.wait()
            killer.cancel()
            procLock.lock()
            activeProcs.removeValue(forKey: runKey)
            procLock.unlock()
            let out = (String(data: outData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let err = (String(data: errData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if proc.terminationStatus == 0 && !out.isEmpty {
                completion(true, out, nil)
            } else {
                completion(false, out, err.isEmpty ? "Antigravity MCP keluar kode \(proc.terminationStatus)." : String(err.prefix(320)))
            }
        }
    }

    // MARK: - On-Demand Ollama Manager (NEVER auto-starts in background unless explicitly requested!)
    static func isOllamaInstalled() -> Bool {
        findBinary("ollama") != nil || FileManager.default.fileExists(atPath: "/Applications/Ollama.app")
    }

    static func checkOllamaStatus(baseUrl: String, completion: @escaping ([String: Any]) -> Void) {
        let installed = isOllamaInstalled()
        let cleaned = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let root = cleaned.isEmpty ? "http://127.0.0.1:11434" : cleaned
        guard let url = URL(string: "\(root)/api/tags"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            completion(["ok": true, "installed": installed, "running": false, "models": [], "baseUrl": root])
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard err == nil, (200..<300).contains(code), let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(["ok": true, "installed": installed, "running": false, "models": [], "baseUrl": root])
                return
            }
            var models: [String] = []
            if let arr = obj["models"] as? [[String: Any]] {
                for item in arr {
                    if let name = item["name"] as? String, !name.isEmpty {
                        models.append(name)
                    }
                }
            }
            completion(["ok": true, "installed": true, "running": true, "models": models, "baseUrl": root])
        }.resume()
    }

    static func startOllama(baseUrl: String, completion: @escaping ([String: Any]) -> Void) {
        if FileManager.default.fileExists(atPath: "/Applications/Ollama.app") {
            DispatchQueue.main.async {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Ollama.app"))
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.8) {
                checkOllamaStatus(baseUrl: baseUrl, completion: completion)
            }
            return
        }
        guard let bin = findBinary("ollama") else {
            completion(["ok": false, "installed": false, "running": false, "models": [], "error": "Ollama belum terpasang di Mac ini."])
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["serve"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1.4) {
                checkOllamaStatus(baseUrl: baseUrl, completion: completion)
            }
        }
    }

    static func stopOllama(baseUrl: String, completion: @escaping ([String: Any]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            for target in ["ollama", "Ollama"] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
                p.arguments = ["-x", target]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                p.waitUntilExit()
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.4) {
                checkOllamaStatus(baseUrl: baseUrl, completion: completion)
            }
        }
    }

    static func cancelAll() {
        procLock.lock()
        let running = Array(activeProcs.values)
        activeProcs.removeAll()
        procLock.unlock()
        for p in running where p.isRunning {
            p.terminate()
        }
        // Terminate any in-flight warm Antigravity turn so it unblocks immediately
        terminateWarmProcOnly()
    }

    private static func terminateWarmProcOnly() {
        agyStateLock.lock()
        let p = agyProc
        agyWarmFlag = false
        agyStateLock.unlock()
        if let p = p, p.isRunning {
            p.terminate()
        }
    }

    static func resetAntigravityWorker(rewarm: Bool = false, model: String? = nil) {
        terminateWarmProcOnly()
        agyQueue.async {
            cleanupWarmLocked()
            if rewarm {
                _ = ensureWarmWorkerOnQueue(model: cleanAgyModel(model))
            }
        }
    }

    static func warmAntigravity(model: String? = nil) {
        let target = cleanAgyModel(model)
        agyQueue.async {
            _ = ensureWarmWorkerOnQueue(model: target)
        }
    }

    private static func cleanAgyModel(_ model: String?) -> String {
        let m = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? defaultAntigravityModel : m
    }

    private static func cleanupWarmLocked() {
        agyStateLock.lock()
        let p = agyProc
        let stdinH = agyStdin
        agyProc = nil
        agyStdin = nil
        agyStdout = nil
        agyModel = ""
        agyLineBuf.removeAll(keepingCapacity: false)
        agyWarmFlag = false
        agyStateLock.unlock()
        try? stdinH?.close()
        if let p = p, p.isRunning {
            p.terminate()
        }
    }

    private static func readNextLine(from handle: FileHandle) -> String? {
        while true {
            if let nl = agyLineBuf.firstIndex(of: 0x0A) {
                let lineData = agyLineBuf[..<nl]
                agyLineBuf.removeSubrange(...nl)
                return String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let chunk = handle.availableData
            if chunk.isEmpty {
                if !agyLineBuf.isEmpty {
                    let s = String(data: agyLineBuf, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    agyLineBuf.removeAll()
                    return s
                }
                return nil
            }
            agyLineBuf.append(chunk)
        }
    }

    private static func ensureWarmWorkerOnQueue(model: String) -> Bool {
        agyStateLock.lock()
        let alreadyGood = agyWarmFlag && (agyProc?.isRunning == true) && agyModel == model
        agyStateLock.unlock()
        if alreadyGood { return true }

        cleanupWarmLocked()
        guard let binPath = findBinary("agy") else { return false }
        // Never spawn `agy --print=` if signed out -> prevents agy from opening interactive OAuth browser tabs!
        guard isAntigravityAuthenticated() else { return false }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binPath)
        proc.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
        env["NO_COLOR"] = "1"
        env["VISIPET_INTERNAL_AGY"] = "1"
        proc.environment = env
        proc.arguments = [
            "--disable-slash-commands",
            "--model", model,
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--print="
        ]

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return false
        }

        agyStateLock.lock()
        agyProc = proc
        agyStdin = inPipe.fileHandleForWriting
        agyStdout = outPipe.fileHandleForReading
        agyModel = model
        agyLineBuf.removeAll()
        agyWarmFlag = false
        agyStateLock.unlock()

        // Wait for the one-time {"event":"init",...} handshake (max 15s)
        let initKiller = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: initKiller)
        var gotInit = false
        while let line = readNextLine(from: outPipe.fileHandleForReading) {
            if line.isEmpty { continue }
            if let data = line.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["event"] as? String) == "init" {
                gotInit = true
                break
            }
        }
        initKiller.cancel()

        if gotInit && proc.isRunning {
            agyStateLock.lock()
            agyWarmFlag = true
            agyLastUsedAt = Date()
            agyStateLock.unlock()
            return true
        }
        cleanupWarmLocked()
        return false
    }

    private static func runWarmAntigravity(
        prompt: String,
        model: String,
        completion: @escaping (_ ok: Bool, _ output: String, _ error: String?, _ elapsedMs: Int) -> Void
    ) {
        let start = Date()
        agyQueue.async {
            if !isAntigravityAuthenticated() {
                completion(false, "", agyNotSignedInMessage, Int(Date().timeIntervalSince(start) * 1000))
                return
            }
            if !ensureWarmWorkerOnQueue(model: model) {
                // Clean one-shot fallback if stream-json init failed
                runColdAntigravity(prompt: prompt, model: model, start: start, completion: completion)
                return
            }

            agyStateLock.lock()
            let proc = agyProc
            let stdinH = agyStdin
            let stdoutH = agyStdout
            agyStateLock.unlock()

            guard let proc = proc, let stdinH = stdinH, let stdoutH = stdoutH, proc.isRunning else {
                cleanupWarmLocked()
                runColdAntigravity(prompt: prompt, model: model, start: start, completion: completion)
                return
            }

            let payload: [String: Any] = [
                "event": "user",
                "message": ["content": prompt]
            ]
            guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
                  var lineStr = String(data: jsonData, encoding: .utf8) else {
                completion(false, "", "Gagal menyusun permintaan Antigravity.", Int(Date().timeIntervalSince(start) * 1000))
                return
            }
            lineStr.append("\n")

            do {
                try stdinH.write(contentsOf: Data(lineStr.utf8))
            } catch {
                cleanupWarmLocked()
                runColdAntigravity(prompt: prompt, model: model, start: start, completion: completion)
                return
            }

            let turnKiller = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 45, execute: turnKiller)

            var responseText = ""
            var errorText: String? = nil
            var gotResult = false

            while let line = readNextLine(from: stdoutH) {
                if line.isEmpty { continue }
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let ev = obj["event"] as? String else { continue }
                if ev == "result" {
                    gotResult = true
                    if let res = obj["result"] as? [String: Any] {
                        let status = (res["status"] as? String) ?? ""
                        responseText = ((res["response"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let err = (res["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                        if status == "ERROR" || (err != nil && !err!.isEmpty) {
                            errorText = err ?? "Antigravity mengembalikan error."
                        }
                    }
                    break
                }
            }
            turnKiller.cancel()

            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            agyStateLock.lock()
            agyLastUsedAt = Date()
            agyStateLock.unlock()
            if gotResult && errorText == nil && !responseText.isEmpty {
                completion(true, responseText, nil, elapsed)
            } else {
                cleanupWarmLocked()
                // Schedule quiet re-warm for the next turn
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                    warmAntigravity(model: model)
                }
                completion(false, responseText, errorText ?? "Permintaan Antigravity dibatalkan atau terputus.", elapsed)
            }
        }
    }

    private static func runColdAntigravity(
        prompt: String,
        model: String,
        start: Date,
        completion: @escaping (_ ok: Bool, _ output: String, _ error: String?, _ elapsedMs: Int) -> Void
    ) {
        guard let binPath = findBinary("agy") else {
            completion(false, "", "CLI 'agy' tidak ditemukan di Mac ini.", Int(Date().timeIntervalSince(start) * 1000))
            return
        }
        guard isAntigravityAuthenticated() else {
            completion(false, "", agyNotSignedInMessage, Int(Date().timeIntervalSince(start) * 1000))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binPath)
            proc.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
            env["NO_COLOR"] = "1"
        env["VISIPET_INTERNAL_AGY"] = "1"
            proc.environment = env
            proc.arguments = [
                "--disable-slash-commands",
                "--model", model,
                "--print-timeout", "45s",
                "--output-format", "text",
                "--print=\(prompt)"
            ]
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            proc.standardInput = Pipe()

            let key = UUID().uuidString
            do {
                try proc.run()
                procLock.lock()
                activeProcs[key] = proc
                procLock.unlock()
            } catch {
                completion(false, "", "Gagal menjalankan Antigravity: \(error.localizedDescription)", Int(Date().timeIntervalSince(start) * 1000))
                return
            }

            let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 55, execute: killer)
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            killer.cancel()
            procLock.lock()
            activeProcs.removeValue(forKey: key)
            procLock.unlock()

            let out = (String(data: outData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let err = (String(data: errData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            if proc.terminationStatus == 0 && !out.isEmpty {
                completion(true, out, nil, elapsed)
            } else {
                completion(false, out, err.isEmpty ? "Antigravity keluar dengan kode \(proc.terminationStatus)." : String(err.prefix(320)), elapsed)
            }
        }
    }

    static func clearCachedAccountEmail() {
        modelsCacheLock.lock()
        cachedAgyEmail = nil
        cachedAgyEmailAt = .distantPast
        modelsCacheLock.unlock()
    }

    static func isAntigravityAuthenticated() -> Bool {
        modelsCacheLock.lock()
        let cached = cachedAgyEmail
        let age = Date().timeIntervalSince(cachedAgyEmailAt)
        modelsCacheLock.unlock()
        if let email = cached {
            let ttl: TimeInterval = email.isEmpty ? 15 : 90
            if age < ttl {
                return !email.isEmpty
            }
        }
        return !antigravityAccountEmail(forceRefresh: true).isEmpty
    }

    static func antigravityAccountEmail(forceRefresh: Bool = false) -> String {
        modelsCacheLock.lock()
        if !forceRefresh, let cached = cachedAgyEmail {
            let ttl: TimeInterval = cached.isEmpty ? 15 : 90
            if Date().timeIntervalSince(cachedAgyEmailAt) < ttl {
                modelsCacheLock.unlock()
                return cached
            }
        }
        modelsCacheLock.unlock()

        guard let binPath = findBinary("agy") else { return "" }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binPath)
        proc.arguments = ["login", "--status"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return ""
        }
        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        killer.cancel()
        let text = String(data: data, encoding: .utf8) ?? ""
        var email = ""
        if let range = text.range(of: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, options: .regularExpression) {
            email = String(text[range])
        }
        modelsCacheLock.lock()
        cachedAgyEmail = email
        cachedAgyEmailAt = Date()
        modelsCacheLock.unlock()
        if !email.isEmpty {
            SavedAccountsStore.remember(provider: "antigravity", account: email)
        }
        return email
    }

    // Account Switcher helpers (remembers last accounts & copies target email to clipboard for 1-click official login!)
    static func switchAccount(provider: String, targetAccount: String? = nil) {
        let target = (targetAccount ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !target.isEmpty {
            SavedAccountsStore.remember(provider: provider, account: target)
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(target, forType: .string)
            }
        }
        switch provider {
        case "antigravity":
            clearCachedAccountEmail()
            resetAntigravityWorker(rewarm: false)
            let agyBin = findBinary("agy") ?? "/Applications/Gemini.app/Contents/Helpers/agy"
            let banner = target.isEmpty
                ? "echo 'Switching Antigravity account...'"
                : "echo 'Switching Antigravity -> \(target) (copied to clipboard!)'"
            let cmd = "\(banner); \"\(agyBin)\" logout; \"\(agyBin)\" login && curl -s -X POST http://127.0.0.1:4789/reset-worker >/dev/null && echo 'VisiPet synced!'"
            openAppOrScript(appPath: nil, terminalCmd: cmd)
        case "reset-worker":
            clearCachedAccountEmail()
            resetAntigravityWorker(rewarm: true)
        case "codex":
            let codexBin = findBinary("codex") ?? "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
            openAppOrScript(appPath: nil, terminalCmd: "\"\(codexBin)\" logout; \"\(codexBin)\" login")
        case "gemini":
            openAppOrScript(appPath: nil, terminalCmd: "gemini")
        case "claude":
            openAppOrScript(appPath: nil, terminalCmd: "claude /login")
        case "github":
            let cmd = target.isEmpty ? "gh auth switch || gh auth login" : "gh auth switch -u \"\(target)\" || gh auth login"
            openAppOrScript(appPath: nil, terminalCmd: cmd)
        default:
            break
        }
    }

    private static func openAppOrScript(appPath: String?, terminalCmd: String?) {
        if let path = appPath {
            DispatchQueue.main.async {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            }
            return
        }
        guard let cmd = terminalCmd else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let script = """
            tell application "Terminal"
                activate
                do script "\(escaped)"
            end tell
            """
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
        }
    }

    // Opt-in screen snapshot (resized to max 1280px JPEG for low token cost & fast transfer)
    static func captureScreenBase64(completion: @escaping (_ ok: Bool, _ base64: String?, _ filePath: String?, _ error: String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            if !CGPreflightScreenCaptureAccess() {
                completion(false, nil, nil, "PERMISSION_SCREEN:Izin Screen Recording dibutuhkan agar Visi bisa melihat layar.")
                return
            }

            let tmpRaw = NSTemporaryDirectory() + "visipet-screen-\(UUID().uuidString).png"
            let tmpJpg = NSTemporaryDirectory() + "visipet-screen-\(UUID().uuidString).jpg"

            let cap = Process()
            cap.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            cap.arguments = ["-x", "-m", tmpRaw]
            do {
                try cap.run()
                cap.waitUntilExit()
            } catch {
                completion(false, nil, nil, "Gagal memanggil screencapture: \(error.localizedDescription)")
                return
            }

            guard cap.terminationStatus == 0, FileManager.default.fileExists(atPath: tmpRaw) else {
                completion(false, nil, nil, "PERMISSION_SCREEN:Izin Screen Recording dibutuhkan agar Visi bisa melihat layar.")
                return
            }

            let sips = Process()
            sips.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
            sips.arguments = ["-Z", "1280", "-s", "format", "jpeg", "-s", "formatOptions", "72", tmpRaw, "--out", tmpJpg]
            sips.standardOutput = Pipe()
            sips.standardError = Pipe()
            try? sips.run()
            sips.waitUntilExit()
            try? FileManager.default.removeItem(atPath: tmpRaw)

            guard let data = try? Data(contentsOf: URL(fileURLWithPath: tmpJpg)) else {
                completion(false, nil, nil, "Gagal memproses screenshot.")
                return
            }
            completion(true, data.base64EncodedString(), tmpJpg, nil)
        }
    }

    // Execute an official logged-in CLI (antigravity/agy, codex, gemini, claude) with measured latency
    static func runCliTimed(
        cli: String,
        prompt: String,
        model: String?,
        includeScreen: Bool,
        completion: @escaping (_ ok: Bool, _ output: String, _ error: String?, _ elapsedMs: Int) -> Void
    ) {
        if cli == "antigravity" {
            let effModel = cleanAgyModel(model)
            if includeScreen {
                captureScreenBase64 { ok, _, filePath, err in
                    guard ok, let imgPath = filePath else {
                        completion(false, "", err ?? "PERMISSION_SCREEN:Izin Screen Recording dibutuhkan.", 0)
                        return
                    }
                    let screenPrompt = "Lihat screenshot layar di \(imgPath) lalu jawab singkat sesuai instruksi: \(prompt)"
                    runWarmAntigravity(prompt: screenPrompt, model: effModel) { ok2, out, err2, ms in
                        try? FileManager.default.removeItem(atPath: imgPath)
                        completion(ok2, out, err2, ms)
                    }
                }
            } else {
                runWarmAntigravity(prompt: prompt, model: effModel, completion: completion)
            }
            return
        }

        let start = Date()
        guard let binPath = findBinary(cli) else {
            completion(false, "", "CLI '\(cli)' tidak ditemukan di Mac ini.", 0)
            return
        }

        let execute: (String?) -> Void = { imagePath in
            DispatchQueue.global(qos: .userInitiated).async {
                defer {
                    if let p = imagePath { try? FileManager.default.removeItem(atPath: p) }
                }
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: binPath)
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
                env["NO_COLOR"] = "1"
        env["VISIPET_INTERNAL_AGY"] = "1"
                proc.environment = env

                var outFile: String?
                defer {
                    if let f = outFile { try? FileManager.default.removeItem(atPath: f) }
                }

                switch cli {
                case "codex":
                    let tmpOut = NSTemporaryDirectory() + "visipet-codex-out-\(UUID().uuidString).txt"
                    outFile = tmpOut
                    // Do NOT lock `--output-schema` to reply-only so Codex (e.g. gpt-6.3-astra) can return full agent `action`/`args` JSON too!
                    var args = [
                        "exec",
                        "--skip-git-repo-check",
                        "--ephemeral",
                        "-s", "read-only",
                        "-o", tmpOut
                    ]
                    if let rawM = model?.trimmingCharacters(in: .whitespacesAndNewlines), !rawM.isEmpty {
                        let parts = rawM.split(separator: ":", maxSplits: 1).map(String.init)
                        let slug = parts[0]
                        if !slug.isEmpty {
                            args.append(contentsOf: ["-m", slug])
                        }
                        if parts.count == 2 && !parts[1].isEmpty {
                            args.append(contentsOf: ["-c", "model_reasoning_effort=\(parts[1])"])
                        }
                    }
                    if let img = imagePath {
                        args.append(contentsOf: ["-i", img])
                    }
                    args.append(prompt)
                    proc.arguments = args

                case "gemini":
                    var args = ["-p", prompt]
                    if let m = model, !m.isEmpty {
                        args.append(contentsOf: ["-m", m])
                    }
                    proc.arguments = args

                case "claude":
                    var args = ["-p", prompt]
                    if let m = model, !m.isEmpty {
                        args.append(contentsOf: ["--model", m])
                    }
                    proc.arguments = args

                default:
                    completion(false, "", "CLI tidak dikenal: \(cli)", 0)
                    return
                }

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe
                proc.standardInput = FileHandle.nullDevice

                let runKey = UUID().uuidString
                do {
                    try proc.run()
                    procLock.lock()
                    activeProcs[runKey] = proc
                    procLock.unlock()
                } catch {
                    completion(false, "", "Gagal menjalankan \(cli): \(error.localizedDescription)", Int(Date().timeIntervalSince(start) * 1000))
                    return
                }

                let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: killer)
                // Drain stdout & stderr concurrently before waitUntilExit() to prevent 64KB pipe deadlock!
                let drainGroup = DispatchGroup()
                var stdoutData = Data()
                var stderrData = Data()
                drainGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    drainGroup.leave()
                }
                drainGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    drainGroup.leave()
                }
                proc.waitUntilExit()
                drainGroup.wait()
                killer.cancel()
                procLock.lock()
                activeProcs.removeValue(forKey: runKey)
                procLock.unlock()

                let stderrText = String(data: stderrData, encoding: .utf8) ?? ""
                var resultText = ""
                if let f = outFile, let saved = try? String(contentsOfFile: f, encoding: .utf8), !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    resultText = saved
                } else {
                    resultText = String(data: stdoutData, encoding: .utf8) ?? ""
                }

                let elapsed = Int(Date().timeIntervalSince(start) * 1000)
                if proc.terminationStatus == 0 && !resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    completion(true, resultText.trimmingCharacters(in: .whitespacesAndNewlines), nil, elapsed)
                } else {
                    let msg = stderrText.isEmpty ? "CLI \(cli) keluar dengan kode \(proc.terminationStatus)." : String(stderrText.prefix(320))
                    completion(false, resultText, msg, elapsed)
                }
            }
        }

        if includeScreen && cli == "codex" {
            captureScreenBase64 { ok, _, filePath, err in
                if !ok {
                    completion(false, "", err ?? "PERMISSION_SCREEN:Izin Screen Recording dibutuhkan.", 0)
                    return
                }
                execute(filePath)
            }
        } else {
            execute(nil)
        }
    }
}
