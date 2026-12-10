import XCTest

final class StreamEventTests: XCTestCase {
    func testDelta() throws {
        let line = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Bon"}}}"#
        XCTAssertEqual(try StreamEvent.parse(line), .delta("Bon"))
    }

    func testResultSuccessAndError() throws {
        XCTAssertEqual(try StreamEvent.parse(#"{"type":"result","subtype":"success","is_error":false,"result":"ok"}"#), .result(isError: false, text: "ok"))
        XCTAssertEqual(try StreamEvent.parse(#"{"type":"result","subtype":"error_max_turns","is_error":true}"#), .result(isError: true, text: "error_max_turns"))
    }

    func testOtherEvents() throws {
        XCTAssertEqual(try StreamEvent.parse(#"{"type":"system","subtype":"init"}"#), .other)
        XCTAssertEqual(try StreamEvent.parse(#"{"type":"stream_event","event":{"type":"message_start"}}"#), .other)
    }

    func testGarbageThrows() {
        XCTAssertThrowsError(try StreamEvent.parse("pas du json"))
    }
}

final class BriefOutputTests: XCTestCase {
    let full = """
    <prompt>
    Refais le dashboard, soit rigoureux.
    </prompt>
    <criteres>
    - Le rendu est vérifié sur desktop
    - Les tests passent
    </criteres>
    <questions>
    </questions>
    """

    func testCompleteOutput() {
        let o = BriefOutput.parse(full)
        XCTAssertEqual(o.prompt, "Refais le dashboard, soit rigoureux.")
        XCTAssertEqual(o.criteria, ["Le rendu est vérifié sur desktop", "Les tests passent"])
        XCTAssertEqual(o.questions, [])
    }

    func testStreamingCutsPartialClosingTag() {
        XCTAssertEqual(BriefOutput.parse("<prompt>\nRefais le dash</pro").prompt, "Refais le dash")
        XCTAssertEqual(BriefOutput.parse("<prompt>\nRefais").prompt, "Refais")
    }

    func testEveryPrefixParsesWithoutLeakingTags() {
        for end in full.indices {
            let o = BriefOutput.parse(String(full[..<end]))
            XCTAssertFalse(o.prompt.contains("<"), "fuite de balise à \(full.distance(from: full.startIndex, to: end))")
        }
    }

    func testUnformattedAnswerIsShownAsPrompt() {
        XCTAssertEqual(BriefOutput.parse("Juste un texte.").prompt, "Juste un texte.")
    }

    func testAucuneIsEmpty() {
        XCTAssertEqual(BriefOutput.bullets("- Aucune"), [])
    }
}

final class SystemPromptTests: XCTestCase {
    func testExamplesAreCappedAtThree() {
        let ex = (1...5).map { SystemPrompt.Example(raw: "idee\($0)", optimized: "demande\($0)") }
        let s = SystemPrompt.build(examples: ex, language: .fr, defaults: defaults)
        XCTAssertTrue(s.contains("idee3"))
        XCTAssertFalse(s.contains("idee4"))
        XCTAssertTrue(s.contains("<criteres>"))
    }

    private var defaults: UserDefaults!
    override func setUp() {
        defaults = UserDefaults(suiteName: "brief.tests.\(UUID().uuidString)")
    }

    func testCustomInstructionsReplaceDefaultButKeepFormat() {
        SystemPrompt.setInstructions("  Sois bref.  ", .en, defaults: defaults)
        XCTAssertTrue(SystemPrompt.isCustomized(.en, defaults: defaults))
        XCTAssertFalse(SystemPrompt.isCustomized(.fr, defaults: defaults))
        let s = SystemPrompt.build(language: .en, defaults: defaults)
        XCTAssertTrue(s.hasPrefix("Sois bref.\n\n"))
        XCTAssertFalse(s.contains("You are Brief"))
        XCTAssertTrue(s.contains("<prompt>") && s.contains("<criteres>") && s.contains("<questions>"))
        XCTAssertTrue(SystemPrompt.build(language: .fr, defaults: defaults).hasPrefix("Tu es Brief"))
    }

    func testResetToDefaultWhenEmptyOrIdentical() {
        SystemPrompt.setInstructions("x", .fr, defaults: defaults)
        SystemPrompt.setInstructions("   ", .fr, defaults: defaults)
        XCTAssertFalse(SystemPrompt.isCustomized(.fr, defaults: defaults))
        SystemPrompt.setInstructions(SystemPrompt.defaultInstructions(.fr) + "\n", .fr, defaults: defaults)
        XCTAssertFalse(SystemPrompt.isCustomized(.fr, defaults: defaults))
        XCTAssertEqual(SystemPrompt.instructions(.fr, defaults: defaults), SystemPrompt.defaultInstructions(.fr))
    }

    func testEnglishNoneIsEmpty() {
        XCTAssertEqual(BriefOutput.bullets("- None"), [])
    }

    func testArgumentsDisableToolsAndPersistence() {
        let cli = ClaudeCLI(executable: URL(filePath: "/bin/true"), environment: [:])
        let args = cli.arguments(system: "S", model: .haiku)
        XCTAssertTrue(args.contains("--no-session-persistence"))
        XCTAssertEqual(args[args.firstIndex(of: "--model")! + 1], "haiku")
        XCTAssertEqual(args[args.firstIndex(of: "--tools")! + 1], "")
    }
}

final class PromptStoreTests: XCTestCase {
    func makeStore() throws -> PromptStore { try PromptStore(path: ":memory:") }

    func testInsertSaveAndFavorite() throws {
        let s = try makeStore()
        let id = try s.insert(raw: "idée #atlas", project: "atlas", tags: ["atlas"])
        try s.saveResult(id: id, optimized: "Demande", criteria: "- a", questions: "", model: "sonnet")
        try s.setFavorite(id: id, true)
        let r = try XCTUnwrap(try s.record(id: id))
        XCTAssertEqual(r.text, "Demande")
        XCTAssertTrue(r.favorite)
        XCTAssertEqual(r.tags, ["atlas"])
        XCTAssertEqual(try s.count(filter: .favorites), 1)
    }

    func testSearchIsPrefixAndAccentInsensitive() throws {
        let s = try makeStore()
        try s.insert(raw: "Améliore la modale de création")
        try s.insert(raw: "Autre chose")
        XCTAssertEqual(try s.search("amelio").count, 1)
        XCTAssertEqual(try s.search("crea modale").count, 1)
        XCTAssertEqual(try s.search("").count, 2)
    }

    func testSearchSurvivesUpdatesAndDeletes() throws {
        let s = try makeStore()
        let id = try s.insert(raw: "brouillon")
        try s.saveResult(id: id, optimized: "version finale", criteria: "", questions: "", model: "haiku")
        XCTAssertEqual(try s.search("finale").count, 1)
        try s.delete(id: id)
        XCTAssertEqual(try s.search("finale").count, 0)
    }

    func testImportIsIdempotent() throws {
        let s = try makeStore()
        let batch = [
            ImportedPrompt(extID: "u1", date: .now, text: "a #tag", project: "p"),
            ImportedPrompt(extID: "u2", date: .now, text: "b", project: "p"),
        ]
        XCTAssertEqual(try s.importPrompts(batch), 2)
        XCTAssertEqual(try s.importPrompts(batch), 0)
        XCTAssertEqual(try s.count(filter: .imported), 2)
        XCTAssertEqual(try s.search("tag").first?.tags, ["tag"])
    }

    func testFtsQueryEscapesOperators() {
        XCTAssertEqual(PromptStore.ftsQuery("foo \"bar\" OR*"), "\"foo\"* \"bar\"* \"OR\"*")
        XCTAssertNil(PromptStore.ftsQuery("  ()  "))
    }

    func testTags() {
        XCTAssertEqual(Tags.extract(from: "#Atlas fais #ui puis #atlas, pas#non"), ["atlas", "ui"])
    }
}

final class TranscriptImporterTests: XCTestCase {
    func line(_ obj: [String: Any]) -> Substring {
        Substring(String(decoding: try! JSONSerialization.data(withJSONObject: obj), as: UTF8.self))
    }

    func user(_ content: Any, uuid: String = UUID().uuidString, extra: [String: Any] = [:]) -> Substring {
        var o: [String: Any] = ["type": "user", "uuid": uuid, "timestamp": "2026-12-01T10:00:00.123Z",
                                "cwd": "/Users/me/dev/atlas", "message": ["role": "user", "content": content]]
        o.merge(extra) { $1 }
        return line(o)
    }

    func testKeepsHumanPromptsAndSkipsNoise() {
        let lines = [
            line(["type": "system", "entrypoint": "claude-vscode"]),
            user("<ide_selection>x</ide_selection>Refais la modale"),
            user([["type": "tool_result", "content": "ok"]]),
            user("<command-name>/clear</command-name>"),
            user("[Request interrupted by user]"),
            user("meta", extra: ["isMeta": true]),
            user([["type": "text", "text": "deuxième"]]),
        ]
        let out = TranscriptImporter.session(lines: lines, projectDir: "-proj")
        XCTAssertEqual(out.map(\.text), ["Refais la modale", "deuxième"])
        XCTAssertEqual(out.first?.project, "atlas")
        XCTAssertEqual(Set(out.map(\.project)), ["atlas"])
    }

    func testProjectIsSessionStartDirAndHomeIsBlank() {
        let lines = [
            user("a", extra: ["cwd": "/Users/me/dev/atlas"]),
            user("b", extra: ["cwd": "/Users/x/.claude/backups"]),
        ]
        XCTAssertEqual(TranscriptImporter.session(lines: lines, projectDir: "p").map(\.project), ["atlas", "atlas"])
        XCTAssertEqual(TranscriptImporter.projectName(cwd: FileManager.default.homeDirectoryForCurrentUser.path, projectDir: "p"), "")
    }

    func testSkipsAutomatedSessions() {
        let sdk = [line(["type": "system", "entrypoint": "sdk-cli"]), user("go")]
        XCTAssertTrue(TranscriptImporter.session(lines: sdk, projectDir: "p").isEmpty)
        let routine = [user("Mets à jour le dashboard https://x"), user("et ensuite")]
        XCTAssertTrue(TranscriptImporter.session(lines: routine, projectDir: "p").isEmpty)
    }
}
