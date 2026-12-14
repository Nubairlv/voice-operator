import Foundation
import AVFoundation

/// Hosts the bundled whisper.cpp server for a local ggml model; started on demand, stopped after 5 idle minutes.
final class LocalWhisper {
    static let shared = LocalWhisper()
    private var proc: Process?; private var last = Date(); private var model = ""; private let port = 8090
    static func binary() -> String? {
        for p in [Bundle.main.resourcePath.map { $0 + "/whisper/whisper-server" }, NSHomeDirectory() + "/Projects/VoiceOperator/Resources/whisper/whisper-server"].compactMap({ $0 }) where FileManager.default.isExecutableFile(atPath: p) { return p }
        return nil
    }
    func up() async -> Bool { var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!); r.timeoutInterval = 1; return (try? await URLSession.shared.data(for: r)) != nil }
    func ensure(model m: String) async throws {
        last = Date(); if proc?.isRunning == true, model == m, await up() { return }
        proc?.terminate(); proc = nil
        guard let bin = LocalWhisper.binary() else { throw AIError.msg("whisper-server is not bundled") }
        guard FileManager.default.fileExists(atPath: m) else { throw AIError.msg("choose a whisper model in Settings > Models") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["-m", m, "--host", "127.0.0.1", "--port", "\(port)", "-l", "en", "-t", "4"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try p.run(); proc = p; model = m
        for _ in 0..<80 { if await up() { DispatchQueue.global().async { while let q = self.proc, q.isRunning { Thread.sleep(forTimeInterval: 10); if Date().timeIntervalSince(self.last) > 300 && !HandsFree.shared.on { q.terminate() } } }; return }; try await Task.sleep(nanoseconds: 300_000_000) }
        throw AIError.msg("whisper server did not start")
    }
    func stop() { proc?.terminate() }
    /// whisper wants 16 kHz mono 16-bit PCM: read with AVAudioFile, mix down, linear-resample, write a plain WAV by hand.
    static func convert(_ src: URL) throws -> URL {
        let f = try AVAudioFile(forReading: src); let fmt = f.processingFormat
        guard f.length > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(f.length)) else { throw AIError.msg("empty recording") }
        try f.read(into: buf)
        guard let ch = buf.floatChannelData else { throw AIError.msg("unsupported audio format") }
        let n = Int(buf.frameLength), nc = Int(fmt.channelCount)
        var mono = [Float](repeating: 0, count: n)
        for c in 0..<nc { for i in 0..<n { mono[i] += ch[c][i] / Float(nc) } }
        let ratio = fmt.sampleRate / 16000, m = Int(Double(n) / ratio)
        var pcm = [Int16](repeating: 0, count: m)
        for i in 0..<m { let x = Double(i) * ratio, k = Int(x), fr = Float(x - Double(k)); let a = mono[min(k, n - 1)], b = mono[min(k + 1, n - 1)]
            pcm[i] = Int16(max(-1, min(1, a + (b - a) * fr)) * 32767) }
        var d = Data(); func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }; func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + m * 2)); d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(m * 2)); pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("vo16k.wav"); try d.write(to: out); return out
    }
    func transcribe(_ wav: URL, model: String, hints: [String]) async throws -> String {
        try await ensure(model: model); last = Date()
        let pcm = try LocalWhisper.convert(wav)
        let b = UUID().uuidString; var body = Data()
        func f(_ n: String, _ v: String) { body.append("--\(b)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!) }
        f("response_format", "json"); f("language", "en"); f("temperature", "0"); if !hints.isEmpty { f("prompt", hints.prefix(25).joined(separator: ", ")) }
        body.append("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(try Data(contentsOf: pcm)); body.append("\r\n--\(b)--\r\n".data(using: .utf8)!)
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/inference")!); r.httpMethod = "POST"; r.httpBody = body; r.timeoutInterval = 40
        r.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type")
        let (d, _) = try await URLSession.shared.data(for: r)
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let t = j["text"] as? String else { throw AIError.msg("whisper: bad reply") }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum STT {
    /// Any OpenAI-compatible /v1/audio/transcriptions (Overhear's local API, whisper.cpp server, OpenAI, Groq...).
    static func http(_ url: URL, base: String, model: String, key: String) async throws -> String {
        let b = UUID().uuidString; var body = Data()
        func field(_ n: String, _ v: String) { body.append("--\(b)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!) }
        field("model", model.isEmpty ? "whisper-1" : model); field("language", "en")
        body.append("--\(b)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(try Data(contentsOf: url)); body.append("\r\n--\(b)--\r\n".data(using: .utf8)!)
        guard let u = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/audio/transcriptions") else { throw AIError.msg("bad STT URL") }
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.httpBody = body; r.timeoutInterval = 40
        r.setValue("multipart/form-data; boundary=\(b)", forHTTPHeaderField: "Content-Type"); if !key.isEmpty { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        let (d, _) = try await URLSession.shared.data(for: r)
        guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let t = j["text"] as? String else { throw AIError.msg("STT: \(String(decoding: d.prefix(120), as: UTF8.self))") }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func transcribe(_ wav: URL, _ s: Settings, hints: [String]) async throws -> String {
        switch s.sttKind { case .local: return try await LocalWhisper.shared.transcribe(wav, model: s.sttModelPath, hints: hints); case .http: return try await http(wav, base: s.sttURL, model: s.sttModel, key: Keychain.get("stt.http")) }
    }
}
