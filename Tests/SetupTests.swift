import Foundation
import XCTest

/// Assistant de configuration : parsing des sorties du CLI, process, faux CLI de bout en bout, déplacement de l'app.
final class SetupParsingTests: XCTestCase {
    func testCLIErrorsThatNeedLoginAreMapped() {
        XCTAssertEqual(OptimizerError.fromCLI("Not logged in · Please run /login"), .notLoggedIn)
        XCTAssertEqual(OptimizerError.fromCLI("Invalid API key · Please run /login"), .notLoggedIn)
        XCTAssertEqual(OptimizerError.fromCLI("OAuth token has expired. Please obtain a new token or refresh your existing token."), .notLoggedIn)
        XCTAssertEqual(OptimizerError.fromCLI("Overloaded"), .cli("Overloaded"))
        XCTAssertTrue(OptimizerError.notLoggedIn.needsSetup)
        XCTAssertTrue(OptimizerError.cliNotFound.needsSetup)
        XCTAssertFalse(OptimizerError.timeout.needsSetup)
    }

    func testAuthStatus() {
        let out = #"{"loggedIn": false, "authMethod": "none", "apiProvider": "firstParty", "loginExpiresAt": null}"#
        XCTAssertEqual(AuthStatus.parse(out), AuthStatus(loggedIn: false, authMethod: "none", subscriptionType: nil))
        let inn = "warning: something\n" + #"{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"max","email":"x"}"#
        XCTAssertEqual(AuthStatus.parse(inn)?.loggedIn, true)
        XCTAssertEqual(AuthStatus.parse(inn)?.plan, "Max")
        XCTAssertEqual(AuthStatus(loggedIn: true, authMethod: "console", subscriptionType: nil).plan, "API")
        XCTAssertNil(AuthStatus(loggedIn: true, authMethod: "claude.ai", subscriptionType: "").plan)
        XCTAssertNil(AuthStatus.parse("error: unknown command 'auth'"))
        XCTAssertNil(AuthStatus.parse(#"{"other": 1}"#))
    }

    func testLoginManualURL() {
        let out = """
        Opening browser to sign in…
        If the browser didn't open, visit: https://claude.com/cai/oauth/authorize?code=true&client_id=abc&state=xyz
        Paste code here if prompted >
        """
        XCTAssertEqual(LoginOutput.manualURL(in: out)?.host(), "claude.com")
        XCTAssertEqual(LoginOutput.manualURL(in: out)?.query()?.hasSuffix("state=xyz"), true)
        XCTAssertNil(LoginOutput.manualURL(in: "Opening browser to sign in…\nIf the browser didn't open, visit:"))
        XCTAssertNil(LoginOutput.manualURL(in: "visit: http://insecure.example"))
    }

    func testVersion() {
        XCTAssertEqual(ClaudeVersion.parse("2.1.341 (Claude Code)\n"), "2.1.341")
        XCTAssertEqual(ClaudeVersion.parse("claude 1.0"), "1.0")
        XCTAssertNil(ClaudeVersion.parse("Claude Code"))
    }

    func testShellProbeIgnoresChattyRcAndAliases() {
        let m = ClaudeCLI.shellMarker
        XCTAssertEqual(ClaudeCLI.parseShellProbe("Bienvenue !\n\n\(m)\n/opt/x/claude\n/opt/x:/usr/bin\n").claude, "/opt/x/claude")
        XCTAssertEqual(ClaudeCLI.parseShellProbe("\n\(m)\n/opt/x/claude\n/opt/x:/usr/bin\n").path, "/opt/x:/usr/bin")
        XCTAssertNil(ClaudeCLI.parseShellProbe("\n\(m)\nclaude: aliased to foo\n/usr/bin\n").claude)
        XCTAssertNil(ClaudeCLI.parseShellProbe("\n\(m)\n\n/usr/bin\n").claude)
        XCTAssertNil(ClaudeCLI.parseShellProbe("zsh: rien").path)
    }

    func testPathPrependingDeduplicates() {
        XCTAssertEqual(ClaudeCLI.path(prepending: "/a", to: "/b:/a:/c"), "/a:/b:/c")
        XCTAssertEqual(ClaudeCLI.path(prepending: "/a", to: ""), "/a")
    }

    func testNativeInstallIsProbedFirst() {
        let home = URL(filePath: "/Users/x")
        XCTAssertEqual(ClaudeCLI.candidates(home: home).first?.path, "/Users/x/.local/bin/claude")
    }

    func testAppLocation() throws {
        XCTAssertEqual(AppLocation.check(URL(filePath: "/private/var/folders/x/AppTranslocation/ABC/d/Brief.app")), .needsMove)
        XCTAssertEqual(AppLocation.check(FileManager.default.temporaryDirectory), .ok)
    }

    func testImportWithoutClaudeHistoryIsEmpty() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: "brief-none-\(UUID().uuidString)")
        XCTAssertEqual(try TranscriptImporter.scan(root: missing), [])
    }
}

final class SetupProcessTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "brief-setup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home.appending(path: ".local/bin"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    /// Faux `claude` dans `~/.local/bin`, là où l'installeur natif le pose.
    private func fakeCLI(_ body: String) throws {
        let url = home.appending(path: ".local/bin/claude")
        try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Le faux CLI, et jamais le vrai : un test ne doit pas lancer `claude auth login` sur la machine.
    private func resolveFake() async throws -> ClaudeCLI {
        let cli = try await ClaudeCLI.resolve(home: home)
        guard cli.executable.path == home.appending(path: ".local/bin/claude").path else {
            throw XCTSkip("résolu vers \(cli.executable.path), pas vers le faux CLI : test interrompu avant tout lancement")
        }
        return cli
    }

    private var systemCLIExists: Bool {
        ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"].contains(where: FileManager.default.isExecutableFile)
    }

    func testRunCapturesOutputAndStatus() async throws {
        let ok = try await Shell.run(URL(filePath: "/bin/sh"), ["-c", "echo out; echo err >&2; exit 3"])
        XCTAssertEqual(ok.status, 3)
        XCTAssertEqual(ok.stdout, "out\n")
        XCTAssertEqual(ok.tail(), "err")
    }

    func testRunTimesOut() async throws {
        let start = Date.now
        do {
            _ = try await Shell.run(URL(filePath: "/bin/sleep"), ["5"], timeout: .milliseconds(300))
            XCTFail("aurait dû expirer")
        } catch is Shell.Timeout {
            XCTAssertLessThan(Date.now.timeIntervalSince(start), 2)
        }
    }

    func testResolveFindsNativeInstallOutsideLoginPath() async throws {
        try XCTSkipIf(systemCLIExists, "un claude système passerait avant le faux")
        try fakeCLI("echo '9.9.9 (Claude Code)'")
        let cli = try await ClaudeCLI.resolve(home: home)
        XCTAssertEqual(cli.executable.path, home.appending(path: ".local/bin/claude").path)
        XCTAssertTrue(cli.environment["PATH"]?.hasPrefix(home.appending(path: ".local/bin").path) == true)
        let version = await cli.version()
        XCTAssertEqual(version, "9.9.9")
    }

    func testResolveWithoutCLIThrows() async throws {
        try XCTSkipIf(systemCLIExists, "un claude système serait trouvé")
        do {
            _ = try await ClaudeCLI.resolve(home: home)
            XCTFail("aucun CLI ne devait être trouvé")
        } catch let error as OptimizerError {
            XCTAssertEqual(error, .cliNotFound)
        }
    }

    func testAuthStatusLoggedOutAndTooOld() async throws {
        try XCTSkipIf(systemCLIExists, "un claude système passerait avant le faux")
        try fakeCLI(#"echo '{"loggedIn":false,"authMethod":"none"}'; exit 1"#)
        let status = try await resolveFake().authStatus()
        XCTAssertFalse(status.loggedIn)

        try fakeCLI("echo \"error: unknown command 'auth'\" >&2; exit 1")
        do {
            _ = try await resolveFake().authStatus()
            XCTFail("un CLI sans `auth status` est trop ancien")
        } catch let error as SetupError {
            guard case .cliTooOld = error else { return XCTFail("\(error)") }
        }
    }

    /// Le parcours de secours : URL imprimée, code recollé sur stdin, sortie 0.
    func testLoginSessionManualCode() async throws {
        try XCTSkipIf(systemCLIExists, "un claude système passerait avant le faux")
        try fakeCLI("""
        [ "$1 $2" = "auth login" ] || exit 9
        echo "Opening browser to sign in…"
        echo "If the browser didn't open, visit: https://example.com/oauth?state=1"
        printf "Paste code here if prompted > "
        read code
        [ "$code" = "abc-123" ] && echo "Login successful." && exit 0
        echo "Invalid code"; exit 1
        """)
        let cli = try await resolveFake()
        let session = LoginSession()
        let seen = expectation(description: "URL de secours")
        try await session.run(cli, console: false) { url in
            XCTAssertEqual(url.host(), "example.com")
            session.submit(code: " abc-123 \n")
            seen.fulfill()
        }
        await fulfillment(of: [seen], timeout: 1)

        let wrong = LoginSession()
        do {
            try await wrong.run(cli, console: false) { _ in wrong.submit(code: "nope") }
            XCTFail("un code faux doit échouer")
        } catch let error as SetupError {
            XCTAssertEqual(error, .loginFailed("Paste code here if prompted > Invalid code"))
        }
    }

    func testMoveCopiesThenReplaces() async throws {
        let source = home.appending(path: "src/Fake.app/Contents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try "v1".write(to: source.appending(path: "v"), atomically: true, encoding: .utf8)
        let apps = home.appending(path: "Applications", directoryHint: .isDirectory)

        let moved = try await AppMover.move(home.appending(path: "src/Fake.app"), to: apps)
        XCTAssertEqual(moved.lastPathComponent, "Fake.app")
        XCTAssertEqual(try String(contentsOf: moved.appending(path: "Contents/v"), encoding: .utf8), "v1")

        try "v2".write(to: source.appending(path: "v"), atomically: true, encoding: .utf8)
        _ = try await AppMover.move(home.appending(path: "src/Fake.app"), to: apps)
        XCTAssertEqual(try String(contentsOf: moved.appending(path: "Contents/v"), encoding: .utf8), "v2")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: apps.path), ["Fake.app"])
    }
}
