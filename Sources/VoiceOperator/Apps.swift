import Foundation
import AppKit

/// Direct connections for Finder, Notes, Calendar, Music and Mail. Every script is a FIXED template; spoken values are escaped
/// and passed as data. Nothing here can send an email or permanently delete anything: "send" does not exist, and moving files to
/// the Trash / emptying it always asks first.
extension Connectors {
    static let verbs: [String: Set<String>] = [
        "browser": ["tab", "newtab", "close", "reload", "back", "forward"],
        "finder": ["newwindow", "newfolder", "trash", "emptytrash"],
        "notes": ["newnote", "findnote"],
        "calendar": ["today", "tomorrow", "next"],
        "music": ["play", "pause", "next", "previous", "playq", "now", "volup", "voldown"],
        "mail": ["check", "unread", "latest", "compose"]]
    /// Verbs that always ask first (and are refused in hands-free mode).
    static let confirmVerbs: Set<String> = ["trash", "emptytrash"]

    static func html(_ s: String) -> String { esc(s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")) }
    /// Spoken addresses: "jane at example dot com" -> jane@example.com
    static func address(_ s: String) -> String? {
        let t = s.lowercased().replacingOccurrences(of: " at ", with: "@").replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: " ", with: "")
        return t.range(of: #"^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$"#, options: .regularExpression) != nil ? t : nil
    }

    static func template(_ role: String, _ verb: String, _ a: Action) -> String? {
        let t = esc(a.text), t2 = esc(a.spec)
        switch (role, verb) {
        case ("finder", "newwindow"): return "tell application \"Finder\"\n make new Finder window\n activate\n return \"new Finder window\"\nend tell"
        case ("finder", "newfolder"): return "tell application \"Finder\"\n set loc to (insertion location)\n if (count of Finder windows) > 0 then set loc to (target of front Finder window)\n set f to make new folder at loc with properties {name:\"\(t.isEmpty ? "untitled folder" : t)\"}\n return \"created folder \" & (name of f)\nend tell"
        case ("finder", "trash"): return "tell application \"Finder\"\n set n to count of (selection as list)\n if n is 0 then return \"nothing is selected\"\n delete selection\n return \"moved \" & n & \" item(s) to the Trash\"\nend tell"
        case ("finder", "emptytrash"): return "tell application \"Finder\"\n empty trash\n return \"Trash emptied\"\nend tell"
        case ("notes", "newnote"): return "tell application \"Notes\"\n set n to make new note with properties {name:\"\(html(a.text.isEmpty ? "New note" : a.text))\", body:\"\(html(a.text.isEmpty ? "New note" : a.text))<br>\(html(a.spec))\"}\n show n\n return \"created note\"\nend tell"
        case ("notes", "findnote"): return "tell application \"Notes\"\n set ns to (every note whose name contains \"\(t)\")\n if (count of ns) is 0 then return \"no note found\"\n show item 1 of ns\n activate\n return \"opened note: \" & (name of item 1 of ns)\nend tell"
        case ("calendar", "today"), ("calendar", "tomorrow"):
            let shift = verb == "tomorrow" ? "+ 1 * days" : ""
            return "tell application \"Calendar\"\n set d0 to current date\n set time of d0 to 0\n set d0 to d0 \(shift)\n set d1 to d0 + 1 * days\n set out to \"\"\n set k to 0\n repeat with c in calendars\n try\n repeat with e in (every event of c whose start date ≥ d0 and start date < d1)\n set k to k + 1\n if k ≤ 8 then set out to out & (time string of (start date of e)) & \"  \" & (summary of e) & \"; \"\n end repeat\n end try\n end repeat\n if k is 0 then return \"nothing scheduled\"\n return (k as text) & \" event(s): \" & out\nend tell"
        case ("calendar", "next"): return "tell application \"Calendar\"\n set now to current date\n set lim to now + 7 * days\n set best to missing value\n set bs to lim\n repeat with c in calendars\n try\n repeat with e in (every event of c whose start date ≥ now and start date < lim)\n if (start date of e) < bs then\n set bs to start date of e\n set best to e\n end if\n end repeat\n end try\n end repeat\n if best is missing value then return \"nothing in the next 7 days\"\n return (summary of best) & \" at \" & (time string of bs) & \" on \" & (date string of bs)\nend tell"
        case ("music", "play"): return "tell application \"Music\" to play\nreturn \"playing\""
        case ("music", "pause"): return "tell application \"Music\" to pause\nreturn \"paused\""
        case ("music", "next"): return "tell application \"Music\" to next track\nreturn \"next track\""
        case ("music", "previous"): return "tell application \"Music\" to previous track\nreturn \"previous track\""
        case ("music", "volup"): return "tell application \"Music\"\n set sound volume to ((sound volume) + 10)\n return \"volume \" & (sound volume)\nend tell"
        case ("music", "voldown"): return "tell application \"Music\"\n set sound volume to ((sound volume) - 10)\n return \"volume \" & (sound volume)\nend tell"
        case ("music", "now"): return "tell application \"Music\"\n if player state is stopped then return \"nothing is playing\"\n return (name of current track) & \" by \" & (artist of current track) & \" (\" & (player state as text) & \")\"\nend tell"
        case ("music", "playq"): return "tell application \"Music\"\n set r to (search (first library playlist) for \"\(t)\")\n if (count of r) is 0 then return \"not found in your library\"\n play item 1 of r\n return \"playing \" & (name of item 1 of r) & \" by \" & (artist of item 1 of r)\nend tell"
        case ("mail", "check"): return "tell application \"Mail\"\n check for new mail\n return \"checking for new mail\"\nend tell"
        case ("mail", "unread"): return "tell application \"Mail\"\n return ((unread count of inbox) as text) & \" unread\"\nend tell"
        case ("mail", "latest"): return "tell application \"Mail\"\n if (count of messages of inbox) is 0 then return \"inbox is empty\"\n set m to first message of inbox\n return (sender of m) & \": \" & (subject of m)\nend tell"
        case ("mail", "compose"):
            let to = a.query.isEmpty ? "" : "\n tell m to make new to recipient at end of to recipients with properties {address:\"\(esc(a.query))\"}"
            return "tell application \"Mail\"\n set m to make new outgoing message with properties {visible:true, subject:\"\(t)\", content:\"\(t2)\"}\(to)\n activate\n return \"draft opened (not sent)\"\nend tell"
        default: return nil
        }
    }
    static func runApp(_ b: ConnApp, _ a: Action) -> (String, String) {
        guard let src = template(b.role, a.item, a) else { return ("error", "unsupported") }
        let (r, err) = script(src); if let e = err { return ("error", e) }
        return ("ok", r ?? "")
    }

    // MARK: spoken phrases
    static func planApps(_ text: String, front: String) -> Action? {
        let low = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,")).replacingOccurrences(of: #",? please$"#, with: "", options: .regularExpression)
        func act(_ role: String, _ verb: String, _ why: String, text: String = "", spec: String = "", to: String = "", quiet: Bool = false) -> Action? {
            guard let b = other(role), state(b) == .connected else { return nil }
            var a = Action(.connector); a.app = b.name; a.item = verb; a.text = text; a.spec = spec; a.query = to; a.label = why; a.tier = "connector"; a.quiet = quiet; return a
        }
        let musicFront = front == "Music"
        // Music
        if rx(#"^(?:play|resume)(?: the)?(?: music)?$"#, low) != nil, musicFront || low.contains("music") || running("com.apple.Music") { return act("music", "play", "play") }
        if rx(#"^(?:pause|stop)(?: the)? (?:music|song|track)$"#, low) != nil || (musicFront && rx(#"^(?:pause|stop)$"#, low) != nil) { return act("music", "pause", "pause") }
        if rx(#"^(?:next|skip)(?: this| the)? (?:song|track)$"#, low) != nil || low == "skip" && musicFront { return act("music", "next", "next track") }
        if rx(#"^(?:previous|last) (?:song|track)$"#, low) != nil { return act("music", "previous", "previous track") }
        if rx(#"^(?:what(?:'s| is) playing|what song is this|what(?:'s| is) this song)$"#, low) != nil { return act("music", "now", "what's playing", quiet: true) }
        if rx(#"^(?:turn )?(?:the )?(?:music |volume )?(?:up|louder)$"#, low) != nil && (musicFront || low.contains("music")) { return act("music", "volup", "volume up") }
        if rx(#"^(?:turn )?(?:the )?(?:music |volume )?(?:down|quieter)$"#, low) != nil && (musicFront || low.contains("music")) { return act("music", "voldown", "volume down") }
        if let m = rx(#"^play (?:the )?(?:song |track |album |playlist |artist )?(.+?)(?: (?:in|on) (?:apple )?music)$"#, low) { return act("music", "playq", "play a song from your library", text: m[1], quiet: true) }
        // Calendar
        if rx(#"^(?:what(?:'s| is)(?: on)?|show|read) (?:my )?(?:calendar|schedule|agenda)(?: for)?(?: today)?$|^what do i have today$|^do i have anything today$"#, low) != nil { return act("calendar", "today", "today's events", quiet: true) }
        if rx(#"^(?:what(?:'s| is)(?: on)?|show|read) (?:my )?(?:calendar|schedule|agenda)(?: for)? tomorrow$|^what do i have tomorrow$"#, low) != nil { return act("calendar", "tomorrow", "tomorrow's events", quiet: true) }
        if rx(#"^what(?:'s| is) my next (?:meeting|event|appointment)$|^when is my next (?:meeting|event|appointment)$"#, low) != nil { return act("calendar", "next", "next event", quiet: true) }
        // Notes
        if let m = rx(#"^(?:take a note|make a note|jot down|note down|write down)(?: that| saying|:)?\s+(.+)$"#, low) { return act("notes", "newnote", "new note", text: String(m[1].prefix(40)), spec: m[1], quiet: true) }
        if let m = rx(#"^(?:create |make |start |add )?(?:a )?new note(?: (?:called|titled|named) (.+?))?(?: (?:saying|that says|with) (.+))?$"#, low) { return act("notes", "newnote", "new note", text: m[1], spec: m[2], quiet: true) }
        if let m = rx(#"^(?:find|open|show|search)(?: (?:my|the))? note(?:s)?(?: (?:about|called|named|on|for))? (.+)$"#, low) { return act("notes", "findnote", "find a note", text: m[1], quiet: true) }
        // Mail (read-only + drafts; there is no send)
        if rx(#"^(?:check|get)(?: my)? (?:mail|email|emails|new mail)$"#, low) != nil { return act("mail", "check", "check for new mail") }
        if rx(#"^how many unread(?: (?:emails|mails|messages))?(?: do i have)?$|^(?:do i have )?(?:any )?unread (?:emails|mail)$"#, low) != nil { return act("mail", "unread", "unread count", quiet: true) }
        if rx(#"^(?:read|what(?:'s| is)) my (?:latest|last|newest) (?:email|mail|message)$"#, low) != nil { return act("mail", "latest", "latest email", quiet: true) }
        if let m = rx(#"^(?:write|compose|draft|start|create) (?:a |an )?(?:new )?(?:email|mail)(?: to (.+?))?(?: (?:about|saying|subject|with subject) (.+))?$"#, low) {
            let to = m[1].isEmpty ? "" : (address(m[1]) ?? ""); return act("mail", "compose", "start an email draft", text: m[2], spec: "", to: to, quiet: true) }
        // Finder
        if rx(#"^(?:open |make |create )?(?:a )?new finder window$"#, low) != nil { return act("finder", "newwindow", "new Finder window") }
        if let m = rx(#"^(?:make|create|new) (?:a |new )?folder(?: (?:called|named))?\s*(.*)$"#, low), front == "Finder" { return act("finder", "newfolder", "new folder", text: m[1]) }
        if rx(#"^(?:move (?:this|that|it|the selection|the selected \w+|these) to (?:the )?trash|trash (?:this|that|it|the selection|these))$"#, low) != nil, front == "Finder" { return act("finder", "trash", "move the selection to the Trash") }
        if rx(#"^empty (?:the )?trash$"#, low) != nil { return act("finder", "emptytrash", "empty the Trash") }
        return nil
    }
}
