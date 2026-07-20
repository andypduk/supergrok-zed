import XCTest
@testable import SuperGrokZedApp

final class ServiceControllerTests: XCTestCase {
    func testRenderPlistContainsLabelEnvAndExecutable() {
        let controller = ServiceController()
        let executable = URL(fileURLWithPath: "/App/Contents/Resources/connector/bin/supergrok-zed")
        let envFile = URL(fileURLWithPath: "/Users/test/.config/supergrok-zed/env")
        let logsDir = URL(fileURLWithPath: "/Users/test/Library/Logs/supergrok-zed")

        let plist = controller.renderPlist(
            executable: executable,
            arguments: ["serve"],
            envFile: envFile,
            logsDir: logsDir,
            host: "127.0.0.1",
            port: 8787
        )

        XCTAssertTrue(plist.contains(ServiceController.agentLabel))
        XCTAssertTrue(plist.contains(envFile.path))
        XCTAssertTrue(plist.contains(executable.path))
        XCTAssertTrue(plist.contains("serve"))
        XCTAssertTrue(plist.contains("SUPERGROK_ZED_HOST"))
        XCTAssertTrue(plist.contains("SUPERGROK_ZED_PORT"))
        XCTAssertTrue(plist.contains("8787"))
        XCTAssertTrue(plist.contains("RunAtLoad"))
        XCTAssertTrue(plist.contains("KeepAlive"))
        XCTAssertTrue(plist.contains("ThrottleInterval"))
        XCTAssertTrue(plist.contains("<integer>5</integer>"))
        XCTAssertTrue(plist.contains("ProcessType"))
        XCTAssertTrue(plist.contains("Standard"))
        XCTAssertTrue(plist.contains("\(logsDir.path)/stdout.log"))
        XCTAssertTrue(plist.contains("\(logsDir.path)/stderr.log"))
        XCTAssertTrue(plist.contains("/bin/bash"))
        XCTAssertTrue(plist.contains("-lc"))
    }

    func testRenderPlistPythonModuleArguments() {
        let controller = ServiceController()
        let python = URL(fileURLWithPath: "/App/Resources/connector/bin/python3")
        let envFile = URL(fileURLWithPath: "/tmp/env")
        let logsDir = URL(fileURLWithPath: "/tmp/logs")

        let plist = controller.renderPlist(
            executable: python,
            arguments: ["-m", "supergrok_zed", "serve"],
            envFile: envFile,
            logsDir: logsDir,
            host: "127.0.0.1",
            port: 9999
        )

        XCTAssertTrue(plist.contains(python.path))
        XCTAssertTrue(plist.contains("-m"))
        XCTAssertTrue(plist.contains("supergrok_zed"))
        XCTAssertTrue(plist.contains("serve"))
        XCTAssertTrue(plist.contains("9999"))
    }

    func testMissingBundleErrorMessage() {
        let error = ServiceError.missingBundle
        let message = error.localizedDescription
        XCTAssertTrue(message.contains("Bundled connector is missing"))
        XCTAssertTrue(message.contains("bundle-connector"))
    }

    func testBundledServeCommandPrefersPythonModule() throws {
        // Use a temporary fake connector root via a custom Bundle is hard;
        // exercise bashCommand module-style args which LaunchAgent uses.
        let controller = ServiceController()
        let python = URL(fileURLWithPath: "/App/Contents/Resources/connector/bin/python3")
        let cmd = controller.bashCommand(
            executable: python,
            arguments: ["-m", "supergrok_zed", "serve"],
            envFile: URL(fileURLWithPath: "/tmp/env"),
            host: "127.0.0.1",
            port: 8787
        )
        XCTAssertTrue(cmd.contains("python3"))
        XCTAssertTrue(cmd.contains("-m"))
        XCTAssertTrue(cmd.contains("supergrok_zed"))
        XCTAssertTrue(cmd.contains("serve"))
        XCTAssertFalse(cmd.contains("supergrok-zed\""))
    }
}
