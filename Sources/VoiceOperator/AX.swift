import Foundation
import AppKit
import ApplicationServices

struct UIElement { var path: String; var role: String; var sub: String; var label: String; var x: Int; var y: Int; var w: Int; var h: Int
    var press: Bool; var anc: String; var sel: Bool; var enabled: Bool }
struct MenuItem { var menu: String; var item: String; var enabled: Bool }
struct Snapshot { var app = ""; var window = ""; var els: [UIElement] = []; var items: [MenuItem] = []; var error = "" }

/// Native Accessibility access (no System Events / Automation permission needed).
enum AX {
    static var trusted: Bool { AXIsProcessTrusted() }
    static func at(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
    static func str(_ e: AXUIElement, _ a: String) -> String? { if let s = at(e, a) as? String, !s.isEmpty { return s }; return nil }
    static func kids(_ e: AXUIElement) -> [AXUIElement] { (at(e, "AXChildren") as? [AXUIElement]) ?? [] }
    static func actions(_ e: AXUIElement) -> [String] { var a: CFArray?; AXUIElementCopyActionNames(e, &a); return (a as? [String]) ?? [] }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let pv = at(e, "AXPosition"), let sv = at(e, "AXSize") else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }
    static func firstText(_ e: AXUIElement, _ d: Int) -> String? {
        if d == 0 { return nil }
        for k in kids(e) { if str(k, "AXRole") == "AXStaticText", let v = str(k, "AXValue") ?? str(k, "AXTitle") { return v }
            if let t = firstText(k, d - 1) { return t } }
        return nil
    }
    static func label(_ e: AXUIElement) -> String {
        if let t = str(e, "AXTitle") { return t }
        if let d = str(e, "AXDescription") { return d }
        if let h = at(e, "AXTitleUIElement") { let el = h as! AXUIElement; if let t = str(el, "AXValue") ?? str(el, "AXTitle") { return t } }
        if let ph = str(e, "AXPlaceholderValue"), !ph.isEmpty { return ph }                 // a text field's grey hint text
        if let v = at(e, "AXValue") as? String, !v.isEmpty { return v }
        if let h = str(e, "AXHelp") { return h }
        return firstText(e, 3) ?? ""
    }
    static func appElement() -> (AXUIElement, NSRunningApplication)? {
        guard let f = NSWorkspace.shared.frontmostApplication else { return nil }
        let app = AXUIElementCreateApplication(f.processIdentifier)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)   // Chromium/Electron build their web tree on request
        return (app, f)
    }

    static let acting: Set<String> = ["AXButton", "AXRadioButton", "AXLink", "AXCheckBox", "AXPopUpButton", "AXMenuButton", "AXTextField", "AXTextArea",
        "AXComboBox", "AXTab", "AXRow", "AXDisclosureTriangle", "AXSlider", "AXSwitch", "AXSearchField", "AXImage", "AXStaticText", "AXHeading"]

    static func snapshot() -> Snapshot {
        var s = Snapshot()
        guard trusted else { s.error = "Accessibility permission not granted"; return s }
        guard let (app, front) = appElement() else { s.error = "no frontmost app"; return s }
        s.app = front.localizedName ?? ""
        let win = (at(app, "AXFocusedWindow") ?? at(app, "AXMainWindow")).map { $0 as! AXUIElement }
        s.window = win.flatMap { str($0, "AXTitle") } ?? ""
        let deadline = Date().addingTimeInterval(3); var visited = 0
        var seen = Set<String>()
        func walk(_ e: AXUIElement, _ path: String, _ anc: [String], _ depth: Int) {
            if depth > 40 || visited > 6000 || Date() > deadline { return }
            visited += 1
            let role = str(e, "AXRole") ?? ""; let sub = str(e, "AXSubrole") ?? ""
            var nanc = anc
            if ["AXTabGroup", "AXToolbar", "AXWebArea", "AXList", "AXTable", "AXOutline"].contains(role) { nanc.append(String(role.dropFirst(2)).lowercased()) }
            if acting.contains(role) {
                let lb = label(e)
                let fieldy = ["AXTextField", "AXTextArea", "AXSearchField"].contains(role)
                if (!lb.isEmpty || fieldy), let f = frame(e), f.width > 0, f.height > 0, !(role == "AXStaticText" && lb.count > 120) {
                    let enabled = (at(e, "AXEnabled") as? Bool) ?? true
                    let selected = (at(e, "AXSelected") as? Bool) == true || ((at(e, "AXValue") as? NSNumber) == 1 && role == "AXRadioButton")
                    let key = "\(lb)|\(Int(f.minX))|\(Int(f.minY))|\(role)"
                    if enabled && !seen.contains(key) {
                        seen.insert(key)
                        s.els.append(UIElement(path: path, role: String(role.dropFirst(2)).lowercased(), sub: String(sub.dropFirst(2)).lowercased(), label: String(lb.prefix(100)),
                            x: Int(f.minX), y: Int(f.minY), w: Int(f.width), h: Int(f.height), press: actions(e).contains("AXPress"), anc: nanc.suffix(3).joined(separator: ">"), sel: selected, enabled: true))
                    }
                }
            }
            for (i, k) in kids(e).enumerated() { walk(k, path.isEmpty ? "\(i)" : "\(path).\(i)", nanc, depth + 1) }
        }
        if let w = win { walk(w, "", [], 0) }
        s.items = menuItems(app)
        return s
    }

    static func menuItems(_ app: AXUIElement) -> [MenuItem] {
        var out: [MenuItem] = []
        guard let bar = at(app, "AXMenuBar") else { return out }
        for (i, mi) in kids(bar as! AXUIElement).enumerated() where i > 0 {          // skip the Apple menu
            let title = str(mi, "AXTitle") ?? ""
            guard let menu = kids(mi).first else { continue }
            for it in kids(menu) { if let t = str(it, "AXTitle") { out.append(MenuItem(menu: title, item: t, enabled: (at(it, "AXEnabled") as? Bool) ?? true)) } }
        }
        return out
    }

    static func pressMenu(menu: String, item: String) -> (String, String) {
        guard let (app, _) = appElement(), let bar = at(app, "AXMenuBar") else { return ("error", "no menu bar") }
        for mi in kids(bar as! AXUIElement) where str(mi, "AXTitle") == menu {
            guard let m = kids(mi).first else { continue }
            for it in kids(m) where str(it, "AXTitle") == item {
                if (at(it, "AXEnabled") as? Bool) == false { return ("blocked", "menu item is disabled") }
                let r = AXUIElementPerformAction(it, "AXPress" as CFString)
                return r == .success ? ("ok", "\(menu) > \(item)") : ("error", "AXPress failed \(r.rawValue)")
            }
        }
        return ("error", "menu item not found")
    }

    /// Press by path, re-verifying role and the start of the label (labels carry live counts).
    static func pressElement(_ a: Action) -> (String, String) {
        guard let (app, _) = appElement() else { return ("error", "no frontmost app") }
        guard let w = (at(app, "AXFocusedWindow") ?? at(app, "AXMainWindow")).map({ $0 as! AXUIElement }) else { return ("aborted", "no window") }
        var cur = w
        for part in a.uiPath.split(separator: ".") { let ks = kids(cur); guard let i = Int(part), i < ks.count else { return ("aborted", "screen changed since it was read") }; cur = ks[i] }
        let role = String((str(cur, "AXRole") ?? "").dropFirst(2)).lowercased()
        if role != a.role || String(label(cur).prefix(12)) != String(a.label.prefix(12)) { return ("aborted", "screen changed since it was read") }
        if ["statictext", "image", "heading", "row"].contains(a.role) { return Actuators.click(x: a.fx + a.fw / 2, y: a.fy + a.fh / 2, right: false, double: false) }   // tap gestures need a real click
        if AXUIElementPerformAction(cur, "AXPress" as CFString) == .success { return ("ok", "\(a.role) '\(a.label.prefix(40))'") }
        return Actuators.click(x: a.fx + a.fw / 2, y: a.fy + a.fh / 2, right: false, double: false)
    }
}
