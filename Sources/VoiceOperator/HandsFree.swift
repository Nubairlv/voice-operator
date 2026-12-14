import Foundation
import AppKit
import AVFoundation

/// Hands-free mode: the mic stays open, speech is split into commands by a loudness check that adapts to background noise,
/// and commands run one at a time in order. Safeguards: mic is muted while the app talks/acts (no hearing itself), whisper
/// output is filtered for invented phrases, no hint prompt is sent (whisper parrots it on noise), and only strong matches act.
final class HandsFree: ObservableObject {
    static let shared = HandsFree()
    @Published var on = false
    @Published var level: Double = 0                 // 0…1 for the UI meter
    var onChange: ((Bool) -> Void)?

    // tuning
    let preRoll = 0.3, endSilence = 0.6, minSpeech = 0.3, maxSpeech = 15.0
    var idleTimeout: TimeInterval = 120
    private let engine = AVAudioEngine()
    private var fmt: AVAudioFormat?
    private var ring: [[Float]] = []; private var ringSeconds = 0.0
    private var speech: [Float] = []; private var speaking = false
    private var loudRun = 0; private var quietFor = 0.0; private var speechSecs = 0.0
    private var noise = 0.004
    private var mutedUntil = Date.distantPast; var busy = false
    private var lastActivity = Date(); private var timer: Timer?
    private let queue = DispatchQueue(label: "vo.handsfree")
    private var pending: [URL] = []; private var working = false
    static let invented: Set<String> = ["you", "thank you", "thanks", "thanks for watching", "thank you for watching", "bye", "okay", "ok", "so", "uh", "um", "hmm", "yeah", "the", "oh", "i"]

    func toggle() { on ? stop("turned off") : start() }

    func start() {
        guard !on, !Kill.on else { return }
        let input = engine.inputNode
        if ProcessInfo.processInfo.environment["VO_ECHO"] == "1" { try? input.setVoiceProcessingEnabled(true) }   // optional echo cancellation (may duck other audio)
        let f = input.outputFormat(forBus: 0); guard f.sampleRate > 0 else { return }
        fmt = f; input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: f) { [weak self] buf, _ in self?.process(buf) }
        do { try engine.start() } catch { ActionLog.write(["action": "handsfree", "status": "error", "detail": "\(error)"]); return }
        speaking = false; speech = []; ring = []; ringSeconds = 0; lastActivity = Date(); pending = []
        if Settings.shared.sttKind == .local, !Settings.shared.sttModelPath.isEmpty { Task { try? await LocalWhisper.shared.ensure(model: Settings.shared.sttModelPath) } }
        DispatchQueue.main.async {
            self.on = true; self.onChange?(true); Activity.shared.phase = "handsfree"
            self.timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.watch() }
        }
        ActionLog.write(["action": "handsfree", "status": "on"]); Recorder.shared.sound("Tink")
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(locked), name: .init("com.apple.screenIsLocked"), object: nil)
    }
    @objc func locked() { stop("screen locked") }
    func stop(_ why: String) {
        guard on else { return }
        engine.inputNode.removeTap(onBus: 0); engine.stop(); timer?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
        DispatchQueue.main.async { self.on = false; self.level = 0; self.onChange?(false); Activity.shared.phase = "idle" }
        ActionLog.write(["action": "handsfree", "status": "off", "detail": why]); Recorder.shared.sound("Bottle")
    }
    func watch() {
        if Kill.on { stop("kill switch"); return }
        if Date().timeIntervalSince(lastActivity) > idleTimeout && !busy { stop("idle timeout") }
    }
    /// Ignore the mic while the app plays a sound or acts, plus a short tail.
    func mute(_ secs: Double = 0.4) { mutedUntil = Date().addingTimeInterval(secs) }

    private func process(_ buf: AVAudioPCMBuffer) {
        guard let ch = buf.floatChannelData, let f = fmt else { return }
        let n = Int(buf.frameLength); if n == 0 { return }
        var sum: Float = 0; var chunk = [Float](repeating: 0, count: n)
        let nc = Int(buf.format.channelCount)
        for i in 0..<n { var v: Float = 0; for c in 0..<nc { v += ch[c][i] }; v /= Float(nc); chunk[i] = v; sum += v * v }
        let rms = Double((sum / Float(n)).squareRoot()); let dt = Double(n) / f.sampleRate
        DispatchQueue.main.async { self.level = min(1, rms * 12) }
        if busy || Date() < mutedUntil { speaking = false; speech = []; loudRun = 0; ring = []; ringSeconds = 0; return }
        let threshold = max(0.015, noise * 3.5)
        if rms > threshold {
            loudRun += 1
            if !speaking && loudRun >= 2 { speaking = true; speech = ring.flatMap { $0 }; speechSecs = 0 }
            quietFor = 0
        } else {
            loudRun = 0; if !speaking { noise = noise * 0.97 + rms * 0.03 }        // learn the room's noise floor
            if speaking { quietFor += dt }
        }
        if speaking {
            speech += chunk; speechSecs += dt
            if quietFor >= endSilence || speechSecs >= maxSpeech { finish(trailingSilence: quietFor, f) }
        } else {
            ring.append(chunk); ringSeconds += dt
            while ringSeconds > preRoll, let first = ring.first { ringSeconds -= Double(first.count) / f.sampleRate; ring.removeFirst() }
        }
    }
    private func finish(trailingSilence: Double, _ f: AVAudioFormat) {
        let voiced = speechSecs - trailingSilence; let samples = speech
        speaking = false; speech = []; ring = []; ringSeconds = 0; quietFor = 0
        guard voiced >= minSpeech else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vo-hf-\(UUID().uuidString).wav")
        guard let out = try? AVAudioFile(forWriting: url, settings: f.settings), let b = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: f.sampleRate, channels: 1, interleaved: false)!, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        b.frameLength = AVAudioFrameCount(samples.count); samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        _ = out; do { let w = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: f.sampleRate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true]); try w.write(from: b) } catch { return }
        queue.async { self.pending.append(url); self.drain() }
    }
    /// One command at a time, in the order spoken.
    private func drain() {
        if working { return }; working = true
        Task {
            while true {
                var next: URL? = nil; queue.sync { if !pending.isEmpty { next = pending.removeFirst() } }
                guard let u = next else { break }
                await self.handle(u); try? FileManager.default.removeItem(at: u)
            }
            queue.sync { working = false }
        }
    }
    static func clean(_ raw: String) -> String? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|♪[^♪]*♪|\*[^*]*\*"#, with: " ", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " .!?,;:-\n"))
        let low = t.lowercased()
        if t.count < 3 || invented.contains(low) { return nil }
        return t
    }
    private func handle(_ wav: URL) async {
        let s = Settings.shared
        do {
            let raw = try await STT.transcribe(wav, s, hints: [])           // no hint prompt in hands-free
            guard let text = HandsFree.clean(raw) else { return }
            lastActivity = Date()
            if rx(#"^(stop listening|hands[- ]?free (off|mode off)|stop hands[- ]?free|exit hands[- ]?free)\b"#, text.lowercased()) != nil { stop("spoken stop"); return }
            ActionLog.write(["action": "heard", "len": text.count]); Activity.shared.begin(text)
            busy = true; DispatchQueue.main.async { Activity.shared.phase = "working" }
            let p = Pipeline.shared; let was = p.strict; p.strict = true
            let r = await p.handle(text); p.strict = was
            Activity.shared.finish(r); lastActivity = Date()
            busy = false; mute(0.5)
            DispatchQueue.main.async { if self.on { Activity.shared.phase = "handsfree" } }
            if !r.isEmpty { Recorder.shared.sound(r.allSatisfy { $0 == "ok" } ? "Tink" : "Pop"); mute(0.6) }   // quiet when it simply wasn't a command
        } catch { busy = false; ActionLog.write(["action": "stt", "status": "error", "detail": String(describing: error).prefix(100).description]) }
    }
}
