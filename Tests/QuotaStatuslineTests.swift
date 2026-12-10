import XCTest

final class QuotaStatuslineTests: XCTestCase {
    private var paths: QuotaStatusline.Paths!

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "quota-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        paths = QuotaStatusline.Paths(config: dir)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: paths.config)
    }

    private func writeSettings(_ object: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: object).write(to: paths.settings)
    }

    private func readSettings() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: paths.settings)) as? [String: Any])
    }

    /// Lance la statusline branchée comme Claude Code : via le shell, JSON sur stdin.
    private func runStatusLine(_ input: String) throws -> String {
        let command = try XCTUnwrap((readSettings()["statusLine"] as? [String: Any])?["command"] as? String)
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: out, as: UTF8.self)
    }

    private let sample = #"{"model":{"id":"claude-opus"},"rate_limits":{"five_hour":{"used_percentage":42.5,"resets_at":1765400000},"seven_day":{"used_percentage":12,"resets_at":"1765900000"}}}"#

    func testInstallOnFreshConfigWritesQuota() throws {
        XCTAssertEqual(try QuotaStatusline.feed(paths), .absent)
        try QuotaStatusline.install(paths)
        XCTAssertEqual(try QuotaStatusline.feed(paths), .ours)
        XCTAssertEqual(try runStatusLine(sample), "")
        let quota = try XCTUnwrap(UsageScanner.readQuota(paths.quota))
        XCTAssertEqual(quota.fiveHour?.usedPercentage, 42.5)
        XCTAssertEqual(quota.fiveHour?.resetsAt, Date(timeIntervalSince1970: 1_765_400_000))
        XCTAssertEqual(quota.sevenDay?.usedPercentage, 12)
        XCTAssertEqual(quota.sevenDay?.resetsAt, Date(timeIntervalSince1970: 1_765_900_000))
        XCTAssertLessThan(abs(quota.capturedAt.timeIntervalSinceNow), 10)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.backup.path), "pas de settings.json d'origine, pas de sauvegarde")
    }

    func testPreviousStatusLineIsRelayedThenRestored() throws {
        let previous: [String: Any] = ["type": "command", "command": "cat > /dev/null; printf 'MA LIGNE'", "padding": 2]
        try writeSettings(["model": "opus", "statusLine": previous, "env": ["A": "1"]])
        try QuotaStatusline.install(paths)
        let installed = try readSettings()
        XCTAssertEqual(installed["model"] as? String, "opus")
        XCTAssertEqual((installed["env"] as? [String: String])?["A"], "1")
        XCTAssertEqual((installed["statusLine"] as? [String: Any])?["padding"] as? Int, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.backup.path))

        XCTAssertEqual(try runStatusLine(sample), "MA LIGNE")
        XCTAssertNotNil(UsageScanner.readQuota(paths.quota))

        try QuotaStatusline.remove(paths)
        let restored = try readSettings()
        XCTAssertEqual(restored["statusLine"] as? NSDictionary, previous as NSDictionary)
        XCTAssertEqual(restored["model"] as? String, "opus")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.script.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.saved.path))
        XCTAssertEqual(try QuotaStatusline.feed(paths), .absent)
    }

    func testRemoveWithoutPreviousDropsTheKey() throws {
        try writeSettings(["model": "opus"])
        try QuotaStatusline.install(paths)
        try QuotaStatusline.remove(paths)
        XCTAssertNil(try readSettings()["statusLine"])
    }

    func testNullWindowAndNoRateLimits() throws {
        try QuotaStatusline.install(paths)
        _ = try runStatusLine(#"{"rate_limits":{"five_hour":{"used_percentage":7,"resets_at":null},"seven_day":null}}"#)
        let quota = try XCTUnwrap(UsageScanner.readQuota(paths.quota))
        XCTAssertEqual(quota.fiveHour?.usedPercentage, 7)
        XCTAssertNil(quota.fiveHour?.resetsAt)
        XCTAssertNil(quota.sevenDay)

        try FileManager.default.removeItem(at: paths.quota)
        _ = try runStatusLine(#"{"model":{"id":"x"}}"#)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.quota.path), "hors abonnement : rien n'est écrit")
    }

    func testExistingStatusLineThatWritesQuotaIsDetected() throws {
        let script = paths.config.appending(path: "mine.sh")
        try "#!/bin/sh\njq . > ~/.claude/state/rate-limits.json\n".write(to: script, atomically: true, encoding: .utf8)
        try writeSettings(["statusLine": ["type": "command", "command": "\(script.path) --flag"]])
        XCTAssertEqual(try QuotaStatusline.feed(paths), .existing)
        XCTAssertTrue(QuotaStatusline.mentionsQuotaFile("bash -c 'x > ~/.claude/state/rate-limits.json'"))
        XCTAssertFalse(QuotaStatusline.mentionsQuotaFile("~/nope.sh", home: paths.config))
    }

    func testUnreadableSettingsAreLeftAlone() throws {
        try Data("{ // commentaire\n}".utf8).write(to: paths.settings)
        XCTAssertThrowsError(try QuotaStatusline.install(paths)) { error in
            guard case .unreadableSettings = error as? QuotaStatusline.Failure else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try String(contentsOf: paths.settings, encoding: .utf8), "{ // commentaire\n}")
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.script.path))
    }

    func testRemoveRefusesAStatusLineThatIsNotOurs() throws {
        try writeSettings(["statusLine": ["type": "command", "command": "echo hi"]])
        XCTAssertThrowsError(try QuotaStatusline.remove(paths)) { XCTAssertEqual($0 as? QuotaStatusline.Failure, .notOurs) }
    }

    func testShellQuoteSurvivesQuotes() {
        XCTAssertEqual(QuotaStatusline.shellQuote("it's"), #"'it'\''s'"#)
    }
}
