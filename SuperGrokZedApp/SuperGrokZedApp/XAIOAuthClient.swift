import AppKit
import CryptoKit
import Foundation
import Network

/// Browser OAuth 2.0 PKCE against xAI (`auth.x.ai`), loopback callback on 127.0.0.1:56121.
/// Uses the public Hermes/Grok CLI client id accepted by xAI for SuperGrok / X Premium.
enum XAIOAuthClient {
    static let clientID = "b1a00492-073a-47ea-816f-4c329264a828"
    static let authorizeURL = URL(string: "https://auth.x.ai/oauth2/authorize")!
    static let tokenURL = URL(string: "https://auth.x.ai/oauth2/token")!
    static let redirectURI = "http://127.0.0.1:56121/callback"
    static let scope = "openid profile email offline_access grok-cli:access api:access"
    static let callbackPort: UInt16 = 56121

    enum OAuthError: LocalizedError {
        case cancelled
        case timeout
        case stateMismatch
        case portInUse
        case tokenExchangeFailed(String)
        case missingCode
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .cancelled: return "Sign-in cancelled."
            case .timeout: return "Sign-in timed out. Try again."
            case .stateMismatch: return "OAuth state mismatch. Try signing in again."
            case .portInUse:
                return "Port 56121 is in use. Close the other app using it, then try again."
            case .tokenExchangeFailed(let detail):
                return "Token exchange failed: \(detail)"
            case .missingCode: return "No authorization code received."
            case .invalidResponse: return "Invalid OAuth response from xAI."
            }
        }
    }

    /// Run full PKCE login: local callback server → open browser → exchange code.
    static func signIn(timeout: TimeInterval = 180) async throws -> OAuthTokens {
        let verifier = randomURLSafe(n: 64)
        let challenge = codeChallengeS256(verifier)
        let state = randomURLSafe(n: 32)

        let listener = try makeListener()
        let callbackTask = Task { () -> (code: String, state: String) in
            try await waitForCallback(listener: listener, timeout: timeout)
        }

        var comps = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "plan", value: "generic"),
            URLQueryItem(name: "referrer", value: "supergrok-zed"),
        ]
        guard let authURL = comps.url else {
            callbackTask.cancel()
            listener.cancel()
            throw OAuthError.invalidResponse
        }

        await MainActor.run {
            NSWorkspace.shared.open(authURL)
        }

        let result: (code: String, state: String)
        do {
            result = try await callbackTask.value
        } catch {
            listener.cancel()
            throw error
        }
        listener.cancel()

        guard result.state == state else {
            throw OAuthError.stateMismatch
        }
        guard !result.code.isEmpty else {
            throw OAuthError.missingCode
        }

        return try await exchangeCode(code: result.code, verifier: verifier)
    }

    // MARK: - Token exchange

    private static func exchangeCode(code: String, verifier: String) async throws -> OAuthTokens {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = formEncode([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientID,
            "code_verifier": verifier,
        ])
        request.httpBody = Data(body.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OAuthError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw OAuthError.tokenExchangeFailed(detail.prefix(200).description)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String,
              !access.isEmpty
        else {
            throw OAuthError.invalidResponse
        }
        let refresh = (json["refresh_token"] as? String) ?? ""
        let expiresIn = (json["expires_in"] as? Double)
            ?? (json["expires_in"] as? Int).map(Double.init)
            ?? 3600
        return OAuthTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().timeIntervalSince1970 + expiresIn
        )
    }

    // MARK: - Loopback server

    private static func makeListener() throws -> NWListener {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        do {
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: callbackPort)!)
            return listener
        } catch {
            throw OAuthError.portInUse
        }
    }

    private static func waitForCallback(
        listener: NWListener,
        timeout: TimeInterval
    ) async throws -> (code: String, state: String) {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(String, String), Error>) in
            let box = CallbackBox(continuation: cont)
            listener.newConnectionHandler = { connection in
                connection.start(queue: .global(qos: .userInitiated))
                receiveHTTP(connection: connection) { result in
                    box.complete(result)
                }
            }
            listener.stateUpdateHandler = { state in
                switch state {
                case .failed(let err):
                    box.complete(.failure(err))
                case .waiting:
                    // Port may be unavailable
                    break
                default:
                    break
                }
            }
            listener.start(queue: .global(qos: .userInitiated))

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                box.complete(.failure(OAuthError.timeout))
            }
        }
    }

    private static func receiveHTTP(
        connection: NWConnection,
        completion: @escaping (Result<(String, String), Error>) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
            if let error {
                completion(.failure(error))
                connection.cancel()
                return
            }
            guard let data, let request = String(data: data, encoding: .utf8) else {
                completion(.failure(OAuthError.invalidResponse))
                connection.cancel()
                return
            }

            let htmlOK = """
            HTTP/1.1 200 OK\r
            Content-Type: text/html; charset=utf-8\r
            Connection: close\r
            \r
            <!DOCTYPE html><html><body style="font-family:system-ui;padding:2rem">
            <h1>Signed in</h1>
            <p>You can close this window and return to SuperGrok for Zed.</p>
            </body></html>
            """
            let htmlErr = """
            HTTP/1.1 400 Bad Request\r
            Content-Type: text/html; charset=utf-8\r
            Connection: close\r
            \r
            <!DOCTYPE html><html><body style="font-family:system-ui;padding:2rem">
            <h1>Sign-in failed</h1>
            <p>Close this window and try again in SuperGrok for Zed.</p>
            </body></html>
            """

            if let parsed = parseCallbackRequest(request) {
                let resp = Data(htmlOK.utf8)
                connection.send(content: resp, completion: .contentProcessed { _ in
                    connection.cancel()
                    completion(.success(parsed))
                })
            } else {
                let resp = Data(htmlErr.utf8)
                connection.send(content: resp, completion: .contentProcessed { _ in
                    connection.cancel()
                    completion(.failure(OAuthError.missingCode))
                })
            }
        }
    }

    private static func parseCallbackRequest(_ request: String) -> (code: String, state: String)? {
        // First line: GET /callback?code=...&state=... HTTP/1.1
        let first = request.split(separator: "\r\n", maxSplits: 1).first
            ?? request.split(separator: "\n", maxSplits: 1).first
        guard let first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let path = String(parts[1])
        guard let q = path.firstIndex(of: "?") else { return nil }
        let query = String(path[path.index(after: q)...])
        var code: String?
        var state: String?
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            let key = kv[0].removingPercentEncoding ?? kv[0]
            let val = kv[1].removingPercentEncoding ?? kv[1]
            if key == "code" { code = val }
            if key == "state" { state = val }
        }
        guard let code, let state else { return nil }
        return (code, state)
    }

    // MARK: - PKCE helpers

    private static func randomURLSafe(n: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func codeChallengeS256(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formEncode(_ fields: [String: String]) -> String {
        fields.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}

/// Ensures the OAuth callback continuation is resumed at most once.
private final class CallbackBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(String, String), Error>?
    private var finished = false

    init(continuation: CheckedContinuation<(String, String), Error>) {
        self.continuation = continuation
    }

    func complete(_ result: Result<(String, String), Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, let cont = continuation else { return }
        finished = true
        continuation = nil
        cont.resume(with: result)
    }
}
