import XCTest
@testable import SuperGrokZedApp

final class KeychainStoreTests: XCTestCase {
    override func setUp() {
        super.setUp()
        try? KeychainStore.deleteAPIKey()
    }

    override func tearDown() {
        try? KeychainStore.deleteAPIKey()
        super.tearDown()
    }

    func testSaveLoadDelete() throws {
        XCTAssertNil(try KeychainStore.loadAPIKey())
        try KeychainStore.saveAPIKey("test-key-123")
        XCTAssertEqual(try KeychainStore.loadAPIKey(), "test-key-123")
        try KeychainStore.deleteAPIKey()
        XCTAssertNil(try KeychainStore.loadAPIKey())
    }

    func testOverwrite() throws {
        try KeychainStore.saveAPIKey("a")
        try KeychainStore.saveAPIKey("b")
        XCTAssertEqual(try KeychainStore.loadAPIKey(), "b")
    }

    func testOAuthTokensIsolatedFromAPIKey() throws {
        try KeychainStore.saveAPIKey("api-key")
        let tokens = OAuthTokens(accessToken: "at", refreshToken: "rt", expiresAt: 99)
        try KeychainStore.saveOAuthTokens(tokens)
        XCTAssertEqual(try KeychainStore.loadAPIKey(), "api-key")
        let loaded = try KeychainStore.loadOAuthTokens()
        XCTAssertEqual(loaded?.accessToken, "at")
        XCTAssertEqual(loaded?.refreshToken, "rt")
        try KeychainStore.deleteOAuthTokens()
        XCTAssertNil(try KeychainStore.loadOAuthTokens())
        XCTAssertEqual(try KeychainStore.loadAPIKey(), "api-key")
    }
}
