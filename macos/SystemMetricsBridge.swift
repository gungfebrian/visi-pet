import Darwin
import Foundation

// Lightweight native macOS CPU, RAM & Worker Memory telemetry (zero background polling; runs on demand).
// Gives complete visibility into VisiPet host, WebKit, Antigravity worker, Python TTS worker, Ollama, and Mac unified memory.
enum SystemMetricsBridge {
    static func collectMetrics(
        agyPid: Int32?,
        ttsPid: Int32?,
        mlxPid: Int32? = nil,
        completion: @escaping ([String: Any]) -> Void
    ) {
        DispatchQueue.global(qos: .utility).async {
            let myPid = ProcessInfo.processInfo.processIdentifier
            let (macUsedGB, macTotalGB, macPct) = readMacMemory()
            let procMap = snapshotProcesses()

            let hostEntry = procMap[myPid]
            // Include child WebKit / helper processes belonging to VisiPet (excluding explicit agy/tts/mlx workers)
            var webkitRamMB: Double = 0
            var webkitCpu: Double = 0
            for (pid, info) in procMap {
                if pid == myPid || pid == agyPid || pid == ttsPid || pid == mlxPid { continue }
                if info.ppid == myPid && !info.comm.contains("agy") && !info.comm.contains("python") && !info.comm.contains("mlx") {
                    webkitRamMB += info.rssMB
                    webkitCpu += info.cpu
                }
            }

            let appRamMB = (hostEntry?.rssMB ?? currentTaskResidentMB()) + webkitRamMB
            let appCpuPct = (hostEntry?.cpu ?? 0) + webkitCpu

            let agyInfo = agyPid.flatMap { procMap[$0] }
            let ttsInfo = ttsPid.flatMap { procMap[$0] }
            let mlxInfo = mlxPid.flatMap { procMap[$0] }

            // Check if external ollama process is running anywhere (read-only)
            var ollamaRamMB: Double = 0
            var ollamaRunning = false
            for (_, info) in procMap {
                let low = info.comm.lowercased()
                if low == "ollama" || low.hasSuffix("/ollama") {
                    ollamaRamMB += info.rssMB
                    ollamaRunning = true
                }
            }

            completion([
                "ok": true,
                "appRamMB": Int(appRamMB.rounded()),
                "appCpuPct": (appCpuPct * 10).rounded() / 10.0,
                "agyRunning": agyInfo != nil,
                "agyRamMB": Int((agyInfo?.rssMB ?? 0).rounded()),
                "ttsRunning": ttsInfo != nil,
                "ttsRamMB": Int((ttsInfo?.rssMB ?? 0).rounded()),
                "mlxRunning": mlxInfo != nil,
                "mlxRamMB": Int((mlxInfo?.rssMB ?? 0).rounded()),
                "ollamaRunning": ollamaRunning,
                "ollamaRamMB": Int(ollamaRamMB.rounded()),
                "macUsedGB": (macUsedGB * 10).rounded() / 10.0,
                "macTotalGB": (macTotalGB * 10).rounded() / 10.0,
                "macMemPct": Int(macPct.rounded()),
                "timestamp": Int(Date().timeIntervalSince1970 * 1000)
            ])
        }
    }

    private struct ProcRow {
        let ppid: Int32
        let cpu: Double
        let rssMB: Double
        let comm: String
    }

    private static func snapshotProcesses() -> [Int32: ProcRow] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-Ao", "pid=,ppid=,%cpu=,rss=,comm="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return [:]
        }
        // Read stdout BEFORE waitUntilExit() so >64KB ps output never deadlocks the pipe!
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        var map: [Int32: ProcRow] = [:]
        for rawLine in text.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 5,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]),
                  let cpu = Double(parts[2]),
                  let rssKB = Double(parts[3]) else { continue }
            map[pid] = ProcRow(ppid: ppid, cpu: cpu, rssMB: rssKB / 1024.0, comm: String(parts[4]))
        }
        return map
    }

    private static func currentTaskResidentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / (1024.0 * 1024.0)
    }

    private static func readMacMemory() -> (usedGB: Double, totalGB: Double, pct: Double) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / (1024.0 * 1024.0 * 1024.0)

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS, totalBytes > 0 else {
            return (0, totalGB, 0)
        }
        let usedPages = Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)
        let usedBytes = usedPages * Double(pageSize)
        let usedGB = usedBytes / (1024.0 * 1024.0 * 1024.0)
        let pct = min(100.0, max(0.0, (usedBytes / totalBytes) * 100.0))
        return (usedGB, totalGB, pct)
    }

    // Sweeps orphaned temp files left over from any previous forced quit/crash
    static func cleanupStaleTempFiles() {
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
            guard let files = try? fm.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            let cutoff = Date().addingTimeInterval(-300) // older than 5 min
            for url in files where url.lastPathComponent.hasPrefix("visipet-") {
                if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                   let mod = vals.contentModificationDate,
                   mod < cutoff {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }
}
