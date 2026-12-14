import Foundation

struct LocalModel: Identifiable, Hashable { var id: String { path }; var name: String; var path: String; var bytes: Int64; var source: String }
struct HFFile: Identifiable, Hashable { var id: String { repo + "/" + file }; var repo: String; var file: String; var bytes: Int64 }

enum ModelStore {
    static func freeDisk() -> Int64 { ((try? FileManager.default.attributesOfFileSystem(forPath: "/"))?[.systemFreeSize] as? Int64) ?? 0 }
    static func gb(_ b: Int64) -> String { String(format: "%.2f GB", Double(b) / 1e9) }

    /// Models already on disk (no download needed): this app's folder, HF cache, LM Studio, Unsloth.
    static var cache: [LocalModel]? = nil
    static func refresh() { cache = nil }
    static func scan() -> [LocalModel] { if let c = cache { return c }; let r = scanDisk(); cache = r; return r }
    static func scanDisk() -> [LocalModel] {
        let roots = [("VoiceOperator", Paths.models.path), ("Hugging Face cache", NSHomeDirectory() + "/.cache/huggingface/hub"),
                     ("LM Studio", NSHomeDirectory() + "/.lmstudio/models"), ("Unsloth", NSHomeDirectory() + "/.unsloth/studio/cache")]
        var out: [LocalModel] = []
        for (src, root) in roots {
            guard let en = FileManager.default.enumerator(atPath: root) else { continue }
            for case let f as String in en where f.hasSuffix(".gguf") || (f.hasSuffix(".bin") && f.lowercased().contains("ggml")) {
                let p = URL(fileURLWithPath: root + "/" + f).resolvingSymlinksInPath().path; let size = ((try? FileManager.default.attributesOfItem(atPath: p))?[.size] as? Int64) ?? 0
                if f.lowercased().contains("mmproj") || size < 1_000_000 { continue }
                out.append(LocalModel(name: (f as NSString).lastPathComponent, path: p, bytes: size, source: src))
            }
        }
        var seen = Set<String>(); return out.filter { seen.insert($0.path).inserted }
    }

    /// Hugging Face search. kind "llm" → GGUF chat models; "stt" → whisper ggml models.
    static func search(_ q: String, stt: Bool) async throws -> [String] {
        let query = stt ? "whisper.cpp " + q : q
        var c = URLComponents(string: "https://huggingface.co/api/models")!
        c.queryItems = [.init(name: "search", value: query), .init(name: "sort", value: "downloads"), .init(name: "limit", value: "15")] + (stt ? [] : [.init(name: "filter", value: "gguf")])
        let (d, _) = try await URLSession.shared.data(from: c.url!)
        let ids = ((try JSONSerialization.jsonObject(with: d) as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        return stt && !ids.contains("ggerganov/whisper.cpp") ? ["ggerganov/whisper.cpp"] + ids : ids
    }
    static func isSpeech(_ name: String) -> Bool { rx("(whisper|ggml-)", name) != nil && name.hasSuffix(".bin") }
    static func files(_ repo: String, stt: Bool) async throws -> [HFFile] {
        let (d, _) = try await URLSession.shared.data(from: URL(string: "https://huggingface.co/api/models/\(repo)/tree/main")!)
        let arr = (try JSONSerialization.jsonObject(with: d) as? [[String: Any]]) ?? []
        return arr.compactMap { e in
            guard let p = e["path"] as? String, stt ? (p.hasPrefix("ggml-") && p.hasSuffix(".bin") && !p.contains("encoder")) : (p.hasSuffix(".gguf") && !p.lowercased().contains("mmproj")) else { return nil }
            let size = (e["lfs"] as? [String: Any])?["size"] as? Int64 ?? (e["size"] as? Int64) ?? 0
            return HFFile(repo: repo, file: p, bytes: size)
        }.sorted { $0.bytes < $1.bytes }
    }
    /// Downloads into the app's own models folder. The caller must have confirmed anything over 500 MB and checked disk space.
    static func download(_ f: HFFile, progress: @escaping (Double) -> Void) async throws -> URL {
        let url = URL(string: "https://huggingface.co/\(f.repo)/resolve/main/\(f.file)")!
        let dest = Paths.models.appendingPathComponent((f.file as NSString).lastPathComponent)
        final class D: NSObject, URLSessionDownloadDelegate {
            var prog: (Double) -> Void; var cont: CheckedContinuation<URL, Error>?; var dest: URL
            init(_ p: @escaping (Double) -> Void, _ d: URL) { prog = p; dest = d }
            func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData b: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) { if t > 0 { prog(Double(w) / Double(t)) } }
            func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo l: URL) {
                try? FileManager.default.removeItem(at: dest); do { try FileManager.default.moveItem(at: l, to: dest); cont?.resume(returning: dest) } catch { cont?.resume(throwing: error) }; cont = nil }
            func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { if let e = e { cont?.resume(throwing: e); cont = nil } }
        }
        let del = D(progress, dest)
        return try await withCheckedThrowingContinuation { c in del.cont = c; URLSession(configuration: .default, delegate: del, delegateQueue: nil).downloadTask(with: url).resume() }
    }
}
