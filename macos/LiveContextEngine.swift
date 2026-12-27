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

    struct NowPlayingInfo {
        let playing: Bool
        let app: String
        let title: String
        let artist: String
        let genre: String      // "lofi" | "pop" | "hiphop" | "edm" | "rock" | "classical" | "talk"
        let genreLabel: String // Human-readable tag e.g. "Lo-Fi", "EDM", "Rock", "Listening"
        let bpm: Int
    }

    private static var mediaRemoteBundle: CFBundle? = {
        let url = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/MediaRemote.framework") as CFURL
        return CFBundleCreate(kCFAllocatorDefault, url)
    }()

    private func fetchMediaRemoteInfo() -> (playing: Bool, title: String, artist: String, album: String, genre: String, duration: Double)? {
        guard let bundle = Self.mediaRemoteBundle,
              let infoPtr = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteGetNowPlayingInfo" as CFString) else {
            return nil
        }
        typealias GetInfoFn = @convention(c) (DispatchQueue, @escaping ([String: Any]?) -> Void) -> Void
        let getInfo = unsafeBitCast(infoPtr, to: GetInfoFn.self)

        let sema = DispatchSemaphore(value: 0)
        var rawInfo: [String: Any]?
        getInfo(DispatchQueue.global(qos: .utility)) { dict in
            rawInfo = dict
            sema.signal()
        }
        guard sema.wait(timeout: .now() + 0.6) == .success, let info = rawInfo, !info.isEmpty else {
            return nil
        }

        let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double)
            ?? Double((info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Int) ?? 0)
        let title = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let album = (info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let genre = (info["kMRMediaRemoteNowPlayingInfoGenre"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let duration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? Double) ?? 0

        // Also check MRMediaRemoteGetNowPlayingApplicationIsPlaying when playbackRate is omitted
        var isPlaying = rate > 0.01
        if !isPlaying && info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] == nil,
           let playPtr = CFBundleGetFunctionPointerForName(bundle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying" as CFString) {
            typealias IsPlayingFn = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
            let checkPlaying = unsafeBitCast(playPtr, to: IsPlayingFn.self)
            let pSema = DispatchSemaphore(value: 0)
            checkPlaying(DispatchQueue.global(qos: .utility)) { flag in
                isPlaying = flag
                pSema.signal()
            }
            _ = pSema.wait(timeout: .now() + 0.3)
        }

        return (isPlaying, title, artist, album, genre, duration)
    }

    static func classifyMediaGenre(title: String, artist: String, album: String, rawGenre: String, app: String, duration: Double = 0) -> (genre: String, label: String, bpm: Int) {
        let blob = "\(rawGenre) \(title) \(artist) \(album)".lowercased()
        let appLow = app.lowercased()

        // 1. Spoken / Tutorial / Podcast / Coding videos (especially on YouTube) -> attentive listening instead of wild dancing!
        let talkKeywords = [
            "podcast", "episode", "ep.", "interview", "tutorial", "course", "lecture", "keynote",
            "explained", "review", "unboxing", "vlog", "coding", "programming", "swift", "react",
            "python", "rust", "typescript", "news", "berita", "analisis", "documentary", "talk",
            "ted ", "audiobook", "how to ", "cara ", "belajar ", "kuliah", "webinar", "standup", "comedy"
        ]
        if talkKeywords.contains(where: { blob.contains($0) }) && !blob.contains("music") && !blob.contains("song") && !blob.contains("lofi") && !blob.contains("beat") {
            return ("talk", "Listening", 72)
        }

        // 2. Rock / Metal / Punk / Anime OP / Phonk
        let rockKeywords = [
            "rock", "metal", "punk", "grunge", "phonk", "hardcore", "metalcore", "alternative",
            "guitar solo", "linkin park", "metallica", "nirvana", "green day", "foo fighters",
            "muse", "slipknot", "bring me the horizon", "my chemical", "one ok rock", "radwimps",
            "yoasobi", "ado", "lisa", "opening", "anime op", "heavy", "distortion", "riff"
        ]
        if rockKeywords.contains(where: { blob.contains($0) }) {
            return ("rock", "Rock", 136)
        }

        // 3. EDM / Electronic / House / Techno / DnB / Dubstep / Synthwave
        let edmKeywords = [
            "edm", "house", "techno", "trance", "dubstep", "dnb", "drum and bass", "electronic",
            "electro", "synthwave", "retrowave", "cyberpunk", "club", "rave", "remix", "dj ",
            "nightcore", "hyperpop", "hardstyle", "future bass", "fred again", "avicii", "daft punk",
            "skrillex", "calvin harris", "martin garrix", "marshmello", "alan walker", "kygo", "zedd", "illenium"
        ]
        if edmKeywords.contains(where: { blob.contains($0) }) {
            return ("edm", "EDM", 128)
        }

        // 4. Hip-Hop / Rap / Trap / Boom Bap
        let hiphopKeywords = [
            "hip hop", "hip-hop", "hiphop", "rap", "trap", "boom bap", "drill", "freestyle",
            "kendrick", "drake", "travis scott", "kanye", "ye ", "eminem", "j. cole", "metro boomin",
            "playboi carti", "future", "21 savage", "snoop", "tupac", "biggie", "rich brian", "nwa", "cypher"
        ]
        if hiphopKeywords.contains(where: { blob.contains($0) }) {
            return ("hiphop", "Hip-Hop", 94)
        }

        // 5. Classical / Piano / Orchestral / Soundtrack / Ambient
        let classicalKeywords = [
            "classical", "piano", "orchestra", "symphony", "concerto", "sonata", "violin", "cello",
            "chopin", "beethoven", "mozart", "bach", "debussy", "hans zimmer", "joe hisaishi",
            "ghibli", "soundtrack", "ost", "ambient", "meditation", "rain sounds", "sleep", "instrumental"
        ]
        if classicalKeywords.contains(where: { blob.contains($0) }) {
            return ("classical", "Classical", 72)
        }

        // 6. Lo-Fi / Chill / Jazz / Acoustic / R&B / Soul / Indie Folk
        let lofiKeywords = [
            "lofi", "lo-fi", "chill", "study beats", "jazz", "bossa", "acoustic", "r&b", "rnb",
            "soul", "neo-soul", "ballad", "mellow", "relax", "coffee", "cafe", "nujabes", "joji",
            "frank ocean", "daniel caesar", "laufey", "niki", "keshi", "tulus", "hindia", "pamungkas",
            "fiersa", "payung teduh", "fourtwnty", "feast", "sheila on 7", "sza", "the weeknd", "billie eilish"
        ]
        if lofiKeywords.contains(where: { blob.contains($0) }) {
            return ("lofi", "Lo-Fi · Chill", 80)
        }

        // 7. Long non-music YouTube video (> 18 min with no music signal) -> treat as talk/watching
        if (appLow.contains("youtube") || appLow.contains("safari") || appLow.contains("chrome") || appLow.contains("arc") || appLow.contains("brave")) && duration > 1080 && !blob.contains("mix") && !blob.contains("playlist") && !blob.contains("album") && !blob.contains("concert") && !blob.contains("live set") {
            return ("talk", "Watching", 72)
        }

        // Default upbeat musical groove (Pop / Indie / General)
        return ("pop", "Pop · Vibe", 114)
    }

    // Ultra-Low-CPU System-Wide Now-Playing Media Detector:
    // Checks MediaRemote FIRST (<0.2ms pure C off-main-thread). When paused/silent -> ZERO AppleScript calls!
    // Enriches with Spotify/Apple Music metadata ONLY when audio is actively playing.
    func detectNowPlaying() -> NowPlayingInfo {
        let mr = fetchMediaRemoteInfo()

        // Fast quiet exit: if MediaRemote is available and reports nothing playing, skip all AppleScript work (0% CPU!)
        if let mr = mr, !mr.playing {
            return NowPlayingInfo(playing: false, app: "", title: "", artist: "", genre: "pop", genreLabel: "", bpm: 114)
        }

        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })

        // 1. Spotify direct enrichment (only when MediaRemote says something is playing or MediaRemote unavailable)
        if running.contains("com.spotify.client") {
            let script = """
            tell application "Spotify"
                if player state is playing then
                    return (name of current track) & "|||" & (artist of current track) & "|||" & (album of current track)
                end if
            end tell
            """
            if let raw = runAppleScriptFast(script), !raw.isEmpty {
                let parts = raw.components(separatedBy: "|||")
                let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Spotify"
                let artist = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let album = parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let g = Self.classifyMediaGenre(title: title, artist: artist, album: album, rawGenre: "", app: "Spotify")
                return NowPlayingInfo(playing: true, app: "Spotify", title: title, artist: artist, genre: g.genre, genreLabel: g.label, bpm: g.bpm)
            }
        }

        // 2. Apple Music direct enrichment (includes exact native genre metadata!)
        if running.contains("com.apple.Music") {
            let script = """
            tell application "Music"
                if player state is playing then
                    return (name of current track) & "|||" & (artist of current track) & "|||" & (genre of current track)
                end if
            end tell
            """
            if let raw = runAppleScriptFast(script), !raw.isEmpty {
                let parts = raw.components(separatedBy: "|||")
                let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Apple Music"
                let artist = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let rawGenre = parts.count > 2 ? parts[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let g = Self.classifyMediaGenre(title: title, artist: artist, album: "", rawGenre: rawGenre, app: "Apple Music")
                return NowPlayingInfo(playing: true, app: "Apple Music", title: title, artist: artist, genre: g.genre, genreLabel: g.label, bpm: g.bpm)
            }
        }

        // 3. System-Wide macOS MediaRemote (YouTube, YouTube Music, Spotify Web, SoundCloud, Chrome, Safari, Arc, Brave)
        if let mr = mr, mr.playing, !mr.title.isEmpty {
            let cleanTitle = mr.title
                .replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s*-\s*YouTube(\s+Music)?$"#, with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let lowAll = "\(mr.title) \(mr.album) \(mr.artist)".lowercased()
            let inferredApp: String
            if lowAll.contains("youtube") || mr.artist.isEmpty {
                inferredApp = "YouTube"
            } else if lowAll.contains("spotify") {
                inferredApp = "Spotify"
            } else {
                inferredApp = "Media"
            }
            let g = Self.classifyMediaGenre(title: cleanTitle, artist: mr.artist, album: mr.album, rawGenre: mr.genre, app: inferredApp, duration: mr.duration)
            return NowPlayingInfo(playing: true, app: inferredApp, title: cleanTitle, artist: mr.artist, genre: g.genre, genreLabel: g.label, bpm: g.bpm)
        }

        return NowPlayingInfo(playing: false, app: "", title: "", artist: "", genre: "pop", genreLabel: "", bpm: 114)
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
