import Cocoa
import Foundation

// Lightweight Ambient Context Engine (inspired by Screenpipe & MacScreenCompanion, zero background polling waste).
// - Tracks the user's last active non-VisiPet application via OS workspace activation notifications.
// - On demand (<30ms), resolves active browser tab (Safari/Chrome/Arc/Brave/Edge), active Finder folder,
//   and safe clipboard classification (skipping concealed password manager entries).
// - Produces 2-3 smart contextual quick-action suggestions so Visi is immediately useful, never just a decoration.
final class LiveContextEngine {
    static let shared = LiveContextEngine()

    private let lock = NSLock()
    private var lastAppName: String = ""
    private var lastBundleId: String = ""
    private var lastBrowserName: String = ""
    private var recentExternalApps: [String] = []
    private var compiledScripts: [String: NSAppleScript] = [:]
    private var started = false
    private var observer: NSObjectProtocol?

    private static let browserBundleIds: [String: String] = [
        "com.apple.Safari": "Safari",
        "com.google.Chrome": "Google Chrome",
        "company.thebrowser.Browser": "Arc",
        "com.brave.Browser": "Brave Browser",
        "com.microsoft.edgemac": "Microsoft Edge"
    ]

    private static let codeBundleIds: Set<String> = [
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.microsoft.VSCode",
        "com.apple.dt.Xcode",
        "com.mitchellh.ghostty",
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.zed.Zed",
        "com.exafunction.windsurf"
    ]

    private init() {}

    func startTracking() {
        lock.lock()
        if started {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()

        if let front = NSWorkspace.shared.frontmostApplication {
            recordApp(front)
        }

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            guard let app = notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.recordApp(app)
        }
    }

    private func recordApp(_ app: NSRunningApplication) {
        let bid = app.bundleIdentifier ?? ""
        let name = app.localizedName ?? ""
        guard bid != "local.visi.pet", name.lowercased() != "visipet", !name.isEmpty else { return }
        lock.lock()
        lastAppName = name
        lastBundleId = bid
        if let bName = Self.browserBundleIds[bid] {
            lastBrowserName = bName
        }
        recentExternalApps.removeAll { $0.lowercased() == name.lowercased() }
        recentExternalApps.insert(name, at: 0)
        if recentExternalApps.count > 6 {
            recentExternalApps = Array(recentExternalApps.prefix(6))
        }
        lock.unlock()
    }

    func recentApps(limit: Int = 2) -> [String] {
        lock.lock()
        let snap = Array(recentExternalApps.prefix(limit))
        lock.unlock()
        return snap
    }

    // Ultra-lightweight Now-Playing Music Detector (0.01ms when no music app is running; ~8ms cached NSAppleScript when playing)
    func detectNowPlaying() -> (playing: Bool, app: String, title: String, artist: String) {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })

        if running.contains("com.spotify.client") {
            let script = """
            tell application "Spotify"
                if player state is playing then
                    return (name of current track) & "|||" & (artist of current track)
                end if
            end tell
            """
            if let raw = runAppleScriptFast(script), !raw.isEmpty {
                let parts = raw.components(separatedBy: "|||")
                let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Spotify"
                let artist = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                return (true, "Spotify", title, artist)
            }
        }

        if running.contains("com.apple.Music") {
            let script = """
            tell application "Music"
                if player state is playing then
                    return (name of current track) & "|||" & (artist of current track)
                end if
            end tell
            """
            if let raw = runAppleScriptFast(script), !raw.isEmpty {
                let parts = raw.components(separatedBy: "|||")
                let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Apple Music"
                let artist = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                return (true, "Apple Music", title, artist)
            }
        }

        // Also detect YouTube Music / Spotify Web / YouTube watch if active browser tab is playing music
        lock.lock()
        let lastBid = lastBundleId
        lock.unlock()
        if let bName = Self.browserBundleIds[lastBid], let tab = activeBrowserTab(preferred: bName) {
            let lowUrl = tab.url.lowercased()
            if lowUrl.contains("music.youtube.com") || lowUrl.contains("open.spotify.com") || lowUrl.contains("soundcloud.com") || (lowUrl.contains("youtube.com/watch") && (tab.title.lowercased().contains("music") || tab.title.lowercased().contains("lofi") || tab.title.lowercased().contains("lo-fi") || tab.title.lowercased().contains("beats") || tab.title.lowercased().contains("playlist") || tab.title.lowercased().contains("song") || tab.title.lowercased().contains("official") || tab.title.lowercased().contains("mix") || tab.title.lowercased().contains("live"))) {
                let cleanTitle = tab.title
                    .replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\s*-\s*YouTube(\s+Music)?$"#, with: "", options: [.regularExpression, .caseInsensitive])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return (true, lowUrl.contains("spotify") ? "Spotify Web" : "YouTube", cleanTitle.isEmpty ? "Music" : cleanTitle, "")
            }
        }

        return (false, "", "", "")
    }

    func preferredBrowserName() -> String {
        lock.lock()
        let remembered = lastBrowserName
        lock.unlock()
        if !remembered.isEmpty { return remembered }
        // Fallback to whichever supported browser is currently running
        for running in NSWorkspace.shared.runningApplications {
            if let bid = running.bundleIdentifier, let bName = Self.browserBundleIds[bid] {
                return bName
            }
        }
        return "Safari"
    }

    func activeBrowserTab(preferred: String? = nil) -> (browser: String, title: String, url: String)? {
        let browser = (preferred?.isEmpty == false) ? preferred! : preferredBrowserName()
        let script: String
        if browser == "Safari" {
            script = """
            if application "Safari" is running then
                tell application "Safari"
                    if (count of windows) > 0 then
                        set t to current tab of front window
                        return (name of t) & "|||" & (URL of t)
                    end if
                end tell
            end if
            """
        } else {
            script = """
            if application "\(browser)" is running then
                tell application "\(browser)"
                    if (count of windows) > 0 then
                        set t to active tab of front window
                        return (title of t) & "|||" & (URL of t)
                    end if
                end tell
            end if
            """
        }
        guard let raw = runAppleScriptFast(script), !raw.isEmpty else { return nil }
        let parts = raw.components(separatedBy: "|||")
        guard parts.count >= 2 else { return nil }
        let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let url = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, url.lowercased().hasPrefix("http") else { return nil }
        return (browser: browser, title: title, url: url)
    }

    func safeClipboardText(maxLength: Int = 2000) -> (kind: String, preview: String, full: String, chars: Int) {
        var result: (kind: String, preview: String, full: String, chars: Int) = ("none", "", "", 0)
        let work = {
            let pb = NSPasteboard.general
            // Never inspect concealed password manager entries (1Password, Keychain, Bitwarden, etc.)
            let types = Set((pb.types ?? []).map { $0.rawValue })
            if types.contains("org.nspasteboard.ConcealedType") || types.contains("org.nspasteboard.TransientType") {
                return
            }
            guard let raw = pb.string(forType: .string) else { return }
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }

            let kind: String
            let low = clean.lowercased()
            if (low.hasPrefix("https://") || low.hasPrefix("http://")) && !clean.contains("\n") && clean.count < 500 {
                kind = "url"
            } else if low.contains("error:") || low.contains("exception") || low.contains("traceback") || low.contains("failed") || low.contains("syntaxerror") || low.contains("typeerror") {
                kind = "error"
            } else if clean.contains("{") && clean.contains("}") || clean.contains("func ") || clean.contains("const ") || clean.contains("import ") || clean.contains("def ") {
                kind = "code"
            } else {
                kind = "text"
            }

            let singleLine = clean.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            result = (
                kind: kind,
                preview: String(singleLine.prefix(120)),
                full: String(clean.prefix(maxLength)),
                chars: clean.count
            )
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }
        return result
    }

    func captureSnapshot(includeClipboard: Bool = true) -> [String: Any] {
        lock.lock()
        var appName = lastAppName
        var bundleId = lastBundleId
        lock.unlock()

        if appName.isEmpty, let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != "local.visi.pet" {
            appName = front.localizedName ?? ""
            bundleId = front.bundleIdentifier ?? ""
        }

        let isBrowser = Self.browserBundleIds[bundleId] != nil
        let isCode = Self.codeBundleIds.contains(bundleId)
        let isNotion = bundleId.lowercased().contains("notion") || appName.lowercased() == "notion"
        let isFinder = bundleId == "com.apple.finder"

        let category: String
        if isBrowser { category = "browser" }
        else if isCode { category = "code" }
        else if isNotion { category = "notes" }
        else if isFinder { category = "finder" }
        else { category = "general" }

        var tabTitle = ""
        var tabUrl = ""
        var tabDomain = ""
        var isYouTube = false
        var isGitHub = false

        if isBrowser, let tab = activeBrowserTab(preferred: Self.browserBundleIds[bundleId]) {
            tabTitle = tab.title
            tabUrl = tab.url
            if let u = URL(string: tab.url), let host = u.host {
                tabDomain = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                let hLow = tabDomain.lowercased()
                isYouTube = hLow.contains("youtube.com") || hLow == "youtu.be"
                isGitHub = hLow.contains("github.com")
            }
        }

        let clip: (kind: String, preview: String, full: String, chars: Int) = includeClipboard
            ? safeClipboardText(maxLength: 1600)
            : (kind: "none", preview: "", full: "", chars: 0)

        // Build 2-3 Obvious, High-Value Contextual Quick Actions (never overloaded!)
        var suggestions: [[String: String]] = []
        if isBrowser && !tabUrl.isEmpty {
            if isYouTube {
                suggestions.append([
                    "id": "clip-yt",
                    "label": "Save Video",
                    "prompt": "simpan tab ini ke notion",
                    "icon": "book"
                ])
                suggestions.append([
                    "id": "sum-yt",
                    "label": "Key Points",
                    "prompt": "Rangkum poin penting dari video YouTube yang sedang kubuka ini: \(tabTitle) (\(tabUrl))",
                    "icon": "sparkles"
                ])
            } else if isGitHub {
                suggestions.append([
                    "id": "my-gh",
                    "label": "My GitHub",
                    "prompt": "my github",
                    "icon": "github"
                ])
                suggestions.append([
                    "id": "clip-gh",
                    "label": "Save to Notion",
                    "prompt": "simpan tab ini ke notion",
                    "icon": "book"
                ])
            } else {
                suggestions.append([
                    "id": "clip-page",
                    "label": "Save to Notion",
                    "prompt": "simpan tab ini ke notion",
                    "icon": "book"
                ])
                suggestions.append([
                    "id": "sum-page",
                    "label": "Summarize",
                    "prompt": "Rangkum halaman yang sedang kubuka ini dengan singkat & poin penting: \(tabTitle) (\(tabUrl))",
                    "icon": "sparkles"
                ])
            }
        } else if isCode {
            if clip.kind == "error" || clip.kind == "code" {
                suggestions.append([
                    "id": "explain-clip",
                    "label": clip.kind == "error" ? "Fix Error" : "Explain Code",
                    "prompt": clip.kind == "error"
                        ? "Jelaskan penyebab dan cara fix error dari clipboard saya ini:\n```\n\(clip.full)\n```"
                        : "Jelaskan singkat potongan kode dari clipboard saya ini:\n```\n\(clip.full)\n```",
                    "icon": "code"
                ])
            }
            suggestions.append([
                "id": "my-gh",
                "label": "My GitHub",
                "prompt": "my github",
                "icon": "github"
            ])
            if suggestions.count < 2 {
                suggestions.append([
                    "id": "brief",
                    "label": "Daily Brief",
                    "prompt": "brief hari ini",
                    "icon": "calendar"
                ])
            }
        } else {
            suggestions.append([
                "id": "brief",
                "label": "Daily Brief",
                "prompt": "brief hari ini",
                "icon": "calendar"
            ])
            if clip.kind != "none" && clip.chars >= 12 {
                suggestions.append([
                    "id": "clip-to-notion",
                    "label": "Save Clipboard",
                    "prompt": "simpan clipboard ke notion",
                    "icon": "book"
                ])
            } else {
                suggestions.append([
                    "id": "my-gh",
                    "label": "My GitHub",
                    "prompt": "my github",
                    "icon": "github"
                ])
            }
        }

        // Compact human label for the 1-line Ambient Context Bar
        let label: String
        if !tabDomain.isEmpty {
            let shortTitle = tabTitle.count > 28 ? String(tabTitle.prefix(27)) + "…" : tabTitle
            label = shortTitle.isEmpty ? "\(appName) · \(tabDomain)" : "\(tabDomain) · \(shortTitle)"
        } else if !appName.isEmpty {
            label = appName
        } else {
            label = "Desktop"
        }

        return [
            "appName": appName,
            "bundleId": bundleId,
            "category": category,
            "label": label,
            "tabTitle": tabTitle,
            "tabUrl": tabUrl,
            "tabDomain": tabDomain,
            "clipboardKind": clip.kind,
            "clipboardPreview": clip.preview,
            "clipboardChars": clip.chars,
            "suggestions": suggestions
        ]
    }

    // In-process compiled NSAppleScript cache (~8-15ms vs ~220ms `/usr/bin/osascript` fork+exec!)
    private func runAppleScriptFast(_ source: String) -> String? {
        var result: String?
        let exec = {
            let script: NSAppleScript
            if let cached = self.compiledScripts[source] {
                script = cached
            } else if let created = NSAppleScript(source: source) {
                var compileErr: NSDictionary?
                if created.compileAndReturnError(&compileErr) {
                    self.compiledScripts[source] = created
                }
                script = created
            } else {
                return
            }
            var errInfo: NSDictionary?
            let desc = script.executeAndReturnError(&errInfo)
            if errInfo == nil, let str = desc.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                result = str
            }
        }
        if Thread.isMainThread {
            exec()
        } else {
            DispatchQueue.main.sync(execute: exec)
        }
        return result
    }
}
