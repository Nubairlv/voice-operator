import Foundation

/// `VoiceOperator --selftest`: fast checks of the safety gate, grammar, matching and filters. No UI, no mic, nothing is executed.
enum SelfTest {
    static func run() -> Int32 {
        var fails = 0, n = 0
        func check(_ name: String, _ ok: Bool) { n += 1; if !ok { fails += 1; print("FAIL:", name) } }
        func gate(_ a: Action, _ front: String = "Finder") -> Verdict { Gate.evaluate(a, front: front).0 }
        func app(_ k: Kind, _ name: String) -> Action { var a = Action(k); a.name = name; return a }

        // Gate
        check("quit app needs confirm", gate(app(.quitApp, "Notes")) == .confirm)
        check("open app allowed", gate(app(.openApp, "Notes")) == .allow)
        check("password manager denied", gate(app(.openApp, "1Password")) == .deny)
        var url = Action(.openURL); url.text = "https://youtube.com"; check("https url allowed", gate(url) == .allow)
        url.text = "http://x.com"; check("http url denied", gate(url) == .deny)
        url.text = "javascript:alert(1)"; check("javascript url denied", gate(url) == .deny)
        var del = Action(.ui); del.role = "button"; del.label = "Delete"; check("delete button confirms", gate(del) == .confirm)
        var send = Action(.ui); send.role = "button"; send.label = "Send"; check("send button confirms", gate(send) == .confirm)
        var ok = Action(.ui); ok.role = "radiobutton"; ok.label = "Inbox"; check("plain tab allowed", gate(ok) == .allow)
        var menuDel = Action(.menu); menuDel.menu = "File"; menuDel.item = "Move to Trash"; check("menu trash confirms", gate(menuDel, "Finder") != .allow)
        var save = Action(.key); save.keys = ["command", "s"]; check("cmd+s confirms", gate(save) == .confirm)
        var quitKey = Action(.key); quitKey.keys = ["command", "q"]; check("cmd+q confirms", gate(quitKey) == .confirm)

        // Grammar
        check("open app parses", Grammar.parse("open brave")?.first?.kind == .openApp)
        check("polite open parses", Grammar.parse("switch to brave, please")?.first?.name == "brave")
        check("close a tab is not quit", Grammar.parse("close a tab") == nil)
        check("quit parses", Grammar.parse("quit notes")?.first?.kind == .quitApp)
        check("press keys parses", Grammar.parse("press command t")?.first?.keys == ["command", "t"])
        check("go to first tab goes to context (still openApp guess)", Grammar.parse("go to the first tab")?.first?.name.contains("first tab") == true)
        check("chain splits", Grammar.parse("press command t then press return")?.count == 2)
        check("scroll parses", Grammar.parse("scroll down")?.first?.kind == .scroll)

        // Sites
        check("youtube is a site", Actuators.siteURL("youtube")?.absoluteString == "https://youtube.com")
        check("domain is a site", Actuators.siteURL("example.org")?.absoluteString == "https://example.org")
        check("unknown word is not a site", Actuators.siteURL("flurgle") == nil)
        check("youtube is not the adblock app", Actuators.resolveApp("youtube")?.lastPathComponent.lowercased().contains("adblock") != true)
        check("exact app still found", Actuators.resolveApp("finder", loose: false) != nil)

        // Connectors
        var c = Action(.connector); c.app = "Brave Browser"; c.item = "tab"; check("connector tab allowed", gate(c) == .allow)
        c.item = "newtab"; c.text = "https://example.com"; check("connector https allowed", gate(c) == .allow)
        c.text = "javascript:alert(1)"; check("connector javascript denied", gate(c) == .deny)
        c.text = "file:///etc/passwd"; check("connector file url denied", gate(c) == .deny)
        c.item = "runscript"; check("connector unknown verb denied", gate(c) == .deny)
        c.item = "tab"; c.app = "Terminal"; check("connector unknown app denied", gate(c) == .deny)
        check("escape quotes", Connectors.esc("a\"b\\c") == "a\\\"b\\\\c")
        check("tab score by host", Connectors.score(["youtube"], TabInfo(index: 1, title: "How to X", url: "https://www.youtube.com/watch?v=1")) == 1)
        check("tab score miss", Connectors.score(["gmail"], TabInfo(index: 1, title: "How to X", url: "https://www.youtube.com/")) == 0)
        check("no plan for non-browser", Connectors.plan("go to youtube", front: "Finder") == nil)

        var f = Action(.connector); f.app = "Finder"; f.item = "trash"; check("trash needs confirm", gate(f) == .confirm)
        f.item = "emptytrash"; check("empty trash needs confirm", gate(f) == .confirm)
        f.item = "newfolder"; check("new folder allowed", gate(f) == .allow)
        var mail = Action(.connector); mail.app = "Mail"; mail.item = "send"; check("there is no mail send verb", gate(mail) == .deny)
        mail.item = "compose"; check("mail draft allowed", gate(mail) == .allow)
        mail.item = "delete"; check("mail delete denied", gate(mail) == .deny)
        check("trash verbs refused in hands-free", Connectors.confirmVerbs.contains("trash") && Connectors.confirmVerbs.contains("emptytrash"))
        check("spoken address", Connectors.address("jane at example dot com") == "jane@example.com")
        check("name is not an address", Connectors.address("jane") == nil)
        var inj = Action(.connector); inj.text = "x\" & (do shell script \"touch /tmp/pwn\") & \""
        check("quotes in spoken text are escaped in scripts", !(Connectors.template("notes", "findnote", inj) ?? "").contains("\"x\" &"))
        check("every verb has a template", Connectors.verbs.filter { $0.key != "browser" }.allSatisfy { r, vs in vs.allSatisfy { Connectors.template(r, $0, Action(.connector)) != nil } })

        // Typing into a field is recognised
        check("type-into pattern", rx(Pipeline.typeInto, "type hello in the search box") != nil)
        check("plain type is not type-into", rx(Pipeline.typeInto, "type hello world") == nil)

        // Hands-free filters
        check("blank audio dropped", HandsFree.clean("[BLANK_AUDIO]") == nil)
        check("'you' dropped", HandsFree.clean("you") == nil)
        check("thank you dropped", HandsFree.clean("Thank you.") == nil)
        check("music tag stripped", HandsFree.clean("(music) go to the first tab") == "go to the first tab")
        check("command kept", HandsFree.clean("Open Brave.") == "Open Brave")

        // Pure-key detection
        check("pure key", Pipeline.pureKey("press command t"))
        check("not pure key", !Pipeline.pureKey("press the save button"))

        print(fails == 0 ? "selftest: all \(n) checks passed" : "selftest: \(fails) of \(n) FAILED")
        return fails == 0 ? 0 : 1
    }
}
