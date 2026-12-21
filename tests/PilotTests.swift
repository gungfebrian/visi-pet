import Foundation

@main
struct PilotTests {
    @MainActor static func main() async throws {
        let steps = try PilotStep.parse("Buka Finder, lalu klik Search lalu ketik Halo Dunia")
        precondition(steps == [.open("Finder"), .press("Search"), .type("Halo Dunia")])
        let english = try PilotStep.parse("open Calculator then click Back then read screen")
        precondition(english == [.open("Calculator"), .press("Back"), .read("read screen")])
        let voice = try PilotStep.parse("Buka kalkulator lalu baca layar.")
        precondition(voice == [.open("kalkulator"), .read("baca layar.")])
        precondition((try? PilotStep.parse("buka Finder lalu klik")) == nil)
        precondition((try? PilotStep.parse("buka https://example.com")) == nil)
        precondition((try? PilotStep.parse(Array(repeating: "klik Search", count: 7).joined(separator: " lalu "))) == nil)
        precondition(PilotStep.automatic(label: "Back", request: "back", role: "AXButton"))
        for label in ["Send", "Kirim", "Delete", "Beli", "Share", "Back and pay", "Install"] {
            precondition(!PilotStep.automatic(label: label, request: label, role: "AXButton"))
        }
        precondition(!PilotStep.automatic(label: "Search", request: "Cari", role: "AXButton"))
        precondition(!PilotStep.automatic(label: "Back", request: "Back", role: "AXLink"))
        let pilot = LocalPilot()
        pilot.policy = { AgentPolicy(permissionMode: "restricted") }
        let blocked = await withCheckedContinuation { reply in
            pilot.start("buka Finder") { _, ok in reply.resume(returning: !ok) }
        }
        precondition(blocked)
        let cancelled = await withCheckedContinuation { reply in
            pilot.start("baca layar") { text, ok in reply.resume(returning: !ok && text == "Dihentikan.") }
            pilot.cancel()
        }
        precondition(cancelled)
        for _ in 0..<500 {
            let stopped = await withCheckedContinuation { reply in
                pilot.start("klik Search") { _, ok in reply.resume(returning: !ok) }
                pilot.cancel()
            }
            precondition(stopped)
        }
        print("LocalPilot parser, policy and 500 cancellation cycles passed")
        if CommandLine.arguments.contains("--model") {
            let result = await withCheckedContinuation { reply in
                pilot.start("What is the capital of France? Reply in one word.") { text, ok in
                    reply.resume(returning: (text, ok))
                }
            }
            print("On-device model:", result)
            let summary = try? await PilotModel.summarize("Ringkas layar", text: "Notes. Meeting with Maya at 11. Prepare demo before noon.")
            print("Indonesian summary:", summary ?? "(unavailable)")
            let selected = try? await PilotModel.select("cari catatan", labels: ["Close", "Search Notes", "Share"])
            print("Semantic target index:", selected as Any)
        }
    }
}
