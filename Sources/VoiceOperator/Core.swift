import Foundation
import AppKit

enum Kind: String { case openApp, quitApp, openPath, openURL, connector, key, type, click, scroll, menu, ui }

struct Action {
    var kind: Kind
    var tier = "grammar"
    var name = "", path = "", spec = "", text = "", keys: [String] = [], count = 1
    var x = 0, y = 0, hasXY = false, double = false, right = false
    var direction = "down", amount = 5
    var app = "", menu = "", item = ""
    var uiPath = "", role = "", label = "", fx = 0, fy = 0, fw = 0, fh = 0
    var query = ""
    var pack = "", slots: [String: String] = [:]    // app-pack verb + its typed slot values
    var quiet = false                       // result may contain private content: show it, but never write it to the log file
    init(_ k: Kind) { kind = k }
}

enum Verdict: String { case allow, confirm, deny }

enum Paths {
    static let support: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceOperator")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var log: URL { support.appendingPathComponent("actions.jsonl") }
    static var kill: URL { support.appendingPathComponent("KILL") }
    static var models: URL {
        let u = support.appendingPathComponent("models"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }
}

enum Kill {
    static var on: Bool { FileManager.default.fileExists(atPath: Paths.kill.path) }
    static func set(_ v: Bool) { if v { FileManager.default.createFile(atPath: Paths.kill.path, contents: Data()) } else { try? FileManager.default.removeItem(at: Paths.kill) } }
}

/// Action log: what was done, never what was typed or read (length only).
enum ActionLog {
    static func write(_ d: [String: Any]) {
        var e = d; e["ts"] = ISO8601DateFormatter().string(from: Date())
        guard let data = try? JSONSerialization.data(withJSONObject: e), var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let attrs = try? FileManager.default.attributesOfItem(atPath: Paths.log.path), (attrs[.size] as? Int ?? 0) > 512_000 {
            try? FileManager.default.removeItem(at: Paths.log.appendingPathExtension("1")); try? FileManager.default.moveItem(at: Paths.log, to: Paths.log.appendingPathExtension("1"))
        }
        if let h = try? FileHandle(forWritingTo: Paths.log) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.write(to: Paths.log, atomically: true, encoding: .utf8) }
    }
    static func tail(_ n: Int = 40) -> String {
        guard let s = try? String(contentsOf: Paths.log, encoding: .utf8) else { return "(empty)" }
        return s.split(separator: "\n").suffix(n).joined(separator: "\n")
    }
}

func rx(_ pattern: String, _ s: String, caseInsensitive: Bool = true) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return nil }
    let ns = s as NSString
    guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (0..<m.numberOfRanges).map { i in m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
}

// MARK: - Gate (port of the Python gate; one gate for every action from every tier)
enum Gate {
    static let comms: Set<String> = ["microsoft outlook", "mail", "messages", "slack", "microsoft teams", "teams", "whatsapp", "telegram", "discord", "signal", "zoom.us", "zoom"]
    static let terminals: Set<String> = ["terminal", "iterm2", "iterm", "kitty", "alacritty", "wezterm", "ghostty", "warp", "hyper"]
    static let credentialApps = ["passwords", "keychain access", "1password", "bitwarden"]
    static let riskyExt: Set<String> = [".command", ".sh", ".pkg", ".dmg", ".app", ".scpt", ".workflow", ".terminal", ".jar", ".exe"]
    static let credRe = #"\b(\w*password\w*|passwd|passcode|otp|2fa|totp|cvc|cvv|card number|security code|keychain)\b"#
    static let buyRe = #"\b(buy now|purchase|checkout|place order|pay now)\b"#
    static let shellRe = #"(rm\s+-|sudo|curl\b.*\||do shell script|osascript|mkfs|diskutil erase)"#
    static let risk = #"\b(send|delete|trash|erase|empty|discard|don.?t save|replace|overwrite|buy|pay|purchase|sign out|log ?out|quit|force quit|shut ?down|restart|remove|clear|reset|uninstall|format|submit|publish|post)\b"#
    static let alwaysConfirm: [(Set<String>, String, String)] = [
        (["command"], "q", "quit app"), (["command", "option"], "q", "quit/log out"), (["command", "shift"], "q", "log out"),
        (["command", "option"], "escape", "force quit"), (["command"], "delete", "delete"), (["command"], "backspace", "delete"),
        (["command", "option"], "delete", "delete permanently"), (["command"], "return", "send"), (["command"], "enter", "send"),
        (["command", "shift"], "return", "send"), (["command"], "s", "save/overwrite"), (["command", "shift"], "s", "save/overwrite"),
        (["command"], "p", "print")]
    static let modAlias = ["cmd": "command", "⌘": "command", "opt": "option", "alt": "option", "ctrl": "control"]

    static func chord(_ keys: [String]) -> (Set<String>, String) {
        var mods = Set<String>(), key = ""
        for k0 in keys { let k = modAlias[k0.lowercased()] ?? k0.lowercased()
            if ["command", "option", "control", "shift", "fn"].contains(k) { mods.insert(k) } else { key = k } }
        return (mods, key)
    }

    static func evaluate(_ a: Action, front: String) -> (Verdict, String) {
        let app = front.lowercased()
        let inComms = comms.contains(app), inTerm = terminals.contains(app)
        switch a.kind {
        case .openApp, .quitApp:
            let n = a.name.lowercased()
            if n.isEmpty || credentialApps.contains(where: { n.contains($0) }) || n.contains("keychain") || n.contains("password") { return (.deny, "credential app or unresolved name") }
            return a.kind == .quitApp ? (.confirm, "quit app") : (.allow, "open app: \(a.name)")
        case .connector:
            if !a.pack.isEmpty { return Packs.verdict(a) }
            guard let b = Connectors.browser(named: a.app), Connectors.verbs[b.role]?.contains(a.item) == true else { return (.deny, "unknown connector action") }
            if a.item == "newtab", !a.text.isEmpty { guard let u = URL(string: a.text), u.scheme == "https" || u.scheme == "http", u.host != nil else { return (.deny, "not a plain web address") } }
            _ = b; return (.allow, "\(a.app): \(a.label)")
        case .openURL:
            guard let u = URL(string: a.text), u.scheme == "https", u.host != nil else { return (.deny, "not a plain https address") }
            return (.allow, "open website in your browser")
        case .openPath:
            if a.path.isEmpty { return (.deny, "unresolved path") }
            let u = URL(fileURLWithPath: a.path); let nm = u.lastPathComponent.lowercased()
            if nm.contains("keychain") || nm.contains("password") { return (.confirm, "credential-related file/app") }
            if riskyExt.contains("." + u.pathExtension.lowercased()) || (FileManager.default.isExecutableFile(atPath: a.path) && !u.hasDirectoryPath) { return (.confirm, "opening executable-type file") }
            return (.allow, "open path")
        case .type:
            if rx(credRe, a.text) != nil { return (.confirm, "credential-like text") }
            if rx(buyRe, a.text) != nil { return (.confirm, "possible purchase") }
            if inTerm { return (.confirm, "typing into a terminal") }
            if rx(shellRe, a.text) != nil { return (.confirm, "shell-like text") }
            if a.text.contains("\n") && inComms { return (.confirm, "newline in a mail/chat app may send") }
            return (.allow, "type text")
        case .key:
            let (mods, key) = chord(a.keys)
            for (need, k, why) in alwaysConfirm where mods.isSuperset(of: need) && key == k { return (.confirm, why) }
            if ["delete", "backspace", "forwarddelete"].contains(key) && (inComms || app == "finder") { return (.confirm, "delete in mail/chat/Finder") }
            if ["return", "enter"].contains(key) && (inComms || inTerm) { return (.confirm, "Return in mail/chat/terminal may send or run") }
            return (.allow, "key")
        case .click:
            return inComms ? (.confirm, "click inside a mail/chat app may hit Send/Delete") : (.allow, "click")
        case .scroll: return (.allow, "scroll")
        case .menu:
            let title = "\(a.menu) \(a.item)"
            if rx(risk, title) != nil { return (.confirm, "menu item '\(a.item)' looks destructive/outgoing") }
            if inComms && rx(#"\b(reply|forward|move|archive|junk|mark)\b"#, title) != nil { return (.confirm, "mail/chat menu action") }
            return (.allow, "menu \(a.menu) > \(a.item)")
        case .ui:
            if rx(risk, a.label) != nil || rx(#"\b(reply|forward|confirm|place order|checkout|check out|unsubscribe|accept|agree|allow)\b"#, a.label) != nil {
                return (.confirm, "on-screen \(a.role) '\(a.label.prefix(40))' looks destructive/outgoing") }
            if inComms && ["button", "popupbutton", "menubutton"].contains(a.role) { return (.confirm, "button inside a mail/chat app may send/delete") }
            return (.allow, "press \(a.role) '\(a.label.prefix(40))'")
        }
    }
}
