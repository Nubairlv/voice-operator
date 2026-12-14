import Foundation
import AppKit
import Carbon
import AVFoundation

/// Push-to-talk: hold the hotkey to record, release to hand the wav to `onFinished`. Carbon hotkeys need no Input Monitoring permission.
final class Recorder {
    static let shared = Recorder()
    var onFinished: ((URL) -> Void)?
    var onPhase: ((String) -> Void)?
    private let engine = AVAudioEngine(); private var file: AVAudioFile?; private var recording = false; private var started = Date()
    private var ref: EventHotKeyRef?; private var guardTimer: Timer?
    let wav = Paths.support.appendingPathComponent("ptt.wav")
    static let keys: [String: UInt32] = ["space": 49, "return": 36, "`": 50, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f13": 105, "f14": 107, "f15": 113, "v": 9, "j": 38, "k": 40]

    func sound(_ n: String) { NSSound(named: n)?.play() }
    func register(key: String, mods: String) -> String? {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        guard let code = Recorder.keys[key] else { return "unknown key" }
        var m: UInt32 = 0
        for x in mods.split(separator: "+") { switch x { case "control": m |= UInt32(controlKey); case "option": m |= UInt32(optionKey); case "command": m |= UInt32(cmdKey); case "shift": m |= UInt32(shiftKey); default: break } }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)), EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let h: EventHandlerUPP = { _, ev, _ in
            switch GetEventKind(ev) { case UInt32(kEventHotKeyPressed): Recorder.shared.start(); case UInt32(kEventHotKeyReleased): Recorder.shared.stop(); default: break }
            return noErr }
        InstallEventHandler(GetApplicationEventTarget(), h, 2, &specs, nil, nil)
        let st = RegisterEventHotKey(code, m, EventHotKeyID(signature: OSType(0x56434150), id: 1), GetApplicationEventTarget(), 0, &ref)
        return st == noErr ? nil : "hotkey registration failed (\(st)) — another app may own this combination"
    }
    func start() {
        if recording || Kill.on || HandsFree.shared.on { return }
        try? FileManager.default.removeItem(at: wav)
        let input = engine.inputNode; let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, let f = try? AVAudioFile(forWriting: wav, settings: fmt.settings) else { sound("Basso"); return }
        file = f; input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] b, _ in try? self?.file?.write(from: b) }
        do { try engine.start() } catch { sound("Basso"); return }
        recording = true; started = Date(); sound("Tink"); onPhase?("listening")
        DispatchQueue.main.async { self.guardTimer?.invalidate(); self.guardTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { _ in self.stop() } }
    }
    func stop() {
        guard recording else { return }
        recording = false; guardTimer?.invalidate(); engine.inputNode.removeTap(onBus: 0); engine.stop(); file = nil
        if Date().timeIntervalSince(started) < 0.3 { onPhase?("idle"); DispatchQueue.main.async { HandsFree.shared.toggle() }; return }   // quick tap = hands-free on/off
        if Date().timeIntervalSince(started) < 0.4 { sound("Basso"); onPhase?("idle"); return }
        onPhase?("thinking"); onFinished?(wav)
    }
}
