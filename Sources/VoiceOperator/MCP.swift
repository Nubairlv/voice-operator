import Foundation

/// A minimal MCP client over stdio (newline-delimited JSON-RPC). A server is a PROGRAM that runs on this Mac, so:
/// nothing starts until the user enables that server; it gets a minimal environment; calls have timeouts; it is killed when idle,
/// on "Stop everything" and on quit. Tool descriptions/results are untrusted data and are never used to choose actions.
final class MCPProc {
    let key: String; let spec: MCPServerSpec
    private let proc = Process(); private let inP = Pipe(), outP = Pipe(), errP = Pipe()
    private let lock = NSLock(); private var buf = Data(); private var waiting: [Int: DispatchSemaphore] = [:]; private var replies: [Int: [String: Any]] = [:]
    private var nextID = 1; var tools: [String: (readOnly: Bool?, destructive: Bool?)] = [:]; var lastUse = Date(); private(set) var stderrTail = ""
    var running: Bool { proc.isRunning }
    init(key: String, spec: MCPServerSpec) { self.key = key; self.spec = spec }

    func start() -> String? {
        var env = ["PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "HOME": NSHomeDirectory()]
        for (k, v) in spec.env ?? [:] { env[k] = v.hasPrefix("keychain:") ? Keychain.get("mcp." + String(v.dropFirst(9))) : v }
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env"); proc.arguments = [spec.command] + (spec.args ?? [])
        proc.environment = env; proc.standardInput = inP; proc.standardOutput = outP; proc.standardError = errP
        outP.fileHandleForReading.readabilityHandler = { [weak self] h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil; self?.wakeAll() } else { self?.ingest(d) } }
        errP.fileHandleForReading.readabilityHandler = { [weak self] h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil } else if let s = self { s.stderrTail = String((s.stderrTail + String(decoding: d, as: UTF8.self)).suffix(400)) } }   // always drained, so a chatty server can't block
        do { try proc.run() } catch { return "could not start: \(error.localizedDescription)" }
        let r = request("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "voice-operator", "version": "0.1"]], timeout: 10)
        if let e = r.1 { stop(); return "handshake failed: \(e)" }
        notify("notifications/initialized")
        let t = request("tools/list", [:], timeout: 10)
        if let e = t.1 { stop(); return "could not list tools: \(e)" }
        for tool in (t.0?["tools"] as? [[String: Any]]) ?? [] { if let n = tool["name"] as? String { let an = tool["annotations"] as? [String: Any]; tools[n] = (an?["readOnlyHint"] as? Bool, an?["destructiveHint"] as? Bool) } }
        return nil
    }
    private func ingest(_ d: Data) {
        lock.lock(); buf.append(d)
        var msgs: [[String: Any]] = []
        while let nl = buf.firstIndex(of: 10) { let line = buf.subdata(in: buf.startIndex..<nl); buf.removeSubrange(buf.startIndex...nl)
            if let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] { msgs.append(o) } }
        for m in msgs { if let id = m["id"] as? Int, m["method"] == nil { replies[id] = m; waiting[id]?.signal() } }   // ignore server-initiated requests/notifications
        lock.unlock()
    }
    private func wakeAll() { lock.lock(); for (_, s) in waiting { s.signal() }; lock.unlock() }
    private func send(_ o: [String: Any]) { if let d = try? JSONSerialization.data(withJSONObject: o) { try? inP.fileHandleForWriting.write(contentsOf: d + Data([10])) } }
    func notify(_ method: String) { send(["jsonrpc": "2.0", "method": method]) }
    /// Returns (result, errorText). A timeout kills the server.
    func request(_ method: String, _ params: [String: Any], timeout: TimeInterval) -> ([String: Any]?, String?) {
        lock.lock(); let id = nextID; nextID += 1; let sem = DispatchSemaphore(value: 0); waiting[id] = sem; lock.unlock()
        send(["jsonrpc": "2.0", "id": id, "method": method, "params": params]); lastUse = Date()
        let ok = sem.wait(timeout: .now() + timeout) == .success
        lock.lock(); let r = replies.removeValue(forKey: id); waiting[id] = nil; lock.unlock()
        if !ok { stop(); return (nil, "timed out after \(Int(timeout)) s (server stopped)") }
        guard let rep = r else { return (nil, proc.isRunning ? "no reply" : "server exited" + (stderrTail.isEmpty ? "" : ": " + stderrTail.suffix(120))) }
        if let e = rep["error"] as? [String: Any] { return (nil, (e["message"] as? String) ?? "error") }
        return ((rep["result"] as? [String: Any]) ?? [:], nil)
    }
    func stop() { outP.fileHandleForReading.readabilityHandler = nil; errP.fileHandleForReading.readabilityHandler = nil; if proc.isRunning { proc.terminate(); DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [p = proc] in if p.isRunning { kill(p.processIdentifier, SIGKILL) } } }; wakeAll() }
}

final class MCPHost {
    static let shared = MCPHost()
    private var procs: [String: MCPProc] = [:]; private let lock = NSLock(); private var sweeper: DispatchSourceTimer?
    var pids: [Int32] { lock.lock(); defer { lock.unlock() }; return procs.values.map { $0.proc_pid } }
    func ensure(_ key: String, spec: MCPServerSpec) -> String? {
        lock.lock(); if let p = procs[key], p.running { lock.unlock(); return nil }; lock.unlock()
        let p = MCPProc(key: key, spec: spec); if let e = p.start() { return "\(key): \(e)" }
        lock.lock(); procs[key] = p; lock.unlock(); startSweeper(); return nil
    }
    func readOnly(_ key: String, _ tool: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let a = procs[key]?.tools[tool] else { return false }           // unknown tool => not read-only => asks first
        return a.readOnly == true && a.destructive != true
    }
    func call(_ key: String, spec: MCPServerSpec, tool: String, args: [String: Any]) -> (String, String) {
        if Kill.on { return ("killed", "stopped") }
        if let e = ensure(key, spec: spec) { return ("error", e) }
        lock.lock(); let p = procs[key]; lock.unlock(); guard let proc = p else { return ("error", "server not running") }
        guard proc.tools[tool] != nil else { return ("error", "the server has no tool \(tool)") }
        let (r, err) = proc.request("tools/call", ["name": tool, "arguments": args], timeout: 15)
        if let e = err { return ("error", e) }
        let text = ((r?["content"] as? [[String: Any]]) ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        return ((r?["isError"] as? Bool) == true ? "error" : "ok", String(text.prefix(400)))
    }
    func stop(_ key: String) { lock.lock(); let p = procs.removeValue(forKey: key); lock.unlock(); p?.stop() }
    func stopAll() { lock.lock(); let ps = Array(procs.values); procs = [:]; lock.unlock(); ps.forEach { $0.stop() } }
    private func startSweeper() {
        if sweeper != nil { return }
        let t = DispatchSource.makeTimerSource(queue: .global()); t.schedule(deadline: .now() + 30, repeating: 30)
        t.setEventHandler { [weak self] in guard let s = self else { return }; s.lock.lock(); let idle = s.procs.filter { Date().timeIntervalSince($0.value.lastUse) > 120 || !$0.value.running }.map { $0.key }; s.lock.unlock(); idle.forEach { s.stop($0) } }
        t.resume(); sweeper = t
    }
}
extension MCPProc { var proc_pid: Int32 { proc.processIdentifier } }
