import Foundation
import AppKit
// temporary CLI entry for testing the core: VoiceOperator --cli "go to first tab" [--dry]
let args = CommandLine.arguments
if args.count > 2 && args[1] == "--cli" {
    let p = Pipeline.shared; p.dry = args.contains("--dry"); p.confirm = { _ in let m = ProcessInfo.processInfo.environment["VO_TEST_CONFIRM"]; if m == "steal" { let o = Process(); o.launchPath = "/usr/bin/osascript"; o.arguments = ["-e", "tell application \"Calculator\" to activate"]; try? o.run(); o.waitUntilExit(); Thread.sleep(forTimeInterval: 0.8); print("front during confirm:", Actuators.frontApp()) }; return m == "1" || m == "steal" }   // test hook: auto-answer the confirm prompt
    let t = Task { _ = await p.handle(args[2]); MCPHost.shared.stopAll(); exit(0) }; _ = t
    RunLoop.main.run()
}
if args.count > 2 && args[1] == "--mcp-kill-test" {      // test: the kill switch / stopAll really ends the server process
    let spec = MCPServerSpec(command: "python3", args: [args[2]], env: nil)
    if let e = MCPHost.shared.ensure("t/srv", spec: spec) { print("start failed:", e); exit(1) }
    let pid = MCPHost.shared.pids.first ?? 0; print("server pid", pid, "alive:", kill(pid, 0) == 0)
    MCPHost.shared.stopAll(); Thread.sleep(forTimeInterval: 1.5); var st: Int32 = 0; _ = waitpid(pid, &st, WNOHANG)
    print("after stopAll alive:", kill(pid, 0) == 0); exit(0)
}
if args.count > 1 && args[1] == "--lint" {      // check app packs: structure, safety rules, script compilation, phrase tests (no pack may hijack another's phrases)
    var packs = Packs.all
    if args.count > 2 { let u = URL(fileURLWithPath: args[2]); if let d = try? Data(contentsOf: u), let p = try? JSONDecoder().decode(Pack.self, from: d) { packs.removeAll { $0.id == p.id }; packs.append(p) } else { print("✗ cannot read \(args[2]) as a pack"); exit(1) } }
    for e in Packs.loadErrors { print("✗ load:", e) }
    var bad = Packs.loadErrors.count, shown = 0
    for p in packs where args.count <= 2 || p.id == (try? JSONDecoder().decode(Pack.self, from: Data(contentsOf: URL(fileURLWithPath: args[2]))))?.id { for l in Packs.lint(p, all: packs) { print(l); if l.hasPrefix("✗") { bad += 1 }; shown += 1 } }
    print(bad == 0 ? "lint: \(packs.count) pack(s) OK" : "lint: \(bad) problem(s)"); exit(bad == 0 ? 0 : 1)
}
if args.count > 1 && args[1] == "--conn" {      // test: connection state of each browser (+ tab list with an 8 s watchdog)
    for b in Connectors.browsers + Packs.apps { print(b.name, "->", Connectors.state(b, ask: false).rawValue) }
    DispatchQueue.global().asyncAfter(deadline: .now() + 8) { print("TIMEOUT: the tab list call did not return (an unanswered macOS permission prompt?)"); exit(2) }
    DispatchQueue.global().async { if let b = Connectors.browser(named: "Brave Browser"), let r = Connectors.tabs(b) { print("active:", r.active, "tabs:", r.tabs.map { "\($0.index) \($0.title.prefix(25))" }) } else { print("tabs: nil") }; exit(0) }
    RunLoop.main.run()
}
if args.count > 1 && args[1] == "--snap" {
    let s = AX.snapshot()
    print("app=\(s.app) window=\(s.window) els=\(s.els.count) menu=\(s.items.count) err=\(s.error)")
    print(s.items.prefix(8).map { "\($0.menu)>\($0.item)" }.joined(separator: " | "))
    print(s.els.prefix(80).map { "\($0.role)/\($0.sub):\($0.label.prefix(25))" }.joined(separator: " | "))
    exit(0)
}

if args.count > 1 && args[1] == "--selftest" { exit(SelfTest.run()) }
if args.count > 1 && args[1] == "--scan" { for m in ModelStore.scan() { print(m.source, "|", m.name, "|", ModelStore.gb(m.bytes)) }; print("free:", ModelStore.gb(ModelStore.freeDisk())); exit(0) }
if args.count > 2 && args[1] == "--search" {
    Task { do { let r = try await ModelStore.search(args[2], stt: args.contains("--stt")); print(r.prefix(6).joined(separator: "\n"))
        if let f = r.first { for x in try await ModelStore.files(f, stt: args.contains("--stt")).prefix(5) { print("  ", x.file, ModelStore.gb(x.bytes)) } } } catch { print("error", error) }; exit(0) }
    RunLoop.main.run()
}
if args.count > 1 && args[1] == "--choose" {   // local GGUF helper end-to-end: starts bundled/available llama-server, picks among fake options
    let s = Settings.shared; if let m = ModelStore.scan().first(where: { $0.name.lowercased().contains("qwen3-0.6b") }) { s.localModelPath = m.path }; s.llmKind = .local
    Task { let pk = Providers.picker(s, consent: { _, _ in false })
        for (req, opts) in [("open the second button", ["button \"Cancel\"", "button \"Save\"", "button \"Help\""]), ("make the text larger", ["menu View > Zoom In", "menu View > Zoom Out", "menu File > Print"]), ("order a pizza", ["menu File > Print", "menu Edit > Copy"])] {
            let i = await pk?(req, opts); print(req, "->", i.map { opts[$0] } ?? "none") }
        LocalLlama.shared.stop(); exit(0) }
    RunLoop.main.run()
}
if args.count > 2 && args[1] == "--stt" {
    let s = Settings.shared; s.sttKind = .local
    if let m = ModelStore.scan().first(where: { ModelStore.isSpeech($0.name) }) { s.sttModelPath = m.path }
    Task { do { let t0 = Date(); print(try await STT.transcribe(URL(fileURLWithPath: args[2]), s, hints: ["Brave", "Outlook", "Safari"]), String(format: "(%.1fs, cold)", Date().timeIntervalSince(t0))) } catch { print("error:", error) }; LocalWhisper.shared.stop(); exit(0) }
    RunLoop.main.run()
}
if args.count > 2 && args[1] == "--delete-model" {   // test hook for the Models-page delete logic (app-folder models only)
    if let e = Catalog.all.first(where: { $0.file == args[2] }) { ModelCenter.shared.delete(e, Settings.shared); print("exists now:", FileManager.default.fileExists(atPath: e.path)) } else { print("not in catalog") }
    exit(0)
}
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
