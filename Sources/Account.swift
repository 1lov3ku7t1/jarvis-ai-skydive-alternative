import AppKit
import CryptoKit
import Network

/// Signs in through the browser, on the service's own page. Jarvis never sees a password.
/// ChatGPT: OpenAI's sign-in for open-source apps, which lets a person use their ChatGPT plan here.
/// OpenRouter: hands over a key of the person's own, which reaches Claude, ChatGPT, Gemini and many more.
final class SignIn: @unchecked Sendable {
    /// Where things are, replaced in the checks.
    struct Places {
        var chatgpt = "https://auth.openai.com/api/accounts/authorize"
        var token = "https://auth.openai.com/api/accounts/oauth/token"
        var revoke = "https://auth.openai.com/api/accounts/oauth/revoke"
        var issuer = "https://auth.openai.com"
        var openrouter = "https://openrouter.ai/auth"
        var exchange = "https://openrouter.ai/api/v1/auth/keys"
    }
    static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static let resource = "https://api.openai.com/v1"

    var places = Places()
    var openPage: (URL) -> Void = { url in DispatchQueue.main.async { NSWorkspace.shared.open(url) } }
    private let lock = NSLock()
    private var door: Door?

    static func random() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).web }
    static func challenge(_ verifier: String) -> String { Data(SHA256.hash(data: Data(verifier.utf8))).web }

    /// Ends a sign-in nobody finished.
    func cancel() { lock.withLock { door }?.close() }

    /// Opens the page and waits for the browser to come back with a code.
    private func visit(_ page: String, path: String, host: String, _ query: (_ back: String) -> [String: String]) async throws -> (answer: [String: String], back: String) {
        cancel()
        let state = Self.random(), door = Door(path: path, state: state)
        lock.withLock { self.door = door }
        defer { door.close() }
        let back = "http://\(host):\(try await door.open())\(path)"
        var address = URLComponents(string: page)!
        address.queryItems = query(back).merging(["state": state]) { old, _ in old }.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A plus sign would arrive as a space.
        address.percentEncodedQuery = address.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        openPage(address.url!)
        let answer = try await door.answer()
        if let error = answer["error"] { throw BrainError.failed(error == "access_denied" ? "You didn't allow it, so nothing was connected." : "The sign-in didn't work: \(error.prefix(80))") }
        guard answer["code"]?.isEmpty == false else { throw BrainError.failed("The sign-in page sent no code. Try again.") }
        return (answer, back)
    }

    /// A key of the person's own OpenRouter account.
    func openRouter() async throws -> String {
        let verifier = Self.random()
        let (answer, _) = try await visit(places.openrouter, path: "/callback", host: "localhost") { back in
            ["callback_url": back, "code_challenge": Self.challenge(verifier), "code_challenge_method": "S256", "key_label": WakeWord.name]
        }
        let body = try JSONSerialization.data(withJSONObject: ["code": answer["code"]!, "code_verifier": verifier, "code_challenge_method": "S256"])
        let (status, fields) = try await Self.post(places.exchange, "application/json", body)
        guard status == 200, let key = fields["key"] as? String, !key.isEmpty else { throw BrainError.failed("OpenRouter didn't hand over a key. Try again.") }
        return key
    }

    /// `last` is what is kept of an earlier sign-in, so the same account isn't registered twice.
    func chatGPT(last: PlanPass?) async throws -> PlanPass {
        let verifier = Self.random(), nonce = Self.random(), known = last?.client
        let (answer, back) = try await visit(places.chatgpt, path: "/auth/callback", host: "127.0.0.1") { back in
            var query = ["client_id": known ?? "dynamic_agent_client", "ext_agent_host_id": Self.thisMac, "response_type": "code", "redirect_uri": back, "scope": Self.scopes,
                         "resource": Self.resource, "nonce": nonce, "code_challenge": Self.challenge(verifier), "code_challenge_method": "S256"]
            if let last { query["id_token_hint"] = last.identity } else { query["agent_name_hint"] = "Jarvis AI" }
            return query
        }
        guard let client = answer["client_id"] ?? known, known == nil || client == known, client != "dynamic_agent_client" else { throw BrainError.failed("ChatGPT's sign-in came back for something else. Try again.") }
        let (status, fields) = try await Self.form(places.token, ["grant_type": "authorization_code", "client_id": client, "code": answer["code"]!, "code_verifier": verifier, "redirect_uri": back, "resource": Self.resource])
        guard status == 200, let identity = fields["id_token"] as? String, let access = fields["access_token"] as? String, let refresh = fields["refresh_token"] as? String else {
            throw BrainError.failed("ChatGPT didn't finish the sign-in. Try again.")
        }
        // The token came straight from OpenAI over an encrypted line, which stands in for checking its signature.
        let claims = Self.claims(identity), audience = claims["aud"] as? [String] ?? (claims["aud"] as? String).map { [$0] } ?? []
        guard claims["iss"] as? String == places.issuer, audience.contains(client), claims["nonce"] as? String == nonce, let person = claims["sub"] as? String,
              (claims["exp"] as? Double ?? 0) > Date().timeIntervalSince1970, last == nil || last?.person == person else { throw BrainError.failed("ChatGPT's sign-in couldn't be verified. Try again.") }
        guard (fields["scope"] as? String ?? answer["scope"] ?? "").split(separator: " ").contains("chatgpt.tokens.use.direct") else {
            throw BrainError.failed("You're signed in, but without permission to use your ChatGPT plan. Try again and allow it, or use an API key.")
        }
        return PlanPass(client: client, person: person, identity: identity, access: access, refresh: refresh, until: Date().addingTimeInterval(fields["expires_in"] as? Double ?? 3600))
    }

    /// Tells OpenAI that this Mac is done with the account.
    func leave(_ pass: PlanPass) async { _ = try? await Self.form(places.revoke, ["token": pass.refresh, "token_type_hint": "refresh_token", "client_id": pass.client]) }

    /// A number for this installation, as OpenAI asks for. It says nothing about the person.
    private static var thisMac: String {
        if let saved = UserDefaults.standard.string(forKey: "installation") { return saved }
        let new = "urn:uuid:" + UUID().uuidString.lowercased()
        UserDefaults.standard.set(new, forKey: "installation")
        return new
    }

    private static func claims(_ token: String) -> [String: Any] {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return [:] }
        var middle = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while middle.count % 4 != 0 { middle += "=" }
        return Data(base64Encoded: middle).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    static func form(_ address: String, _ fields: [String: String]) async throws -> (Int, [String: Any]) {
        let safe = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128))).union(CharacterSet(charactersIn: "-._~"))
        let body = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }.joined(separator: "&")
        return try await post(address, "application/x-www-form-urlencoded", Data(body.utf8))
    }

    private static func post(_ address: String, _ kind: String, _ body: Data) async throws -> (Int, [String: Any]) {
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(kind, forHTTPHeaderField: "Content-Type")
        do {
            let (data, response) = try await CloudBrain.session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
        } catch { throw BrainError.failed("The sign-in service couldn't be reached. Check the internet connection.") }
    }
}

private extension Data {
    /// Base64 as web addresses want it.
    var web: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

/// What ChatGPT gives after a sign-in. Kept in the Keychain as one piece.
struct PlanPass: Codable, Equatable {
    var client: String
    var person: String
    var identity: String
    var access: String
    var refresh: String
    var until: Date

    init(client: String, person: String, identity: String, access: String, refresh: String, until: Date) {
        (self.client, self.person, self.identity, self.access, self.refresh, self.until) = (client, person, identity, access, refresh, until)
    }
    init?(_ kept: String?) {
        guard let kept, let pass = try? JSONDecoder().decode(PlanPass.self, from: Data(kept.utf8)) else { return nil }
        self = pass
    }
    var text: String { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
}

/// Keeps a ChatGPT sign-in fresh. One at a time, because every renewal makes the one before useless.
actor Plan {
    private let keys: KeyStore
    private let places: SignIn.Places
    private var renewing: Task<String, Error>?

    init(_ keys: KeyStore, _ places: SignIn.Places) { self.keys = keys; self.places = places }

    func access() async throws -> String {
        if let renewing { return try await renewing.value }
        guard let pass = PlanPass(keys.key(.chatgpt)) else { throw Self.signedOut }
        if pass.until.timeIntervalSinceNow > 120 { return pass.access }
        let task = Task { try await renew(pass) }
        renewing = task
        defer { renewing = nil }
        return try await task.value
    }

    static let signedOut = BrainError.badKey("ChatGPT needs you to sign in again.")

    private func renew(_ old: PlanPass) async throws -> String {
        let (status, fields) = try await SignIn.form(places.token, ["grant_type": "refresh_token", "client_id": old.client, "refresh_token": old.refresh, "resource": SignIn.resource])
        guard status == 200, let access = fields["access_token"] as? String else {
            // A passing problem on their side is no reason to sign out.
            if status >= 500 || status == 429 || status == 0 { throw BrainError.failed("ChatGPT has a problem right now. Try again in a moment.") }
            throw Self.signedOut
        }
        // Signed out meanwhile: what comes late must not sign in again.
        guard PlanPass(keys.key(.chatgpt)) == old else { throw BrainError.stopped }
        var new = old
        new.access = access
        new.refresh = fields["refresh_token"] as? String ?? old.refresh
        new.identity = fields["id_token"] as? String ?? old.identity
        new.until = Date().addingTimeInterval(fields["expires_in"] as? Double ?? 3600)
        _ = keys.save(new.text, .chatgpt)
        return access
    }
}

/// Waits on this Mac for the browser to come back from a sign-in page. Nothing outside the Mac can reach it.
private final class Door: @unchecked Sendable {
    private let path: String, state: String
    private let queue = DispatchQueue(label: "sign-in")
    private var listener: NWListener?
    private var opening: CheckedContinuation<UInt16, Error>?
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    init(path: String, state: String) { self.path = path; self.state = state }

    func open() async throws -> UInt16 {
        let setup = NWParameters.tcp
        setup.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: setup)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.welcome($0) }
        return try await withCheckedThrowingContinuation { ready in
            opening = ready
            listener.stateUpdateHandler = { [weak self, weak listener] now in
                guard let self else { return }
                switch now {
                case .ready: opening?.resume(returning: listener?.port?.rawValue ?? 0); opening = nil
                case .failed, .cancelled: opening?.resume(throwing: BrainError.failed("The sign-in couldn't start. Try again.")); opening = nil
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func answer() async throws -> [String: String] {
        queue.asyncAfter(deadline: .now() + 600) { [weak self] in self?.end(.failure(BrainError.failed("The sign-in took too long. Try again."))) }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { if let result = self.result { continuation.resume(with: result) } else { self.waiting = continuation } }
        }
    }

    func close() { queue.async { self.end(.failure(BrainError.stopped)) } }

    /// On the queue. Only the first end counts.
    private func end(_ result: Result<[String: String], Error>) {
        guard self.result == nil else { return }
        self.result = result
        waiting?.resume(with: result)
        waiting = nil
        // The browser still gets its last page.
        queue.asyncAfter(deadline: .now() + 1) { [listener] in listener?.cancel() }
    }

    private func welcome(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, ended, error in
            guard let self else { return connection.cancel() }
            let all = before + (data ?? Data())
            guard all.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if ended || error != nil || all.count > 32768 { connection.cancel() } else { read(connection, all) }
                return
            }
            let words = String(decoding: all.prefix(while: { $0 != 13 }), as: UTF8.self).split(separator: " ")
            let address = words.count > 1 && words[0] == "GET" ? URLComponents(string: String(words[1])) : nil
            var fields: [String: String] = [:]
            for item in address?.queryItems ?? [] { fields[item.name] = item.value }
            // Another page can't slip in a code of its own, because it doesn't know the state. OpenRouter leaves it out when someone declines.
            let ours = address?.path == path && (fields["state"] == state || fields["state"] == nil && fields["error"] != nil && fields["code"] == nil)
            let page = ours ? "<h1>\(fields["error"] == nil ? "Connected" : "Not connected")</h1><p>You can close this page.</p>" : "<h1>Nothing here</h1>"
            let html = "<!doctype html><meta charset=utf-8><title>Jarvis</title><style>body{font:16px -apple-system;margin:20vh auto;max-width:24em;text-align:center;color-scheme:light dark}</style>\(page)"
            let reply = "HTTP/1.1 \(ours ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n\(html)"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            if ours { end(.success(fields)) }
        }
    }
}
