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
        let lower = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }

        // 1. Open macOS apps: "buka <app>" / "open <app>"
        if lower.hasPrefix("buka ") || lower.hasPrefix("open ") {
            let target = lower
                .replacingOccurrences(of: "^(buka|open)\\s+", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let appName = appAliases[target] ?? appAliases.first(where: { target.contains($0.key) })?.value {
                let ok = openApp(named: appName)
                return VoiceCommandResult(
                    handled: true,
                    reply: ok ? "Membuka \(appName)." : "Aplikasi \(appName) tidak ditemukan.",
                    visiCmd: ["feeling": ok ? "delighted" : "unsure", "hold": 2.5, "accent": ok ? "up-nod" : "tilt"],
                    openTab: nil,
                    startFocusMinutes: nil,
                    stopFocus: false,
                    snooze: false
                )
            }
        }

        // 2. Check Usage
        if lower.contains("cek usage") || lower.contains("check usage") || lower.contains("cek kuota") || lower.contains("sisa kuota") {
            return VoiceCommandResult(
                handled: true,
                reply: "Ini ringkasan usage AI kamu.",
                visiCmd: ["feeling": "curious", "hold": 2.5, "accent": "soft-nod"],
                openTab: "usage",
                startFocusMinutes: nil,
                stopFocus: false,
                snooze: false
            )
        }

        // 3. Focus timer: "mulai fokus" / "focus 25" / "stop fokus"
        if lower.contains("stop fokus") || lower.contains("berhenti fokus") || lower.contains("stop focus") {
            return VoiceCommandResult(
                handled: true,
                reply: "Sesi fokus dihentikan.",
                visiCmd: ["activity": "idle", "feeling": "calm", "hold": 2.5],
                openTab: nil,
                startFocusMinutes: nil,
                stopFocus: true,
                snooze: false
            )
        }
        if lower.contains("mulai fokus") || lower.contains("start focus") || lower.contains("pomodoro") {
            let mins = extractFirstInt(in: lower) ?? 25
            return VoiceCommandResult(
                handled: true,
                reply: "Fokus \(mins) menit dimulai. Semangat!",
                visiCmd: ["activity": "working", "feeling": "calm"],
                openTab: nil,
                startFocusMinutes: mins,
                stopFocus: false,
                snooze: false
            )
        }

        // 4. Visi character & form controls
        for fig in ["visitor", "keeper", "sprout", "sentinel", "lantern", "flame", "warden"] {
            if (lower.contains("ganti") || lower.contains("pakai") || lower.contains("ubah") || lower.contains("switch") || lower.contains("karakter")) && lower.contains(fig) {
                return VoiceCommandResult(
                    handled: true,
                    reply: "Karakter diganti ke \(fig).",
                    visiCmd: ["figure": fig, "feeling": "delighted", "hold": 2.4, "accent": "up-nod"],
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
                visiCmd: ["form": "ball"],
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
                visiCmd: ["form": "figure", "activity": "idle"],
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

    private static func extractFirstInt(in text: String) -> Int? {
        guard let match = text.range(of: "\\d+", options: .regularExpression) else { return nil }
        return Int(text[match])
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
