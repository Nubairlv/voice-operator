import Foundation
import SwiftUI

enum ModelKind: String { case stt, llm }

struct CatalogEntry: Identifiable, Hashable {
    var id: String { repo + "/" + file }
    var kind: ModelKind; var name: String; var blurb: String; var repo: String; var file: String
    var mb: Int; var grade: String; var speed: Int      // grade A–F (accuracy / usefulness), speed 1–5 bars
    var path: String {   // our folder first, else the same file already on this Mac (HF cache, LM Studio…)
        let own = Paths.models.appendingPathComponent(file).path
        if FileManager.default.fileExists(atPath: own) { return own }
        return ModelStore.scan().first(where: { ($0.path as NSString).lastPathComponent == file || $0.name == file })?.path ?? own
    }
    var installed: Bool { FileManager.default.fileExists(atPath: path) }
    var bytes: Int64 { Int64(mb) * 1_000_000 }
}

/// A short, hand-picked list that fits an 8 GB Mac. Anything else: "Add your own" (Hugging Face search).
enum Catalog {
    static let all: [CatalogEntry] = [
        .init(kind: .stt, name: "Whisper Tiny (English)", blurb: "Fastest and smallest. Fine for short, clear commands.", repo: "ggerganov/whisper.cpp", file: "ggml-tiny.en.bin", mb: 78, grade: "C", speed: 5),
        .init(kind: .stt, name: "Whisper Base (English)", blurb: "Good balance for commands. Recommended start.", repo: "ggerganov/whisper.cpp", file: "ggml-base.en.bin", mb: 148, grade: "B", speed: 4),
        .init(kind: .stt, name: "Whisper Small (English)", blurb: "Noticeably better with accents and noise.", repo: "ggerganov/whisper.cpp", file: "ggml-small.en.bin", mb: 488, grade: "A", speed: 3),
        .init(kind: .stt, name: "Whisper Large v3 Turbo (compact)", blurb: "Best accuracy, any language. Needs more memory.", repo: "ggerganov/whisper.cpp", file: "ggml-large-v3-turbo-q5_0.bin", mb: 574, grade: "A", speed: 2),
        .init(kind: .llm, name: "Qwen3 0.6B", blurb: "Tiny helper that picks the right button or menu. Recommended.", repo: "unsloth/Qwen3-0.6B-GGUF", file: "Qwen3-0.6B-Q8_0.gguf", mb: 640, grade: "B", speed: 5),
        .init(kind: .llm, name: "Qwen3 1.7B", blurb: "Smarter picks with vaguer wording. Uses more memory.", repo: "unsloth/Qwen3-1.7B-GGUF", file: "Qwen3-1.7B-Q4_K_M.gguf", mb: 1110, grade: "A", speed: 3),
        .init(kind: .llm, name: "Llama 3.2 1B Instruct", blurb: "Another small helper, different style.", repo: "unsloth/Llama-3.2-1B-Instruct-GGUF", file: "Llama-3.2-1B-Instruct-Q4_K_M.gguf", mb: 810, grade: "B", speed: 4),
    ]
}

/// Download state for the Models page. Streams into "<name>.part" inside the app's own models folder, so a cancel or crash
/// leaves nothing in the system temp folder; the .part file is deleted on cancel/failure and renamed on success.
final class ModelCenter: NSObject, ObservableObject, URLSessionDataDelegate {
    static let shared = ModelCenter()
    @Published var progress: [String: Double] = [:]
    @Published var message = ""
    @Published var tick = 0
    private struct Job { var entry: CatalogEntry; var handle: FileHandle; var got: Int64 = 0; var total: Int64 = 0; var ok = true }
    private var jobs: [Int: Job] = [:]; private var tasks: [String: URLSessionDataTask] = [:]
    private var session: URLSession!
    override init() { super.init(); session = URLSession(configuration: .default, delegate: self, delegateQueue: .main) }
    private func part(_ e: CatalogEntry) -> URL { Paths.models.appendingPathComponent(e.file + ".part") }

    func isActive(_ e: CatalogEntry, _ s: Settings) -> Bool { e.installed && (e.kind == .stt ? s.sttModelPath == e.path && s.sttKind == .local : s.localModelPath == e.path && s.llmKind == .local) }
    func use(_ e: CatalogEntry, _ s: Settings) {
        if e.kind == .stt { s.sttModelPath = e.path; s.sttKind = .local } else { s.localModelPath = e.path; s.llmKind = .local }
        tick += 1
    }
    /// Pressing a model makes it the one to switch to when it is ready.
    func press(_ e: CatalogEntry, _ s: Settings) {
        if e.installed { use(e, s); return }
        if progress[e.id] != nil { return }
        let free = ModelStore.freeDisk()
        if e.bytes > free - 1_000_000_000 { message = "Not enough free disk for \(e.name) (\(ModelStore.gb(e.bytes)) needed, \(ModelStore.gb(free)) free; 1 GB is kept spare)."; return }
        if e.bytes > 500_000_000 && !AppDelegate.ask("Download \(e.name)?", "\(ModelStore.gb(e.bytes)) from Hugging Face.\nFree disk: \(ModelStore.gb(free)). Models over 500 MB need your approval.", ok: "Download", timeout: 120) { return }
        guard let url = URL(string: "https://huggingface.co/\(e.repo)/resolve/main/\(e.file)") else { return }
        try? FileManager.default.removeItem(at: part(e)); FileManager.default.createFile(atPath: part(e).path, contents: nil)
        guard let h = try? FileHandle(forWritingTo: part(e)) else { message = "Could not create a file in the models folder."; return }
        let t = session.dataTask(with: url); jobs[t.taskIdentifier] = Job(entry: e, handle: h); tasks[e.id] = t
        progress[e.id] = 0.001; message = ""; t.resume()
    }
    func cancel(_ e: CatalogEntry) { tasks[e.id]?.cancel() }      // cleanup happens in didCompleteWithError
    func delete(_ e: CatalogEntry, _ s: Settings) {
        if e.kind == .stt, s.sttModelPath == e.path { s.sttModelPath = "" }
        if e.kind == .llm, s.localModelPath == e.path { s.localModelPath = "" }
        if e.kind == .llm { LocalLlama.shared.stop() } else { LocalWhisper.shared.stop() }
        if e.path.hasPrefix(Paths.models.path) { try? FileManager.default.removeItem(atPath: e.path) }
        ModelStore.refresh(); tick += 1
    }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let h = r as? HTTPURLResponse, h.statusCode >= 400 { jobs[t.taskIdentifier]?.ok = false; message = "Download failed (HTTP \(h.statusCode))."; completionHandler(.cancel); return }
        jobs[t.taskIdentifier]?.total = r.expectedContentLength; completionHandler(.allow)
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        guard var j = jobs[t.taskIdentifier] else { return }
        j.handle.write(d); j.got += Int64(d.count); jobs[t.taskIdentifier] = j
        if j.total > 0 { progress[j.entry.id] = max(0.001, Double(j.got) / Double(j.total)) }
    }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError err: Error?) {
        guard let j = jobs.removeValue(forKey: t.taskIdentifier) else { return }
        let e = j.entry; try? j.handle.close(); progress[e.id] = nil; tasks[e.id] = nil
        let dest = Paths.models.appendingPathComponent(e.file)
        if err == nil && j.ok && (j.total <= 0 || j.got == j.total) {
            try? FileManager.default.removeItem(at: dest)
            do { try FileManager.default.moveItem(at: part(e), to: dest); ModelStore.refresh(); use(e, Settings.shared); message = "\(e.name) is ready and selected." }
            catch { message = "Could not save: \(error.localizedDescription)"; try? FileManager.default.removeItem(at: part(e)) }
        } else {
            try? FileManager.default.removeItem(at: part(e))       // cancelled or failed: leave nothing behind
            if let ne = err as NSError?, ne.code != NSURLErrorCancelled { message = "Download failed: \(ne.localizedDescription)" }
        }
        tick += 1
    }
}

// MARK: - UI pieces (modelled on Overhear's model table)
struct GradeChip: View {
    var letter: String
    var body: some View {
        let c: Color = ["A": .green, "B": .teal, "C": .orange, "D": .red, "F": .red][letter] ?? .gray
        Text(letter).font(.system(size: 11, weight: .bold)).foregroundColor(c).frame(width: 22, height: 22).background(c.opacity(0.15)).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
struct SpeedBars: View {
    var level: Int
    var body: some View { HStack(spacing: 2) { ForEach(1...5, id: \.self) { i in RoundedRectangle(cornerRadius: 1).fill(i <= level ? Color.primary.opacity(0.7) : Color.primary.opacity(0.15)).frame(width: 4, height: 6 + CGFloat(i) * 2) } }.frame(height: 16, alignment: .bottom) }
}

struct ModelRowView: View {
    let e: CatalogEntry; @ObservedObject var s: Settings; @ObservedObject var c: ModelCenter
    @State var hover = false; @State var asking = false
    var body: some View {
        let active = c.isActive(e, s), installed = e.installed, p = c.progress[e.id]
        HStack(spacing: 10) {
            Group {
                if p != nil { ProgressView().controlSize(.small) }
                else if active { Image(systemName: "largecircle.fill.circle").foregroundColor(.accentColor) }
                else if installed { Image(systemName: "circle").foregroundColor(.secondary) }
                else { Image(systemName: "arrow.down.circle").foregroundColor(.secondary) }
            }.frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).fontWeight(active ? .semibold : .regular)
                if asking { Text("Delete \(e.name) (\(ModelStore.gb(e.bytes)))?").font(.caption) }
                else if let p = p { HStack { ProgressView(value: p).frame(width: 160); Text("\(Int(p * 100))% of \(ModelStore.gb(e.bytes)) — it will be used when ready").font(.caption).foregroundColor(.secondary) } }
                else { Text(e.blurb).font(.caption).foregroundColor(.secondary) }
            }
            Spacer()
            if asking { Button("Delete") { c.delete(e, s); asking = false }; Button("Keep") { asking = false } }
            else {
                Text(e.mb >= 1000 ? String(format: "%.1f GB", Double(e.mb) / 1000) : "\(e.mb) MB").font(.caption).foregroundColor(.secondary).frame(width: 60, alignment: .trailing)
                GradeChip(letter: e.grade); SpeedBars(level: e.speed).frame(width: 34)
                if p != nil { Button { c.cancel(e) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless) }
                else if installed { Button { asking = true } label: { Image(systemName: "trash") }.buttonStyle(.borderless).opacity(hover ? 1 : 0.35) }
                else { Color.clear.frame(width: 18) }
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 8).background(active ? Color.accentColor.opacity(0.08) : (hover ? Color.primary.opacity(0.05) : Color.clear)).cornerRadius(8)
        .contentShape(Rectangle()).onHover { hover = $0 }.onTapGesture { if !asking { c.press(e, s) } }
    }
}

struct ModelsView: View {
    @ObservedObject var s = Settings.shared; @ObservedObject var c = ModelCenter.shared
    @State var tab: ModelKind = .stt; @State var found = ModelStore.scan(); @State var showAdd = false
    @State var q = ""; @State var repos: [String] = []; @State var files: [HFFile] = []; @State var addStatus = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $tab) { Text("Speech to text").tag(ModelKind.stt); Text("AI helper").tag(ModelKind.llm) }.pickerStyle(.segmented).labelsHidden()
            Text(tab == .stt ? "The speech model turns your voice into text, on this Mac. Click a model to download and use it." : "The AI helper only picks among real on-screen options. It is optional; external providers are in the AI tab.").font(.caption).foregroundColor(.secondary)
            HStack { Spacer(); Text("Size").frame(width: 60, alignment: .trailing); Text("Accuracy"); Text("Speed").frame(width: 34) }.font(.caption2).foregroundColor(.secondary).padding(.horizontal, 8)
            ScrollView { VStack(spacing: 2) {
                ForEach(Catalog.all.filter { $0.kind == tab }) { ModelRowView(e: $0, s: s, c: c) }
                let extra = found.filter { f in !Catalog.all.contains(where: { $0.path == f.path }) && (ModelStore.isSpeech(f.name) == (tab == .stt)) && rx("(asr|parakeet|canary|sortformer|voxlingua|nemotron|embed)", f.name) == nil }
                if !extra.isEmpty { Text("Already on this Mac").font(.caption).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    ForEach(extra) { m in HStack { Image(systemName: (tab == .stt ? s.sttModelPath : s.localModelPath) == m.path ? "largecircle.fill.circle" : "circle").foregroundColor(.secondary); Text(m.name); Spacer(); Text(ModelStore.gb(m.bytes)).font(.caption).foregroundColor(.secondary) }
                        .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle()).onTapGesture { if tab == .stt { s.sttModelPath = m.path; s.sttKind = .local } else { s.localModelPath = m.path; s.llmKind = .local } } } }
            } }
            if !c.message.isEmpty { Text(c.message).font(.caption).foregroundColor(.orange) }
            Divider()
            DisclosureGroup("Add your own from Hugging Face", isExpanded: $showAdd) {
                HStack { TextField(tab == .stt ? "e.g. whisper" : "e.g. qwen3", text: $q).onSubmit(search); Button("Search", action: search) }
                HStack(alignment: .top) {
                    List(repos, id: \.self) { r in Button(r) { Task { files = (try? await ModelStore.files(r, stt: tab == .stt)) ?? []; addStatus = files.isEmpty ? "no compatible files" : "" } }.buttonStyle(.link) }
                    List(files) { f in HStack { Text(f.file).font(.caption); Spacer(); Text(ModelStore.gb(f.bytes)).font(.caption); Button("Get") { custom(f) } } }
                }.frame(height: 110)
                Text(addStatus).font(.caption)
            }
            Text("Free disk: \(ModelStore.gb(ModelStore.freeDisk())) · Models are stored in ~/Library/Application Support/VoiceOperator/models").font(.caption2).foregroundColor(.secondary)
        }.padding().id(c.tick)
    }
    func search() { Task { do { repos = try await ModelStore.search(q, stt: tab == .stt); files = []; addStatus = repos.isEmpty ? "no results" : "" } catch { addStatus = error.localizedDescription } } }
    func custom(_ f: HFFile) {
        let e = CatalogEntry(kind: tab, name: f.file, blurb: f.repo, repo: f.repo, file: (f.file as NSString).lastPathComponent, mb: Int(f.bytes / 1_000_000), grade: "?", speed: 3)
        c.press(e, s); showAdd = false
    }
}
