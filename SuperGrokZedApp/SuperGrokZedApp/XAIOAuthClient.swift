import AppKit
import CryptoKit
import Darwin
import Foundation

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
        case listenerFailed(String)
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
            case .listenerFailed(let detail):
                return "Could not start sign-in listener: \(detail)"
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

        let server = try LoopbackCallbackServer(port: callbackPort)
        // Bind + listen before opening the browser so the redirect cannot race.
        try server.startListening()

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
            server.stop()
            throw OAuthError.invalidResponse
        }

        _ = await MainActor.run {
            NSWorkspace.shared.open(authURL)
        }

        let result: (code: String, state: String)
        do {
            result = try await server.acceptOAuthCallback(timeout: timeout)
        } catch {
            server.stop()
            throw error
        }
        server.stop()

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
        let body = [
            "grant_type=authorization_code",
            "code=\(formValue(code))",
            "redirect_uri=\(formValue(redirectURI))",
            "client_id=\(formValue(clientID))",
            "code_verifier=\(formValue(verifier))",
        ].joined(separator: "&")
        request.httpBody = Data(body.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OAuthError.invalidResponse
        }
        guard (200 ..< 300).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw OAuthError.tokenExchangeFailed(String(detail.prefix(200)))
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

    // MARK: - PKCE helpers

    static func randomURLSafe(n: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func codeChallengeS256(_ verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formValue(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func parseCallbackRequest(_ request: String) -> (code: String, state: String)? {
        let first = request.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let path = String(parts[1])
        guard path.contains("/callback"), let q = path.firstIndex(of: "?") else { return nil }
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
        guard let code, !code.isEmpty, let state, !state.isEmpty else { return nil }
        return (code, state)
    }
}

// MARK: - POSIX loopback HTTP (reliable for OAuth redirects)

/// Binds `127.0.0.1:<port>` with BSD sockets and serves one OAuth redirect.
final class LoopbackCallbackServer: @unchecked Sendable {
    private let port: UInt16
    private var serverFD: Int32 = -1
    private let queue = DispatchQueue(label: "com.andypduk.supergrok-zed.oauth-loopback")

    init(port: UInt16) throws {
        self.port = port
    }

    deinit {
        stop()
    }

    func startListening() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw XAIOAuthClient.OAuthError.listenerFailed("socket() failed: \(errno)")
        }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        // SO_REUSEPORT helps if a previous instance is in TIME_WAIT
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindResult != 0 {
            let err = errno
            close(fd)
            if err == EADDRINUSE {
                throw XAIOAuthClient.OAuthError.portInUse
            }
            throw XAIOAuthClient.OAuthError.listenerFailed("bind() failed: \(err)")
        }

        if listen(fd, 16) != 0 {
            let err = errno
            close(fd)
            throw XAIOAuthClient.OAuthError.listenerFailed("listen() failed: \(err)")
        }

        // Non-blocking accept loop via select/timeout in acceptOAuthCallback
        serverFD = fd
    }

    func stop() {
        if serverFD >= 0 {
            close(serverFD)
            serverFD = -1
        }
    }

    func acceptOAuthCallback(timeout: TimeInterval) async throws -> (code: String, state: String) {
        let fd = serverFD
        guard fd >= 0 else {
            throw XAIOAuthClient.OAuthError.listenerFailed("Server not listening")
        }

        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                let deadline = Date().addingTimeInterval(timeout)
                do {
                    let result = try Self.acceptLoop(serverFD: fd, deadline: deadline)
                    cont.resume(returning: result)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private static func acceptLoop(
        serverFD: Int32,
        deadline: Date
    ) throws -> (code: String, state: String) {
        while Date() < deadline {
            var timeout = timeval(tv_sec: 0, tv_usec: 200_000) // 200ms
            var readSet = fd_set()
            fdZero(&readSet)
            fdSet(serverFD, set: &readSet)
            let nfds = serverFD + 1
            let sel = withUnsafeMutablePointer(to: &readSet) { readPtr in
                select(nfds, readPtr, nil, nil, &timeout)
            }
            if sel < 0 {
                if errno == EINTR { continue }
                throw XAIOAuthClient.OAuthError.listenerFailed("select() failed: \(errno)")
            }
            if sel == 0 {
                continue // timeout slice
            }

            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(serverFD, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                continue
            }

            defer { close(clientFD) }

            // Read request (with short per-connection deadline)
            var buffer = Data()
            let connDeadline = Date().addingTimeInterval(5)
            while Date() < connDeadline {
                var chunk = [UInt8](repeating: 0, count: 4096)
                let n = recv(clientFD, &chunk, chunk.count, 0)
                if n > 0 {
                    buffer.append(contentsOf: chunk.prefix(n))
                    if let s = String(data: buffer, encoding: .utf8),
                       s.contains("\r\n\r\n") || s.contains("\n\n")
                    {
                        break
                    }
                    if buffer.count > 64 * 1024 { break }
                } else if n == 0 {
                    break
                } else {
                    if errno == EINTR { continue }
                    break
                }
            }

            guard let request = String(data: buffer, encoding: .utf8) else {
                sendHTTP(clientFD: clientFD, status: 400, body: "Bad request")
                continue
            }

            if let parsed = XAIOAuthClient.parseCallbackRequest(request) {
                let body = """
                <!DOCTYPE html>
                <html><head><meta charset="utf-8"><title>Signed in</title></head>
                <body style="font-family:-apple-system,system-ui,sans-serif;padding:2rem;max-width:32rem">
                <h1>Signed in</h1>
                <p>You can close this window and return to <strong>SuperGrok for Zed</strong>.</p>
                </body></html>
                """
                sendHTTP(clientFD: clientFD, status: 200, body: body)
                // Small delay so the browser finishes reading before we close the listener.
                Thread.sleep(forTimeInterval: 0.05)
                return parsed
            }

            // Not the OAuth callback (favicon, etc.) — keep accepting.
            sendHTTP(clientFD: clientFD, status: 404, body: "Not found")
        }

        throw XAIOAuthClient.OAuthError.timeout
    }

    private static func sendHTTP(clientFD: Int32, status: Int, body: String) {
        let reason = status == 200 ? "OK" : (status == 404 ? "Not Found" : "Error")
        let bodyData = Data(body.utf8)
        let header = """
        HTTP/1.1 \(status) \(reason)\r
        Content-Type: text/html; charset=utf-8\r
        Content-Length: \(bodyData.count)\r
        Connection: close\r
        Cache-Control: no-store\r
        \r

        """
        var payload = Data(header.utf8)
        payload.append(bodyData)
        payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            let total = payload.count
            while sent < total {
                let n = send(clientFD, base.advanced(by: sent), total - sent, 0)
                if n <= 0 { break }
                sent += n
            }
        }
    }
}

// MARK: - fd_set helpers (Darwin)

private func fdZero(_ set: inout fd_set) {
    withUnsafeMutableBytes(of: &set) { buffer in
        buffer.initializeMemory(as: UInt8.self, repeating: 0)
    }
}

private func fdSet(_ fd: Int32, set: inout fd_set) {
    let intOffset = Int(fd) / 32
    let bitOffset = Int(fd) % 32
    withUnsafeMutableBytes(of: &set.fds_bits) { buffer in
        let ints = buffer.bindMemory(to: Int32.self)
        guard intOffset < ints.count else { return }
        ints[intOffset] |= (1 << bitOffset)
    }
}
