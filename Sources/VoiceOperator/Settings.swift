import Foundation
import Security

/// Plain settings in UserDefaults; SECRETS only in the Keychain.
enum Keychain {
    static func set(_ key: String, _ value: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "VoiceOperator", kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        if !value.isEmpty { SecItemAdd(q.merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil) }
    }
    static func get(_ key: String) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "VoiceOperator", kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?; guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
}

enum STTKind: String, CaseIterable, Identifiable { case local = "Built-in model", http = "Speech service URL"
    var id: String { rawValue } }
enum LLMKind: String, CaseIterable, Identifiable {
    case none = "Off", local = "Built-in model", openai = "OpenAI-compatible service",
         anthropic = "Anthropic (Claude API)", codex = "OpenAI Codex (ChatGPT login)", claudeCLI = "Claude Code (Claude login)"
    var id: String { rawValue }
    var external: Bool { self == .openai || self == .anthropic || self == .codex || self == .claudeCLI }
}

final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard
    @Published var sttKind: STTKind { didSet { d.set(sttKind.rawValue, forKey: "sttKind") } }
    @Published var sttURL: String { didSet { d.set(sttURL, forKey: "sttURL") } }
    @Published var sttModel: String { didSet { d.set(sttModel, forKey: "sttModel") } }
    @Published var sttModelPath: String { didSet { d.set(sttModelPath, forKey: "sttModelPath") } }
    @Published var llmKind: LLMKind { didSet { d.set(llmKind.rawValue, forKey: "llmKind") } }
    @Published var llmURL: String { didSet { d.set(llmURL, forKey: "llmURL") } }
    @Published var llmModel: String { didSet { d.set(llmModel, forKey: "llmModel") } }
    @Published var localModelPath: String { didSet { d.set(localModelPath, forKey: "localModelPath") } }
    @Published var redact: Bool { didSet { d.set(redact, forKey: "redact") } }
    @Published var hotkeyKey: String { didSet { d.set(hotkeyKey, forKey: "hotkeyKey") } }
    @Published var hotkeyMods: String { didSet { d.set(hotkeyMods, forKey: "hotkeyMods") } }

    init() {
        sttKind = STTKind(rawValue: d.string(forKey: "sttKind") ?? "") ?? .local
        sttModelPath = d.string(forKey: "sttModelPath") ?? ""
        sttURL = d.string(forKey: "sttURL") ?? "http://127.0.0.1:8710/v1"
        sttModel = d.string(forKey: "sttModel") ?? "local"
        llmKind = LLMKind(rawValue: d.string(forKey: "llmKind") ?? "") ?? .none
        llmURL = d.string(forKey: "llmURL") ?? "http://127.0.0.1:8089/v1"
        llmModel = d.string(forKey: "llmModel") ?? ""
        localModelPath = d.string(forKey: "localModelPath") ?? ""
        redact = d.object(forKey: "redact") as? Bool ?? true
        hotkeyKey = d.string(forKey: "hotkeyKey") ?? "space"
        hotkeyMods = d.string(forKey: "hotkeyMods") ?? "control+option"
    }
    func consented(_ k: LLMKind) -> Bool { d.bool(forKey: "consent." + k.rawValue) }
    func setConsent(_ k: LLMKind, _ v: Bool) { d.set(v, forKey: "consent." + k.rawValue) }
}
