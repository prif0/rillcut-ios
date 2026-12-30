import AuthenticationServices
import CryptoKit
import Network
import Security

extension Data {
    var web64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    init?(web64 value: String) {
        let s = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: s + String(repeating: "=", count: (4 - s.count % 4) % 4))
    }
}
struct AuthorizationAttempt {
    let state: String
    let nonce: String
    let verifier: String
    let client: String?
    let host: String
    let redirect: String
    static let base = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let entry = "dynamic_agent_client"
    static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw CutError("Couldn’t start a secure browser session.")
        }
        return Data(bytes).web64
    }
    init(port: UInt16, client: String?, host: String) throws {
        state = try Self.random()
        nonce = try Self.random()
        verifier = try Self.random()
        self.client = client
        self.host = host
        redirect = "http://127.0.0.1:\(port)/auth/callback"
    }
    var url: URL {
        var p = [
            "client_id": client ?? Self.entry, "ext_agent_host_id": host,
            "redirect_uri": redirect, "response_type": "code", "scope": Self.scopes, "resource": Self.resource,
            "nonce": nonce, "state": state, "code_challenge_method": "S256",
            "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).web64,
        ]
        if client == nil { p["agent_name_hint"] = "Rillcut" }
        var u = URLComponents(string: Self.base + "/api/accounts/authorize")!
        u.queryItems = p.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return u.url!
    }
    func accept(path: String) throws -> Grant {
        let result = try CallbackCheck.resolve(path: path, state: state, client: client)
        return Grant(client: result.id, code: result.code, attempt: self)
    }
    struct Grant {
        let client: String
        let code: String
        let attempt: AuthorizationAttempt
        var form: [String: String] {
            [
                "grant_type": "authorization_code", "client_id": client, "code": code,
                "code_verifier": attempt.verifier,
                "redirect_uri": attempt.redirect, "resource": AuthorizationAttempt.resource,
            ]
        }
    }
}

// The browser stays over the foreground scene while a short-lived IPv4 loopback
// listener handles the registered path. No credentials are sent via a URL scheme.
@MainActor final class LoginBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var listener: NWListener?
    private var session: ASWebAuthenticationSession?
    private var reply: CheckedContinuation<AuthorizationAttempt.Grant, Error>?
    private var pending: AuthorizationAttempt?
    private var timer: Task<Void, Never>?
    private var connections = [ObjectIdentifier: NWConnection]()
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
    }
    func signIn(client: String?, host: String) async throws -> AuthorizationAttempt.Grant {
        guard listener == nil else { throw CutError("Sign-in is already open.") }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        listener = server
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                self.reply = c
                server.stateUpdateHandler = { [weak self, weak server] status in
                    Task { @MainActor in
                        guard let self, let server, self.listener === server else { return }
                        switch status {
                        case .ready:
                            guard let port = server.port?.rawValue else {
                                self.fail("Couldn’t reserve a local sign-in port.")
                                return
                            }
                            self.open(port: port, client: client, host: host)
                        case .failed: self.fail("Couldn’t open a private sign-in connection on this iPhone.")
                        default: break
                        }
                    }
                }
                server.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor in self?.accept(connection) }
                }
                server.start(queue: .main)
                self.timer = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 300_000_000_000)
                    if !Task.isCancelled { self?.fail("Sign-in timed out. Please try again.") }
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }
    private func open(port: UInt16, client: String?, host: String) {
        guard pending == nil else { return }
        do {
            let attempt = try AuthorizationAttempt(port: port, client: client, host: host)
            pending = attempt
            let browser = ASWebAuthenticationSession(url: attempt.url, callbackURLScheme: "rillcut-auth") {
                [weak self] _, _ in
                Task { @MainActor in
                    if self?.pending?.state == attempt.state { self?.cancel() }
                }
            }
            browser.presentationContextProvider = self
            browser.prefersEphemeralWebBrowserSession = true
            session = browser
            if !browser.start() { fail("The browser couldn’t open. Try again from the active app.") }
        } catch { finish(.failure(error)) }
    }
    private func accept(_ c: NWConnection) {
        guard let p = pending, connections.count < 8, case .hostPort(let h, _) = c.endpoint,
            case .ipv4(let ip) = h, ip == IPv4Address.loopback
        else {
            c.cancel()
            return
        }
        let id = ObjectIdentifier(c)
        connections[id] = c
        c.start(queue: .main)
        receive(c, buffer: Data(), attempt: p)
        Task { [weak self, weak c] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let c else { return }
            c.cancel()
            self?.connections[id] = nil
        }
    }
    private func receive(_ c: NWConnection, buffer: Data, attempt: AuthorizationAttempt) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, ended, error in
            Task { @MainActor in
                guard let self, self.pending?.state == attempt.state, let data, error == nil else {
                    c.cancel()
                    return
                }
                let next = buffer + data
                guard next.count < 32768, let text = String(data: next, encoding: .utf8) else {
                    c.cancel()
                    return
                }
                if !text.contains("\r\n\r\n") {
                    if ended { c.cancel() } else { self.receive(c, buffer: next, attempt: attempt) }
                    return
                }
                let lines = text.components(separatedBy: "\r\n")
                let parts = lines[0].split(separator: " ")
                guard parts.count == 3, parts[0] == "GET",
                    lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(self.listener?.port?.rawValue ?? 0)" }
                    ),
                    parts[1].hasPrefix("/auth/callback?")
                else {
                    c.cancel()
                    self.connections[ObjectIdentifier(c)] = nil
                    return
                }
                let result = Result { try attempt.accept(path: String(parts[1])) }
                let page =
                    "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\nReturn to Rillcut."
                c.send(
                    content: Data(page.utf8),
                    completion: .contentProcessed { _ in
                        Task { @MainActor in
                            c.cancel()
                            if self.pending?.state == attempt.state { self.finish(result) }
                        }
                    })
            }
        }
    }
    func cancel() { finish(.failure(CancellationError())) }
    private func fail(_ message: String) { finish(.failure(CutError(message))) }
    private func finish(_ result: Result<AuthorizationAttempt.Grant, Error>) {
        let callback = reply
        reply = nil
        pending = nil
        timer?.cancel()
        timer = nil
        session?.cancel()
        session = nil
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections = [:]
        callback?.resume(with: result)
    }
}

enum Identity {
    struct Key: Decodable {
        let kid: String
        let kty: String
        let alg: String?
        let n: String?
        let e: String?
    }
    struct KeyList: Decodable { let keys: [Key] }
    struct Header: Decodable {
        let kid: String
        let alg: String
    }
    struct Claims: Decodable {
        let iss: String, sub: String, nonce: String
        let aud: Audience
        let exp: Double
        let azp: String?
        let email: String?
        let nbf: Double?
        let iat: Double?
    }
    struct Audience: Decodable {
        let values: [String]
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let value = try? c.decode(String.self) { values = [value] } else { values = try c.decode([String].self) }
        }
    }
    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        let n = body.count
        let length: [UInt8] =
            n < 128 ? [UInt8(n)] : (n < 256 ? [129, UInt8(n)] : [130, UInt8(n >> 8), UInt8(n & 255)])
        return Data([tag] + length) + body
    }
    private static func integer(_ bytes: Data) -> Data {
        der(2, (bytes.first ?? 0) >= 128 ? Data([0]) + bytes : bytes)
    }
    static func validate(_ jwt: String, client: String, nonce: String, keys: KeyList) throws -> Claims {
        let invalid = CutError("The OpenAI identity couldn’t be verified. Sign in again.")
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let header = Data(web64: parts[0]), let body = Data(web64: parts[1]),
            let signature = Data(web64: parts[2]),
            let h = try? JSONDecoder().decode(Header.self, from: header), h.alg == "RS256",
            let jwk = keys.keys.first(where: {
                $0.kid == h.kid && $0.kty == "RSA" && ($0.alg == nil || $0.alg == h.alg)
            }),
            let n = Data(web64: jwk.n ?? ""), n.count >= 256, n.count < 2048, let e = Data(web64: jwk.e ?? ""),
            !e.isEmpty, e.count <= 8
        else { throw invalid }
        let keyData = der(48, integer(n) + integer(e))
        let options: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(keyData as CFData, options as CFDictionary, nil),
            SecKeyVerifySignature(
                key, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData,
                signature as CFData, nil),
            let claims = try? JSONDecoder().decode(Claims.self, from: body)
        else { throw invalid }
        let now = Date().timeIntervalSince1970
        guard claims.iss == AuthorizationAttempt.base, claims.aud.values.contains(client),
            claims.azp == client || (claims.aud.values.count == 1 && claims.azp == nil),
            !claims.sub.isEmpty, claims.nonce == nonce, claims.exp > now,
            (claims.nbf ?? 0) <= now + 60, (claims.iat ?? 0) <= now + 60
        else { throw invalid }
        return claims
    }
}
