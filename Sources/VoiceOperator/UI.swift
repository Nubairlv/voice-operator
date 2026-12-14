import SwiftUI
import AVFoundation

// MARK: - Live activity (in memory only; the on-disk log never stores what you said)
struct ActivityEntry: Identifiable { let id = UUID(); let time = Date(); var heard: String; var lines: [String] = []; var ok: Bool? = nil }
final class Activity: ObservableObject {
    static let shared = Activity()
    @Published var entries: [ActivityEntry] = []
    @Published var phase = "idle"            // idle | listening | thinking
    func begin(_ heard: String) { DispatchQueue.main.async { self.entries.insert(ActivityEntry(heard: heard), at: 0); if self.entries.count > 30 { self.entries.removeLast() } } }
    func add(_ line: String) { DispatchQueue.main.async { if !self.entries.isEmpty { self.entries[0].lines.append(Activity.friendly(line)) } } }
    func finish(_ results: [String]) { DispatchQueue.main.async { if !self.entries.isEmpty { self.entries[0].ok = !results.isEmpty && results.allSatisfy { $0 == "ok" || $0 == "dry-run" } } } }
    static func friendly(_ l: String) -> String {
        if l.contains("-> ok") { return "✓ " + (l.components(separatedBy: "-> ok: ").last.flatMap { $0.isEmpty ? nil : $0 } ?? "done") }
        if l.contains("-> dry-run") { return "• would do: " + (l.components(separatedBy: "] ").dropFirst().first?.components(separatedBy: " allow").first ?? l) }
        if l.contains("-> refused") { return "✋ you declined" }
        if l.contains("-> denied") { return "⛔ blocked by the safety gate" }
        if l.contains("-> aborted") { return "↩︎ stopped: the screen changed" }
        if l.contains("not understood") { return "? didn't understand that" }
        return l
    }
}

// MARK: - Voice (home)
struct VoiceView: View {
    @ObservedObject var s = Settings.shared; @ObservedObject var a = Activity.shared; @ObservedObject var c = ModelCenter.shared; @ObservedObject var hf = HandsFree.shared
    @State var tick = 0; @State var typed = ""; @State var dry = false; @State var killed = Kill.on
    var axOK: Bool { AX.trusted }; var micOK: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    var hotkey: String { (s.hotkeyMods.split(separator: "+").map { ["control": "⌃", "option": "⌥", "command": "⌘", "shift": "⇧"][String($0)] ?? "" }.joined()) + s.hotkeyKey.capitalized }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            status
            if !axOK || !micOK { permissions }
            HStack(spacing: 8) {
                chip("Speech", s.sttKind == .local ? (s.sttModelPath.isEmpty ? "choose a model" : ((s.sttModelPath as NSString).lastPathComponent)) : s.sttKind.rawValue)
                chip("AI helper", s.llmKind == .none ? "off" : s.llmKind.rawValue)
            }
            Text("Recent").font(.headline)
            if a.entries.isEmpty { Text("Nothing yet. Hold \(hotkey), say a command, release.").foregroundColor(.secondary).font(.callout).padding(.vertical, 6) }
            ScrollView { VStack(spacing: 8) { ForEach(a.entries) { e in card(e) } } }
            Divider()
            HStack { TextField("Or type a command…", text: $typed).textFieldStyle(.roundedBorder).onSubmit(run); Toggle("Preview only", isOn: $dry).toggleStyle(.checkbox); Button("Run", action: run).disabled(typed.isEmpty) }
        }.padding(20).id(tick).onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in tick += 1; killed = Kill.on }
    }
    var status: some View {
        let (color, title, sub): (Color, String, String) = killed ? (.red, "Stopped", "Nothing will be done until you resume.") :
            !axOK || !micOK ? (.orange, "Needs permission", "Grant the items below to start.") :
            hf.on ? (.purple, a.phase == "working" ? "Hands-free · working…" : "Hands-free · listening", "Just keep talking, one command at a time. Say “stop listening” to end.") :
            a.phase == "listening" ? (.blue, "Listening…", "Release the key when you're done.") :
            a.phase == "thinking" ? (.blue, "Working…", "") : (.green, "Ready", "Hold \(hotkey) and speak, or tap it once for hands-free.")
        return HStack(spacing: 12) {
            Circle().fill(color).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.title3.weight(.semibold)); if !sub.isEmpty { Text(sub).font(.callout).foregroundColor(.secondary) } }
            Spacer()
            if !killed { Button(hf.on ? "End hands-free" : "Start hands-free") { hf.toggle() }.disabled(!axOK || !micOK) }
            Button(killed ? "Resume" : "Stop everything") { Kill.set(!killed); killed = Kill.on }.tint(killed ? .green : .red)
        }
    }
    var permissions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !axOK { row("Accessibility", "lets it see and operate other apps") { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) } }
            if !micOK { row("Microphone", "hears you while you hold the key") { AVCaptureDevice.requestAccess(for: .audio) { _ in } } }
        }.padding(12).background(Color.orange.opacity(0.12)).cornerRadius(10)
    }
    func row(_ t: String, _ why: String, _ grant: @escaping () -> Void) -> some View { HStack { VStack(alignment: .leading) { Text(t).fontWeight(.medium); Text(why).font(.caption).foregroundColor(.secondary) }; Spacer(); Button("Allow…", action: grant) } }
    func chip(_ k: String, _ v: String) -> some View { HStack(spacing: 4) { Text(k).foregroundColor(.secondary); Text(v).lineLimit(1) }.font(.caption).padding(.horizontal, 9).padding(.vertical, 4).background(Color.primary.opacity(0.07)).cornerRadius(12) }
    func card(_ e: ActivityEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text("“\(e.heard)”").fontWeight(.medium); Spacer(); if let ok = e.ok { Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundColor(ok ? .green : .orange) } else { ProgressView().controlSize(.small) } }
            ForEach(Array(e.lines.enumerated()), id: \.offset) { Text($0.element).font(.caption).foregroundColor(.secondary) }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.05)).cornerRadius(10)
    }
    func run() {
        let t = typed; guard !t.isEmpty else { return }; typed = ""
        Task { let p = Pipeline.shared; let was = p.dry; p.dry = dry; Activity.shared.begin(t); let r = await p.handle(t); Activity.shared.finish(r); p.dry = was }
    }
}

// MARK: - Connections (optional outside services)
struct ConnectionsView: View {
    @ObservedObject var s = Settings.shared
    @State var okey = Keychain.get("llm.openai"); @State var akey = Keychain.get("llm.anthropic"); @State var skey = Keychain.get("stt.http"); @State var test = ""
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) {
            card("AI helper", "Picks the right button or menu when your wording is vague. It can only choose from what's really on screen, and every action still passes the safety gate.") {
                Picker("", selection: $s.llmKind) { ForEach(LLMKind.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden()
                switch s.llmKind {
                case .local: Text(s.localModelPath.isEmpty ? "Choose a model in Models → AI helper." : "Using \((s.localModelPath as NSString).lastPathComponent). Runs on this Mac.").font(.caption).foregroundColor(.secondary)
                case .openai: TextField("Address, e.g. https://api.openai.com/v1", text: $s.llmURL); TextField("Model name", text: $s.llmModel)
                    SecureField("API key (kept in your Keychain)", text: $okey).onChange(of: okey) { Keychain.set("llm.openai", $0) }
                case .anthropic: TextField("Model (default claude-haiku-5-5)", text: $s.llmModel)
                    SecureField("API key (kept in your Keychain)", text: $akey).onChange(of: akey) { Keychain.set("llm.anthropic", $0) }
                case .codex: Text(CLIChooser.find("codex") == nil ? "The codex command isn't installed." : "Uses the Codex you're already signed into. Voice Operator never reads its login.").font(.caption).foregroundColor(.secondary)
                case .claudeCLI: Text(CLIChooser.find("claude") == nil ? "The claude command isn't installed." : "Uses the Claude Code you're already signed into. Voice Operator never reads its login.").font(.caption).foregroundColor(.secondary)
                case .none: Text("Commands are understood with rules and what's on screen only.").font(.caption).foregroundColor(.secondary)
                }
                if s.llmKind.external {
                    Toggle("Hide emails and long numbers before sending", isOn: $s.redact)
                    Text("Only your spoken words and a list of on-screen labels are sent, and only after you approve a sample the first time.").font(.caption).foregroundColor(.secondary)
                    Button("Ask me again before sending") { s.setConsent(s.llmKind, false) }.controlSize(.small)
                }
                if s.llmKind != .none { HStack { Button("Test connection") { Task { let p = Providers.picker(s, consent: AppDelegate.askConsent); let i = await p?("open the second button", ["button \"Cancel\"", "button \"Save\"", "button \"Help\""]); test = i == 1 ? "Works ✓" : "No usable answer — see the activity log" } }; Text(test).font(.caption) } }
            }
            card("Speech", "Normally the built-in model from the Models tab. You can use a speech service instead (for example another app on this Mac).") {
                Picker("", selection: $s.sttKind) { ForEach(STTKind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                if s.sttKind == .http { TextField("Address, e.g. http://127.0.0.1:8710/v1", text: $s.sttURL); TextField("Model name", text: $s.sttModel)
                    SecureField("API key (optional)", text: $skey).onChange(of: skey) { Keychain.set("stt.http", $0) } }
            }
            card("Push-to-talk key", "Hold to talk, release to run.") {
                HStack { Picker("", selection: $s.hotkeyMods) { Text("⌃⌥").tag("control+option"); Text("⌃⇧").tag("control+shift"); Text("⌥⇧").tag("option+shift"); Text("⌘⌥").tag("command+option") }.labelsHidden().frame(width: 90)
                    Picker("", selection: $s.hotkeyKey) { ForEach(["space", "v", "j", "k", "f5", "f6", "f13", "f14", "f15"], id: \.self) { Text($0.capitalized).tag($0) } }.labelsHidden().frame(width: 110)
                    Button("Apply") { if let e = Recorder.shared.register(key: s.hotkeyKey, mods: s.hotkeyMods) { test = e } else { test = "Key set ✓" } }; Spacer() }
            }
        }.padding(20) }
    }
    func card<C: View>(_ title: String, _ sub: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline); Text(sub).font(.caption).foregroundColor(.secondary); content() }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.05)).cornerRadius(12)
    }
}

// MARK: - Shell
enum Section: String, CaseIterable, Identifiable { case voice = "Voice", models = "Models", apps = "Apps", connections = "Connections"; var id: String { rawValue }
    var icon: String { ["Voice": "mic.fill", "Models": "square.stack.3d.down.right", "Apps": "puzzlepiece.extension", "Connections": "link"][rawValue] ?? "circle" } }

struct RootView: View {
    @State var sel: Section = .voice
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Section.allCases) { sct in
                    Button { sel = sct } label: { Label(sct.rawValue, systemImage: sct.icon).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7).padding(.horizontal, 10)
                        .background(sel == sct ? Color.accentColor.opacity(0.15) : Color.clear).cornerRadius(8) }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(12).frame(width: 170).background(Color.primary.opacity(0.04))
            Group { switch sel { case .voice: VoiceView(); case .models: ModelsView(); case .apps: AppsView(); case .connections: ConnectionsView() } }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(width: 760, height: 540)
    }
}
