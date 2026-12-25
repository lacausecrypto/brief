import XCTest

final class UsagePricingTests: XCTestCase {
    func testOpusStandardWithBothCacheTTLs() throws {
        let call = UsagePricing.Call(input: 1_000_000, cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000, cacheRead: 1_000_000, output: 1_000_000)
        let c = try XCTUnwrap(UsagePricing.cost(model: "claude-opus-5-5", call: call))
        XCTAssertEqual(c.input, 4, accuracy: 1e-9)
        XCTAssertEqual(c.cacheWrite, 4 * 1.25 + 4 * 2, accuracy: 1e-9)
        XCTAssertEqual(c.cacheRead, 0.20, accuracy: 1e-9)
        XCTAssertEqual(c.output, 20, accuracy: 1e-9)
    }

    func testHaikuLongContextTierAbove100K() throws {
        let short = try XCTUnwrap(UsagePricing.cost(model: "claude-haiku-5-5", call: .init(input: 100_000, output: 1_000_000)))
        XCTAssertEqual(short.output, 0.50, accuracy: 1e-9)
        let long = try XCTUnwrap(UsagePricing.cost(model: "claude-haiku-5-5", call: .init(input: 100_001, output: 1_000_000)))
        XCTAssertEqual(long.output, 2.50, accuracy: 1e-9)
    }

    func testFastModeDoublesAndUnknownModelIsNil() throws {
        let fast = try XCTUnwrap(UsagePricing.cost(model: "claude-opus-5-5", call: .init(output: 1_000_000, fast: true)))
        XCTAssertEqual(fast.output, 40, accuracy: 1e-9)
        XCTAssertNil(UsagePricing.cost(model: "claude-inconnu-9", call: .init(output: 1)))
    }

    func testCleanStripsPastedContentTags() {
        XCTAssertEqual(TranscriptImporter.clean("<pasted_content id=\"e248\">\nRefais le plan\n</pasted_content>"), "Refais le plan")
    }

    func testTimestampAndModelLabels() {
        XCTAssertEqual(UsageScanner.parseTimestamp("2026-12-10T09:20:09.432Z")?.timeIntervalSince1970, 1_796_894_409)
        XCTAssertNil(UsageScanner.parseTimestamp("pas une date"))
        XCTAssertEqual(UsageStore.family("claude-opus-5-5"), "Opus")
        XCTAssertEqual(UsageStore.family("claude-opus-5-6"), "Opus")
        XCTAssertEqual(UsageStore.family("claude-mythos-5-2"), "Fable")
        XCTAssertEqual(UsageStore.family("gpt-x"), "Autres")
    }
}

final class UsageScannerTests: XCTestCase {
    var root: URL!
    var store: UsageStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "usage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "-Users-me-atlas/s1/subagents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "-Users-me-scratchpad"), withIntermediateDirectories: true)
        store = try UsageStore(path: root.appending(path: "usage.sqlite").path)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func user(_ text: String, entry: String = "cli", cwd: String = "/Users/me/atlas") -> String {
        #"{"type":"user","entrypoint":"\#(entry)","cwd":"\#(cwd)","timestamp":"2026-12-10T08:00:00.000Z","uuid":"u","message":{"role":"user","content":"\#(text)"}}"#
    }

    private func assistant(id: String, model: String = "claude-opus-5-5", ts: String = "2026-12-10T08:05:00.000Z",
                           input: Int = 0, cacheRead: Int = 1_000_000, output: Int = 1_000_000) -> String {
        #"{"type":"assistant","requestId":"r\#(id)","timestamp":"\#(ts)","message":{"id":"m\#(id)","model":"\#(model)","usage":{"input_tokens":\#(input),"cache_creation_input_tokens":0,"cache_read_input_tokens":\#(cacheRead),"output_tokens":\#(output),"speed":"standard"}}}"#
    }

    private func write(_ rel: String, _ lines: [String], append: Bool = false) throws {
        let url = root.appending(path: rel)
        let body = Data((lines.joined(separator: "\n") + "\n").utf8)
        if append, let h = try? FileHandle(forWritingTo: url) {
            try h.seekToEnd(); try h.write(contentsOf: body); try h.close()
        } else {
            try body.write(to: url)
        }
    }

    private var since: Date { Date(timeIntervalSince1970: 1_796_860_800 - 86_400) } // 2026-12-09

    func testDedupWithinAndAcrossFilesAndSubagentsFollowParent() throws {
        try write("-Users-me-atlas/s1.jsonl", [user("refais le dashboard"), assistant(id: "1"), assistant(id: "1"), assistant(id: "2")])
        // Session reprise : recopie l'appel 1 dans un autre fichier.
        try write("-Users-me-atlas/s2.jsonl", [user("suite"), assistant(id: "1"), assistant(id: "3")])
        try write("-Users-me-atlas/s1/subagents/agent-a.jsonl", [assistant(id: "4", model: "claude-haiku-5-5", cacheRead: 0, output: 1_000_000)])
        let stats = try UsageScanner.scan(root: root, store: store, quotaSources: [])
        XCTAssertEqual(stats.calls, 4)
        XCTAssertEqual(stats.duplicates, 2)

        let rep = try store.report(period: .month, scope: .all, now: Date(timeIntervalSince1970: 1_796_900_000))
        XCTAssertEqual(rep.calls, 4)
        XCTAssertEqual(rep.mainCalls, 3, "le subagent ne compte pas dans le contexte du thread principal")
        // 3 appels Opus : 3 × (20 $ sortie + 0,20 $ cache) ; 1 appel Haiku : 0,50 $.
        XCTAssertEqual(rep.cost, 3 * 20.2 + 0.5, accuracy: 1e-6)
        XCTAssertEqual(rep.projects.first?.name, "atlas")
        XCTAssertEqual(rep.models, ["Opus", "Haiku"])
    }

    /// Modèle scanné avant d'avoir un tarif : la mise à jour le tarife sans re-scan, même si son transcript a été purgé.
    func testRepricesRowsScannedBeforeTheirModelHadARate() throws {
        try write("-Users-me-atlas/s1.jsonl", [user("idée"), assistant(id: "1", model: "claude-opus-5-6"),
                                               assistant(id: "2", model: "claude-inconnu-9")])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        let raw = try SQLiteConnection(path: root.appending(path: "usage.sqlite").path)
        try raw.exec("UPDATE usage_hourly SET cost_in = 0, cost_cw = 0, cost_cr = 0, cost_out = 0, priced = 0")
        try FileManager.default.removeItem(at: root.appending(path: "-Users-me-atlas/s1.jsonl"))

        let now = Date(timeIntervalSince1970: 1_796_900_000)
        for _ in 0..<2 {
            try UsageScanner.scan(root: root, store: store, quotaSources: [])
            let rep = try store.report(period: .month, scope: .all, now: now)
            XCTAssertEqual(rep.cost, 20.2, accuracy: 1e-6)
            XCTAssertEqual(rep.calls, 2)
            XCTAssertEqual(rep.unpriced, ["claude-inconnu-9"], "un modèle toujours sans tarif reste signalé")
        }
    }

    func testIncrementalAppendReadsOnlyNewBytesAndKeepsPartialLine() throws {
        try write("-Users-me-atlas/s1.jsonl", [user("idée"), assistant(id: "1")])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        // Ligne en cours d'écriture (sans \n final) : ignorée jusqu'à ce qu'elle soit complète.
        let url = root.appending(path: "-Users-me-atlas/s1.jsonl")
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd(); try h.write(contentsOf: Data(assistant(id: "2").utf8)); try h.close()
        XCTAssertEqual(try UsageScanner.scan(root: root, store: store, quotaSources: []).calls, 0)
        try write("-Users-me-atlas/s1.jsonl", [""], append: true)
        let s = try UsageScanner.scan(root: root, store: store, quotaSources: [])
        XCTAssertEqual(s.calls, 1)
        XCTAssertEqual(try UsageScanner.scan(root: root, store: store, quotaSources: []).filesRead, 0)
        XCTAssertEqual(try store.daily(since: since).reduce(0) { $0 + $1.cost }, 2 * 20.2, accuracy: 1e-6)
    }

    func testHumanScopeExcludesRoutinesAutoProjectsAndSdk() throws {
        try write("-Users-me-atlas/s1.jsonl", [user("refais le dashboard"), assistant(id: "1")])
        try write("-Users-me-atlas/s2.jsonl", [user("Mets à jour le dashboard metrics"), assistant(id: "2")])
        try write("-Users-me-atlas/s3.jsonl", [user("analyse", entry: "sdk-cli"), assistant(id: "3")])
        try write("-Users-me-scratchpad/s4.jsonl", [user("sonde", cwd: "/tmp"), assistant(id: "4")])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        let now = Date(timeIntervalSince1970: 1_796_900_000)
        XCTAssertEqual(try store.report(period: .week, scope: .all, now: now).calls, 4)
        let human = try store.report(period: .week, scope: .human, now: now)
        XCTAssertEqual(human.calls, 1)
        XCTAssertEqual(human.sessions.map(\.firstPrompt), ["refais le dashboard"])
    }

    func testUnknownModelCountsTokensButFlagsCost() throws {
        try write("-Users-me-atlas/s1.jsonl", [user("x"), assistant(id: "1", model: "claude-futur-9")])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        let rep = try store.report(period: .week, scope: .all, now: Date(timeIntervalSince1970: 1_796_900_000))
        XCTAssertEqual(rep.unpriced, ["claude-futur-9"])
        XCTAssertEqual(rep.cost, 0)
        XCTAssertEqual(rep.totalTokens, 2_000_000)
    }

    func testReportBucketsAndPreviousPeriod() throws {
        // Un appel aujourd'hui, un autre il y a 8 jours (période précédente pour « 7 j »).
        try write("-Users-me-atlas/s1.jsonl", [
            user("x"), assistant(id: "1"),
            assistant(id: "2", ts: "2026-12-02T08:05:00.000Z", cacheRead: 0, output: 1_000_000),
            // Historique antérieur aux deux périodes : sans lui, la variation n'est pas calculable.
            assistant(id: "3", ts: "2026-11-20T08:05:00.000Z", cacheRead: 0, output: 1_000_000),
        ])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Brussels")!
        let rep = try store.report(period: .week, scope: .all, now: Date(timeIntervalSince1970: 1_796_900_000), calendar: cal)
        XCTAssertEqual(rep.buckets.count, 28)
        XCTAssertEqual(rep.buckets.reduce(0) { $0 + $1.cost }, rep.cost, accuracy: 1e-9)
        XCTAssertEqual(rep.cost, 20.2, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(rep.previousCost), 20, accuracy: 1e-6)
        XCTAssertEqual(rep.heatmap.flatMap { $0 }.reduce(0, +), 20.2, accuracy: 1e-6)
        XCTAssertEqual(rep.avgContext, 1_000_000)
        XCTAssertEqual(rep.cacheShare, 1, accuracy: 1e-9)
    }

    func testHourlySeriesAndDayShapeFeedTheForecast() throws {
        // Maintenant : 10 h 53 UTC = 11 h 53 à Bruxelles. Appels : aujourd'hui 9 h 05 et 10 h 40 locales,
        // hier 23 h 30 locale (heure 12 avant l'heure en cours), le 1er décembre 9 h 05 locale (hors 168 h).
        try write("-Users-me-atlas/s1.jsonl", [
            user("x"), assistant(id: "1"),
            assistant(id: "2", ts: "2026-12-10T09:40:00.000Z", cacheRead: 0, output: 1_000_000),
            assistant(id: "3", ts: "2026-12-09T22:30:00.000Z", cacheRead: 0, output: 1_000_000),
            assistant(id: "4", ts: "2026-12-01T08:05:00.000Z", cacheRead: 0, output: 1_000_000),
        ])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Brussels")!
        let rep = try store.report(period: .week, scope: .all, now: Date(timeIntervalSince1970: 1_796_900_000), calendar: cal)
        XCTAssertEqual(rep.hourly.count, 168)
        XCTAssertEqual(rep.hourly[167], 0, "rien depuis 11 h")
        XCTAssertEqual(rep.hourly[166], 20, accuracy: 1e-6, "10 h 40 est dans l'heure précédente, pas dans l'heure en cours")
        XCTAssertEqual(rep.hourly[165], 20.2, accuracy: 1e-6)
        XCTAssertEqual(rep.hourly[155], 20, accuracy: 1e-6)
        XCTAssertEqual(rep.hourly.suffix(12).reduce(0, +), rep.todayCost, accuracy: 1e-9, "les heures d'aujourd'hui")
        XCTAssertEqual(rep.todayCost, try XCTUnwrap(rep.days.last).cost, accuracy: 1e-9)
        XCTAssertEqual(rep.hourly.reduce(0, +), 60.2, accuracy: 1e-6)
        XCTAssertEqual(rep.hourShape[9], 40.2, accuracy: 1e-6)
        XCTAssertEqual(rep.hourShape[10], 20, accuracy: 1e-6)
        XCTAssertEqual(rep.hourShape[23], 20, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(rep.historyStart), Date(timeIntervalSince1970: 1_796_083_200), "1er décembre, minuit UTC")
        XCTAssertNotNil(UsageForecast.make(rep.forecastInput, horizon: .week, sims: 100))
    }

    func testLongPeriodsUseLocalDayBucketsAcrossDST() throws {
        // Aujourd'hui, le jour du passage à l'heure d'hiver (25/10) et le 20/06 : seul « 180 j » couvre juin.
        try write("-Users-me-atlas/s1.jsonl", [
            user("x"), assistant(id: "1"),
            assistant(id: "2", ts: "2026-10-25T12:00:00.000Z", cacheRead: 0),
            assistant(id: "3", ts: "2026-06-20T08:05:00.000Z", cacheRead: 0),
        ])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Brussels")!
        let now = Date(timeIntervalSince1970: 1_796_900_000)
        for (period, cost) in [(UsagePeriod.quarter, 40.2), (.half, 60.2)] {
            let rep = try store.report(period: period, scope: .all, now: now, calendar: cal)
            XCTAssertEqual(rep.buckets.count, 30, "\(period)")
            XCTAssertTrue(rep.buckets.allSatisfy { cal.component(.hour, from: $0.start) == 0 }, "\(period) : tranche hors minuit")
            XCTAssertEqual(rep.buckets.first?.start, cal.date(byAdding: .day, value: -(period.days - 1), to: cal.startOfDay(for: now)))
            XCTAssertEqual(rep.buckets.reduce(0) { $0 + $1.cost }, rep.cost, accuracy: 1e-9)
            XCTAssertEqual(rep.cost, cost, accuracy: 1e-6, "\(period)")
        }
    }

    /// Fixture : atlas (thread principal + subagent Haiku, deux jours) et notes (Sonnet), plus de l'historique.
    private func writeTwoProjects() throws {
        try FileManager.default.createDirectory(at: root.appending(path: "-Users-me-notes"), withIntermediateDirectories: true)
        try write("-Users-me-atlas/s1.jsonl", [
            user("refais le dashboard"), assistant(id: "1"),
            assistant(id: "2", ts: "2026-12-09T15:00:00.000Z", cacheRead: 0),
        ])
        try write("-Users-me-atlas/s1/subagents/agent-a.jsonl", [assistant(id: "3", model: "claude-haiku-5-5", cacheRead: 0, output: 1_000_000)])
        try write("-Users-me-notes/s2.jsonl", [
            user("audit", cwd: "/Users/me/notes"), assistant(id: "4", model: "claude-sonnet-5-5", cacheRead: 0, output: 1_000_000),
            assistant(id: "5", model: "claude-sonnet-5-5", ts: "2026-11-05T08:05:00.000Z", cacheRead: 0, output: 1_000_000),
        ])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
    }

    func testExtendedSeriesAddUpToPeriodCost() throws {
        try writeTwoProjects()
        let now = Date(timeIntervalSince1970: 1_796_900_000)
        let rep = try store.report(period: .month, scope: .all, now: now)
        // Opus 20,2 + 20 ; Haiku 0,5 ; Sonnet 10 (le 05/11 est dans la période précédente).
        XCTAssertEqual(rep.cost, 50.7, accuracy: 1e-6)
        XCTAssertEqual(rep.buckets.reduce(0) { $0 + $1.cost }, rep.cost, accuracy: 1e-9)
        XCTAssertEqual(rep.buckets.flatMap(\.costByKind.values).reduce(0, +), rep.cost, accuracy: 1e-9)
        XCTAssertEqual(rep.projects.reduce(0) { $0 + $1.mainCost + $1.subCost }, rep.cost, accuracy: 1e-9)
        XCTAssertEqual(rep.allSessions.reduce(0) { $0 + $1.cost }, rep.cost, accuracy: 1e-9)
        XCTAssertEqual(rep.days.filter { $0.date >= rep.seriesStart }.reduce(0) { $0 + $1.cost }, rep.cost, accuracy: 1e-9)
        XCTAssertEqual(rep.buckets.reduce(0) { $0 + $1.previousCost }, 10, accuracy: 1e-9)
        XCTAssertEqual(rep.recentDailyRate, rep.cost / 7, accuracy: 1e-9)

        let atlas = try XCTUnwrap(rep.projects.first { $0.name == "atlas" })
        XCTAssertEqual(atlas.subCost, 0.5, accuracy: 1e-9)
        XCTAssertEqual(atlas.subCalls, 1)
        XCTAssertEqual(atlas.sessions, 1, "le subagent appartient à la session de son parent")
        let session = try XCTUnwrap(rep.allSessions.first)
        XCTAssertEqual(session.family, "Opus")
        XCTAssertEqual(session.calls, 3)
        XCTAssertEqual(session.costPerCall, 40.7 / 3, accuracy: 1e-9)
        XCTAssertGreaterThan(session.duration, 17 * 3600)

        // 1M de cache lu Opus : 0,20 $ payés au lieu de 4 $ → 3,80 $ évités. Un appel à 1M de contexte > 220k.
        XCTAssertEqual(rep.cacheSaved, 3.8, accuracy: 1e-9)
        XCTAssertEqual(rep.cachePremium, 0)
        XCTAssertEqual(rep.contextOver, 1)
        let today = try XCTUnwrap(rep.buckets.last)
        XCTAssertEqual(today.sessions, 2)
        XCTAssertEqual(today.topSessionCost, 20.7, accuracy: 1e-9)
        XCTAssertEqual(today.costPerCallP90, 20.7 / 2, accuracy: 1e-9)
    }

    /// Le quota d'un projet : même total que le relevé, tous les projets listés, indépendant du filtre de projet.
    func testWeeklyQuotaIsSharedBetweenProjects() throws {
        try writeTwoProjects()
        let now = Date(timeIntervalSince1970: 1_796_900_000) // 10/12, 10:53 UTC
        let captured = now.addingTimeInterval(-60)
        try store.recordQuota([UsageQuota(capturedAt: captured, fiveHour: nil, sevenDay: .init(usedPercentage: 50, resetsAt: nil)),
                               UsageQuota(capturedAt: .distantPast, fiveHour: nil, sevenDay: .init(usedPercentage: 9, resetsAt: nil))])
        XCTAssertEqual(try store.quotaReadings().count, 1, "un relevé sans date ne se place pas dans une semaine")
        XCTAssertNil(try store.report(period: .week, scope: .all, now: now).weekly, "pas d'heure de reset connue")
        try store.recordQuota([UsageQuota(capturedAt: captured, fiveHour: nil, sevenDay: .init(usedPercentage: 50, resetsAt: now.addingTimeInterval(3 * 86_400)))])

        let rep = try store.report(period: .week, scope: .all, now: now)
        let week = try XCTUnwrap(rep.weekly?.history.weeks.last)
        XCTAssertEqual(week.used, 0.5, accuracy: 1e-3)
        XCTAssertEqual(rep.allProjects.map(\.name), ["atlas", "notes"])
        XCTAssertEqual(rep.allProjects.reduce(0) { $0 + $1.quota }, 0.5, accuracy: 1e-3)
        XCTAssertEqual(rep.allProjects[0].quota / rep.allProjects[1].quota, 40.7 / 10, accuracy: 1e-6)
        XCTAssertEqual(rep.allSessions.reduce(0) { $0 + $1.quota }, 0.5, accuracy: 1e-3)

        let filtered = try store.report(period: .week, scope: .all, filter: UsageFilter(project: "notes"), now: now)
        XCTAssertEqual(filtered.weekly?.projects.map(\.name), ["atlas", "notes"])
        XCTAssertEqual(filtered.allProjects[0].quota, rep.allProjects[1].quota, accuracy: 1e-9)

        store.excludedProjects = ["notes"]
        let excluded = try store.report(period: .week, scope: .all, now: now)
        XCTAssertEqual(excluded.weekly?.projects.map(\.name), ["atlas"])
        XCTAssertEqual(excluded.allProjects[0].quota, rep.allProjects[0].quota, accuracy: 1e-9, "exclure un projet ne change pas la part des autres")
        XCTAssertEqual(try XCTUnwrap(excluded.weekly?.excluded.weeks.last), rep.allProjects[1].quota, accuracy: 1e-9)

        try store.reset()
        XCTAssertEqual(try store.quotaReadings().count, 1, "les relevés survivent à un changement de tarifs")
    }

    func testCrossFilterByProjectModelAndDay() throws {
        try writeTwoProjects()
        let now = Date(timeIntervalSince1970: 1_796_900_000)
        XCTAssertEqual(try store.report(period: .month, scope: .all, filter: UsageFilter(project: "notes"), now: now).cost, 10, accuracy: 1e-9)
        let haiku = try store.report(period: .month, scope: .all, filter: UsageFilter(model: "Haiku"), now: now)
        XCTAssertEqual(haiku.cost, 0.5, accuracy: 1e-9)
        XCTAssertEqual(haiku.models, ["Haiku"])
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Brussels")!
        let day = try store.report(period: .month, scope: .all, filter: UsageFilter(day: Date(timeIntervalSince1970: 1_796_860_800 - 43_200)),
                                   now: now, calendar: cal)
        XCTAssertEqual(day.buckets.count, 24)
        XCTAssertEqual(day.cost, 20, accuracy: 1e-9, "seul l'appel du 09/12 reste")
        XCTAssertEqual(day.buckets.reduce(0) { $0 + $1.cost }, 20, accuracy: 1e-9)
    }

    func testNoDeltaWhenHistoryIsShorterThanPreviousPeriod() throws {
        try write("-Users-me-atlas/s1.jsonl", [user("x"), assistant(id: "1")])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        let rep = try store.report(period: .week, scope: .all, now: Date(timeIntervalSince1970: 1_796_900_000))
        XCTAssertNil(rep.previousCost)
        XCTAssertEqual(Fmt.delta(rep.cost, rep.previousCost), "historique court")
        // Une session isolée bien plus ancienne ne fait pas un historique.
        try write("-Users-me-atlas/s0.jsonl", [user("vieux"), assistant(id: "0", ts: "2026-05-17T08:05:00.000Z")])
        try UsageScanner.scan(root: root, store: store, quotaSources: [])
        XCTAssertNil(try store.report(period: .week, scope: .all, now: Date(timeIntervalSince1970: 1_796_900_000)).previousCost)
    }

    func testQuotaFileParsing() throws {
        let url = root.appending(path: "rate-limits.json")
        try Data(#"{"ts":1796900000,"five_hour":{"used_percentage":42.5,"resets_at":1796910000},"seven_day":{"used_percentage":12}}"#.utf8).write(to: url)
        let q = try XCTUnwrap(UsageScanner.readQuota(url))
        XCTAssertEqual(q.fiveHour?.usedPercentage, 42.5)
        XCTAssertEqual(q.fiveHour?.resetsAt, Date(timeIntervalSince1970: 1_796_910_000))
        XCTAssertNil(q.sevenDay?.resetsAt)
        XCTAssertNil(UsageScanner.readQuota(root.appending(path: "absent.json")))
    }
}

final class UsageQuotaGaugeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_900_000)

    func testElapsedIsTheShareOfTheWindowAlreadyGone() throws {
        let q = UsageQuota(capturedAt: now,
                           fiveHour: .init(usedPercentage: 38, resetsAt: now.addingTimeInterval(2 * 3600)),
                           sevenDay: .init(usedPercentage: 61, resetsAt: now.addingTimeInterval(3 * 86_400)))
        let g = q.gauges(now: now)
        XCTAssertEqual(g.map(\.span), [.fiveHour, .sevenDay])
        XCTAssertEqual(g[0].used, 0.38, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(g[0].elapsed), 0.6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(g[1].elapsed), 4.0 / 7, accuracy: 1e-9)
    }

    func testExpiredOrMissingWindowsAreDropped() {
        let q = UsageQuota(capturedAt: now,
                           fiveHour: .init(usedPercentage: 90, resetsAt: now.addingTimeInterval(-60)),
                           sevenDay: nil)
        XCTAssertEqual(q.gauges(now: now), [])
    }

    func testNoResetMeansNoElapsedMarkAndValuesAreClamped() throws {
        let q = UsageQuota(capturedAt: now,
                           fiveHour: .init(usedPercentage: 130, resetsAt: nil),
                           sevenDay: .init(usedPercentage: 10, resetsAt: now.addingTimeInterval(8 * 86_400)))
        let g = q.gauges(now: now)
        XCTAssertEqual(g[0].used, 1)
        XCTAssertNil(g[0].elapsed)
        XCTAssertEqual(g[1].elapsed, 0, "reset plus loin que la fenêtre : rien d'écoulé, pas de valeur négative")
    }

    func testStaleReadingCarriesItsAgeAndLapsesWithoutAResetTime() throws {
        let q = UsageQuota(capturedAt: now.addingTimeInterval(-22 * 3600), fiveHour: .init(usedPercentage: 0, resetsAt: nil),
                           sevenDay: .init(usedPercentage: 16, resetsAt: nil))
        let g = q.gauges(now: now)
        XCTAssertEqual(g.map(\.span), [.sevenDay], "relevé de 22 h : la fenêtre de 5 h est finie")
        XCTAssertEqual(g[0].age, 22 * 3600, accuracy: 1e-6)
        XCTAssertTrue(g[0].isStale)
        XCTAssertEqual(q.gauges(now: now.addingTimeInterval(7 * 86_400)), [])
        XCTAssertFalse(try XCTUnwrap(UsageQuota(capturedAt: now.addingTimeInterval(-60), fiveHour: nil, sevenDay: q.sevenDay)
            .gauges(now: now).first).isStale)
    }

    func testLevels() {
        func level(_ pct: Double) -> UsageQuota.Gauge.Level? {
            UsageQuota(capturedAt: now, fiveHour: .init(usedPercentage: pct, resetsAt: nil), sevenDay: nil).gauges(now: now).first?.level
        }
        XCTAssertEqual(level(74.9), .normal)
        XCTAssertEqual(level(75), .warning)
        XCTAssertEqual(level(89.9), .warning)
        XCTAssertEqual(level(90), .critical)
    }
}

final class UsageQuotaSourceTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appending(path: "quota-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func write(_ name: String, _ json: String) throws -> URL {
        let url = dir.appending(path: name)
        try Data(json.utf8).write(to: url)
        return url
    }

    /// Forme réelle de `~/.claude.json` (champs inconnus ignorés, précision préférée à l'arrondi).
    private func claudeJSON(fetchedMs: Int64) -> String {
        """
        {"numStartups": 12, "cachedUsageUtilization": {"fetchedAtMs": \(fetchedMs), "accountUuid": "x",
          "utilization": {"five_hour": {"utilization": 3, "utilization_precise": 2.7, "resets_at": "2026-12-10T22:10:00.407873+00:00"},
                          "seven_day": {"utilization": 12, "resets_at": "2026-12-13T15:00:00.407895+00:00"},
                          "seven_day_opus": null, "extra_usage": {"is_enabled": false}}}}
        """
    }

    func testReadsClaudeCodeUsageCache() throws {
        let q = try XCTUnwrap(UsageScanner.readCachedUsage(write(".claude.json", claudeJSON(fetchedMs: 1_796_923_748_499))))
        XCTAssertEqual(q.capturedAt.timeIntervalSince1970, 1_796_923_748.499, accuracy: 1e-3)
        XCTAssertEqual(q.fiveHour?.usedPercentage, 2.7)
        XCTAssertEqual(q.sevenDay?.usedPercentage, 12)
        XCTAssertEqual(try XCTUnwrap(q.fiveHour?.resetsAt).timeIntervalSince1970, 1_796_940_600.408, accuracy: 1e-3)
    }

    func testUnexpectedCacheShapeGivesNoQuota() throws {
        XCTAssertNil(UsageScanner.readCachedUsage(try write("a.json", #"{"numStartups": 3}"#)))
        XCTAssertNil(UsageScanner.readCachedUsage(try write("b.json", #"{"cachedUsageUtilization": {"fetchedAtMs": 1, "utilization": {"five_hour": null}}}"#)))
        XCTAssertNil(UsageScanner.readCachedUsage(dir.appending(path: "absent.json")))
    }

    func testClaudeDesktopReadingWinsAndBorrowsTheResetOfTheSameWindow() throws {
        let config = try write(".claude.json", claudeJSON(fetchedMs: 1_796_923_748_000)
            .replacingOccurrences(of: #""numStartups": 12"#, with: #""oauthAccount": {"organizationUuid": "moi"}"#))
        // Le 11/12 à 22:20 UTC : la fenêtre de 5 h du cache est finie, celle de 7 j (reset le 13) court toujours.
        let history = try write("history.json", """
            {"version": 2, "samples": [{"t": 1797027600000, "org": "moi", "u": {"fh": 4, "sd": 16}},
              {"t": 1796800000000, "org": "moi", "u": {"fh": 1, "sd": 2}}, {"t": 1797030000000, "org": "autre", "u": {"fh": 9, "sd": 99}}]}
            """)
        let desktop = UsageScanner.QuotaSource.claudeDesktop(history: history, config: config)
        let q = try XCTUnwrap(UsageScanner.latestQuota([.claudeCache(config), desktop]))
        XCTAssertEqual(q.capturedAt.timeIntervalSince1970, 1_797_027_600, accuracy: 1e-3)
        XCTAssertEqual(q.sevenDay?.usedPercentage, 16)
        XCTAssertEqual(try XCTUnwrap(q.sevenDay?.resetsAt).timeIntervalSince1970, 1_797_174_000.408, accuracy: 1e-3)
        XCTAssertNil(q.fiveHour?.resetsAt)

        let noAccount = try write("sans-compte.json", #"{"numStartups": 1}"#)
        XCTAssertNil(UsageScanner.readDesktopUsage(history, config: noAccount))
        XCTAssertNil(UsageScanner.readDesktopUsage(dir.appending(path: "absent.json"), config: config))
    }

    func testLatestSourceWins() throws {
        let cache = try write(".claude.json", claudeJSON(fetchedMs: 1_796_923_748_000))
        let newer = try write("rate-limits.json", #"{"ts": 1796925000, "five_hour": {"used_percentage": 40, "resets_at": 1796940600}}"#)
        let older = try write("old.json", #"{"ts": 1796900000, "five_hour": {"used_percentage": 1, "resets_at": 1796940600}}"#)
        XCTAssertEqual(UsageScanner.latestQuota([.statusline(newer), .claudeCache(cache)])?.fiveHour?.usedPercentage, 40)
        XCTAssertEqual(UsageScanner.latestQuota([.statusline(older), .claudeCache(cache)])?.fiveHour?.usedPercentage, 2.7)
        XCTAssertNil(UsageScanner.latestQuota([.statusline(dir.appending(path: "rien.json"))]))
    }
}

final class QuotaRefreshTests: XCTestCase {
    private var dir: URL!
    private var config: URL { dir.appending(path: ".claude.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appending(path: "refresh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    /// Faux `claude` : jamais le vrai dans un test.
    private func fakeCLI(_ body: String) throws -> ClaudeCLI {
        let url = dir.appending(path: "claude")
        try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return ClaudeCLI(executable: url, environment: ["PATH": SetupPaths.systemPath, "CONFIG": config.path])
    }

    private func cache(fetched: Date, sevenDay: Int) -> String {
        #"{"cachedUsageUtilization": {"fetchedAtMs": \#(Int(fetched.timeIntervalSince1970 * 1000)), "utilization": {"seven_day": {"utilization": \#(sevenDay)}}}}"#
    }

    func testRunAsksUsageAndTheCacheHoldsTheNewReading() async throws {
        try cache(fetched: .now.addingTimeInterval(-86_400), sevenDay: 8).write(to: config, atomically: true, encoding: .utf8)
        let args = dir.appending(path: "args")
        let cli = try fakeCLI("""
            printf '%s\\n' "$@" > '\(args.path)'
            printf '%s' '\(cache(fetched: .now, sevenDay: 20))' > "$CONFIG"
            echo '{"is_error":false,"result":"ok"}'
            """)
        try await QuotaRefresh.run(cli, config: config)
        XCTAssertEqual(UsageScanner.readCachedUsage(config)?.sevenDay?.usedPercentage, 20)
        XCTAssertEqual(try String(contentsOf: args, encoding: .utf8), QuotaRefresh.arguments.joined(separator: "\n") + "\n")
    }

    /// Déconnecté, le vrai CLI sort en code 0 sans toucher au cache : l'ancien relevé ne doit pas passer pour neuf.
    func testStaleReadingAfterASuccessfulExitIsAFailure() async throws {
        try cache(fetched: .now.addingTimeInterval(-86_400), sevenDay: 8).write(to: config, atomically: true, encoding: .utf8)
        let cli = try fakeCLI(#"echo '{"is_error":false,"result":"Total cost: $0.0000"}'"#)
        await assertFailure(.noReading, cli)
    }

    func testCLIErrorIsReported() async throws {
        await assertFailure(.cli("panne"), try fakeCLI(#"echo '{"is_error":true,"result":"panne"}'; exit 1"#))
        await assertFailure(.cli("option inconnue"), try fakeCLI("echo 'option inconnue' >&2; exit 1"))
    }

    private func assertFailure(_ expected: QuotaRefresh.Failure, _ cli: ClaudeCLI, line: UInt = #line) async {
        do {
            try await QuotaRefresh.run(cli, config: config)
            XCTFail("aurait dû échouer", line: line)
        } catch { XCTAssertEqual(error as? QuotaRefresh.Failure, expected, line: line) }
    }

    func testAutomaticRefreshIsHourlyAndNeedsAReading() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func due(_ p: QuotaRefresh.Policy, age: TimeInterval?, attempt: TimeInterval? = nil) -> Bool {
            QuotaRefresh.isDue(p, capturedAt: age.map { now.addingTimeInterval(-$0) }, lastAttempt: attempt.map { now.addingTimeInterval(-$0) }, now: now)
        }
        XCTAssertFalse(due(.never, age: 90_000))
        XCTAssertTrue(due(.always, age: 0, attempt: 0))
        XCTAssertTrue(due(.always, age: nil))
        XCTAssertFalse(due(.whenStale, age: 3599))
        XCTAssertTrue(due(.whenStale, age: 3600))
        XCTAssertFalse(due(.whenStale, age: 90_000, attempt: 300))
        XCTAssertTrue(due(.whenStale, age: 90_000, attempt: 3600))
        XCTAssertFalse(due(.whenStale, age: nil))
    }
}

final class QuotaHistoryTests: XCTestCase {
    /// Reset un dimanche à 15 h UTC ; `now` tombe au milieu de la semaine suivante.
    private let reset = Date(timeIntervalSince1970: 1_798_383_600)
    private func at(_ hours: Double) -> Date { reset.addingTimeInterval((hours - 168) * 3600) }
    private func hour(_ hours: Int) -> Int64 { Int64(reset.timeIntervalSince1970) / 3600 - 168 + Int64(hours) }
    private func share(_ h: QuotaHistory, _ hourly: [Int64: Double], _ hours: Range<Int>) -> Double {
        hours.reduce(0) { $0 + (h.perDollar[hour($1)] ?? 0) * (hourly[hour($1)] ?? 0) }
    }

    private func history(_ readings: [(Double, Double)], _ hourly: [Int64: Double], since: Double = 0, now: Double) throws -> QuotaHistory {
        try XCTUnwrap(QuotaHistory(readings: readings.map { QuotaReading(date: at($0.0), used: $0.1) }, reset: reset,
                                   hourly: hourly, since: at(since), now: at(now)))
    }

    func testRiseBetweenReadingsIsSplitByCost() throws {
        let hourly = [hour(1): 30.0, hour(2): 10.0, hour(20): 5.0]
        let h = try history([(10, 0.40), (30, 0.50)], hourly, now: 40)
        XCTAssertEqual(h.weeks.count, 1)
        XCTAssertEqual(share(h, hourly, 1..<2), 0.30, accuracy: 1e-9)
        XCTAssertEqual(share(h, hourly, 2..<3), 0.10, accuracy: 1e-9)
        XCTAssertEqual(share(h, hourly, 20..<21), 0.10, accuracy: 1e-9)
        XCTAssertEqual(h.weeks[0].used, 0.50, accuracy: 1e-9)
        XCTAssertFalse(h.weeks[0].isEstimated)
    }

    func testUsageDuringARoundedPlateauStillCounts() throws {
        let hourly = [hour(1): 10.0, hour(5): 1.0, hour(9): 9.0]
        let h = try history([(2, 0.10), (6, 0.10), (10, 0.20)], hourly, now: 11)
        XCTAssertGreaterThan(share(h, hourly, 5..<6), 0)
        XCTAssertEqual(share(h, hourly, 0..<11), 0.20, accuracy: 1e-9)
    }

    func testAfterTheLastReadingTheWeekRatioIsUsedAndCappedAtFull() throws {
        var hourly = [hour(1): 40.0, hour(20): 10.0]
        var h = try history([(10, 0.40)], hourly, now: 30)
        XCTAssertEqual(h.weeks[0].used, 0.50, accuracy: 1e-9)
        XCTAssertEqual(h.weeks[0].estimated, 0.10, accuracy: 1e-9)
        hourly[hour(20)] = 500
        h = try history([(10, 0.40)], hourly, now: 30)
        XCTAssertEqual(h.weeks[0].used, 1, accuracy: 1e-9)
        XCTAssertEqual(share(h, hourly, 0..<30), 1, accuracy: 1e-9)
    }

    func testWeekWithoutReadingIsEstimatedAndEachWeekRestartsAtZero() throws {
        let hourly = [hour(-100): 20.0, hour(1): 40.0]
        let h = try history([(10, 0.40)], hourly, since: -168, now: 12)
        XCTAssertEqual(h.weeks.count, 2)
        XCTAssertEqual(h.weeks[0].end, h.weeks[1].start)
        XCTAssertEqual(h.weeks[0].used, 0.20, accuracy: 1e-9)
        XCTAssertTrue(h.weeks[0].isEstimated)
        let usage = QuotaUsage(history: h, total: h.perDollar.reduce(into: [:]) { $0[$1.key] = $1.value * hourly[$1.key]! })
        let first = usage.cumulative(week: 0, step: 6, now: at(12)), second = usage.cumulative(week: 1, step: 6, now: at(12))
        XCTAssertEqual(try XCTUnwrap(first.last).total, 0.20, accuracy: 1e-9)
        XCTAssertEqual(second[0].total, 0)
        XCTAssertEqual(try XCTUnwrap(second.last).total, 0.40, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(second.last).date, at(12))
    }

    func testDropBetweenReadingsIsAnEarlyResetButRoundingIsNot() throws {
        let hourly = [hour(1): 10.0, hour(30): 10.0]
        var h = try history([(10, 0.60), (40, 0.10)], hourly, now: 41)
        XCTAssertEqual(h.weeks.count, 2)
        XCTAssertEqual(h.weeks.map(\.used), [0.60, 0.10])
        XCTAssertEqual(h.weeks[1].start, at(10))
        h = try history([(10, 0.60), (40, 0.59)], hourly, now: 41)
        XCTAssertEqual(h.weeks.count, 1)
        XCTAssertEqual(h.weeks[0].used, 0.60, accuracy: 1e-9)
    }

    /// Un relevé au milieu d'une heure : la part d'avant et celle d'après se complètent.
    func testReadingInsideAnHourKeepsTheTotal() throws {
        let hourly = [hour(1): 20.0]
        let h = try history([(1.5, 0.10), (3, 0.30)], hourly, now: 4)
        XCTAssertEqual(share(h, hourly, 1..<2), 0.30, accuracy: 1e-9)
    }

    func testRiseWithoutTranscriptIsKeptApart() throws {
        let hourly = [hour(20): 10.0]
        let h = try history([(10, 0.05), (30, 0.15)], hourly, now: 31)
        XCTAssertEqual(h.weeks[0].outside, [QuotaReading(date: at(10), used: 0.05)])
        XCTAssertEqual(share(h, hourly, 0..<31), 0.10, accuracy: 1e-9)
        XCTAssertEqual(h.weeks[0].used, 0.15, accuracy: 1e-9)
    }

    func testNothingWithoutReadingOrReset() {
        XCTAssertNil(QuotaHistory(readings: [], reset: reset, hourly: [:], since: at(0), now: at(1)))
        XCTAssertNil(QuotaHistory(readings: [QuotaReading(date: at(0), used: 0.1)], reset: nil, hourly: [:], since: at(0), now: at(1)))
    }

    func testFinePercent() {
        XCTAssertEqual(Fmt.finePercent(0), "–")
        XCTAssertTrue(Fmt.finePercent(0.0002).hasPrefix("< "))
        XCTAssertEqual(Fmt.finePercent(0.2345), Fmt.percent(0.2345))
        XCTAssertEqual(Fmt.finePercent(0.0731), 0.073.formatted(.percent.precision(.fractionLength(1))))
    }
}

final class UsageFormatTests: XCTestCase {
    /// Graduations : « 50 $ » et non « 50,0 $ » ; une valeur non entière garde la précision de `money`.
    func testAxisMoneyDropsUselessDecimals() {
        XCTAssertEqual(Fmt.money(50).filter(\.isNumber), "500")
        XCTAssertEqual(Fmt.axisMoney(50).filter(\.isNumber), "50")
        XCTAssertEqual(Fmt.axisMoney(5).filter(\.isNumber), "5")
        XCTAssertEqual(Fmt.axisMoney(0).filter(\.isNumber), "0")
        XCTAssertEqual(Fmt.axisMoney(2.5), Fmt.money(2.5))
        XCTAssertEqual(Fmt.axisMoney(-50), "−" + Fmt.axisMoney(50))
    }
}

extension UsageScannerTests {
    func testInsightsAddUpAndRankSessions() throws {
        try writeTwoProjects()
        let rep = try store.report(period: .month, scope: .all, now: Date(timeIntervalSince1970: 1_796_900_000))

        // Les profils heure / jour de semaine répartissent exactement le coût de la période.
        XCTAssertEqual(rep.hourProfile.count, 24)
        XCTAssertEqual(rep.weekdayProfile.count, 7)
        XCTAssertEqual(rep.hourProfile.reduce(0, +), rep.cost, accuracy: 1e-9)
        XCTAssertEqual(rep.weekdayProfile.reduce(0, +), rep.cost, accuracy: 1e-9)
        XCTAssertNotNil(rep.peakHour)

        // Les semaines couvrent le calendrier sans trou ; seule la dernière peut être partielle.
        let weeks = rep.weeks
        XCTAssertEqual(weeks.reduce(0) { $0 + $1.cost }, rep.days.reduce(0) { $0 + $1.cost }, accuracy: 1e-9)
        XCTAssertTrue(weeks.dropLast().allSatisfy { !$0.partial })
        XCTAssertEqual(rep.activeDays, rep.days.filter { $0.cost > 0 }.count)
        XCTAssertTrue((1...rep.activeDays).contains(rep.longestStreak))

        // Pas de moyenne glissante inventée avant l'historique : 4 semaines complètes depuis la première facturée.
        let firstBilled = try XCTUnwrap(weeks.firstIndex { $0.cost > 0 })
        let full = weeks.filter { !$0.partial }.count
        XCTAssertEqual(rep.rollingWeekly().count, max(full - firstBilled - 3, 0))
        XCTAssertTrue(rep.trendWeeks().count >= 8)
        XCTAssertGreaterThan(rep.trendWeeks().first { $0.cost > 0 }?.cost ?? 0, 0)

        // Deux sessions : 40,7 $ (atlas, subagent compris) et 10 $ (notes, dans la période).
        let costs = rep.countedSessions.map(\.cost).sorted(by: >)
        XCTAssertEqual(costs.count, 2)
        XCTAssertEqual(costs[0], 40.7, accuracy: 1e-6)
        XCTAssertEqual(costs[1], 10, accuracy: 1e-6)
        XCTAssertEqual(rep.medianSessionCost, 25.35, accuracy: 1e-6)
        XCTAssertEqual(rep.costShare(ofTopSessions: 0.5), 40.7 / 50.7, accuracy: 1e-9)
        XCTAssertEqual(rep.concentration.last?.y ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(rep.concentration.count, 3)

        // Histogramme en demi-décades : 10 $ dans [10, 30), 40,7 $ dans [30, 100), rien de vide aux bords.
        let bins = rep.sessionHistogram
        XCTAssertEqual(bins.map(\.low), [10, 30])
        XCTAssertEqual(bins.map(\.count), [1, 1])
        XCTAssertEqual(bins.reduce(0) { $0 + $1.cost }, 50.7, accuracy: 1e-6)

        XCTAssertEqual(rep.subCallShare, 1.0 / 4.0, accuracy: 1e-9)
        XCTAssertEqual(rep.costWithoutCache, rep.cost + 3.8, accuracy: 1e-9)
        XCTAssertEqual(rep.pricePerMTok, rep.cost / rep.totalTokens * 1e6, accuracy: 1e-9)
    }
}

final class TreemapTests: XCTestCase {
    func testAreasAreProportionalAndTilesStayInside() {
        let rect = CGRect(x: 10, y: 20, width: 400, height: 160)
        let values: [Double] = [519, 475, 181, 75, 73, 339]
        let tiles = Treemap.squarify(values, in: rect)
        XCTAssertEqual(tiles.count, values.count)
        let total = values.reduce(0, +)
        for (v, t) in zip(values, tiles) {
            XCTAssertEqual(Double(t.width * t.height), v / total * Double(rect.width * rect.height), accuracy: 0.01)
            XCTAssertTrue(rect.insetBy(dx: -0.001, dy: -0.001).contains(t), "\(t) déborde de \(rect)")
        }
        // Aucun chevauchement entre tuiles.
        for i in tiles.indices {
            for j in tiles.indices where j > i {
                let overlap = tiles[i].intersection(tiles[j])
                XCTAssertLessThan(overlap.isNull ? 0 : overlap.width * overlap.height, 0.01)
            }
        }
    }

    func testNullValuesKeepTheirRankAsZeroRects() {
        let tiles = Treemap.squarify([4, 0, 2, -1, 2], in: CGRect(x: 0, y: 0, width: 80, height: 40))
        XCTAssertEqual(tiles[1], .zero)
        XCTAssertEqual(tiles[3], .zero)
        XCTAssertEqual(tiles[0].width * tiles[0].height, 1_600, accuracy: 0.01)
        XCTAssertEqual(tiles[2].width * tiles[2].height, 800, accuracy: 0.01)
        XCTAssertEqual(Treemap.squarify([0, 0], in: CGRect(x: 0, y: 0, width: 10, height: 10)), [.zero, .zero])
        XCTAssertEqual(Treemap.squarify([1], in: .zero), [.zero])
    }
}
