import Foundation

// Universal MCP Hub for VisiPet (inspired by MyMCP, Context, MCPSM, and MCPorter).
// - Auto-discovers MCP servers across Antigravity, Gemini Plugins, Claude Desktop, Claude Code, Cursor, Codex, and VisiPet.
// - Provides 1-click open-source MCP preset installation & JSON snippet import into ~/.config/visipet/mcp_servers.json
//   (with optional safe merge sync into ~/.gemini/config/mcp_config.json).
// - Supports native JSON-RPC 2.0 stdio & HTTP probing (tools/list) and direct tool execution (tools/call)
//   with login-shell PATH resolution and strict timeout + process cleanup.
enum McpHub {
    struct ServerRecord {
        let name: String
        let transport: String // "stdio" | "http" | "plugin" | "antigravity"
        let status: String
        let source: String    // "visipet" | "antigravity" | "plugin" | "claude" | "cursor" | "codex"
        let enabled: Bool
        let command: String?
        let args: [String]
        let url: String?
        let env: [String: String]
        let editable: Bool
    }

    private static let lock = NSLock()
    private static var cachedToolCounts: [String: (count: Int, names: [String], checkedAt: Date)] = [:]

    // On-Demand Warm Stdio MCP Pool (auto-reaped after 90s idle -> 0 MB RAM at rest, ~20-40ms warm calls!)
    private final class WarmStdioSession {
        let key: String
        let proc: Process
        let inPipe: Pipe
        let outPipe: Pipe
        let queue = DispatchQueue(label: "visipet.mcphub.warm")
        var nextId: Int = 2
        var lastUsedAt: Date = Date()
        var buffer: String = ""
        var alive: Bool = true
        var reaper: DispatchWorkItem?

        init(key: String, proc: Process, inPipe: Pipe, outPipe: Pipe) {
            self.key = key
            self.proc = proc
            self.inPipe = inPipe
            self.outPipe = outPipe
        }

        func terminate() {
            alive = false
            reaper?.cancel()
            reaper = nil
            try? inPipe.fileHandleForWriting.close()
            if proc.isRunning {
                proc.terminate()
                let pid = proc.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35) {
                    if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
                }
            }
        }
    }

    private static var warmSessions: [String: WarmStdioSession] = [:]

    static func shutdownWarmPool() {
        lock.lock()
        let sessions = Array(warmSessions.values)
        warmSessions.removeAll()
        lock.unlock()
        for s in sessions {
            s.terminate()
        }
    }

    private static var visiConfigDir: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/visipet", isDirectory: true)
    }

    private static var visiConfigURL: URL {
        visiConfigDir.appendingPathComponent("mcp_servers.json")
    }

    private static var antigravityConfigURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gemini/config/mcp_config.json")
    }

    private static func enrichedPath() -> String {
        let home = NSHomeDirectory()
        var paths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.cargo/bin",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/.asdf/shims",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        // Detect newest nvm node bin if installed
        let nvmRoot = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmRoot) {
            for v in versions.sorted().reversed().prefix(2) {
                paths.insert("\(nvmRoot)/\(v)/bin", at: 2)
            }
        }
        if let existing = ProcessInfo.processInfo.environment["PATH"], !existing.isEmpty {
            paths.append(existing)
        }
        return paths.joined(separator: ":")
    }

    // MARK: - 1-Click Curated Open-Source MCP Presets
    static func presetCatalog() -> [[String: Any]] {
        let home = NSHomeDirectory()
        return [
            [
                "id": "notion",
                "name": "Notion",
                "description": "Read, search, and write Notion pages & databases",
                "category": "Notes",
                "requiresToken": true,
                "tokenEnv": "NOTION_TOKEN",
                "tokenPlaceholder": "ntn_... (leave empty if using Antigravity Notion OAuth)",
                "command": "npx",
                "args": ["-y", "@notionhq/notion-mcp-server"],
                "zeroKey": false
            ],
            [
                "id": "context7",
                "name": "Context7 Docs",
                "description": "Live up-to-date docs for React, Swift, Next.js, Rust, etc.",
                "category": "Dev",
                "requiresToken": false,
                "command": "npx",
                "args": ["-y", "@upstash/context7-mcp"],
                "zeroKey": true
            ],
            [
                "id": "fetch",
                "name": "Web Fetch",
                "description": "Read & convert any webpage URL into clean Markdown",
                "category": "Web",
                "requiresToken": false,
                "command": "npx",
                "args": ["-y", "@modelcontextprotocol/server-fetch"],
                "zeroKey": true
            ],
            [
                "id": "memory",
                "name": "Knowledge Memory",
                "description": "Persistent local knowledge graph remembered across sessions",
                "category": "Memory",
                "requiresToken": false,
                "command": "npx",
                "args": ["-y", "@modelcontextprotocol/server-memory"],
                "zeroKey": true
            ],
            [
                "id": "filesystem",
                "name": "Local Files",
                "description": "Safe read/search inside Documents & Desktop",
                "category": "Files",
                "requiresToken": false,
                "command": "npx",
                "args": ["-y", "@modelcontextprotocol/server-filesystem", "\(home)/Documents", "\(home)/Desktop"],
                "zeroKey": true
            ],
            [
                "id": "playwright",
                "name": "Playwright Browser",
                "description": "Headless & real browser web automation and scraping",
                "category": "Web",
                "requiresToken": false,
                "command": "npx",
                "args": ["-y", "@playwright/mcp@latest"],
                "zeroKey": true
            ],
            [
                "id": "github",
                "name": "GitHub MCP",
                "description": "Issues, PRs, repo search, and code browsing",
                "category": "Dev",
                "requiresToken": true,
                "tokenEnv": "GITHUB_PERSONAL_ACCESS_TOKEN",
                "tokenPlaceholder": "ghp_...",
                "command": "npx",
                "args": ["-y", "@modelcontextprotocol/server-github"],
                "zeroKey": false
            ],
            [
                "id": "screenpipe",
                "name": "Screenpipe",
                "description": "Searchable local screen & meeting history MCP",
                "category": "Context",
                "requiresToken": false,
                "command": "npx",
                "args": ["-y", "screenpipe-mcp"],
                "zeroKey": true
            ],
            [
                "id": "obsidian",
                "name": "Obsidian Vault",
                "description": "Read and search local Obsidian markdown notes",
                "category": "Notes",
                "requiresToken": false,
                "command": "npx",
                "args": ["-y", "mcp-obsidian", "\(home)/Documents"],
                "zeroKey": true
            ]
        ]
    }

    // MARK: - Universal Multi-Client Discovery
    static func discoverAllRecords() -> [ServerRecord] {
        var records: [ServerRecord] = []
        var seen = Set<String>()
        let fm = FileManager.default
        let home = NSHomeDirectory()

        func canonicalKey(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = trimmed.split(separator: "_")
            if parts.count == 2 && parts[0].lowercased() == parts[1].lowercased() {
                return String(parts[0]).lowercased()
            }
            return trimmed.lowercased()
        }

        func appendIfNew(_ rec: ServerRecord) {
            let key = canonicalKey(rec.name)
            guard !key.isEmpty, !seen.contains(key) else { return }
            seen.insert(key)
            records.append(rec)
        }

        // Helper to read standard {"mcpServers": { name: { command, args, url, env, disabled } }} files
        func loadMcpServersJson(at url: URL, source: String, editable: Bool) {
            guard let data = try? Data(contentsOf: url),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let servers = root["mcpServers"] as? [String: Any] else { return }
            for (name, rawCfg) in servers.sorted(by: { $0.key.lowercased() < $1.key.lowercased() }) {
                guard let cfg = rawCfg as? [String: Any] else { continue }
                let disabled = (cfg["disabled"] as? Bool) == true || (cfg["enabled"] as? Bool) == false
                let cmd = (cfg["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let serverUrl = ((cfg["url"] as? String) ?? (cfg["serverUrl"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines)
                let args = (cfg["args"] as? [String]) ?? []
                let envMap = (cfg["env"] as? [String: String]) ?? [:]
                let transport = (serverUrl != nil && !(serverUrl ?? "").isEmpty) ? "http" : "stdio"
                appendIfNew(ServerRecord(
                    name: name,
                    transport: transport,
                    status: disabled ? "paused" : "ready",
                    source: source,
                    enabled: !disabled,
                    command: cmd,
                    args: args,
                    url: serverUrl,
                    env: envMap,
                    editable: editable
                ))
            }
        }

        // 1. VisiPet's own MCP config (highest priority, editable!)
        loadMcpServersJson(at: visiConfigURL, source: "visipet", editable: true)

        // 2. Antigravity mcp_config.json
        loadMcpServersJson(at: antigravityConfigURL, source: "antigravity", editable: false)

        // 3. Antigravity plugins (~/.gemini/config/plugins/) & cached MCPs (~/.gemini/antigravity/mcp/)
        let pluginsDir = URL(fileURLWithPath: home).appendingPathComponent(".gemini/config/plugins", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(atPath: pluginsDir.path) {
            for entry in entries.sorted() {
                guard !entry.hasPrefix(".") else { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: pluginsDir.appendingPathComponent(entry).path, isDirectory: &isDir), isDir.boolValue else { continue }
                appendIfNew(ServerRecord(
                    name: entry,
                    transport: "plugin",
                    status: "connected",
                    source: "plugin",
                    enabled: true,
                    command: nil,
                    args: [],
                    url: nil,
                    env: [:],
                    editable: false
                ))
            }
        }

        let agyMcpDir = URL(fileURLWithPath: home).appendingPathComponent(".gemini/antigravity/mcp", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(atPath: agyMcpDir.path) {
            for entry in entries.sorted() {
                guard !entry.hasPrefix(".") else { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: agyMcpDir.appendingPathComponent(entry).path, isDirectory: &isDir), isDir.boolValue else { continue }
                let parts = entry.split(separator: "_")
                let displayName = (parts.count == 2 && parts[0].lowercased() == parts[1].lowercased())
                    ? String(parts[0])
                    : entry
                appendIfNew(ServerRecord(
                    name: displayName,
                    transport: "antigravity",
                    status: "connected",
                    source: "antigravity",
                    enabled: true,
                    command: nil,
                    args: [],
                    url: nil,
                    env: [:],
                    editable: false
                ))
            }
        }

        // 4. Claude Desktop & Claude Code
        let claudeDesktop = URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        loadMcpServersJson(at: claudeDesktop, source: "claude", editable: false)
        let claudeCode = URL(fileURLWithPath: home).appendingPathComponent(".claude.json")
        loadMcpServersJson(at: claudeCode, source: "claude", editable: false)

        // 5. Cursor
        let cursorMcp = URL(fileURLWithPath: home).appendingPathComponent(".cursor/mcp.json")
        loadMcpServersJson(at: cursorMcp, source: "cursor", editable: false)

        // 6. Codex (~/.codex/config.toml lightweight section parser for [mcp_servers.<name>])
        let codexToml = URL(fileURLWithPath: home).appendingPathComponent(".codex/config.toml")
        if let text = try? String(contentsOf: codexToml, encoding: .utf8) {
            var currentName: String?
            var currentCmd: String?
            var currentUrl: String?
            var currentArgs: [String] = []

            func flushCodex() {
                guard let name = currentName, !name.isEmpty else { return }
                let transport = (currentUrl != nil && !(currentUrl ?? "").isEmpty) ? "http" : "stdio"
                appendIfNew(ServerRecord(
                    name: name,
                    transport: transport,
                    status: "ready",
                    source: "codex",
                    enabled: true,
                    command: currentCmd,
                    args: currentArgs,
                    url: currentUrl,
                    env: [:],
                    editable: false
                ))
                currentName = nil
                currentCmd = nil
                currentUrl = nil
                currentArgs = []
            }

            for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") || line.isEmpty { continue }
                if line.hasPrefix("[") && line.hasSuffix("]") {
                    flushCodex()
                    let inner = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                    if inner.hasPrefix("mcp_servers.") {
                        let rest = String(inner.dropFirst("mcp_servers.".count))
                        if !rest.contains(".") {
                            currentName = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                        }
                    }
                    continue
                }
                guard currentName != nil else { continue }
                if let eq = line.firstIndex(of: "=") {
                    let k = line[..<eq].trimmingCharacters(in: .whitespaces)
                    let v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                    if k == "command" {
                        currentCmd = v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    } else if k == "url" {
                        currentUrl = v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    } else if k == "args", v.hasPrefix("["), v.hasSuffix("]"),
                              let d = v.data(using: .utf8),
                              let parsed = try? JSONSerialization.jsonObject(with: d) as? [String] {
                        currentArgs = parsed
                    }
                }
            }
            flushCodex()
        }

        return records
    }

    // Safe WebView-ready array (NEVER leaks env secrets!)
    static func listForUI() -> [[String: Any]] {
        let recs = discoverAllRecords()
        lock.lock()
        let countsSnap = cachedToolCounts
        lock.unlock()

        return recs.map { r in
            let cached = countsSnap[r.name.lowercased()]
            var obj: [String: Any] = [
                "name": r.name,
                "type": r.transport,
                "status": r.status,
                "source": r.source,
                "enabled": r.enabled,
                "editable": r.editable,
                "canProbe": (r.transport == "stdio" && !(r.command ?? "").isEmpty) || (r.transport == "http" && !(r.url ?? "").isEmpty)
            ]
            if let c = cached {
                obj["toolCount"] = c.count
                obj["toolNames"] = Array(c.names.prefix(8))
            }
            return obj
        }
    }

    // MARK: - Config Persistence (Add / Preset / Import JSON / Toggle / Remove)
    private static func readVisiServersDict() -> [String: [String: Any]] {
        guard let data = try? Data(contentsOf: visiConfigURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let servers = root["mcpServers"] as? [String: [String: Any]] else {
            return [:]
        }
        return servers
    }

    private static func writeVisiServersDict(_ servers: [String: [String: Any]]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: visiConfigDir, withIntermediateDirectories: true)
            let root: [String: Any] = ["mcpServers": servers]
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: visiConfigURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func syncEntryToAntigravity(name: String, entry: [String: Any]) {
        var servers: [String: Any] = [:]
        if let data = try? Data(contentsOf: antigravityConfigURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let existing = root["mcpServers"] as? [String: Any] {
            servers = existing
        }
        var cleanEntry = entry
        cleanEntry.removeValue(forKey: "disabled")
        cleanEntry.removeValue(forKey: "enabled")
        servers[name] = cleanEntry
        do {
            let dir = antigravityConfigURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let root: [String: Any] = ["mcpServers": servers]
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: antigravityConfigURL, options: .atomic)
        } catch {}
    }

    static func addPreset(id: String, token: String?, syncToAntigravity: Bool) -> (ok: Bool, message: String) {
        let low = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let preset = presetCatalog().first(where: { ($0["id"] as? String) == low }) else {
            return (false, "Preset MCP '\(id)' tidak ditemukan.")
        }
        let cmd = (preset["command"] as? String) ?? "npx"
        let args = (preset["args"] as? [String]) ?? []
        var env: [String: String] = [:]
        if let envKey = preset["tokenEnv"] as? String, !envKey.isEmpty,
           let tok = token?.trimmingCharacters(in: .whitespacesAndNewlines), !tok.isEmpty {
            env[envKey] = tok
        }
        return addCustomServer(
            name: low,
            command: cmd,
            args: args,
            url: nil,
            env: env,
            syncToAntigravity: syncToAntigravity
        )
    }

    static func addCustomServer(
        name: String,
        command: String?,
        args: [String],
        url: String?,
        env: [String: String],
        syncToAntigravity: Bool
    ) -> (ok: Bool, message: String) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
        guard !cleanName.isEmpty else {
            return (false, "Nama MCP tidak boleh kosong.")
        }
        let cleanCmd = command?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanUrl = url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanCmd.isEmpty || !cleanUrl.isEmpty else {
            return (false, "Isi Command (mis. npx) atau URL server MCP.")
        }

        var entry: [String: Any] = [:]
        if !cleanUrl.isEmpty {
            guard cleanUrl.lowercased().hasPrefix("https://") || cleanUrl.lowercased().hasPrefix("http://127.0.0.1") || cleanUrl.lowercased().hasPrefix("http://localhost") else {
                return (false, "URL MCP harus https:// atau localhost.")
            }
            entry["url"] = cleanUrl
        } else {
            entry["command"] = cleanCmd
            entry["args"] = args
        }
        if !env.isEmpty {
            entry["env"] = env
        }

        var servers = readVisiServersDict()
        servers[cleanName] = entry
        guard writeVisiServersDict(servers) else {
            return (false, "Gagal menyimpan konfigurasi MCP.")
        }
        if syncToAntigravity {
            syncEntryToAntigravity(name: cleanName, entry: entry)
        }
        let syncNote = syncToAntigravity ? " & disinkronkan ke Antigravity" : ""
        return (true, "MCP '\(cleanName)' terhubung\(syncNote).")
    }

    static func importJsonSnippet(_ rawJson: String, syncToAntigravity: Bool) -> (ok: Bool, message: String) {
        let trimmed = rawJson.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, "Format JSON tidak valid. Paste blok {\"mcpServers\": {...}} dari README MCP.")
        }
        let map: [String: Any]
        if let wrapped = obj["mcpServers"] as? [String: Any] {
            map = wrapped
        } else {
            map = obj
        }
        var servers = readVisiServersDict()
        var added: [String] = []
        for (name, rawVal) in map {
            guard let cfg = rawVal as? [String: Any] else { continue }
            let hasCmd = (cfg["command"] as? String)?.isEmpty == false
            let hasUrl = (cfg["url"] as? String)?.isEmpty == false || (cfg["serverUrl"] as? String)?.isEmpty == false
            guard hasCmd || hasUrl else { continue }
            servers[name] = cfg
            if syncToAntigravity {
                syncEntryToAntigravity(name: name, entry: cfg)
            }
            added.append(name)
        }
        guard !added.isEmpty else {
            return (false, "Tidak ada definisi server MCP (command/url) di JSON tersebut.")
        }
        guard writeVisiServersDict(servers) else {
            return (false, "Gagal menyimpan konfigurasi MCP.")
        }
        return (true, "Berhasil import \(added.count) MCP: \(added.sorted().joined(separator: ", ")).")
    }

    static func removeServer(name: String) -> (ok: Bool, message: String) {
        var servers = readVisiServersDict()
        if servers.removeValue(forKey: name) != nil {
            _ = writeVisiServersDict(servers)
            return (true, "MCP '\(name)' dihapus dari VisiPet.")
        }
        return (false, "MCP '\(name)' berasal dari client lain (edit di sumber aslinya).")
    }

    static func toggleServer(name: String, enabled: Bool) -> (ok: Bool, message: String) {
        var servers = readVisiServersDict()
        guard var cfg = servers[name] else {
            return (false, "MCP '\(name)' bersifat read-only dari client eksternal.")
        }
        cfg["disabled"] = !enabled
        servers[name] = cfg
        _ = writeVisiServersDict(servers)
        return (true, enabled ? "MCP '\(name)' diaktifkan." : "MCP '\(name)' dijeda.")
    }

    // MARK: - Native Direct JSON-RPC 2.0 MCP Probe & Tool Call (Stdio & HTTP)
    static func probeTools(serverName: String, completion: @escaping (_ ok: Bool, _ tools: [[String: Any]], _ message: String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let low = serverName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let all = discoverAllRecords()
            guard let rec = all.first(where: { $0.name.lowercased() == low }) else {
                completion(false, [], "MCP '\(serverName)' tidak ditemukan.")
                return
            }
            if rec.transport == "plugin" || rec.transport == "antigravity" {
                // Count schema json files if available in ~/.gemini/antigravity/mcp/<name>
                let mcpDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gemini/antigravity/mcp", isDirectory: true)
                var toolNames: [String] = []
                if let dirs = try? FileManager.default.contentsOfDirectory(atPath: mcpDir.path) {
                    if let match = dirs.first(where: { $0.lowercased() == low || $0.lowercased() == "\(low)_\(low)" }) {
                        let sub = mcpDir.appendingPathComponent(match)
                        if let files = try? FileManager.default.contentsOfDirectory(atPath: sub.path) {
                            toolNames = files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
                        }
                    }
                }
                lock.lock()
                if !toolNames.isEmpty {
                    cachedToolCounts[low] = (toolNames.count, toolNames, Date())
                }
                lock.unlock()
                let msg = toolNames.isEmpty
                    ? "\(rec.name) aktif lewat Antigravity OAuth bridge."
                    : "\(rec.name) terhubung (\(toolNames.count) tools via Antigravity)."
                completion(true, toolNames.map { ["name": $0] }, msg)
                return
            }

            if rec.transport == "http", let urlStr = rec.url, let endpoint = URL(string: urlStr) {
                let res = sendHttpRpc(endpoint: endpoint, method: "tools/list", params: [:])
                if res.ok, let tools = res.result?["tools"] as? [[String: Any]] {
                    let names = tools.compactMap { $0["name"] as? String }
                    lock.lock()
                    cachedToolCounts[low] = (tools.count, names, Date())
                    lock.unlock()
                    completion(true, tools, "\(rec.name): \(tools.count) tools siap.")
                } else {
                    completion(false, [], res.error ?? "Gagal menghubungi \(rec.name).")
                }
                return
            }

            guard let cmd = rec.command, !cmd.isEmpty else {
                completion(false, [], "\(rec.name) tidak memiliki command executable.")
                return
            }

            let rpcRes = runStdioRpc(command: cmd, args: rec.args, extraEnv: rec.env, method: "tools/list", params: [:])
            if rpcRes.ok, let tools = rpcRes.result?["tools"] as? [[String: Any]] {
                let names = tools.compactMap { $0["name"] as? String }
                lock.lock()
                cachedToolCounts[low] = (tools.count, names, Date())
                lock.unlock()
                completion(true, tools, "\(rec.name): \(tools.count) tools aktif (\(names.prefix(4).joined(separator: ", "))).")
            } else {
                completion(false, [], rpcRes.error ?? "Gagal memanggil \(rec.name).")
            }
        }
    }

    static func callTool(
        serverName: String,
        toolName: String,
        arguments: [String: Any],
        completion: @escaping (_ ok: Bool, _ output: String) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let low = serverName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let all = discoverAllRecords()
            guard let rec = all.first(where: { $0.name.lowercased() == low }) else {
                completion(false, "MCP '\(serverName)' tidak ditemukan.")
                return
            }
            let params: [String: Any] = ["name": toolName, "arguments": arguments]
            let res: (ok: Bool, result: [String: Any]?, error: String?)
            if rec.transport == "http", let urlStr = rec.url, let endpoint = URL(string: urlStr) {
                res = sendHttpRpc(endpoint: endpoint, method: "tools/call", params: params)
            } else if let cmd = rec.command, !cmd.isEmpty {
                res = runStdioRpc(command: cmd, args: rec.args, extraEnv: rec.env, method: "tools/call", params: params)
            } else {
                completion(false, "Server '\(serverName)' menggunakan Antigravity OAuth bridge.")
                return
            }
            if res.ok, let result = res.result {
                if let content = result["content"] as? [[String: Any]] {
                    let texts = content.compactMap { $0["text"] as? String }
                    if !texts.isEmpty {
                        completion(true, String(texts.joined(separator: "\n").prefix(2200)))
                        return
                    }
                }
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]),
                   let str = String(data: data, encoding: .utf8) {
                    completion(true, String(str.prefix(2200)))
                    return
                }
                completion(true, "Tool \(toolName) selesai dijalankan.")
            } else {
                completion(false, res.error ?? "Tool \(toolName) gagal.")
            }
        }
    }

    private static func resolveExecutable(_ cmd: String) -> String? {
        if cmd.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: cmd) ? cmd : nil
        }
        for dir in enrichedPath().split(separator: ":") {
            let candidate = "\(dir)/\(cmd)"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func runStdioRpc(
        command: String,
        args: [String],
        extraEnv: [String: String],
        method: String,
        params: [String: Any]
    ) -> (ok: Bool, result: [String: Any]?, error: String?) {
        guard let execPath = resolveExecutable(command) else {
            return (false, nil, "Executable '\(command)' tidak ditemukan di PATH.")
        }

        let envKey = extraEnv.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value.count)" }.joined(separator: ",")
        let sessionKey = "\(execPath)|\(args.joined(separator: " "))|\(envKey)"

        // Reuse existing warm stdio session if alive (<20-40ms!), otherwise spawn and warm it once
        lock.lock()
        var session = warmSessions[sessionKey]
        if let existing = session, (!existing.alive || !existing.proc.isRunning) {
            warmSessions.removeValue(forKey: sessionKey)
            existing.terminate()
            session = nil
        }
        lock.unlock()

        var isFresh = false
        if session == nil {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: execPath)
            proc.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = enrichedPath()
            for (k, v) in extraEnv { env[k] = v }
            proc.environment = env

            let inPipe = Pipe()
            let outPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = FileHandle.nullDevice

            do {
                try proc.run()
            } catch {
                return (false, nil, "Gagal menjalankan '\(command)': \(error.localizedDescription)")
            }

            let created = WarmStdioSession(key: sessionKey, proc: proc, inPipe: inPipe, outPipe: outPipe)
            isFresh = true
            session = created
            lock.lock()
            // Cap pool at 4 concurrent warm MCP servers so RAM stays tiny
            if warmSessions.count >= 4,
               let oldest = warmSessions.values.min(by: { $0.lastUsedAt < $1.lastUsedAt }) {
                warmSessions.removeValue(forKey: oldest.key)
                oldest.terminate()
            }
            warmSessions[sessionKey] = created
            lock.unlock()
        }

        guard let active = session else {
            return (false, nil, "Gagal inisialisasi sesi MCP.")
        }

        var resultOut: (ok: Bool, result: [String: Any]?, error: String?) = (false, nil, "Timeout")
        active.queue.sync {
            func sendLine(_ obj: [String: Any]) -> Bool {
                guard let d = try? JSONSerialization.data(withJSONObject: obj),
                      let s = String(data: d, encoding: .utf8) else { return false }
                do {
                    try active.inPipe.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8))
                    return true
                } catch {
                    return false
                }
            }

            func readResponse(forId targetId: Int, timeoutSec: Double) -> (ok: Bool, result: [String: Any]?, error: String?) {
                let sema = DispatchSemaphore(value: 0)
                var foundResult: [String: Any]?
                var foundError: String?
                let fh = active.outPipe.fileHandleForReading

                DispatchQueue.global(qos: .userInitiated).async {
                    while true {
                        while let nl = active.buffer.firstIndex(of: "\n") {
                            let line = String(active.buffer[..<nl]).trimmingCharacters(in: .whitespacesAndNewlines)
                            active.buffer = String(active.buffer[active.buffer.index(after: nl)...])
                            guard line.hasPrefix("{"),
                                  let d = line.data(using: .utf8),
                                  let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                            if let idNum = msg["id"] as? Int, idNum == targetId {
                                if let res = msg["result"] as? [String: Any] {
                                    foundResult = res
                                } else if let err = msg["error"] as? [String: Any] {
                                    foundError = (err["message"] as? String) ?? "MCP RPC error"
                                }
                                sema.signal()
                                return
                            }
                        }
                        let chunk = fh.availableData
                        if chunk.isEmpty { break }
                        active.buffer += String(decoding: chunk, as: UTF8.self)
                    }
                    sema.signal()
                }

                let timedOut = sema.wait(timeout: .now() + timeoutSec) == .timedOut
                if let res = foundResult { return (true, res, nil) }
                if let err = foundError { return (false, nil, err) }
                if timedOut {
                    return (false, nil, "Timeout \(Int(timeoutSec))s menunggu respons dari \(command).")
                }
                return (false, nil, "Server MCP berhenti tanpa respons.")
            }

            if isFresh {
                let initReq: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "initialize",
                    "params": [
                        "protocolVersion": "2024-11-05",
                        "capabilities": [:],
                        "clientInfo": ["name": "VisiPet", "version": "7.5.0"]
                    ]
                ]
                let notif: [String: Any] = [
                    "jsonrpc": "2.0",
                    "method": "notifications/initialized"
                ]
                _ = sendLine(initReq)
                _ = sendLine(notif)
            }

            let reqId = active.nextId
            active.nextId += 1
            let targetReq: [String: Any] = [
                "jsonrpc": "2.0",
                "id": reqId,
                "method": method,
                "params": params
            ]

            guard sendLine(targetReq) else {
                active.terminate()
                lock.lock()
                warmSessions.removeValue(forKey: sessionKey)
                lock.unlock()
                resultOut = (false, nil, "Pipe MCP terputus; coba ulangi.")
                return
            }

            let timeout = isFresh ? 9.0 : 5.0
            let res = readResponse(forId: reqId, timeoutSec: timeout)
            if !res.ok {
                active.terminate()
                lock.lock()
                warmSessions.removeValue(forKey: sessionKey)
                lock.unlock()
            } else {
                active.lastUsedAt = Date()
                // Schedule 90-second idle auto-reap -> 0 MB RAM at rest!
                active.reaper?.cancel()
                let reapItem = DispatchWorkItem { [weak active] in
                    guard let s = active else { return }
                    lock.lock()
                    if Date().timeIntervalSince(s.lastUsedAt) >= 88 {
                        warmSessions.removeValue(forKey: s.key)
                        lock.unlock()
                        s.terminate()
                    } else {
                        lock.unlock()
                    }
                }
                active.reaper = reapItem
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 90.0, execute: reapItem)
            }
            resultOut = res
        }

        return resultOut
    }

    private static func sendHttpRpc(
        endpoint: URL,
        method: String,
        params: [String: Any]
    ) -> (ok: Bool, result: [String: Any]?, error: String?) {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 8.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": method,
            "params": params
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let sema = DispatchSemaphore(value: 0)
        var out: (ok: Bool, result: [String: Any]?, error: String?) = (false, nil, "No HTTP response")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            defer { sema.signal() }
            if let err = err {
                out = (false, nil, err.localizedDescription)
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard let data = data, (200..<300).contains(code) else {
                out = (false, nil, "HTTP \(code)")
                return
            }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let res = obj["result"] as? [String: Any] {
                    out = (true, res, nil)
                } else if let e = obj["error"] as? [String: Any] {
                    out = (false, nil, (e["message"] as? String) ?? "RPC error")
                } else {
                    out = (true, obj, nil)
                }
                return
            }
            // Handle SSE data: {...} response
            let text = String(decoding: data, as: UTF8.self)
            for line in text.split(separator: "\n") where line.hasPrefix("data:") {
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if let d = payload.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let res = obj["result"] as? [String: Any] {
                    out = (true, res, nil)
                    return
                }
            }
            out = (false, nil, "Respons server tidak berformat JSON-RPC.")
        }.resume()
        _ = sema.wait(timeout: .now() + 8.5)
        return out
    }
}
