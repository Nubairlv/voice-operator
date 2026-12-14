import Foundation
import AppKit

// MARK: - App packs: one JSON file describes how to control one app (or one tool server) by voice.
// The engine, not the pack, enforces safety: slot values reach scripts as DATA (never spliced into source), risk can only be
// raised by a pack, and anything risky is refused in hands-free mode. See packs/README.md.

enum ScriptSource: Codable {
    case text(String)
    init(from d: Decoder) throws { let c = try d.singleValueContainer(); if let s = try? c.decode(String.self) { self = .text(s) } else { self = .text(try c.decode([String].self).joined(separator: "\n")) } }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); if case .text(let s) = self { try c.encode(s) } }
    var source: String { if case .text(let s) = self { return s }; return "" }
}
struct MCPCall: Codable { var server: String; var tool: String; var args: [String: String]? }
struct MCPServerSpec: Codable { var command: String; var args: [String]?; var env: [String: String]? }   // env value "keychain:<name>" reads the secret from the Keychain
struct PackVerb: Codable {
    var say: [String]                       // phrase patterns (regex, matched against the whole utterance, case-insensitive; named groups fill slots)
    var label: String?                      // shown in the activity card and the confirm dialog
    var slots: [String: String]?            // name -> text | html | number | address | url
    var args: [String]?                     // slot names passed, in order, to `on voice(...)`
    var applescript: ScriptSource?          // must define `on voice(...)`; NEVER substitute slots into the text
    var mcp: MCPCall?
    var global: Bool?                       // fires even when the app is not in front
    var when: [String]?                     // fires only when one of these apps is in front
    var requiresRunning: Bool?
    var isPrivate: Bool?                    // result is shown but never written to the log file (default true for MCP)
    var risk: String?                       // "confirm" or "deny": can only RAISE the engine's own floor
    enum CodingKeys: String, CodingKey { case say, label, slots, args, applescript, mcp, global, when, requiresRunning = "requires_running", isPrivate = "private", risk }
}
struct PackTest: Codable { var say: String; var verb: String?; var front: String? }   // verb nil => must match nothing
struct Pack: Codable {
    var schema: Int; var id: String; var app: String; var bundle: String?; var about: String?
    var verbs: [String: PackVerb]; var servers: [String: MCPServerSpec]?; var tests: [PackTest]?
    var bundled: Bool { Packs.bundledIDs.contains(id) }
    enum CodingKeys: String, CodingKey { case schema, id, app, bundle, about, verbs, servers, tests }
}

enum Packs {
    static var bundledIDs = Set<String>()
    static var loadErrors: [String] = []
    private static var cache: [Pack]?
    static var userDir: URL { Paths.support.appendingPathComponent("packs") }
    static func dirs() -> [(URL, Bool)] {
        var out: [(URL, Bool)] = []
        if let e = ProcessInfo.processInfo.environment["VO_PACKS"] { out.append((URL(fileURLWithPath: e), false)) }
        if let r = Bundle.main.resourceURL?.appendingPathComponent("packs"), FileManager.default.fileExists(atPath: r.path) { out.append((r, true)) }
        else {   // running from .build/debug during development
            let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            for up in [3, 4, 5] { var u = exe; for _ in 0..<up { u.deleteLastPathComponent() }; let p = u.appendingPathComponent("Resources/packs"); if FileManager.default.fileExists(atPath: p.path) { out.append((p, true)); break } }
        }
        out.append((userDir, false)); return out
    }
    static func reload() { cache = nil; _ = all }
    static var all: [Pack] {
        if let c = cache { return c }
        var out: [Pack] = []; loadErrors = []; bundledIDs = []
        for (d, bundled) in dirs() {
            for f in ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).sorted() where f.hasSuffix(".json") {
                do { let p = try JSONDecoder().decode(Pack.self, from: Data(contentsOf: d.appendingPathComponent(f)))
                    guard p.schema == 1 else { loadErrors.append("\(f): unsupported schema \(p.schema)"); continue }
                    if out.contains(where: { $0.id == p.id }) { loadErrors.append("\(f): duplicate pack id \(p.id)"); continue }
                    if bundled { bundledIDs.insert(p.id) }; out.append(p)
                } catch { loadErrors.append("\(f): \(error)") }
            }
        }
        cache = out; return out
    }
    static func pack(_ id: String) -> Pack? { all.first { $0.id == id } }

    // enabled state: bundled packs are on unless switched off; packs from the user's folder are OFF until the user turns them on
    static let defaults = UserDefaults.standard
    static var testAll: Bool { ProcessInfo.processInfo.environment["VO_ENABLE_ALL_PACKS"] == "1" }
    static func enabled(_ p: Pack) -> Bool {
        if testAll { return true }
        let on = Set(defaults.stringArray(forKey: "packs.on") ?? []), off = Set(defaults.stringArray(forKey: "packs.off") ?? [])
        return p.bundled ? !off.contains(p.id) : on.contains(p.id)
    }
    static func setEnabled(_ p: Pack, _ v: Bool) {
        var on = Set(defaults.stringArray(forKey: "packs.on") ?? []), off = Set(defaults.stringArray(forKey: "packs.off") ?? [])
        if v { on.insert(p.id); off.remove(p.id) } else { on.remove(p.id); off.insert(p.id) }
        defaults.set(Array(on), forKey: "packs.on"); defaults.set(Array(off), forKey: "packs.off")
    }
    static func serverEnabled(_ p: Pack, _ s: String) -> Bool { testAll || (defaults.stringArray(forKey: "mcp.on") ?? []).contains("\(p.id)/\(s)") }
    static func setServerEnabled(_ p: Pack, _ s: String, _ v: Bool) {
        var on = Set(defaults.stringArray(forKey: "mcp.on") ?? []); if v { on.insert("\(p.id)/\(s)") } else { on.remove("\(p.id)/\(s)"); MCPHost.shared.stop("\(p.id)/\(s)") }
        defaults.set(Array(on), forKey: "mcp.on")
    }

    /// Apps that need the macOS Automation permission (packs with AppleScript verbs).
    static var apps: [ConnApp] { all.filter { enabled($0) && $0.bundle != nil && $0.verbs.values.contains { $0.applescript != nil } }.map { ConnApp(name: $0.app, bundle: $0.bundle!, safari: false, role: $0.id) } }

    // MARK: matching
    static func normalize(_ t: String) -> String { t.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,")).replacingOccurrences(of: #",? please$"#, with: "", options: .regularExpression) }
    static func regex(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: "^(?:" + pattern + ")$", options: [.caseInsensitive]) }
    static func value(_ raw: String, type: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces).prefix(300).description
        switch type {
        case "html": return s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        case "number": return s.filter { $0.isNumber }
        case "address": return Connectors.address(s) ?? ""
        case "url": if let u = URL(string: s), ["http", "https"].contains(u.scheme ?? ""), u.host != nil { return s }; if let u = Actuators.siteURL(s) { return u.absoluteString }; return ""
        default: return s
        }
    }
    /// Which verb (if any) a phrase triggers, given the app in front. Returns the action to run.
    static func plan(_ text: String, front: String) -> Action? {
        let t = normalize(text); if t.isEmpty { return nil }
        for p in all where enabled(p) {
            for (vid, v) in p.verbs.sorted(by: { $0.key < $1.key }) {
                guard eligible(p, v, front: front) else { continue }
                for pat in v.say {
                    guard let re = regex(pat), let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { continue }
                    var slots: [String: String] = [:]
                    for (name, type) in v.slots ?? [:] {
                        let r = m.range(withName: name)
                        slots[name] = (r.location != NSNotFound ? Range(r, in: t).map { String(t[$0]) } : nil).map { value($0, type: type) } ?? ""
                    }
                    var a = Action(.connector); a.app = p.app; a.item = vid; a.pack = p.id; a.slots = slots; a.label = v.label ?? vid; a.tier = "connector"
                    a.quiet = v.isPrivate ?? (v.mcp != nil); return a
                }
            }
        }
        return nil
    }
    static func eligible(_ p: Pack, _ v: PackVerb, front: String) -> Bool {
        if let w = v.when { if !w.contains(front) { return false } } else if v.global != true && front != p.app { return false }
        if v.requiresRunning == true, let b = p.bundle, !Connectors.running(b) { return false }
        if v.applescript != nil, let b = p.bundle { let st = Connectors.state(ConnApp(name: p.app, bundle: b, safari: false, role: p.id)); if st != .connected { return false } }
        if let m = v.mcp, !(serverEnabled(p, m.server) && p.servers?[m.server] != nil) { return false }
        return true
    }

    // MARK: risk (a pack can only raise it)
    static func floor(_ vid: String, _ v: PackVerb) -> Verdict {
        // look at what the script DOES, not at the text it returns ("inbox is empty" must not count as "empty")
        let code = (v.applescript?.source ?? "").replacingOccurrences(of: #""[^"\n]*""#, with: " ", options: .regularExpression)
        let hay = vid + " " + code + " " + (v.mcp?.tool ?? "")
        return rx(Gate.risk, hay.lowercased().replacingOccurrences(of: "_", with: " ")) != nil ? .confirm : .allow
    }
    static func verdict(_ a: Action) -> (Verdict, String) {
        guard let p = pack(a.pack), let v = p.verbs[a.item] else { return (.deny, "unknown pack action") }
        var r = floor(a.item, v)
        if let d = v.risk { if d == "deny" { r = .deny } else if d == "confirm", r == .allow { r = .confirm } }
        if let m = v.mcp, r != .deny { let key = "\(p.id)/\(m.server)"
            if !(MCPHost.shared.readOnly(key, m.tool)) { r = r == .allow ? .confirm : r } }
        return (r, "\(a.app): \(a.label)")
    }

    // MARK: running AppleScript with slots as data
    static func runScript(_ src: String, args: [String]) -> (String?, String?) {
        let work: () -> (String?, String?) = {
            var err: NSDictionary?
            guard let s = NSAppleScript(source: src) else { return (nil, "script could not be created") }
            let ev = NSAppleEventDescriptor(eventClass: 0x61736372 /* ascr */, eventID: 0x70736272 /* psbr */, targetDescriptor: NSAppleEventDescriptor.null(), returnID: -1 /* auto */, transactionID: 0 /* any */)
            ev.setParam(NSAppleEventDescriptor(string: "voice"), forKeyword: 0x736E616D /* snam */)
            let list = NSAppleEventDescriptor.list(); for (i, a) in args.enumerated() { list.insert(NSAppleEventDescriptor(string: a), at: i + 1) }
            ev.setParam(list, forKeyword: 0x2D2D2D2D /* ---- */)
            let r = s.executeAppleEvent(ev, error: &err)
            if let e = err { return (nil, (e[NSAppleScript.errorMessage] as? String) ?? "script error") }
            return (r.stringValue ?? "", nil)
        }
        return Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }
    static func perform(_ a: Action) -> (String, String) {
        guard let p = pack(a.pack), let v = p.verbs[a.item] else { return ("error", "unknown pack action") }
        if let src = v.applescript?.source {
            let (r, err) = runScript(src, args: (v.args ?? []).map { a.slots[$0] ?? "" })
            return err == nil ? ("ok", r ?? "") : ("error", err!)
        }
        if let m = v.mcp {
            var args: [String: Any] = [:]
            for (k, tmpl) in m.args ?? [:] {      // a template that is exactly "{slot}" becomes that slot's value; a number slot becomes a JSON number
                if tmpl.hasPrefix("{"), tmpl.hasSuffix("}"), tmpl.count > 2 { let n = String(tmpl.dropFirst().dropLast()); let val = a.slots[n] ?? ""
                    args[k] = (p.verbs[a.item]?.slots?[n] == "number") ? (Double(val) ?? 0) : val } else { args[k] = tmpl } }
            return MCPHost.shared.call("\(p.id)/\(m.server)", spec: p.servers![m.server]!, tool: m.tool, args: args)
        }
        return ("error", "pack verb has no action")
    }
    /// Called before the gate runs: makes sure an MCP server is started and its tool annotations are known.
    static func prepare(_ a: Action) -> String? {
        guard let p = pack(a.pack), let v = p.verbs[a.item], let m = v.mcp, let spec = p.servers?[m.server] else { return nil }
        guard serverEnabled(p, m.server) else { return "the \(m.server) server is not enabled (Apps tab)" }
        return MCPHost.shared.ensure("\(p.id)/\(m.server)", spec: spec)
    }

    // MARK: lint
    static func lint(_ p: Pack, all packs: [Pack]) -> [String] {
        var out: [String] = []
        func bad(_ s: String) { out.append("✗ \(p.id): \(s)") }
        if p.id.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) == nil { bad("id must be lowercase letters, digits, dashes") }
        for (vid, v) in p.verbs.sorted(by: { $0.key < $1.key }) {
            let w = "verb \(vid)"
            if v.say.isEmpty { bad("\(w): no phrases") }
            if (v.applescript == nil) == (v.mcp == nil) { bad("\(w): needs exactly one of applescript / mcp") }
            var groups = Set<String>()
            for pat in v.say {
                guard let re = regex(pat) else { bad("\(w): bad pattern /\(pat)/"); continue }
                _ = re; if let g = try? NSRegularExpression(pattern: #"\(\?<([a-zA-Z]\w*)>"#) { for m in g.matches(in: pat, range: NSRange(pat.startIndex..., in: pat)) { if let r = Range(m.range(at: 1), in: pat) { groups.insert(String(pat[r])) } } }
            }
            for (n, t) in v.slots ?? [:] { if !["text", "html", "number", "address", "url"].contains(t) { bad("\(w): slot \(n) has unknown type \(t)") }; if !groups.contains(n) { bad("\(w): slot \(n) has no (?<\(n)>…) group in any phrase") } }
            if let s = v.applescript?.source {
                if rx(#"do shell script|run script|load script|system events|keystroke|key code|sudo|osascript"#, s.lowercased()) != nil { bad("\(w): script uses a forbidden construct (shell, nested scripts or fake typing)") }
                if s.range(of: #"\{[a-zA-Z_]\w*\}"#, options: .regularExpression) != nil { bad("\(w): do not substitute {slots} into script text; take them as parameters of `on voice(…)`") }
                let n = (v.args ?? []).count
                if rx(#"on voice\s*\(([^)]*)\)"#, s) == nil { bad("\(w): script must define `on voice(…)`") }
                else if let m = rx(#"on voice\s*\(([^)]*)\)"#, s) { let c = m[1].trimmingCharacters(in: .whitespaces).isEmpty ? 0 : m[1].split(separator: ",").count; if c != n { bad("\(w): `on voice` takes \(c) parameter(s) but args lists \(n)") } }
                for a in v.args ?? [] where v.slots?[a] == nil { bad("\(w): args names unknown slot \(a)") }
                if p.bundle == nil { bad("\(w): AppleScript verbs need the pack's \"bundle\" id") }
                else if NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.bundle!) != nil {
                    var err: NSDictionary?; if !(NSAppleScript(source: s)?.compileAndReturnError(&err) ?? false) { bad("\(w): script does not compile: \((err?[NSAppleScript.errorMessage] as? String) ?? "?")") } }
            }
            if let m = v.mcp { if p.servers?[m.server] == nil { bad("\(w): server \(m.server) is not declared") }
                for (_, t) in m.args ?? [:] { if t.contains("{"), !(t.hasPrefix("{") && t.hasSuffix("}") && t.filter { $0 == "{" }.count == 1) { bad("\(w): an MCP argument must be exactly one {slot} or plain text") } } }
            if let r = v.risk, !["confirm", "deny"].contains(r) { bad("\(w): risk may only be confirm or deny (it can only raise the engine's own level)") }
            out.append("• \(p.id).\(vid): risk floor \(floor(vid, v).rawValue)\(v.risk.map { ", declared \($0)" } ?? "")\(v.global == true ? ", global" : "")")
        }
        for (n, s) in p.servers ?? [:] { out.append("• server \(n): runs `\(s.command) \((s.args ?? []).joined(separator: " "))` — the user must enable it first") }
        // tests: each phrase must hit exactly the expected verb across ALL enabled packs (no hijacking)
        for t in p.tests ?? [] {
            let front = t.front ?? p.app; let hits = hitList(t.say, front: front, packs: packs)
            if let want = t.verb { if hits != ["\(p.id).\(want)"] { bad("test “\(t.say)” expected \(p.id).\(want) but matched \(hits.isEmpty ? "nothing" : hits.joined(separator: ", "))") } }
            else if !hits.isEmpty { bad("test “\(t.say)” should match nothing but matched \(hits.joined(separator: ", "))") }
        }
        return out
    }
    /// Pure phrase matching for lint/tests: ignores whether apps are installed, running or connected.
    static func hitList(_ say: String, front: String, packs: [Pack]) -> [String] {
        let t = normalize(say); var out: [String] = []
        for p in packs { for (vid, v) in p.verbs {
            if let w = v.when { if !w.contains(front) { continue } } else if v.global != true && front != p.app { continue }
            if v.say.contains(where: { regex($0)?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil }) { out.append("\(p.id).\(vid)") } } }
        return out.sorted()
    }
}
