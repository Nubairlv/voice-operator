import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!; var win: NSWindow?; let s = Settings.shared; var killItem: NSMenuItem!; var hotkeyNote = ""

    static func ask(_ title: String, _ info: String, ok: String = "Allow", timeout: TimeInterval = 25) -> Bool {
        var result = false
        let run = {
            let a = NSAlert(); a.messageText = title; a.informativeText = info; a.addButton(withTitle: "Cancel"); a.addButton(withTitle: ok)   // first button = default = Cancel
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { if NSApp.modalWindow != nil { NSApp.abortModal() } }
            result = a.runModal() == .alertSecondButtonReturn }
        if Thread.isMainThread { run() } else { DispatchQueue.main.sync(execute: run) }
        return result
    }
    static func askConsent(_ k: LLMKind, _ sample: String) -> Bool {
        ask("Send to \(k.rawValue)?", "This provider is outside your Mac. It would receive text like:\n\n\(sample)\n\nYou can revoke this in Settings > AI.", ok: "Allow this provider", timeout: 60)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "🎙"
        let m = NSMenu()
        let hd = m.addItem(withTitle: "Open Voice Operator", action: #selector(openSettings), keyEquivalent: "o"); hd.target = self
        killItem = NSMenuItem(title: "Stop everything", action: #selector(toggleKill), keyEquivalent: "k"); killItem.target = self; m.addItem(killItem)
                m.addItem(.separator()); m.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m; refreshKill()
        if s.sttKind == .local, !FileManager.default.fileExists(atPath: s.sttModelPath),
           let m = ModelStore.scan().filter({ ModelStore.isSpeech($0.name) }).sorted(by: { $0.bytes < $1.bytes }).first { s.sttModelPath = m.path }   // smallest installed whisper model
        let p = Pipeline.shared
        p.confirm = { AppDelegate.ask("Voice Operator wants to:", $0) }
        p.onLine = { Activity.shared.add($0) }
        Recorder.shared.onPhase = { ph in DispatchQueue.main.async { Activity.shared.phase = ph } }
        p.picker = { r, o in await Providers.picker(Settings.shared, consent: AppDelegate.askConsent)?(r, o) }
        if let e = Recorder.shared.register(key: s.hotkeyKey, mods: s.hotkeyMods) { hotkeyNote = e; print("hotkey:", e) }
        Recorder.shared.onFinished = { wav in Task { await self.handleAudio(wav) } }
        if !AX.trusted || ProcessInfo.processInfo.arguments.contains("--settings") { openSettings() }
    }
    func handleAudio(_ wav: URL) async {
        do {
            let hints = Actuators.installedApps().map { $0.deletingPathExtension().lastPathComponent } + AX.snapshot().els.prefix(40).map { $0.label }
            let text = try await STT.transcribe(wav, s, hints: hints).trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
            guard !text.isEmpty else { Recorder.shared.sound("Basso"); DispatchQueue.main.async { Activity.shared.phase = "idle" }; return }
            ActionLog.write(["action": "heard", "len": text.count])
            Activity.shared.begin(text)
            let r = await Pipeline.shared.handle(text); Activity.shared.finish(r)
            DispatchQueue.main.async { Activity.shared.phase = "idle" }
            Recorder.shared.sound(!r.isEmpty && r.allSatisfy({ $0 == "ok" }) ? "Tink" : "Pop")
        } catch { ActionLog.write(["action": "stt", "status": "error", "detail": String(describing: error).prefix(100).description]); Activity.shared.begin("(couldn't transcribe)"); Activity.shared.add("\(error.localizedDescription)"); Activity.shared.finish([]); Recorder.shared.sound("Basso"); DispatchQueue.main.async { Activity.shared.phase = "idle" } }
    }
    @objc func toggleKill() { Kill.set(!Kill.on); refreshKill() }
    func refreshKill() { killItem.state = Kill.on ? .on : .off; item.button?.title = Kill.on ? "⛔️" : "🎙" }
    @objc func openSettings() {
        if win == nil { win = NSWindow(contentViewController: NSHostingController(rootView: RootView())); win?.title = "Voice Operator"; win?.styleMask = [.titled, .closable]; win?.isReleasedWhenClosed = false }
        NSApp.activate(ignoringOtherApps: true); win?.makeKeyAndOrderFront(nil)
    }
}
