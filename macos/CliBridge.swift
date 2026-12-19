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

    static let defaultAntigravityModel = "gemini-helium-low"

    private static let searchPaths = [
        "/Applications/Gemini.app/Contents/Helpers",
        "/Applications/Antigravity.app/Contents/Resources/bin",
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

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binPath)
        proc.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
        env["NO_COLOR"] = "1"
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
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binPath)
            proc.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = searchPaths.joined(separator: ":") + ":" + (env["PATH"] ?? "")
            env["NO_COLOR"] = "1"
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
            proc.waitUntilExit()
            killer.cancel()
            procLock.lock()
            activeProcs.removeValue(forKey: key)
            procLock.unlock()

            let out = (String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let err = (String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            if proc.terminationStatus == 0 && !out.isEmpty {
                completion(true, out, nil, elapsed)
            } else {
                completion(false, out, err.isEmpty ? "Antigravity keluar dengan kode \(proc.terminationStatus)." : String(err.prefix(320)), elapsed)
            }
        }
    }

    static func antigravityAccountEmail() -> String {
        guard let binPath = findBinary("agy") else { return "" }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binPath)
        proc.arguments = ["login", "--status"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
        } catch {
            return ""
        }
        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: killer)
        proc.waitUntilExit()
        killer.cancel()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if let range = text.range(of: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, options: .regularExpression) {
            return String(text[range])
        }
        return ""
    }

    // Account Switcher helpers (uses official interactive apps/CLIs — never touches tokens directly!)
    static func switchAccount(provider: String) {
        switch provider {
        case "antigravity":
            resetAntigravityWorker(rewarm: false)
            let agyBin = findBinary("agy") ?? "/Applications/Gemini.app/Contents/Helpers/agy"
            let cmd = "\"\(agyBin)\" logout; \"\(agyBin)\" login && curl -s -X POST http://127.0.0.1:4789/reset-worker >/dev/null && echo 'VisiPet synced with new Antigravity account!'"
            openAppOrScript(appPath: nil, terminalCmd: cmd)
        case "reset-worker":
            resetAntigravityWorker(rewarm: true)
        case "codex":
            openAppOrScript(appPath: nil, terminalCmd: "codex logout; codex login")
        case "gemini":
            openAppOrScript(appPath: nil, terminalCmd: "gemini")
        case "claude":
            openAppOrScript(appPath: nil, terminalCmd: "claude /login")
        case "github":
            openAppOrScript(appPath: nil, terminalCmd: "gh auth switch || gh auth login")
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
                proc.environment = env

                var outFile: String?
                var schemaFile: String?
                defer {
                    if let f = outFile { try? FileManager.default.removeItem(atPath: f) }
                    if let s = schemaFile { try? FileManager.default.removeItem(atPath: s) }
                }

                switch cli {
                case "codex":
                    let tmpOut = NSTemporaryDirectory() + "visipet-codex-out-\(UUID().uuidString).txt"
                    let tmpSchema = NSTemporaryDirectory() + "visipet-codex-schema-\(UUID().uuidString).json"
                    outFile = tmpOut
                    schemaFile = tmpSchema
                    let schemaJson = """
                    {
                      "type": "object",
                      "properties": {
                        "reply": { "type": "string" },
                        "pleasure": { "type": "number" },
                        "arousal": { "type": "number" },
                        "dominance": { "type": "number" },
                        "gesture": { "type": "string" }
                      },
                      "required": ["reply", "pleasure", "arousal", "dominance", "gesture"],
                      "additionalProperties": false
                    }
                    """
                    try? schemaJson.write(toFile: tmpSchema, atomically: true, encoding: .utf8)
                    var args = [
                        "exec",
                        "--skip-git-repo-check",
                        "--ephemeral",
                        "-s", "read-only",
                        "--output-schema", tmpSchema,
                        "-o", tmpOut
                    ]
                    if let m = model, !m.isEmpty {
                        args.append(contentsOf: ["-m", m])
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
                proc.standardInput = Pipe()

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
                proc.waitUntilExit()
                killer.cancel()
                procLock.lock()
                activeProcs.removeValue(forKey: runKey)
                procLock.unlock()

                let stderrText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                var resultText = ""
                if let f = outFile, let saved = try? String(contentsOfFile: f, encoding: .utf8), !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    resultText = saved
                } else {
                    resultText = String(data: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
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
