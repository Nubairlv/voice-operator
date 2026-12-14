import Foundation
import AppKit
import ApplicationServices

/// Direct connections to other apps through their own scripting interface (instead of reading the screen and clicking).
/// The app only ever runs FIXED script templates with escaped values; model output never becomes script text.
enum ConnState: String { case connected = "Connected", needsPermission = "Needs permission", notRunning = "Open the app to check", notInstalled = "Not installed" }

struct ConnApp { let name: String; let bundle: String; var safari = false; var role = "browser" }
struct TabInfo { let index: Int; let title: String; let url: String }

enum Connectors {
    static let browsers: [ConnApp] = [
        ConnApp(name: "Brave Browser", bundle: "com.brave.Browser", safari: false), ConnApp(name: "Google Chrome", bundle: "com.google.Chrome", safari: false),
        ConnApp(name: "Microsoft Edge", bundle: "com.microsoft.edgemac", safari: false), ConnApp(name: "Arc", bundle: "company.thebrowser.Browser", safari: false),
        ConnApp(name: "Vivaldi", bundle: "com.vivaldi.Vivaldi", safari: false), ConnApp(name: "Safari", bundle: "com.apple.Safari", safari: true)]
    static func browser(named n: String) -> ConnApp? { browsers.first { $0.name == n } }
    static func app(named n: String) -> ConnApp? { (browsers + Packs.apps).first { $0.name == n } }
    static let verbs: [String: Set<String>] = ["browser": ["tab", "newtab", "close", "reload", "back", "forward"]]
    /// Spoken addresses: "jane at example dot com" -> jane@example.com
    static func address(_ s: String) -> String? {
        let t = s.lowercased().replacingOccurrences(of: " at ", with: "@").replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: " ", with: "")
        return t.range(of: #"^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$"#, options: .regularExpression) != nil ? t : nil
    }
    static func installed(_ b: ConnApp) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundle) != nil }
    static func running(_ bundle: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty }

    // MARK: permission (macOS asks once per app; there is no way around that)
    private static var cache: [String: (Date, ConnState)] = [:]
    static func state(_ b: ConnApp, ask: Bool = false) -> ConnState {
        if !ask, let c = cache[b.bundle], Date().timeIntervalSince(c.0) < 5 { return c.1 }
        let st: ConnState
        if !installed(b) { st = .notInstalled }
        else if !running(b.bundle) { st = .notRunning }
        else {
            let d = NSAppleEventDescriptor(bundleIdentifier: b.bundle)
            let r = AEDeterminePermissionToAutomateTarget(d.aeDesc!, typeWildCard, typeWildCard, ask)
            st = r == noErr ? .connected : .needsPermission
        }
        cache[b.bundle] = (Date(), st); return st
    }
    /// Asks macOS to show its "allow control" prompt for this app (launches it quietly first if needed). Blocks until answered.
    static func connect(_ b: ConnApp) -> ConnState {
        guard installed(b) else { return .notInstalled }
        if !running(b.bundle), let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundle) {
            let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.hides = true; let sem = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: u, configuration: c) { _, _ in sem.signal() }; _ = sem.wait(timeout: .now() + 10)
            for _ in 0..<30 where !running(b.bundle) { Thread.sleep(forTimeInterval: 0.2) }; Thread.sleep(forTimeInterval: 1)
        }
        return state(b, ask: true)
    }

    // MARK: running fixed scripts
    private static let q = DispatchQueue(label: "vo.applescript")
    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
    @discardableResult static func script(_ src: String) -> (String?, String?) {
        // NSAppleScript is not thread-safe and delivers its reply on the main run loop: run it on the main thread
        // (the app's main loop is free; the CLI test modes keep it spinning too).
        let work: () -> (String?, String?) = {
            var err: NSDictionary?; let r = NSAppleScript(source: src)?.executeAndReturnError(&err)
            if let e = err { return (nil, (e[NSAppleScript.errorMessage] as? String) ?? "script error") }
            return (r?.stringValue ?? "", nil)
        }
        return Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }

    // MARK: browser verbs
    static func tabs(_ b: ConnApp) -> (active: Int, tabs: [TabInfo])? {
        let body = b.safari
            ? "set act to index of current tab of front window\n repeat with t in tabs of front window\n set i to i + 1\n set out to out & i & (character id 31) & (name of t) & (character id 31) & (URL of t) & (character id 30)\n end repeat"
            : "set act to active tab index of front window\n repeat with t in tabs of front window\n set i to i + 1\n set out to out & i & (character id 31) & (title of t) & (character id 31) & (URL of t) & (character id 30)\n end repeat"
        let (r, err) = script("tell application \"\(b.name)\"\n if (count of windows) is 0 then return \"0\" & (character id 29)\n set out to \"\"\n set i to 0\n \(body)\n return (act as text) & (character id 29) & out\nend tell")
        guard err == nil, let s = r else { return nil }
        let halves = s.components(separatedBy: "\u{1D}"); guard halves.count == 2 else { return nil }
        let tabs = halves[1].components(separatedBy: "\u{1E}").compactMap { rec -> TabInfo? in
            let f = rec.components(separatedBy: "\u{1F}"); guard f.count == 3, let i = Int(f[0]) else { return nil }; return TabInfo(index: i, title: f[1], url: f[2]) }
        return (Int(halves[0]) ?? 0, tabs)
    }
    static func run(_ b: ConnApp, verb: String, index: Int, url: String) -> (String, String) {
        let n = b.name; var cmd: String
        switch verb {
        case "tab": cmd = b.safari ? "set current tab of front window to tab \(index) of front window" : "set active tab index of front window to \(index)"
        case "newtab":
            cmd = b.safari ? "tell front window to set current tab to (make new tab with properties {URL:\"\(esc(url))\"})" : (url.isEmpty ? "tell front window to make new tab" : "tell front window to make new tab with properties {URL:\"\(esc(url))\"}")
            if !b.safari && !url.isEmpty { cmd = "if (count of windows) is 0 then make new window\n " + cmd }
        case "close": cmd = b.safari ? "close current tab of front window" : "close active tab of front window"
        case "reload": cmd = b.safari ? "tell front window to set URL of current tab to (URL of current tab of front window)" : "reload active tab of front window"
        case "back": if b.safari { return ("error", "not supported for Safari") }; cmd = "go back active tab of front window"
        case "forward": if b.safari { return ("error", "not supported for Safari") }; cmd = "go forward active tab of front window"
        default: return ("error", "unknown verb")
        }
        let (_, err) = script("tell application \"\(n)\"\n \(cmd)\nend tell")
        return err == nil ? ("ok", "\(n): \(verb)") : ("error", err!)
    }

    // MARK: understanding a spoken request for a connected browser
    static let ordWords = Context.ord.merging(["last": -1, "next": -2, "previous": -3, "prior": -3]) { a, _ in a }
    static func score(_ q: Set<String>, _ t: TabInfo) -> Double {
        if q.isEmpty { return 0 }
        var hay = Set(Context.tokens(t.title))
        if let h = URL(string: t.url)?.host { hay.formUnion(h.lowercased().replacingOccurrences(of: "www.", with: "").split(separator: ".").map(String.init)) }
        return Double(q.filter { hay.contains($0) }.count) / Double(q.count)
    }
    /// Returns the connector action for phrases about the browser in front, or nil to let the screen-reading path handle it.
    static func plan(_ text: String, front: String) -> Action? {
        if let a = Packs.plan(text, front: front) { return a }
        guard let b = browser(named: front), state(b) == .connected else { return nil }
        let low = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,")).replacingOccurrences(of: ",? please$", with: "", options: .regularExpression)
        func act(_ verb: String, index: Int = 0, url: String = "", why: String) -> Action { var a = Action(.connector); a.app = b.name; a.item = verb; a.x = index; a.text = url; a.label = why; a.tier = "connector"; return a }
        if rx(#"^(?:open |make |create )?(?:a |another )?new tab$"#, low) != nil { return act("newtab", why: "new tab") }
        if rx(#"^(?:close|exit)\s+(?:this|the current|the|a|that|current)?\s*tab$"#, low) != nil { return act("close", why: "close tab") }
        if rx(#"^(?:reload|refresh)(?:\s+(?:the|this)\s+(?:page|tab))?$"#, low) != nil { return act("reload", why: "reload") }
        if rx(#"^(?:go\s+)?back$"#, low) != nil { return act("back", why: "back") }
        if rx(#"^(?:go\s+)?forward$"#, low) != nil { return act("forward", why: "forward") }
        guard let (act0, tabs) = tabs(b), !tabs.isEmpty else { return nil }
        // "the third tab", "last tab", "next tab", "tab 4"
        if let m = rx(#"^(?:go to |switch to |open |select |show )?(?:the )?(\w+) tab$"#, low), let o = ordWords[m[1]] {
            let i = o > 0 ? o : o == -1 ? tabs.count : o == -2 ? (act0 % tabs.count) + 1 : (act0 - 2 + tabs.count) % tabs.count + 1
            if (1...tabs.count).contains(i) { return act("tab", index: i, why: "tab \(i) '\(tabs[i - 1].title.prefix(30))'") }
        }
        if let m = rx(#"^(?:go to |switch to |open |select )?tab (\d+)$"#, low), let i = Int(m[1]), (1...tabs.count).contains(i) { return act("tab", index: i, why: "tab \(i) '\(tabs[i - 1].title.prefix(30))'") }
        // "go to youtube", "switch to the gmail tab", "open github": a tab that matches, else a well-known site in a new tab
        if let m = rx(#"^(?:go to|switch to|open|show|take me to|pull up|bring up)\s+(?:the\s+)?(.+?)(?:\s+tab|\s+page|\s+website|\s+site)?$"#, low) {
            let name = m[1]
            if Actuators.resolveApp(name, loose: false) != nil && Actuators.siteURL(name) == nil { return nil }          // an exact app name: leave it to the app launcher
            let q = Set(Context.tokens(name))
            let ranked = tabs.map { ($0, score(q, $0)) }.filter { $0.1 >= 0.99 || ($0.1 >= 0.6 && q.count > 1) }.sorted { ($0.1, $0.0.index == act0 ? 0 : 1) > ($1.1, $1.0.index == act0 ? 0 : 1) }
            if let best = ranked.first?.0 { return act("tab", index: best.index, why: "tab \(best.index) '\(best.title.prefix(30))'") }
            if let u = Actuators.siteURL(name) { return act("newtab", url: u.absoluteString, why: "open \(u.host ?? "site") in a new tab") }
        }
        return nil
    }
}

// MARK: - Apps page
import SwiftUI
struct AppsView: View {
    @State var tick = 0; @State var busy: String? = nil; @State var note = ""
    var list: [ConnApp] { (Connectors.browsers + Packs.apps).filter { Connectors.installed($0) } }
    func what(_ b: ConnApp) -> String { b.role == "browser" ? "read and switch tabs, open sites" : (Packs.pack(b.role)?.about ?? "") }
    var body: some View {
        _ = tick      // re-read connection states on every tick WITHOUT changing the view's identity (an .id(tick) here rebuilt the page and threw the scroll position away)
        return ScrollView { VStack(alignment: .leading, spacing: 14) {
            Text("Apps").font(.title3.weight(.semibold))
            Text("Connect an app and Voice Operator can control it directly (read real tab titles, open and close tabs) instead of reading the screen and clicking. It's faster and more exact. Apps you don't connect keep working through the screen.")
                .font(.callout).foregroundColor(.secondary)
            HStack { Button("Connect all") { connectAll() }.disabled(busy != nil); if busy != nil { ProgressView().controlSize(.small); Text("Waiting for you to answer the macOS prompt…").font(.caption).foregroundColor(.secondary) }; Spacer() }
            Text("macOS asks you once per app: “Voice Operator wants to control …”. Choose Allow. You can change it later in System Settings → Privacy & Security → Automation.").font(.caption).foregroundColor(.secondary)
            Text("Apps").font(.headline).padding(.top, 4)
            ForEach(list, id: \.bundle) { b in row(b) }
            Text("Packs").font(.headline).padding(.top, 10)
            Text("A pack teaches Voice Operator what to say and do for one app or tool server. Packs you add to the packs folder stay off until you turn them on here.").font(.caption).foregroundColor(.secondary)
            ForEach(Packs.all, id: \.id) { p in packRow(p) }
            HStack { Button("Open packs folder") { try? FileManager.default.createDirectory(at: Packs.userDir, withIntermediateDirectories: true); NSWorkspace.shared.open(Packs.userDir) }; Button("Reload packs") { Packs.reload(); tick += 1 }; Spacer() }.controlSize(.small)
            ForEach(Packs.loadErrors, id: \.self) { Text("⚠︎ " + $0).font(.caption).foregroundColor(.orange) }
            if !note.isEmpty { Text(note).font(.caption).foregroundColor(.orange) }
        }.padding(20) }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in if busy == nil { tick += 1 } }
    }
    func row(_ b: ConnApp) -> some View {
        let st = Connectors.state(b)
        return HStack {
            Image(systemName: st == .connected ? "checkmark.circle.fill" : "circle.dashed").foregroundColor(st == .connected ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) { Text(b.name).fontWeight(.medium); Text(st == .connected ? "Connected · \(what(b))" : st == .needsPermission ? "Needs your permission · \(what(b))" : "Open \(b.name) once, then press Connect").font(.caption).foregroundColor(.secondary) }
            Spacer()
            if st != .connected { Button("Connect") { connect([b]) }.disabled(busy != nil) }
        }.padding(10).background(Color.primary.opacity(0.05)).cornerRadius(10)
    }
    func packRow(_ p: Pack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { VStack(alignment: .leading, spacing: 2) { Text(p.app).fontWeight(.medium); Text((p.bundled ? "Built in" : "Added by you") + " · " + (p.about ?? "\(p.verbs.count) actions")).font(.caption).foregroundColor(.secondary) }
                Spacer(); Toggle("", isOn: Binding(get: { Packs.enabled(p) }, set: { Packs.setEnabled(p, $0); tick += 1 })).labelsHidden() }
            if !p.bundled && !Packs.enabled(p) {
                Text("Before you turn this on — it can: " + p.verbs.keys.sorted().map { v in (Packs.floor(v, p.verbs[v]!) == .allow && p.verbs[v]!.risk == nil ? "" : "⚠︎ ") + (p.verbs[v]!.label ?? v) }.joined(separator: ", ")).font(.caption).foregroundColor(.secondary) }
            ForEach((p.servers ?? [:]).keys.sorted(), id: \.self) { s in
                let sp = p.servers![s]!
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text("Tool server “\(s)”").font(.caption.weight(.medium)); Spacer()
                        Toggle("Allow it to run", isOn: Binding(get: { Packs.serverEnabled(p, s) }, set: { Packs.setServerEnabled(p, s, $0); tick += 1 })).toggleStyle(.checkbox).font(.caption) }
                    Text("This is a program that would run on your Mac: \(sp.command) \((sp.args ?? []).joined(separator: " "))").font(.caption).foregroundColor(.orange)
                }
            }
        }.padding(10).background(Color.primary.opacity(0.05)).cornerRadius(10)
    }
    func connect(_ bs: [ConnApp]) {
        busy = bs.first?.name; note = ""
        DispatchQueue.global().async {
            var denied: [String] = []
            for b in bs where Connectors.state(b, ask: false) != .connected { if Connectors.connect(b) != .connected { denied.append(b.name) } }
            DispatchQueue.main.async { busy = nil; tick += 1; if !denied.isEmpty { note = "Not connected: \(denied.joined(separator: ", ")). If you clicked Don't Allow, enable it in System Settings → Privacy & Security → Automation." } }
        }
    }
    func connectAll() { connect(list) }
}
