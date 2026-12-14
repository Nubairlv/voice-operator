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

    func handle(_ text: String) async -> [String] {
        var acts = Grammar.parse(text)
        var cands: [Candidate] = []
        let guess = acts?.count == 1 && (acts![0].kind == .openApp || acts![0].kind == .quitApp || (acts![0].kind == .key && !Pipeline.pureKey(text)))
        if acts == nil || guess {
            let snap = AX.snapshot()
            if !snap.error.isEmpty { onLine("context unavailable: \(snap.error)") }
            let (best, score, c) = Context.resolve(text, snap); cands = c.filter { $0.score >= 0.35 }
            if acts == nil { if let b = best { acts = [b] } }
            else if acts![0].kind == .key { acts = best.map { [$0] } ?? acts }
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
        for var a in list {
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
            e["status"] = status; if !detail.isEmpty && a.kind != .type { e["detail"] = String(detail.prefix(120)) }
            ActionLog.write(e); results.append(status)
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
        case .openPath:
            if a.path.isEmpty { guard let p = Actuators.findPath(a.spec) else { return "path not found" }; a.path = p.resolvingSymlinksInPath().path }
        default: break
        }
        return nil
    }
}
