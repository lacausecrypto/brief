import XCTest

final class ForecastTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// 13 décembre 2026, 12 h UTC (un dimanche).
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 12))! }
    private var today: Date { cal.startOfDay(for: now) }

    private func date(_ day: Int, _ hour: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }

    /// `n` jours finissant aujourd'hui ; `cost(i, date)` donne le coût du jour (aujourd'hui : la partie écoulée).
    private func input(days n: Int = 120, history: Date? = nil, hourly: [Double]? = nil,
                       cost: (Int, Date) -> Double) -> ForecastInput {
        let days = (0..<n).map { i -> DayStat in
            let d = cal.date(byAdding: .day, value: i - n + 1, to: today)!
            return DayStat(date: d, cost: cost(i, d))
        }
        // Par défaut 1 $ par heure écoulée ; l'heure en cours (12 h) n'a encore rien coûté.
        let h = hourly ?? Array(repeating: 1.0, count: 167) + [0]
        return ForecastInput(days: days, hourly: h, hourShape: Array(repeating: 1, count: 24),
                             historyStart: history ?? days[0].date, now: now, calendar: cal)
    }

    /// 24 $ par jour, et 12 $ aujourd'hui à midi.
    private var steady: ForecastInput { input { i, _ in i == 119 ? 12 : 24 } }

    func testHorizonsAreCalendarPeriods() {
        XCTAssertEqual(ForecastHorizon.day.interval(containing: now, calendar: cal), DateInterval(start: date(13), end: date(14)))
        XCTAssertEqual(ForecastHorizon.week.interval(containing: now, calendar: cal), DateInterval(start: date(7), end: date(14)), "semaine du lundi")
        XCTAssertEqual(ForecastHorizon.month.interval(containing: now, calendar: cal).duration, 31 * 86_400)
        let q = ForecastHorizon.quarter.interval(containing: now, calendar: cal)
        XCTAssertEqual(cal.component(.month, from: q.start), 10)
        XCTAssertEqual(ForecastHorizon(.half), .quarter)
        XCTAssertEqual(ForecastHorizon.month.budget(monthly: 600, interval: q), 600)
        XCTAssertEqual(ForecastHorizon.quarter.budget(monthly: 600, interval: q), 1_800)
        XCTAssertEqual(ForecastHorizon.week.budget(monthly: 600, interval: DateInterval(start: date(7), end: date(14))), 600 * 7 / 30.4375, accuracy: 1e-9)
    }

    func testSteadyRateProjectsExactlyWithNoGapAndPerfectBacktest() throws {
        let f = try XCTUnwrap(UsageForecast.make(steady, horizon: .month))
        XCTAssertEqual(f.rate, 24, accuracy: 1e-9)
        XCTAssertEqual(f.actualNow, 12 * 24 + 12, accuracy: 1e-9)
        // Rythme constant : tous les tirages valent 24 $/j, le cône est une ligne qui finit à 31 × 24.
        XCTAssertEqual(f.end.low, 744, accuracy: 1e-6)
        XCTAssertEqual(f.end.median, 744, accuracy: 1e-6)
        XCTAssertEqual(f.end.high, 744, accuracy: 1e-6)
        XCTAssertEqual(f.end.mean, 744, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(f.planNow), 300, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(f.gap), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(f.plan?.last?.value), 744, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(f.previous?.last?.value), 30 * 24, accuracy: 1e-6, "novembre complet, pas pour pas")
        let acc = try XCTUnwrap(f.accuracy)
        XCTAssertEqual(acc.error, 0, accuracy: 1e-9)
        XCTAssertEqual(acc.coverage, 1)
        XCTAssertEqual(acc.count, 56)
        XCTAssertTrue(f.convergence.allSatisfy { abs($0.median - 744) < 1e-6 }, "la fin prévue ne bouge pas quand le rythme ne bouge pas")
    }

    func testDayHorizonIsHourlyAndUsesTheDayShape() throws {
        let f = try XCTUnwrap(UsageForecast.make(steady, horizon: .day))
        XCTAssertEqual(f.actual.count, 13, "minuit, 11 bornes d'heure, maintenant")
        XCTAssertEqual(f.actualNow, 12, accuracy: 1e-9)
        XCTAssertEqual(f.end.median, 24, accuracy: 1e-6, "la moitié d'une journée uniforme reste à venir")
        XCTAssertEqual(f.cone.count, 13)
        XCTAssertEqual(try XCTUnwrap(f.previous?.last?.value), 24, accuracy: 1e-6, "hier, heure par heure")
    }

    func testBudgetCrossings() throws {
        let f = try XCTUnwrap(UsageForecast.make(steady, horizon: .month))
        // 300 $ à midi le 13 ; il manque 300 $ à 24 $/j : 12,5 jours → le 26 à 0 h.
        let over = f.budget(monthly: 600)
        guard case .projected(let d) = over.crossing else { return XCTFail("\(over.crossing)") }
        XCTAssertEqual(d.timeIntervalSince(date(26)), 0, accuracy: 60)
        XCTAssertEqual(over.probability, 1)
        XCTAssertEqual(over.level, .critical)
        XCTAssertEqual(try XCTUnwrap(over.perDay), 300 / 18.5, accuracy: 1e-9)

        let under = f.budget(monthly: 800)
        XCTAssertEqual(under.crossing, .none)
        XCTAssertEqual(under.probability, 0)
        XCTAssertEqual(under.level, .normal)

        // 192 $ au 9 à 0 h, 216 $ au 10 : 200 $ franchis le 9 à 8 h.
        let past = f.budget(monthly: 200)
        guard case .already(let a) = past.crossing else { return XCTFail("\(past.crossing)") }
        XCTAssertEqual(a.timeIntervalSince(date(9, 8)), 0, accuracy: 60)
        XCTAssertNil(past.perDay)
    }

    func testShortHistoryGivesNoForecast() {
        let short = input(history: cal.date(byAdding: .day, value: -2, to: today)) { _, _ in 10 }
        XCTAssertNil(UsageForecast.make(short, horizon: .week))
        XCTAssertNil(ForecastModel(input: short, before: short.today))
        let enough = input(history: cal.date(byAdding: .day, value: -3, to: today)) { _, _ in 10 }
        XCTAssertNotNil(UsageForecast.make(enough, horizon: .week))
        XCTAssertNil(UsageForecast.make(enough, horizon: .week)?.plan, "pas d'historique avant lundi : pas de plan inventé")
    }

    func testModelNeverSeesTheFuture() throws {
        let a = input { i, _ in Double(i % 5) * 7 }
        let b = input { i, _ in i >= 80 ? 1_000 : Double(i % 5) * 7 }
        let ma = try XCTUnwrap(ForecastModel(input: a, before: 80))
        let mb = try XCTUnwrap(ForecastModel(input: b, before: 80))
        XCTAssertEqual(ma.rate, mb.rate)
        XCTAssertEqual(ma.weekday, mb.weekday)
        XCTAssertGreaterThan(try XCTUnwrap(ForecastModel(input: b, before: 81)).rate, ma.rate)
    }

    func testRecentDaysWeighMoreAndWeekdaysAreLearned() throws {
        // Rythme qui double il y a une semaine : la moyenne pondérée suit plus vite qu'une moyenne simple.
        let jump = input { i, _ in i >= 112 ? 40 : 20 }
        let m = try XCTUnwrap(ForecastModel(input: jump, before: jump.today))
        XCTAssertGreaterThan(m.rate, 20 + 20 * 7 / 28.0)
        XCTAssertLessThan(m.rate, 40)

        // Lundis chargés pendant 8 semaines.
        let mondays = input { _, d in self.cal.component(.weekday, from: d) == 2 ? 100 : 10 }
        let w = try XCTUnwrap(ForecastModel(input: mondays, before: mondays.today))
        XCTAssertGreaterThan(w.weekday[0], 2 * w.weekday[1])
        XCTAssertEqual(w.weekday.reduce(0, +) / 7, 1, accuracy: 1e-9)
    }

    func testBandCoversAboutEightyPercentOnNoisyDays() throws {
        var rng = SplitMix64(seed: 42)
        let costs = (0..<180).map { _ in -30 * log(1 - rng.unit()) }
        let noisy = input(days: 180) { i, _ in costs[i] }
        let f = try XCTUnwrap(UsageForecast.make(noisy, horizon: .month))
        let acc = try XCTUnwrap(f.accuracy)
        XCTAssertEqual(acc.count, 56)
        XCTAssertGreaterThan(acc.coverage, 0.6)
        XCTAssertLessThan(acc.coverage, 0.97)
        XCTAssertLessThan(f.end.low, f.end.median)
        XCTAssertLessThan(f.end.median, f.end.high)
        XCTAssertTrue(zip(f.cone, f.cone.dropFirst()).allSatisfy { $0.median <= $1.median }, "un cumul ne redescend pas")
        // Même entrée, même cône : le tirage est déterministe.
        XCTAssertEqual(UsageForecast.make(noisy, horizon: .month)?.end.high, f.end.high)
    }

    func testBlocksKeepBusyWeeksBusy() throws {
        // Usage par régimes : un niveau tiré par semaine (log-normal), du bruit par jour. Un tirage jour par jour
        // indépendant donnerait une fourchette à 7 jours bien trop étroite ; les blocs gardent l'écart entre semaines.
        var rng = SplitMix64(seed: 7)
        func normal() -> Double { sqrt(-2 * log(1 - rng.unit())) * cos(2 * .pi * rng.unit()) }
        var costs: [Double] = []
        while costs.count < 180 {
            let level = 40 * exp(0.6 * normal())
            for _ in 0..<7 { costs.append(level * exp(0.3 * normal())) }
        }
        let regimes = input(days: 180) { i, _ in costs[i] }
        let acc = try XCTUnwrap(UsageForecast.make(regimes, horizon: .month)?.accuracy)
        XCTAssertGreaterThan(acc.coverage, 0.55)
    }

    func testQuotaProjection() throws {
        // Fenêtre 7 j commencée il y a 5 jours pile : 120 h à 1 $, reset dans 48 h.
        let reset = cal.date(byAdding: .hour, value: 48, to: now)!
        let calm = UsageQuota.Gauge(span: .sevenDay, used: 0.5, elapsed: 5.0 / 7, resetsAt: reset)
        let q = try XCTUnwrap(QuotaForecast.make(calm, input: steady))
        XCTAssertTrue(q.calibrated)
        XCTAssertEqual(try XCTUnwrap(q.past.last?.value), 0.5, accuracy: 1e-9)
        XCTAssertEqual(q.atReset.median, 0.5 + 48 * 0.5 / 120, accuracy: 1e-6)
        XCTAssertNil(q.crossing)
        XCTAssertEqual(q.probability, 0)

        // 90 % déjà : il reste 10 % = 13,33 $ à 1 $/h.
        let tight = UsageQuota.Gauge(span: .sevenDay, used: 0.9, elapsed: 5.0 / 7, resetsAt: reset)
        let t = try XCTUnwrap(QuotaForecast.make(tight, input: steady))
        let c = try XCTUnwrap(t.crossing)
        XCTAssertEqual(c.timeIntervalSince(now) / 3600, 0.1 / (0.9 / 120), accuracy: 0.05)
        XCTAssertEqual(t.probability, 1)
        XCTAssertEqual(t.level, .critical)

        // Rien dépensé dans la fenêtre : prolongation linéaire, signalée comme non calée.
        let idle = input(hourly: Array(repeating: 0, count: 168)) { i, _ in i == 119 ? 0 : 24 }
        let l = try XCTUnwrap(QuotaForecast.make(calm, input: idle))
        XCTAssertFalse(l.calibrated)
        XCTAssertEqual(l.atReset.median, 0.5 + 0.5 / (120 * 3600) * 48 * 3600, accuracy: 1e-6)

        XCTAssertNil(QuotaForecast.make(UsageQuota.Gauge(span: .fiveHour, used: 0.2, elapsed: nil, resetsAt: nil), input: steady))
    }

    func testAlertsKeyedByPeriodAndWindow() throws {
        let f = try XCTUnwrap(UsageForecast.make(steady, horizon: .month))
        let reset = cal.date(byAdding: .hour, value: 48, to: now)!
        let tight = try XCTUnwrap(QuotaForecast.make(UsageQuota.Gauge(span: .sevenDay, used: 0.9, elapsed: 5.0 / 7, resetsAt: reset), input: steady))
        let alerts = ForecastAlert.evaluate(month: f, monthlyBudget: 600, quotas: [tight], calendar: cal)
        XCTAssertEqual(alerts.map(\.key), ["budget-2026-12", "quota-7d-\(Int(reset.timeIntervalSince1970))"])
        XCTAssertTrue(alerts.allSatisfy { $0.level == .critical && !$0.title.isEmpty })
        XCTAssertEqual(ForecastAlert.evaluate(month: f, monthlyBudget: 2_000, quotas: [], calendar: cal), [])
        XCTAssertEqual(ForecastAlert.evaluate(month: f, monthlyBudget: nil, quotas: [], calendar: cal), [])
    }

    /// Une notification par clé : le rafraîchissement suivant ne renvoie rien, un warning ne notifie pas,
    /// et la mémoire des clés envoyées reste bornée.
    func testEachAlertNotifiesOnce() throws {
        let f = try XCTUnwrap(UsageForecast.make(steady, horizon: .month))
        let alerts = ForecastAlert.evaluate(month: f, monthlyBudget: 600, quotas: [], calendar: cal)
        let first = ForecastAlert.unsent(alerts, sent: [])
        XCTAssertEqual(first.fresh.map(\.key), ["budget-2026-12"])
        let second = ForecastAlert.unsent(alerts, sent: first.sent)
        XCTAssertEqual(second.fresh, [])
        XCTAssertEqual(second.sent, first.sent)

        let warning = ForecastAlert(key: "quota-5h-1", level: .warning, title: "", body: "")
        XCTAssertEqual(ForecastAlert.unsent([warning], sent: []).fresh, [])

        let old = (0..<40).map { "k\($0)" }
        let bounded = ForecastAlert.unsent(alerts, sent: old)
        XCTAssertEqual(bounded.sent.count, 40)
        XCTAssertEqual(bounded.sent.first, "k1")
        XCTAssertEqual(bounded.sent.last, "budget-2026-12")
    }
}

/// La surveillance des transcripts : rien sans écriture, un rappel après une écriture, rien après l'arrêt.
@MainActor
final class TranscriptWatcherTests: XCTestCase {
    func testFiresOnWriteOnlyWhileRunning() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("watcher-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("p", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Le dossier des transcripts existe bien avant la fenêtre : sa création ne doit pas compter.
        try await Task.sleep(for: .seconds(2))

        var calls = 0
        var fired: XCTestExpectation?
        let watcher = TranscriptWatcher(latency: 0.5) {
            calls += 1
            fired?.fulfill()
        }
        try watcher.start(root)
        XCTAssertTrue(watcher.isRunning)

        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(calls, 0, "aucun rappel sans écriture")

        let expectation = expectation(description: "écriture vue")
        expectation.assertForOverFulfill = false
        fired = expectation
        try Data("{}\n".utf8).write(to: project.appendingPathComponent("s.jsonl"))
        await fulfillment(of: [expectation], timeout: 5)

        watcher.stop()
        XCTAssertFalse(watcher.isRunning)
        let before = calls
        try Data("{}\n".utf8).write(to: project.appendingPathComponent("t.jsonl"))
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(calls, before, "aucun rappel après l'arrêt")
    }
}
