import Foundation
import Security

/// The AI services Jarvis can think with. Everyone brings their own key.
enum Service: String, CaseIterable, Identifiable {
    /// Claude Code's own login on this Mac. Offered only where someone switched it on for themselves:
    /// `defaults write local.kestrel.app claudeCode -bool true`
    case claudeCode
    case claude
    /// A ChatGPT plan, through OpenAI's own sign-in.
    case chatgpt
    case openai, deepseek, gemini, grok, mistral, openrouter
    /// Anything that speaks OpenAI's format, such as a model on this Mac.
    case other

    var id: String { rawValue }

    static var offered: [Service] { allCases.filter { $0 != .claudeCode || UserDefaults.standard.bool(forKey: "claudeCode") } }

    var name: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT account"
        case .openai: return "ChatGPT (OpenAI)"
        case .deepseek: return "DeepSeek"
        case .gemini: return "Gemini"
        case .grok: return "Grok"
        case .mistral: return "Mistral"
        case .openrouter: return "OpenRouter"
        case .other: return "Other"
        }
    }

    /// nil where the person gives the address.
    var address: String? {
        switch self {
        case .claude: return "https://api.anthropic.com/v1"
        case .openai, .chatgpt: return "https://api.openai.com/v1"
        case .deepseek: return "https://api.deepseek.com"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .grok: return "https://api.x.ai/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .claudeCode, .other: return nil
        }
    }

    /// Where to make a key.
    var keyPage: URL? {
        switch self {
        case .claude: return URL(string: "https://platform.claude.com/settings/keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .grok: return URL(string: "https://console.x.ai")
        case .mistral: return URL(string: "https://console.mistral.ai/api-keys")
        case .openrouter: return URL(string: "https://openrouter.ai/settings/keys")
        case .claudeCode, .chatgpt, .other: return nil
        }
    }

    /// Connects through the browser instead of a pasted key. Anthropic doesn't allow other apps to offer a Claude sign-in.
    var signsIn: Bool { self == .chatgpt || self == .openrouter }
    var isAnthropic: Bool { self == .claude }
    /// Gemini gives places in a picture as thousandths of its width and height, everyone else in pixels.
    var countsInThousandths: Bool { self == .gemini }
    /// OpenAI shrinks pictures unless told not to, and then clicks land beside their target.
    var pictureDetail: String? { self == .openai || self == .chatgpt ? "original" : nil }

    /// "Switch to ChatGPT", also as speech engines write it.
    var spoken: [String] {
        switch self {
        case .claudeCode: return ["claude code"]
        case .claude: return ["claude", "cloud", "клод", "клауд"]
        case .chatgpt: return ["chatgpt", "chat gpt", "чат гпт", "чатгпт", "чат джипити"]
        case .openai: return ["openai", "open ai", "chatgpt", "chat gpt", "чат гпт", "чатгпт", "чат джипити"]
        case .deepseek: return ["deepseek", "deep seek", "дипсик", "дип сик"]
        case .gemini: return ["gemini", "джемини", "гемини"]
        case .grok: return ["grok", "grock", "грок"]
        case .mistral: return ["mistral", "мистраль"]
        case .openrouter: return ["openrouter", "open router"]
        case .other: return []
        }
    }
}

/// Where keys are kept: the Mac's Keychain, never a file or a log. Checks use a store of their own.
protocol KeyStore {
    func key(_ service: Service) -> String?
    func save(_ key: String, _ service: Service) -> Bool
    func remove(_ service: Service)
}

struct Keychain: KeyStore {
    private func query(_ service: Service) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Jarvis API key", kSecAttrAccount: service.rawValue]
    }

    func key(_ service: Service) -> String? {
        var query = query(service)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ key: String, _ service: Service) -> Bool {
        var query = query(service)
        // Changed in place, so a key is never lost halfway.
        if SecItemUpdate(query as CFDictionary, [kSecValueData: Data(key.utf8)] as CFDictionary) == errSecSuccess { return true }
        remove(service)
        query[kSecValueData] = Data(key.utf8)
        query[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly // Never synced to another device.
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func remove(_ service: Service) { SecItemDelete(query(service) as CFDictionary) }
}

/// Talks to an AI service over the internet with the person's own key.
/// The conversation is kept in memory only. Requests are written and answers read in core/cloud.rs.
final class CloudBrain: Thinker, @unchecked Sendable {
    let service: Service
    private let address: URL
    /// The key, or for a ChatGPT account the pass that is valid right now.
    private let key: () async throws -> String
    private let lock = NSLock()
    private var turns: [[String: Any]] = []
    private var current: Task<(Data, URLResponse), Error>?
    /// Models that refused the fuller request, so the next one doesn't try it again.
    private var plain: Set<String> = []

    /// Nothing is written to disk, and a redirect never takes the key to another address.
    private final class Guard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }
    static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpCookieStorage = nil
        setup.urlCache = nil
        setup.timeoutIntervalForRequest = 120
        setup.waitsForConnectivity = false
        return URLSession(configuration: setup, delegate: Guard(), delegateQueue: nil)
    }()

    /// nil for an address that is neither encrypted nor on this Mac.
    convenience init?(_ service: Service, address: String, key: String) { self.init(service, address: address) { key } }

    init?(_ service: Service, address: String, pass: @escaping () async throws -> String) {
        let clean = address.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n"))
        guard Core.call("address", ["text": clean])?["safe"] as? Bool == true, let url = URL(string: clean) else { return nil }
        self.service = service
        self.address = url
        key = pass
    }

    private func call(_ path: String, _ body: Data? = nil) async throws -> (status: Int, body: String) {
        let key = try await key()
        var request = URLRequest(url: address.appendingPathComponent(path))
        if service.isAnthropic {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        } else if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let ready = request, task = Task { try await Self.session.data(for: ready) }
        lock.withLock { current = task }
        do {
            let (data, response) = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw BrainError.stopped
            case .timedOut: throw BrainError.timedOut
            case .notConnectedToInternet, .networkConnectionLost: throw BrainError.failed("No internet connection.")
            default: throw BrainError.failed("\(service.name) couldn't be reached. Check the internet connection\(service == .other ? " and the address" : "").")
            }
        } catch is CancellationError { throw BrainError.stopped }
    }

    /// Checks the key and returns the models it may use, newest first.
    func models() async throws -> [Model] {
        // OpenRouter shows its models to everyone, so its key needs a look of its own.
        if service == .openrouter { try check(try await call("key")) }
        let answer = try await call("models")
        try check(answer)
        let found = Core.call("models", ["text": answer.body])?["models"] as? [[String: Any]] ?? []
        return found.compactMap { item in (item["id"] as? String).map { Model(id: $0, name: item["name"] as? String ?? $0) } }
    }

    private func check(_ answer: (status: Int, body: String)) throws {
        guard !(200..<300).contains(answer.status) else { return }
        throw problem(Core.call("answer", ["status": answer.status, "text": answer.body]))
    }

    func ask(_ text: String, jpeg: Data?, setup: Brain.Setup) async throws -> String {
        lock.withLock { turns.append(["person": true, "text": text]) }
        var result = try await send(jpeg, setup, plain: lock.withLock { plain.contains(setup.model) })
        if result?["error"] as? String == "refused", !lock.withLock({ plain.contains(setup.model) }) {
            // Not every model knows every setting. The plain form works everywhere.
            result = try await send(jpeg, setup, plain: true)
            if result?["text"] != nil { _ = lock.withLock { plain.insert(setup.model) } }
        }
        if let kind = result?["error"] as? String, kind == "busy" || kind == "down" {
            do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { throw BrainError.stopped }
            result = try await send(jpeg, setup, plain: lock.withLock { plain.contains(setup.model) })
        }
        guard let words = result?["text"] as? String else { throw problem(result, picture: jpeg != nil) }
        lock.withLock { turns.append(["person": false, "text": String(words.prefix(2000))]) }
        return words
    }

    private func send(_ jpeg: Data?, _ setup: Brain.Setup, plain: Bool) async throws -> [String: Any]? {
        let recent = lock.withLock { () -> [[String: Any]] in
            if turns.count > 40 { turns.removeFirst(turns.count - 40) }
            // Conversations have to begin with the person.
            let part = turns.suffix(24)
            return Array(part.drop { $0["person"] as? Bool != true })
        }
        guard let body = Core.call("request", ["format": service.isAnthropic ? "anthropic" : service == .chatgpt ? "responses" : "openai", "model": setup.model, "system": setup.systemPrompt, "effort": setup.effort,
                                              "turns": recent, "jpeg": jpeg?.base64EncodedString(), "detail": service.pictureDetail, "plain": plain]) else {
            throw BrainError.failed("The request couldn't be prepared.")
        }
        let answer = try await call(service.isAnthropic ? "messages" : service == .chatgpt ? "responses" : "chat/completions", Core.encode(body))
        return Core.call("answer", ["status": answer.status, "text": answer.body])
    }

    private func problem(_ answer: [String: Any]?, picture: Bool = false) -> BrainError {
        let why = answer?["why"] as? String ?? "", more = why.isEmpty ? "" : " It says: \(why)"
        switch answer?["error"] as? String {
        case "badKey" where service == .chatgpt: return Plan.signedOut
        case "planUsed": return .planUsed
        case "planNotEligible": return .failed("This ChatGPT account can't be used in other apps. It needs a Plus or Pro plan. You can use an API key instead.")
        case "badKey": return .badKey("\(service.name) didn't accept the API key. Check it, or make a new one.")
        case "noCredit": return .failed("Your \(service.name) account has no credit left. Add some on its website, then try again.")
        case "busy": return .failed("\(service.name) is busy, or you reached its limit. Try again in a moment.")
        case "down": return .failed("\(service.name) has a problem right now. Try again in a moment.")
        case "noModel": return .failed("\(service.name) doesn't know this model or address. Pick another model.\(more)")
        case "refused": return .failed("\(service.name) didn't take the request.\(picture ? " This model may not be able to see pictures. Pick another one." : "")\(more)")
        case "declined": return .failed("The model declined to answer this.")
        case "empty": return .failed("The answer was empty. Try again or pick another model.")
        default: return .failed("\(service.name) gave an answer that couldn't be read.\(more)")
        }
    }

    func warm(_ setup: Brain.Setup) {}
    func stop() { lock.withLock { current }?.cancel() }
    func forget() {
        stop()
        lock.withLock { turns = [] }
    }
}
