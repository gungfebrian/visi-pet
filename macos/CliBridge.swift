import Foundation

// Runs official locally-logged-in AI CLIs (agy / Antigravity, codex, gemini, claude) and opt-in screen capture safely.
enum CliBridge {
    private static let procLock = NSLock()
    private static var activeProcs: [String: Process] = [:]

    static func cancelAll() {
        procLock.lock()
        let running = Array(activeProcs.values)
        activeProcs.removeAll()
        procLock.unlock()
        for p in running where p.isRunning {
            p.terminate()
        }
    }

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

    // Opt-in screen snapshot (resized to max 1280px JPEG for low token cost & fast transfer)
    static func captureScreenBase64(completion: @escaping (_ ok: Bool, _ base64: String?, _ filePath: String?, _ error: String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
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
                completion(false, nil, nil, "Izin Screen Recording dibutuhkan jika ingin Visi melihat layar.")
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

    // Execute an official logged-in CLI (antigravity/agy, codex, gemini, claude) non-interactively
    static func runCli(
        cli: String,
        prompt: String,
        model: String?,
        includeScreen: Bool,
        completion: @escaping (_ ok: Bool, _ output: String, _ error: String?) -> Void
    ) {
        let binName = (cli == "antigravity") ? "agy" : cli
        guard let binPath = findBinary(binName) else {
            completion(false, "", "CLI '\(binName)' tidak ditemukan di Mac ini.")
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
                case "antigravity":
                    // Run in temp dir so agy responds quickly without scanning a repo
                    proc.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
                    var args = [
                        "--disable-slash-commands",
                        "--effort", "low",
                        "--print-timeout", "45s",
                        "--output-format", "text"
                    ]
                    if let m = model, !m.isEmpty {
                        args.append(contentsOf: ["--model", m])
                    }
                    let finalPrompt = imagePath != nil
                        ? "Lihat gambar layar ini (\(imagePath!)) lalu jawab: \(prompt)"
                        : prompt
                    args.append("--print=\(finalPrompt)")
                    proc.arguments = args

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
                    completion(false, "", "CLI tidak dikenal: \(cli)")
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
                    completion(false, "", "Gagal menjalankan \(cli): \(error.localizedDescription)")
                    return
                }

                // Timeout guard (60s)
                let killer = DispatchWorkItem {
                    if proc.isRunning { proc.terminate() }
                }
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

                if proc.terminationStatus == 0 && !resultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    completion(true, resultText.trimmingCharacters(in: .whitespacesAndNewlines), nil)
                } else {
                    let msg = stderrText.isEmpty ? "CLI \(cli) keluar dengan kode \(proc.terminationStatus)." : String(stderrText.prefix(320))
                    completion(false, resultText, msg)
                }
            }
        }

        if includeScreen && (cli == "codex" || cli == "antigravity") {
            captureScreenBase64 { ok, _, filePath, _ in
                execute(ok ? filePath : nil)
            }
        } else {
            execute(nil)
        }
    }
}
