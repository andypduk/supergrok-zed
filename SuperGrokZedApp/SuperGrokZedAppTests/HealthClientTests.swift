import XCTest
@testable import SuperGrokZedApp

// MARK: - URLProtocol stub

final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (statusCode, data) = try handler(request)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Tests

final class HealthClientTests: XCTestCase {
    private var session: URLSession!

    override func setUp() {
        super.setUp()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 2
        session = URLSession(configuration: config)
        MockURLProtocol.handler = nil
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        session = nil
        super.tearDown()
    }

    func testCheckReturnsTrueOn200() async {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/healthz")
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, Data(#"{"status":"ok"}"#.utf8))
        }
        let client = HealthClient(session: session)
        let url = URL(string: "http://127.0.0.1:8787/healthz")!
        let ok = await client.check(url: url)
        XCTAssertTrue(ok)
    }

    func testCheckReturnsFalseOn500() async {
        MockURLProtocol.handler = { _ in
            (500, Data(#"{"error":"fail"}"#.utf8))
        }
        let client = HealthClient(session: session)
        let url = URL(string: "http://127.0.0.1:8787/healthz")!
        let ok = await client.check(url: url)
        XCTAssertFalse(ok)
    }

    func testCheckReturnsFalseOnNetworkError() async {
        MockURLProtocol.handler = { _ in
            throw URLError(.cannotConnectToHost)
        }
        let client = HealthClient(session: session)
        let url = URL(string: "http://127.0.0.1:8787/healthz")!
        let ok = await client.check(url: url)
        XCTAssertFalse(ok)
    }

    @MainActor
    func testRefreshHealthSetsConnected() async {
        MockURLProtocol.handler = { _ in
            (200, Data("{}".utf8))
        }
        let store = ServiceStore(health: HealthClient(session: session))
        XCTAssertEqual(store.status, .stopped)
        await store.refreshHealth()
        XCTAssertEqual(store.status, .connected)
        XCTAssertNil(store.lastError)
    }

    @MainActor
    func testRefreshHealthConnectedToStoppedAfterThreshold() async {
        MockURLProtocol.handler = { _ in
            (200, Data("{}".utf8))
        }
        let store = ServiceStore(health: HealthClient(session: session))
        await store.refreshHealth(allowRecover: false)
        XCTAssertEqual(store.status, .connected)

        MockURLProtocol.handler = { _ in
            (500, Data("{}".utf8))
        }
        // First failure is tolerated (sleep/wake blip).
        await store.refreshHealth(allowRecover: false)
        XCTAssertEqual(store.status, .connected)

        // Second consecutive failure marks stopped when not auto-recovering.
        await store.refreshHealth(allowRecover: false)
        XCTAssertEqual(store.status, .stopped)
    }

    @MainActor
    func testRefreshHealthSingleFailureDoesNotFlipConnected() async {
        MockURLProtocol.handler = { _ in
            (200, Data("{}".utf8))
        }
        let store = ServiceStore(health: HealthClient(session: session))
        await store.refreshHealth(allowRecover: false)
        XCTAssertEqual(store.status, .connected)

        MockURLProtocol.handler = { _ in
            throw URLError(.timedOut)
        }
        await store.refreshHealth(allowRecover: false)
        XCTAssertEqual(store.status, .connected)
    }

    @MainActor
    func testRefreshHealthSkipsWhileStarting() async {
        MockURLProtocol.handler = { _ in
            (200, Data("{}".utf8))
        }
        let store = ServiceStore(health: HealthClient(session: session))
        store.status = .starting
        await store.refreshHealth()
        XCTAssertEqual(store.status, .starting)
    }
}
