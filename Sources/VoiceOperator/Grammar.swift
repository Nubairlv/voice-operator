import Foundation

enum Grammar {
    static let numw = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "a": 1, "once": 1, "twice": 2]
    static let syn = ["page up": "pageup", "page down": "pagedown", "arrow up": "up", "arrow down": "down", "arrow left": "left", "arrow right": "right",
                      "up arrow": "up", "down arrow": "down", "left arrow": "left", "right arrow": "right", "escape key": "escape", "enter": "return"]

    static func parse(_ text: String) -> [Action]? {
        let parts = text.components(separatedBy: " then ").flatMap { $0.components(separatedBy: ", then ") }
        if parts.count > 1 { var out: [Action] = []; for p in parts { guard let r = parse1(p) else { return nil }; out += r }; return out }
        return parse1(text)
    }

    static func parse1(_ text: String) -> [Action]? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        for _ in 0..<2 { if let m = rx(#"^(.*?)[,;:]?\s+(please|thanks|thank you|for me|now|right now)$"#, t) { t = m[1].trimmingCharacters(in: CharacterSet(charactersIn: ".!?, ")) } }
        var low = t.lowercased()
        if let m = rx(#"^(please|hey|ok|okay|can you|could you)\s+(.*)$"#, low) { low = m[2]; t = String(t.suffix(low.count)) }

        if let m = rx(#"^(?:search|find|look)\s+(?:in\s+)?(?:outlook|my mail|mail|my email|email)\s+(?:for\s+)?(?:(?:mails?|emails?|messages?)\s+)?(?:from|by)?\s*(.+)$"#, low) { _ = m; return nil }  // mail search: later
        if rx(#"^(?:close|exit)\s+(?:(?:a|the|this|that|current|my|other)\s+)*(?:tabs?|windows?|documents?|pages?|files?|panels?|sidebar)\b"#, low) != nil { return nil }
        if let m = rx(#"^(?:quit|close|exit)\s+(?:the\s+)?(?:app\s+)?(.+)$"#, low) { var a = Action(.quitApp); a.name = m[1]; return [a] }
        if let m = rx(#"^(?:open|launch|start)\s+(?:the\s+)?(?:folder|file|directory)\s+(.+)$"#, t) { var a = Action(.openPath); a.spec = m[1]; return [a] }
        if let m = rx(#"^open\s+(?:my\s+|the\s+)?(downloads|documents|desktop|pictures|movies|music|applications|home|projects)(?:\s+folder)?$"#, low) { var a = Action(.openPath); a.spec = m[1]; return [a] }
        if let m = rx(#"^open\s+(.+\.\w{1,5}|[~/].*)$"#, t) { var a = Action(.openPath); a.spec = m[1]; return [a] }
        if let m = rx(#"^(?:open|launch|start|switch(?: back)? to|go(?: back)? to|back to|return to|bring up|pull up|take me to)\s+(?:the\s+)?(?:app\s+)?(.+)$"#, low) { var a = Action(.openApp); a.name = m[1]; return [a] }
        if let m = rx(#"^(?:type|write|enter text|dictate)\s+(.+)$"#, t) { var a = Action(.type); a.text = m[1]; return [a] }
        if let m = rx(#"^(?:press|hit|push)\s+(.+?)(?:\s+(\w+)\s+times?)?$"#, low) {
            var spec = m[1]; for (k, v) in syn.sorted(by: { $0.key.count > $1.key.count }) { spec = spec.replacingOccurrences(of: k, with: v) }
            let keys = spec.split(whereSeparator: { " +-".contains($0) }).map(String.init).filter { !["plus", "key", "the"].contains($0) }
            if !keys.isEmpty { var a = Action(.key); a.keys = keys; a.count = m[2].isEmpty ? 1 : (Int(m[2]) ?? numw[m[2]] ?? 1); return [a] }
        }
        if let m = rx(#"^scroll\s+(up|down)(?:\s+(?:a\s+lot|(\d+)|(\w+)\s+times?))?$"#, low) {
            var a = Action(.scroll); a.direction = m[1]; a.amount = low.contains("a lot") ? 30 : (Int(m[2]) ?? numw[m[3]] ?? 5); return [a] }
        if let m = rx(#"^(double |right )?click(?:\s+at\s+(\d+)[ ,]+(\d+))?$"#, low) {
            var a = Action(.click); let w = m[1].trimmingCharacters(in: .whitespaces); a.double = w == "double"; a.right = w == "right"
            if !m[2].isEmpty { a.x = Int(m[2]) ?? 0; a.y = Int(m[3]) ?? 0; a.hasXY = true }; return [a] }
        return nil
    }
}
