import Foundation
import AppKit

/// text -> grammar -> (context arbitration) -> optional model PICK among real candidates -> gate -> actuator -> log
final class Pipeline {
    static let shared = Pipeline()
    var confirm: (String) -> Bool = { _ in false }
    var picker: ((String, [String]) async -> Int?)?     // set by the AI layer; may be nil (core runs without any model)
    var dry = false
    var strict = false                                  // hands-free: only strong, unambiguous matches may act
    var onLine: (String) -> Void = { print($0) }

    static let verbCtx = #"^(?:please\s+)?(?:click|press|tap|hit|select|choose|pick|toggle|turn)\b"#
    static let keyWords: Set<String> = Set(Actuators.keycodes.keys).union(["command", "cmd", "control", "ctrl", "option", "alt", "shift", "plus", "key", "times", "time", "twice", "once", "then", "the", "a", "press", "hit", "push", "please", "arrow", "page", "up", "down", "left", "right", "enter", "escape", "and", "tab", "space", "delete", "return"]).union(Context.ord.keys)
    static func pureKey(_ t: String) -> Bool { t.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).allSatisfy { keyWords.contains(String($0)) || Int($0) != nil } }

    static let typeInto = #"^(?:please\s+)?(?:type|write|enter|put)\s+(.+?)\s+(?:in|into|in to|on)\s+(?:the\s+)?(.+?)(?:\s+(?:field|box|bar))?$"#
    /// "type hello in the search box [then press enter]": find the field on screen, focus it, type, then continue with the rest.
    /// Never types blindly: if no field matches, nothing happens.
    func typeIntoPlan(_ text: String, snap: Snapshot? = nil) -> [Action]?? {
        let parts = text.components(separatedBy: " then ")
        guard let m = rx(Pipeline.typeInto, parts[0].trimmingCharacters(in: CharacterSet(charactersIn: ".!? ")).lowercased()) else { return .none }
        let original = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: ".!? "))
        let what = rx(Pipeline.typeInto, original).map { $0[1] } ?? m[1]
        let (best, score, _) = Context.resolve("click the \(m[2]) field", snap ?? AX.snapshot())
        guard var focus = best, score >= 0.5, focus.kind == .ui else { return .some(nil) }
        focus.tier = "context"
        var t = Action(.type); t.text = what
        var plan = [focus, t]
        if parts.count > 1 { guard let rest = Grammar.parse(parts.dropFirst().joined(separator: " then ")) else { return .some(nil) }; plan += rest }
        return .some(plan)
    }

    /// `snap` lets the caller pass a screen read it already made (e.g. while the speech was being transcribed).
    func handle(_ text: String, snap: Snapshot? = nil) async -> [String] {
        if let plan = typeIntoPlan(text, snap: snap) { guard let p = plan else { ActionLog.write(["action": "none", "verdict": "-", "status": "no-field"]); onLine("couldn't find that field on screen"); return [] }; return run(p) }
        if let c = Connectors.plan(text, front: Actuators.frontApp()) {
            if strict && (c.item == "close" || (!c.pack.isEmpty && Gate.evaluate(c, front: "").0 != .allow)) { ActionLog.write(["action": "none", "status": "close-not-allowed-hands-free"]); onLine("closing by hands-free voice is off; use the push-to-talk key"); return [] }
            return run([c]) }
        var acts = Grammar.parse(text)
        var cands: [Candidate] = []
        let guess = acts?.count == 1 && (acts![0].kind == .openApp || acts![0].kind == .quitApp || (acts![0].kind == .key && !Pipeline.pureKey(text)))
        if acts == nil || guess {
            let snap = snap ?? AX.snapshot()
            if !snap.error.isEmpty { onLine("context unavailable: \(snap.error)") }
            let (best, score, c) = Context.resolve(text, snap); cands = c.filter { $0.score >= 0.35 }
            if acts == nil { if let b = best { acts = [b] } }
            else if acts![0].kind == .key { acts = best.map { [$0] } ?? acts }
            else if acts![0].kind == .openApp, Actuators.resolveApp(acts![0].name, loose: false) == nil {
                // Not an exact app name. Order: something on screen (a tab, link, button) -> a well-known website in the browser -> a close app-name match.
                let nm = acts![0].name
                if let b = best, score >= 0.7 { acts = [b] }
                else if let u = Actuators.siteURL(nm) { var a = Action(.openURL); a.text = u.absoluteString; a.tier = "context"; acts = [a] }
                else if Actuators.resolveApp(nm) == nil { acts = best.map { [$0] } }      // not an app at all -> must be something on screen
            }
            else if let p = Actuators.resolveApp(acts![0].name) {
                if let b = best {
                    let nm = acts![0].name.lowercased(), stem = p.deletingPathExtension().lastPathComponent.lowercased()
                    let exact = nm == stem || stem.split(separator: " ").map(String.init).contains(nm)
                    if rx(Pipeline.verbCtx, text.lowercased().trimmingCharacters(in: .whitespaces)) != nil || (score >= 0.9 && !exact) { acts = [b] }
                }
            } else { acts = best.map { [$0] } }              // not an app at all -> must be something on screen
        }
        if acts == nil, !cands.isEmpty, let pick = picker, let i = await pick(text, cands.map { $0.desc }), cands.indices.contains(i) {
            var a = cands[i].action; a.tier = "model"; acts = [a]
        }
        // hands-free: never click plain text on a guess
        if strict, let l = acts { acts = l.filter { !($0.kind == .ui && ["statictext", "image", "heading"].contains($0.role)) }; if acts!.isEmpty { acts = nil } }
        guard let list = acts, !list.isEmpty else { ActionLog.write(["action": "none", "verdict": "-", "status": "unrecognized"]); onLine("not understood"); return [] }
        return run(list)
    }

    func run(_ list: [Action]) -> [String] {
        var results: [String] = []
        for (idx, var a) in list.enumerated() {
            if Kill.on { ActionLog.write(["action": a.kind.rawValue, "status": "killed"]); onLine("KILL SWITCH active"); results.append("killed"); break }
            if let err = prepare(&a) { ActionLog.write(["action": a.kind.rawValue, "tier": a.tier, "status": "error", "detail": err]); onLine("\(a.kind.rawValue): \(err)"); results.append("error"); continue }
            let input: Set<Kind> = [.key, .type, .click, .scroll, .menu, .ui]
            let front = input.contains(a.kind) ? Actuators.frontApp() : ""
            let evaluated = input.contains(a.kind) ? NSWorkspace.shared.frontmostApplication : nil
            let (v, why) = Gate.evaluate(a, front: front)
            var e: [String: Any] = ["action": a.kind.rawValue, "tier": a.tier, "verdict": v.rawValue, "why": why]
            if a.kind == .type { e["len"] = a.text.count }
            var status = "ok", detail = ""
            if v == .deny { status = "denied" }
            else if dry { status = "dry-run" }
            else if v == .confirm && !confirm("\(a.kind.rawValue) [\(front.isEmpty ? "system" : front)] — \(why)") { status = "refused" }
            else if input.contains(a.kind) && refocus(evaluated, front) { status = "aborted"; detail = "frontmost app changed since the gate evaluated it" }
            else { (status, detail) = Actuators.perform(a); if v == .confirm { e["confirmed"] = true } }
            e["status"] = status; if !detail.isEmpty && a.kind != .type && !a.quiet { e["detail"] = String(detail.prefix(120)) }
            ActionLog.write(e); results.append(status)
            if idx < list.count - 1 && [.ui, .click, .menu].contains(a.kind) && status == "ok" { Thread.sleep(forTimeInterval: 0.3) }   // let the screen settle before the next step
            onLine("[\(a.tier)] \(a.kind.rawValue) \(v.rawValue)(\(why)) -> \(status)" + (detail.isEmpty ? "" : ": \(detail)"))
        }
        return results
    }

    /// After a confirm dialog our own app is in front: bring the evaluated app back, wait until it really is frontmost,
    /// then re-check the kill switch. Returns true when the action must be aborted.
    func refocus(_ app: NSRunningApplication?, _ name: String) -> Bool {
        if Kill.on { return true }
        if Actuators.frontApp() != name {
            app?.activate(options: [.activateIgnoringOtherApps])
            for _ in 0..<20 { if Actuators.frontApp() == name { break }; Thread.sleep(forTimeInterval: 0.1) }
        }
        return Kill.on || Actuators.frontApp() != name
    }

    /// Resolve names/paths ONCE, so the gate evaluates exactly what the actuator will run.
    func prepare(_ a: inout Action) -> String? {
        switch a.kind {
        case .openApp, .quitApp:
            guard let p = Actuators.resolveApp(a.name) else { return "no app matching '\(a.name)'" }
            a.name = p.deletingPathExtension().lastPathComponent; a.path = p.path
        case .connector:
            if !a.pack.isEmpty, let err = Packs.prepare(a) { return err }
        case .openPath:
            if a.path.isEmpty { guard let p = Actuators.findPath(a.spec) else { return "path not found" }; a.path = p.resolvingSymlinksInPath().path }
        default: break
        }
        return nil
    }
}
