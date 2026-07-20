import XCTest
@testable import SuperGrokZedApp

final class ConfigStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConfigStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        try super.tearDownWithError()
    }

    func testRoundTrip() throws {
        let store = ConfigStore(configDirectory: tempDir)
        var cfg = ConnectorConfig.default
        cfg.port = 9999
        cfg.aliases["fast"] = "grok-fast"
        try store.save(cfg)
        let loaded = try store.load()
        XCTAssertEqual(loaded.port, 9999)
        XCTAssertEqual(loaded.aliases["fast"], "grok-fast")
    }

    func testWriteEnvPermissions() throws {
        let store = ConfigStore(configDirectory: tempDir)
        try store.writeEnvFile(apiKey: "secret")
        let text = try String(contentsOf: store.envFileURL, encoding: .utf8)
        XCTAssertEqual(text, "XAI_API_KEY='secret'\n")
        let attrs = try FileManager.default.attributesOfItem(atPath: store.envFileURL.path)
        let mode = attrs[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue ?? 0, 0o600)
    }

    func testWriteEnvEscapesSingleQuotes() throws {
        let store = ConfigStore(configDirectory: tempDir)
        try store.writeEnvFile(apiKey: "sec'ret")
        let text = try String(contentsOf: store.envFileURL, encoding: .utf8)
        // bash-safe: 'sec'\''ret'
        XCTAssertEqual(text, "XAI_API_KEY='sec'\\''ret'\n")
    }

    func testLoadMissingReturnsDefault() throws {
        let store = ConfigStore(configDirectory: tempDir)
        let loaded = try store.load()
        XCTAssertEqual(loaded, ConnectorConfig.default)
    }

    func testEnsureDefaultsIfMissing() throws {
        let store = ConfigStore(configDirectory: tempDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.configFileURL.path))
        try store.ensureDefaultsIfMissing()
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.configFileURL.path))
        let loaded = try store.load()
        XCTAssertEqual(loaded, ConnectorConfig.default)

        // Second call must not overwrite customizations
        var custom = ConnectorConfig.default
        custom.port = 1111
        try store.save(custom)
        try store.ensureDefaultsIfMissing()
        XCTAssertEqual(try store.load().port, 1111)
    }

    func testDefaultPaths() {
        let store = ConfigStore()
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(
            store.configDirectory.path,
            home.appendingPathComponent(".config/supergrok-zed").path
        )
        XCTAssertEqual(store.configFileURL.lastPathComponent, "config.toml")
        XCTAssertEqual(store.envFileURL.lastPathComponent, "env")
    }

    func testHealthAndBaseURL() {
        let cfg = ConnectorConfig.default
        XCTAssertEqual(cfg.healthURL.absoluteString, "http://127.0.0.1:8787/healthz")
        XCTAssertEqual(cfg.openAIBaseURLString, "http://127.0.0.1:8787/v1")
    }
}
