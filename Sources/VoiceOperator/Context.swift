import Foundation

struct Candidate { var score: Double; var desc: String; var action: Action }

/// Interprets a command against what is ON SCREEN now (frontmost app's elements + menu bar).
enum Context {
    static let ord: [String: Int] = ["first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "last": -1]
    static let noun: [String: String] = ["tab": "tab", "tabs": "tab", "button": "button", "link": "link", "field": "field", "box": "field", "bar": "field", "input": "field",
        "textbox": "field", "checkbox": "checkbox", "toggle": "checkbox", "switch": "checkbox", "result": "item", "item": "item", "row": "item", "message": "item",
        "email": "item", "mail": "item", "conversation": "item", "thread": "item", "heading": "heading", "dropdown": "popup", "menu": "popup"]
    static let stop: Set<String> = ["a", "an", "the", "this", "that", "current", "my", "please", "to", "of", "it", "go", "now", "and", "or", "with", "is", "so", "for", "me"]
    static let fill: Set<String> = ["the", "a", "an", "on", "to", "of", "please", "button", "link", "tab", "me", "for", "my", "this", "that", "one", "page", "in"]
    static let synonyms = ["refresh": "reload", "tabs": "tab", "windows": "window", "fullscreen": "full", "private": "incognito", "restore": "reopen", "prev": "previous", "preferences": "settings"]

    static func tokens(_ s0: String) -> [String] {
        var s = s0.lowercased().replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "re-", with: "re")
        for (p, r) in [(#"\b(bigger|larger|enlarge|magnify|zoom closer)\b"#, "zoom in"), (#"\b(smaller|shrink|zoom away)\b"#, "zoom out")] {
            s = s.replacingOccurrences(of: p, with: r, options: .regularExpression) }
        var out: [String] = []
        for w0 in s.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init) {
            var w = synonyms[w0] ?? w0; if stop.contains(w) { continue }
            if w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") { w.removeLast() }
            out.append(w)
        }
        return out
    }
    static func cls(_ e: UIElement) -> String {
        if e.sub == "tabbutton" || e.role == "tab" || (e.role == "radiobutton" && e.anc.contains("tabgroup")) { return "tab" }
        switch e.role { case "textfield", "textarea", "searchfield", "combobox": return "field"; case "checkbox", "switch": return "checkbox"
        case "popupbutton", "menubutton": return "popup"; case "row", "statictext": return "item"; case "radiobutton": return "button"; default: return e.role }
    }
    static func nativeTab(_ e: UIElement) -> Bool { e.sub == "tabbutton" && !e.anc.contains("webarea") }

    struct Query { var verb = ""; var rest = ""; var ordinal: Int?; var noun: String?; var rel: Int? }
    static func parse(_ text: String) -> Query {
        var low = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        for s in [" please", " for me", " now"] where low.hasSuffix(s) { low.removeLast(s.count) }
        var q = Query()
        let verbRe = #"^(?:please\s+)?(?:go(?: back)?\s+to|switch(?: back)?\s+to|jump\s+to|navigate\s+to|move\s+to|open|launch|start|click(?:\s+on)?|press|tap|hit|select|choose|pick|focus(?:\s+on)?|show(?:\s+me)?|bring\s+up|activate|toggle|turn\s+(?:on|off))\s+"#
        if let r = low.range(of: verbRe, options: [.regularExpression, .caseInsensitive]) { q.verb = String(low[r]); q.rest = String(low[r.upperBound...]) } else { q.rest = low }
        let nouns = noun.keys.sorted { $0.count > $1.count }.joined(separator: "|"), ords = ord.keys.joined(separator: "|")
        if let m = rx(#"\b(?:the\s+)?("# + ords + #"|\d+)(?:st|nd|rd|th)?\s+(?:one\s+)?("# + nouns + #")\b"#, q.rest) {
            q.ordinal = Int(m[1]) ?? ord[m[1]]; q.noun = noun[m[2]]
        } else if let m = rx(#"\b("# + nouns + #")\s+(?:number\s+|no\.?\s*)?("# + ords + #"|\d+)\b"#, q.rest) {
            q.ordinal = Int(m[2]) ?? ord[m[2]]; q.noun = noun[m[1]]
        } else if let m = rx(#"\b(next|previous|prev)\s+("# + nouns + #")\b"#, q.rest) {
            q.rel = m[1] == "next" ? 1 : -1; q.noun = noun[m[2]]
        } else if let m = rx(#"\b("# + nouns + #")\s*$"#, q.rest) { q.noun = noun[m[1]] }
        return q
    }
    static func score(_ qt: Set<String>, _ label: String) -> Double {
        let t = Set(tokens(label)); if qt.isEmpty || t.isEmpty { return 0 }
        let inter = Double(qt.intersection(t).count); if inter == 0 { return 0 }
        return inter / Double(qt.count) * (0.7 + 0.3 * inter / Double(t.count))
    }
    static func menuScore(_ qt: Set<String>, _ title: String) -> Double {
        let t = Set(tokens(title)); if qt.isEmpty || t.isEmpty { return 0 }
        let inter = Double(qt.intersection(t).count); return inter == 0 ? 0 : 2 * inter / Double(qt.count + t.count)
    }
    static func uiAction(_ e: UIElement, _ app: String, _ q: String) -> Action {
        var a = Action(.ui); a.tier = "context"; a.uiPath = e.path; a.role = e.role; a.label = e.label; a.fx = e.x; a.fy = e.y; a.fw = e.w; a.fh = e.h; a.app = app; a.query = q; return a
    }
    static func desc(_ e: UIElement) -> String { "\(e.role) \"\(e.label)\"" + (e.anc.isEmpty ? "" : " (\(e.anc.split(separator: ">").last ?? ""))") }

    /// -> best action (only if clear) + ranked candidates
    static func resolve(_ text: String, _ snap: Snapshot) -> (Action?, Double, [Candidate]) {
        let q = parse(text); var els = snap.els
        let native = els.contains(where: nativeTab)
        if q.noun == "tab" && native { els = els.filter { nativeTab($0) || cls($0) != "tab" } }
        if let n = q.noun, q.ordinal != nil || q.rel != nil {
            var group = els.filter { cls($0) == n }; if n == "tab" && native { group = group.filter(nativeTab) }
            var pick: UIElement?
            if let o = q.ordinal, !group.isEmpty { let i = o > 0 ? o - 1 : group.count + o; if group.indices.contains(i) { pick = group[i] } }
            else if let r = q.rel, let cur = group.firstIndex(where: { $0.sel }), group.indices.contains(cur + r) { pick = group[cur + r] }
            if let p = pick { let a = uiAction(p, snap.app, text); return (a, 1.0, [Candidate(score: 1, desc: desc(p), action: a)]) }
        }
        var qt = Set(tokens(q.rest)).subtracting(fill.filter { $0 != q.noun })
        if let n = q.noun { qt.subtract(tokens(n)); if n == "tab" { qt.remove("tab") } }
        if qt.isEmpty { qt = Set(tokens(q.rest)) }
        var cands: [Candidate] = []
        for e in els {
            if let n = q.noun, cls(e) != n, n != "item" { continue }
            if q.noun == "tab" && native && !nativeTab(e) { continue }
            let s = score(qt, e.label) * (e.role == "statictext" ? 0.9 : 1.0)
            if s > 0 { cands.append(Candidate(score: s, desc: desc(e), action: uiAction(e, snap.app, text))) }
        }
        let mq = Set(tokens(q.rest))
        for it in snap.items where it.enabled {
            let s = menuScore(mq, it.item)
            if s > 0 { var a = Action(.menu); a.tier = "menu"; a.app = snap.app; a.menu = it.menu; a.item = it.item; a.query = text
                cands.append(Candidate(score: s, desc: "menu \(it.menu) > \(it.item)", action: a)) }
        }
        cands.sort { $0.score > $1.score }
        var uniq: [Candidate] = []; for c in cands where !uniq.contains(where: { $0.desc == c.desc }) { uniq.append(c) }
        if let b = uniq.first, b.score >= 0.6, uniq.count == 1 || b.score - uniq[1].score >= 0.1 || uniq[1].desc.split(separator: ">").last == b.desc.split(separator: ">").last {
            return (b.action, b.score, Array(uniq.prefix(10))) }
        return (nil, uniq.first?.score ?? 0, Array(uniq.prefix(10)))
    }
}
