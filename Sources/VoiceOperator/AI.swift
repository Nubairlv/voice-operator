import Foundation
import AppKit

/// All providers answer ONE question: "which of these real on-screen options does the user mean?" (a number or none).
/// Output is only ever an index into the candidate list, so no provider can invent an action; the Gate still judges the result.
protocol Chooser { func choose(request: String, options: [String]) async throws -> Int? }

enum AIError: Error, LocalizedError { case msg(String); var errorDescription: String? { if case .msg(let m) = self { return m }; return nil } }

func buildPrompt(_ request: String, _ options: [String]) -> String {
    "The user is looking at an app and said: \"\(request)\"\nPick the single on-screen control or menu item that does what they asked.\nOptions:\n" +
    options.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") + "\nAnswer with ONLY the option number, or 0 if none fits."
}
func parseIndex(_ s: String, count: Int) -> Int? {
    guard let m = rx(#"-?\d+"#, s), let n = Int(m[0]), n >= 1, n <= count else { return nil }; return n - 1
}
/// Privacy: external providers may only see labels; mask emails and long digit runs when redaction is on.
func redact(_ s: String) -> String {
    s.replacingOccurrences(of: #"[\w.+-]+@[\w-]+\.[\w.]+"#, with: "<email>", options: .regularExpression)
     .replacingOccurrences(of: #"\d{4,}"#, with: "<n>", options: .regularExpression)
}

func httpJSON(_ url: URL, _ body: [String: Any], headers: [String: String], timeout: TimeInterval = 40) async throws -> [String: Any] {
    var r = URLRequest(url: url); r.httpMethod = "POST"; r.timeoutInterval = timeout
    r.setValue("application/json", forHTTPHeaderField: "Content-Type"); for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
    r.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (d, resp) = try await URLSession.shared.data(for: r)
    guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw AIError.msg("bad response") }
    if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw AIError.msg("HTTP \(h.statusCode): \(String(describing: j["error"]).prefix(160))") }
    return j
}

struct OpenAICompat: Chooser {
    var base: String, model: String, key: String, schemaEnum: Bool
    func choose(request: String, options: [String]) async throws -> Int? {
        guard let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions") else { throw AIError.msg("bad URL") }
        var body: [String: Any] = ["model": model.isEmpty ? "local" : model, "temperature": 0, "max_tokens": 12,
            "messages": [["role": "user", "content": buildPrompt(request, options) + " /no_think"]]]
        if schemaEnum { body["max_tokens"] = 20; body["response_format"] = ["type": "json_schema", "json_schema": ["name": "c", "strict": true, "schema":
            ["type": "object", "required": ["n"], "additionalProperties": false, "properties": ["n": ["enum": Array(0...options.count)]]]]]
            body["messages"] = [["role": "user", "content": buildPrompt(request, options) + " Reply as JSON {\"n\": number}. /no_think"]] }
        let j = try await httpJSON(url, body, headers: key.isEmpty ? [:] : ["Authorization": "Bearer " + key])
        let text = ((j["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
        return parseIndex(text, count: options.count)
    }
}

struct AnthropicChooser: Chooser {
    var model: String, key: String
    func choose(request: String, options: [String]) async throws -> Int? {
        let body: [String: Any] = ["model": model.isEmpty ? "claude-haiku-5-5" : model, "max_tokens": 8,
            "messages": [["role": "user", "content": buildPrompt(request, options)]]]
        let j = try await httpJSON(URL(string: "https://api.anthropic.com/v1/messages")!, body, headers: ["x-api-key": key, "anthropic-version": "2023-06-01"])
        let text = ((j["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        return parseIndex(text, count: options.count)
    }
}

/// Subscription-based CLIs: the app never touches their tokens; it just runs the CLI the user already signed into.
struct CLIChooser: Chooser {
    var tool: String   // "codex" or "claude"
    static func find(_ name: String) -> String? {
        for d in [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] where FileManager.default.isExecutableFile(atPath: d + "/" + name) { return d + "/" + name }
        return nil
    }
    func choose(request: String, options: [String]) async throws -> Int? {
        guard let exe = CLIChooser.find(tool) else { throw AIError.msg("\(tool) CLI not found") }
        let prompt = buildPrompt(request, options)
        let args = tool == "codex" ? ["exec", "--skip-git-repo-check", "--sandbox", "read-only", "--ephemeral", "-C", NSTemporaryDirectory(), prompt] : ["-p", prompt]
        return try await withCheckedThrowingContinuation { cont in
            let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args; p.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            let out = Pipe(); p.standardOutput = out; p.standardError = Pipe(); p.standardInput = FileHandle.nullDevice
            p.terminationHandler = { _ in
                let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                cont.resume(returning: parseIndex(String(s.suffix(60)), count: options.count)) }
            do { try p.run() } catch { cont.resume(throwing: error) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) { if p.isRunning { p.terminate() } }
        }
    }
}

/// Starts llama-server on demand for a local GGUF and stops it after 5 idle minutes.
final class LocalLlama {
    static let shared = LocalLlama()
    private var proc: Process?; private var last = Date(); private let port = 8089
    static func binary() -> String? {
        let bundled = Bundle.main.resourcePath.map { $0 + "/llama/llama-server" }
        for p in [bundled, NSHomeDirectory() + "/.unsloth/llama.cpp/build/bin/llama-server", "/opt/homebrew/bin/llama-server"].compactMap({ $0 }) where FileManager.default.isExecutableFile(atPath: p) { return p }
        return nil
    }
    func up() async -> Bool { var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!); r.timeoutInterval = 1; return ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode == 200 }
    func ensure(model: String) async throws {
        last = Date(); if await up() { return }
        guard let bin = LocalLlama.binary() else { throw AIError.msg("llama-server not found (bundle it or install llama.cpp)") }
        guard FileManager.default.fileExists(atPath: model) else { throw AIError.msg("choose a local model in Settings > Models") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["-m", model, "--host", "127.0.0.1", "--port", "\(port)", "-c", "2048", "--parallel", "1", "--jinja", "--reasoning", "off"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try p.run(); proc = p
        for _ in 0..<60 { if await up() { startWatch(); return }; try await Task.sleep(nanoseconds: 300_000_000) }
        throw AIError.msg("local model did not start")
    }
    private func startWatch() { DispatchQueue.global().async { while let p = self.proc, p.isRunning { Thread.sleep(forTimeInterval: 10); if Date().timeIntervalSince(self.last) > 300 { p.terminate() } } } }
    func touch() { last = Date() }
    func stop() { proc?.terminate() }
}

enum Providers {
    /// Returns a picker closure for the Pipeline, or nil when AI is off. External providers need a one-time, informed consent.
    static func picker(_ s: Settings, consent: @escaping (LLMKind, String) -> Bool) -> ((String, [String]) async -> Int?)? {
        let kind = s.llmKind; if kind == .none { return nil }
        return { request, options in
            do {
                var opts = options, req = request
                if kind.external {
                    if s.redact { opts = options.map(redact); req = redact(request) }
                    if !s.consented(kind) {
                        let sample = buildPrompt(req, Array(opts.prefix(4)))
                        guard consent(kind, sample) else { return nil }
                        s.setConsent(kind, true)
                    }
                }
                let c: Chooser
                switch kind {
                case .local: try await LocalLlama.shared.ensure(model: s.localModelPath); LocalLlama.shared.touch()
                    c = OpenAICompat(base: "http://127.0.0.1:8089/v1", model: "local", key: "", schemaEnum: true)
                case .openai: c = OpenAICompat(base: s.llmURL, model: s.llmModel, key: Keychain.get("llm.openai"), schemaEnum: false)
                case .anthropic: c = AnthropicChooser(model: s.llmModel, key: Keychain.get("llm.anthropic"))
                case .codex: c = CLIChooser(tool: "codex")
                case .claudeCLI: c = CLIChooser(tool: "claude")
                case .none: return nil
                }
                return try await c.choose(request: req, options: opts)
            } catch { ActionLog.write(["action": "ai", "status": "error", "detail": String(describing: error).prefix(100).description]); return nil }
        }
    }
}
