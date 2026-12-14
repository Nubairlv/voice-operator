import Foundation
import AppKit
import ApplicationServices

enum Actuators {
    static let keycodes: [String: CGKeyCode] = {
        var d: [String: CGKeyCode] = [:]
        for (c, i) in zip("asdfhgzxcvbqweryt", [0,1,2,3,4,5,6,7,8,9,11,12,13,14,15,16,17] as [CGKeyCode]) { d[String(c)] = i }
        let more: [String: CGKeyCode] = ["1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,"0":29,"]":30,"o":31,"u":32,"[":33,"i":34,"p":35,
            "return":36,"enter":36,"l":37,"j":38,"'":39,"k":40,";":41,"\\":42,",":43,"/":44,"n":45,"m":46,".":47,"tab":48,"space":49,"`":50,"delete":51,"backspace":51,
            "escape":53,"esc":53,"forwarddelete":117,"home":115,"end":119,"pageup":116,"pagedown":121,"left":123,"right":124,"down":125,"up":126,
            "f1":122,"f2":120,"f3":99,"f4":118,"f5":96,"f6":97,"f7":98,"f8":100,"f9":101,"f10":109,"f11":103,"f12":111]
        return d.merging(more) { $1 }
    }()
    static let flags: [String: CGEventFlags] = ["shift": .maskShift, "control": .maskControl, "option": .maskAlternate, "command": .maskCommand]
    static let known: [String: String] = ["home": NSHomeDirectory(), "downloads": NSHomeDirectory() + "/Downloads", "documents": NSHomeDirectory() + "/Documents",
        "desktop": NSHomeDirectory() + "/Desktop", "pictures": NSHomeDirectory() + "/Pictures", "movies": NSHomeDirectory() + "/Movies", "music": NSHomeDirectory() + "/Music",
        "applications": "/Applications", "projects": NSHomeDirectory() + "/Projects"]

    static func frontApp() -> String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "" }

    // MARK: app resolution (exact > partial > alias > fuzzy for misheard names)
    private static var appCache: (Date, [URL])?
    static func installedApps() -> [URL] {
        if let c = appCache, Date().timeIntervalSince(c.0) < 60 { return c.1 }       // scanning 6 folders on every command was wasted time
        var out: [URL] = []; defer { appCache = (Date(), out) }
        for d in ["/Applications", "/System/Applications", "/System/Library/CoreServices", "/System/Applications/Utilities", "/Applications/Utilities", NSHomeDirectory() + "/Applications"] {
            if let c = try? FileManager.default.contentsOfDirectory(atPath: d) { out += c.filter { $0.hasSuffix(".app") }.map { URL(fileURLWithPath: d + "/" + $0) } }
        }
        return out
    }
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b); if x.isEmpty || y.isEmpty { return 0 }
        var prev = Array(0...y.count)
        for i in 1...x.count { var cur = [i]; for j in 1...y.count { cur.append(min(prev[j] + 1, cur[j-1] + 1, prev[j-1] + (x[i-1] == y[j-1] ? 0 : 1))) }; prev = cur }
        return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
    }
    static let browsers: Set<String> = ["Brave Browser", "Google Chrome", "Safari", "Arc", "Firefox", "Microsoft Edge", "Opera", "Vivaldi"]
    /// Well-known sites, so "go to youtube" means the website when a browser is in front (never a lookalike app).
    static let sites: [String: String] = ["youtube": "youtube.com", "gmail": "mail.google.com", "google": "google.com", "github": "github.com", "twitter": "x.com", "x": "x.com", "reddit": "reddit.com", "linkedin": "linkedin.com", "facebook": "facebook.com", "instagram": "instagram.com", "amazon": "amazon.com", "netflix": "netflix.com", "wikipedia": "wikipedia.org", "google maps": "maps.google.com", "maps": "maps.google.com", "google drive": "drive.google.com", "drive": "drive.google.com", "google docs": "docs.google.com", "google calendar": "calendar.google.com", "calendar": "calendar.google.com", "chatgpt": "chatgpt.com", "claude": "claude.ai", "stack overflow": "stackoverflow.com", "hacker news": "news.ycombinator.com", "google translate": "translate.google.com", "translate": "translate.google.com", "whatsapp": "web.whatsapp.com", "spotify": "open.spotify.com", "twitch": "twitch.tv", "pinterest": "pinterest.com", "ebay": "ebay.com", "bbc": "bbc.com", "cnn": "cnn.com"]
    /// "youtube" -> https://youtube.com, "example.org" -> https://example.org, otherwise nil (never guess an unknown word).
    static func siteURL(_ spoken: String) -> URL? {
        var n = spoken.lowercased().trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)); n = n.replacingOccurrences(of: #"\s+(?:website|site|dot com|\.com)$"#, with: "", options: .regularExpression)
        if let d = sites[n] { return URL(string: "https://" + d) }
        if n.range(of: #"^[a-z0-9][a-z0-9-]*(\.[a-z0-9-]+)+$"#, options: .regularExpression) != nil { return URL(string: "https://" + n) }
        return nil
    }
    /// loose = also prefix and fuzzy matches (speech-to-text misspellings); strict = exact name or alias only.
    static func resolveApp(_ name: String, loose: Bool = true) -> URL? {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces); if n.isEmpty { return nil }
        let apps = installedApps()
        let alias = ["outlook": "microsoft outlook", "word": "microsoft word", "excel": "microsoft excel", "braid": "brave browser", "brave": "brave browser", "brain": "brave browser", "bravo": "brave browser"]
        let stem = { (u: URL) in u.deletingPathExtension().lastPathComponent.lowercased().replacingOccurrences(of: "™", with: "").replacingOccurrences(of: "®", with: "").trimmingCharacters(in: .whitespaces) }
        if let a = apps.first(where: { stem($0) == n }) { return a }
        if let al = alias[n], let a = apps.first(where: { stem($0) == al }) { return a }
        if !loose { return nil }
        // loose: the spoken name must START the app name (or follow "microsoft "), never sit in the middle ("youtube" must not find "Adblock for YouTube")
        if let a = apps.filter({ let s = stem($0); return s.hasPrefix(n + " ") || s.hasPrefix(n) || s.hasPrefix("microsoft " + n) }).sorted(by: { stem($0).count < stem($1).count }).first { return a }
        if n.count >= 4 {
            var best: (Double, URL)? = nil   // compare to the full name or its FIRST word only; a middle word ("Adblock for YouTube") is not the app
            for a in apps { for w in [stem(a), stem(a).split(separator: " ").first.map(String.init) ?? ""] { let s = similarity(n, w); if s >= 0.75, s > (best?.0 ?? 0) { best = (s, a) } } }
            return best?.1
        }
        return nil
    }
    static func findPath(_ spec: String) -> URL? {
        let s = spec.trimmingCharacters(in: .whitespaces)
        if let k = known[s.lowercased().replacingOccurrences(of: " folder", with: "")] { return URL(fileURLWithPath: k) }
        let expanded = (s as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: expanded) { return URL(fileURLWithPath: expanded) }
        for base in known.values { let p = base + "/" + s; if FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) } }
        return nil
    }

    // MARK: executors → (status, detail)
    static func perform(_ a: Action) -> (String, String) {
        switch a.kind {
        case .openApp:
            guard let u = URL(string: "file://" + a.path) ?? Optional(URL(fileURLWithPath: a.path)) as URL? else { return ("error", "bad path") }
            let sem = DispatchSemaphore(value: 0); var err: Error?
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: a.path), configuration: { let c = NSWorkspace.OpenConfiguration(); c.activates = true; return c }()) { _, e in err = e; sem.signal() }
            _ = sem.wait(timeout: .now() + 8); _ = u
            if let e = err { return ("error", e.localizedDescription) }
            for _ in 0..<20 { if frontApp().lowercased() == a.name.lowercased() { break }; Thread.sleep(forTimeInterval: 0.1) }
            return ("ok", a.name)
        case .quitApp:
            let n = a.name.lowercased()
            guard let r = NSWorkspace.shared.runningApplications.first(where: { ($0.localizedName ?? "").lowercased() == n }) else { return ("error", "not running") }
            return r.terminate() ? ("ok", a.name) : ("error", "terminate refused")
        case .connector:
            if !a.pack.isEmpty { return Packs.perform(a) }
            guard let b = Connectors.browser(named: a.app) else { return ("error", "unknown app") }
            return Connectors.run(b, verb: a.item, index: a.x, url: a.text)
        case .openURL:
            guard let u = URL(string: a.text) else { return ("error", "bad address") }
            guard let app = NSWorkspace.shared.frontmostApplication?.bundleURL, browsers.contains(frontApp()) else { return NSWorkspace.shared.open(u) ? ("ok", (u.host ?? "site") + " (default browser)") : ("error", "could not open") }
            let sem = DispatchSemaphore(value: 0); var err: Error?
            NSWorkspace.shared.open([u], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, e in err = e; sem.signal() }
            _ = sem.wait(timeout: .now() + 8)
            return err == nil ? ("ok", u.host ?? "site") : ("error", err!.localizedDescription)
        case .openPath: return NSWorkspace.shared.open(URL(fileURLWithPath: a.path)) ? ("ok", URL(fileURLWithPath: a.path).lastPathComponent) : ("error", "could not open")
        case .key: return pressKey(a)
        case .type: return typeText(a.text)
        case .click: return click(x: a.x, y: a.y, right: a.right, double: a.double, useCurrent: !a.hasXY)
        case .scroll: return scroll(a)
        case .menu: return AX.pressMenu(menu: a.menu, item: a.item)
        case .ui: return AX.pressElement(a)
        }
    }
    static func pressKey(_ a: Action) -> (String, String) {
        guard AX.trusted else { return ("blocked", "Accessibility not granted") }
        let (mods, key) = Gate.chord(a.keys)
        guard let code = keycodes[key] else { return ("error", "unknown key '\(key)'") }
        var f: CGEventFlags = []; for m in mods { if let x = flags[m] { f.insert(x) } }
        for _ in 0..<max(1, a.count) { for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down); e?.flags = f; e?.post(tap: .cghidEventTap); usleep(10_000) } }
        return ("ok", "key")
    }
    static func typeText(_ t: String) -> (String, String) {
        guard AX.trusted else { return ("blocked", "Accessibility not granted") }
        for ch in t { let u = Array(String(ch).utf16)
            for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down); e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u); e?.post(tap: .cghidEventTap) }
            usleep(8_000) }
        return ("ok", "typed \(t.count) chars")
    }
    static func click(x: Int, y: Int, right: Bool, double: Bool, useCurrent: Bool = false) -> (String, String) {
        guard AX.trusted else { return ("blocked", "Accessibility not granted") }
        let p = useCurrent ? (CGEvent(source: nil)?.location ?? .zero) : CGPoint(x: x, y: y)
        let (dn, up, btn): (CGEventType, CGEventType, CGMouseButton) = right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
        for i in 1...(double ? 2 : 1) { for t in [dn, up] { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: btn); e?.setIntegerValueField(.mouseEventClickState, value: Int64(i)); e?.post(tap: .cghidEventTap) }; usleep(30_000) }
        return ("ok", "click")
    }
    static func scroll(_ a: Action) -> (String, String) {
        guard AX.trusted else { return ("blocked", "Accessibility not granted") }
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(a.direction == "up" ? a.amount : -a.amount), wheel2: 0, wheel3: 0)
        e?.post(tap: .cghidEventTap); return ("ok", "scroll")
    }
}
