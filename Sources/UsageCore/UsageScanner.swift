import Foundation

/// Agrège l'usage des transcripts Claude Code dans `UsageStore`, en ne relisant que les octets nouveaux.
enum UsageScanner {
    struct Stats: Sendable {
        var files = 0
        var filesRead = 0
        var bytes: Int64 = 0
        var calls = 0
        var duplicates = 0
        var seconds: Double = 0
    }

    static let rulesVersion = "usage-\(UsagePricing.version)"
    static var quotaURL: URL { AppIdentity.claudeConfigDir.appending(path: "state/rate-limits.json") }

    /// D'où vient le quota 5 h / 7 j. Claude Code le met en cache dans sa config globale (CLI et extensions
    /// d'éditeur) mais peut rester des jours sans le rafraîchir ; la statusline ne le reçoit que dans le CLI en
    /// terminal ; Claude Desktop tient ses propres relevés. Le plus récent gagne.
    enum QuotaSource: Sendable {
        /// `state/rate-limits.json`, écrit par la statusline.
        case statusline(URL)
        /// `cachedUsageUtilization` de `.claude.json`, tenu à jour par Claude Code.
        case claudeCache(URL)
        /// `plan-usage-history.json` de Claude Desktop, pour l'organisation connectée dans `.claude.json`.
        case claudeDesktop(history: URL, config: URL)

        static var defaults: [QuotaSource] {
            [.statusline(quotaURL), .claudeCache(AppIdentity.claudeGlobalConfig),
             .claudeDesktop(history: AppIdentity.claudeDesktopUsage, config: AppIdentity.claudeGlobalConfig)]
        }

        /// Tous les relevés connus de la source : l'historique de Claude Desktop, sinon le dernier.
        func readings() -> [UsageQuota] {
            if case .claudeDesktop(let history, let config) = self { return desktopReadings(history, config: config) }
            return read().map { [$0] } ?? []
        }

        func read() -> UsageQuota? {
            switch self {
            case .statusline(let url): readQuota(url)
            case .claudeCache(let url): readCachedUsage(url)
            case .claudeDesktop(let history, let config): readDesktopUsage(history, config: config)
            }
        }
    }

    static func latestQuota(_ sources: [QuotaSource]) -> UsageQuota? {
        let readings = sources.compactMap { $0.read() }.sorted { $0.capturedAt > $1.capturedAt }
        guard let latest = readings.first else { return nil }
        return readings.dropFirst().reduce(latest) { $0.fillingResets(from: $1) }
    }

    static func updateQuota(store: UsageStore, sources: [QuotaSource] = QuotaSource.defaults) throws {
        try store.recordQuota(sources.flatMap { $0.readings() })
        guard let quota = latestQuota(sources) else { return }
        try store.setMeta("quota", String(decoding: try JSONEncoder.usage.encode(quota), as: UTF8.self))
    }

    @discardableResult
    static func scan(root: URL = TranscriptImporter.defaultRoot, store: UsageStore,
                     quotaSources: [QuotaSource] = QuotaSource.defaults, now: Date = .now) throws -> Stats {
        let start = Date.now
        if try store.meta("rules") != rulesVersion {
            try store.reset()
            try store.setMeta("rules", rulesVersion)
        }
        try store.repriceUnpriced()
        var stats = Stats()
        let known = try store.fileOffsets()
        let rootPath = root.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
            throw StoreError.sqlite(String(localized: "dossier illisible : \(rootPath)"))
        }
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, let size = values.fileSize.map(Int64.init) else { continue }
            stats.files += 1
            let path = url.standardizedFileURL.path
            var offset = known[path]?.offset ?? 0
            if let k = known[path], k.size == size { continue }
            if offset > size { offset = 0 } // fichier réécrit : le dédoublonnage évite le double compte
            let rel = path.dropFirst(rootPath.count + 1).split(separator: "/").map(String.init)
            try scanFile(url: url, rel: rel, offset: offset, size: size, store: store, stats: &stats)
        }
        try store.classifySessions(isHuman)
        try store.setMeta("last_scan", String(now.timeIntervalSince1970))
        try updateQuota(store: store, sources: quotaSources)
        stats.seconds = Date.now.timeIntervalSince(start)
        return stats
    }

    /// Même règle que `cc-usage --human` ; les subagents suivent leur session parente (même `sid`).
    static func isHuman(_ s: SessionMeta) -> Bool {
        if let e = s.entry, TranscriptImporter.autoEntrypoints.contains(e) { return false }
        if TranscriptImporter.autoProjects.contains(where: s.dir.contains) { return false }
        if let p = s.firstPrompt, TranscriptImporter.routinePrompts.contains(where: p.hasPrefix) { return false }
        return true
    }

    // MARK: Un fichier

    private static let usageMark = Data(#""usage""#.utf8)
    private static let assistantMark = Data(#""type":"assistant""#.utf8)
    private static let userMark = Data(#""type":"user""#.utf8)
    private static let toolResultMark = Data(#""type":"tool_result""#.utf8)
    private static let entrypointMark = Data(#""entrypoint""#.utf8)

    private static func scanFile(url: URL, rel: [String], offset: Int64, size: Int64, store: UsageStore, stats: inout Stats) throws {
        // rel : [fichier] · [dossier, fichier] · [dossier, sid, "subagents", fichier]
        let isSub = rel.contains("subagents")
        let dir = rel.count > 1 ? rel[0] : ""
        let sid = isSub && rel.count > 2 ? rel[1] : String(rel.last!.dropLast(".jsonl".count))

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        guard let data = try handle.read(upToCount: Int(size - offset)), !data.isEmpty,
              let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else { return }
        // Seules les lignes complètes comptent : une ligne en cours d'écriture sera relue au scan suivant.
        let complete = data[data.startIndex...lastNewline]
        stats.filesRead += 1
        stats.bytes += Int64(complete.count)

        var meta = SessionMeta(dir: dir)
        var calls: [(hash: Int64?, key: UsageKey, call: UsagePricing.Call)] = []
        for line in complete.split(separator: UInt8(ascii: "\n")) {
            if line.range(of: usageMark) != nil && line.range(of: assistantMark) != nil {
                if let c = parseCall(line, sid: sid, sub: isSub) { calls.append(c) }
                continue
            }
            guard !isSub else { continue }
            let wantsEntry = meta.entry == nil && line.range(of: entrypointMark) != nil
            let isUser = meta.firstPrompt == nil && line.range(of: userMark) != nil && line.range(of: toolResultMark) == nil
            guard wantsEntry || isUser,
                  let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            if meta.entry == nil { meta.entry = obj["entrypoint"] as? String }
            if meta.started == nil, let ts = obj["timestamp"] as? String { meta.started = parseTimestamp(ts) }
            guard isUser, obj["type"] as? String == "user", obj["isMeta"] as? Bool != true,
                  let raw = TranscriptImporter.promptText((obj["message"] as? [String: Any])?["content"]) else { continue }
            let text = TranscriptImporter.clean(raw)
            guard !text.isEmpty, !TranscriptImporter.notPrompt.contains(where: text.hasPrefix) else { continue }
            meta.firstPrompt = String(text.prefix(400))
            meta.project = TranscriptImporter.projectName(cwd: obj["cwd"] as? String, projectDir: dir)
        }

        let seenBefore = try store.alreadySeen(calls.compactMap(\.hash))
        var seenNow = Set<Int64>()
        var rows: [UsageKey: UsageRow] = [:]
        for c in calls {
            if let h = c.hash {
                guard !seenBefore.contains(h), seenNow.insert(h).inserted else { stats.duplicates += 1; continue }
            }
            stats.calls += 1
            var row = rows[c.key] ?? UsageRow()
            row.calls += 1
            row.input += c.call.input
            row.cacheWrite5m += c.call.cacheWrite5m
            row.cacheWrite1h += c.call.cacheWrite1h
            row.cacheRead += c.call.cacheRead
            row.output += c.call.output
            if let cost = UsagePricing.cost(model: c.key.model, call: c.call) {
                row.costInput += cost.input
                row.costCacheWrite += cost.cacheWrite
                row.costCacheRead += cost.cacheRead
                row.costOutput += cost.output
            } else {
                row.priced = false
            }
            row.contextSum += c.call.context
            row.contextMax = max(row.contextMax, c.call.context)
            if c.call.context > UsagePricing.contextWarning { row.contextOver += 1 }
            rows[c.key] = row
        }
        let sessions: [String: SessionMeta] = isSub ? [:] : [sid: meta]
        try store.commit(path: url.standardizedFileURL.path, offset: offset + Int64(complete.count), size: size,
                         rows: rows, seen: Array(seenNow), sessions: sessions)
    }

    private static func parseCall(_ line: Data, sid: String, sub: Bool) -> (hash: Int64?, key: UsageKey, call: UsagePricing.Call)? {
        guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              obj["type"] as? String == "assistant",
              let msg = obj["message"] as? [String: Any],
              let u = msg["usage"] as? [String: Any],
              let model = msg["model"] as? String, model != "<synthetic>",
              let ts = (obj["timestamp"] as? String).flatMap(parseTimestamp) else { return nil }
        func n(_ d: [String: Any]?, _ k: String) -> Int64 { (d?[k] as? NSNumber)?.int64Value ?? 0 }
        let created = n(u, "cache_creation_input_tokens")
        let oneHour = n(u["cache_creation"] as? [String: Any], "ephemeral_1h_input_tokens")
        let call = UsagePricing.Call(
            input: n(u, "input_tokens"), cacheWrite5m: created - oneHour, cacheWrite1h: oneHour,
            cacheRead: n(u, "cache_read_input_tokens"), output: n(u, "output_tokens"),
            fast: u["speed"] as? String == "fast"
        )
        // Le streaming écrit plusieurs lignes par message, et une session reprise recopie l'historique :
        // ccusage dédoublonne sur message.id + requestId, on fait de même.
        var hash: Int64?
        if let mid = msg["id"] as? String, let rid = obj["requestId"] as? String { hash = fnv1a("\(mid):\(rid)") }
        return (hash, UsageKey(hour: Int64(ts.timeIntervalSince1970) / 3600, sid: sid, sub: sub, model: model), call)
    }

    static func fnv1a(_ s: String) -> Int64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return Int64(bitPattern: h)
    }

    /// `2026-12-10T09:20:09.432Z` → Date, sans formateur (100k appels par scan complet).
    static func parseTimestamp(_ s: String) -> Date? {
        let u = Array(s.utf8)
        guard u.count >= 19, u[4] == 45, u[7] == 45, u[10] == 84 else { return nil }
        func num(_ a: Int, _ b: Int) -> Int32? {
            var v: Int32 = 0
            for i in a..<b { guard (48...57).contains(u[i]) else { return nil }; v = v * 10 + Int32(u[i] - 48) }
            return v
        }
        guard let y = num(0, 4), let mo = num(5, 7), let d = num(8, 10), let h = num(11, 13), let mi = num(14, 16), let se = num(17, 19)
        else { return nil }
        var t = tm()
        t.tm_year = y - 1900; t.tm_mon = mo - 1; t.tm_mday = d; t.tm_hour = h; t.tm_min = mi; t.tm_sec = se
        let epoch = timegm(&t)
        // Fuseau explicite autre que Z : rare dans les transcripts, on délègue au formateur.
        if u.count > 19, u.last != 90 { return TranscriptImporter.parseDate(s) }
        return Date(timeIntervalSince1970: TimeInterval(epoch))
    }

    /// `~/.claude/state/rate-limits.json`, écrit par la statusline quand Claude Code reçoit `rate_limits`.
    static func readQuota(_ url: URL) -> UsageQuota? {
        guard let data = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func window(_ key: String) -> UsageQuota.Window? {
            guard let w = obj[key] as? [String: Any], let pct = (w["used_percentage"] as? NSNumber)?.doubleValue else { return nil }
            let reset: Date? = switch w["resets_at"] {
            case let n as NSNumber: Date(timeIntervalSince1970: n.doubleValue)
            case let s as String: Double(s).map(Date.init(timeIntervalSince1970:)) ?? TranscriptImporter.parseDate(s)
            default: nil
            }
            return .init(usedPercentage: pct, resetsAt: reset)
        }
        let captured = (obj["ts"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? .distantPast
        return UsageQuota(capturedAt: captured, fiveHour: window("five_hour"), sevenDay: window("seven_day"))
    }

    /// `cachedUsageUtilization` de `.claude.json` : `{fetchedAtMs, utilization: {five_hour: {utilization,
    /// utilization_precise, resets_at (ISO 8601)}, seven_day: …}}`. Format interne de Claude Code, non documenté :
    /// une forme inattendue donne `nil` (pas de quota affiché), jamais une valeur inventée.
    static func readCachedUsage(_ url: URL) -> UsageQuota? {
        guard let data = try? Data(contentsOf: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cache = root["cachedUsageUtilization"] as? [String: Any],
              let fetched = (cache["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let usage = cache["utilization"] as? [String: Any] else { return nil }
        func window(_ key: String) -> UsageQuota.Window? {
            guard let w = usage[key] as? [String: Any],
                  let pct = ((w["utilization_precise"] ?? w["utilization"]) as? NSNumber)?.doubleValue else { return nil }
            let reset: Date? = switch w["resets_at"] {
            case let s as String: TranscriptImporter.parseDate(s)
            case let n as NSNumber: Date(timeIntervalSince1970: n.doubleValue)
            default: nil
            }
            return .init(usedPercentage: pct, resetsAt: reset)
        }
        let quota = UsageQuota(capturedAt: Date(timeIntervalSince1970: fetched / 1000),
                               fiveHour: window("five_hour"), sevenDay: window("seven_day"))
        return quota.fiveHour == nil && quota.sevenDay == nil ? nil : quota
    }

    /// Relevés de Claude Desktop : `{samples: [{t (ms), org, u: {fh, sd}}]}`, sans heure de reset. Format interne
    /// non documenté : une forme inattendue, ou aucun relevé de l'organisation connectée, ne donne rien.
    static func readDesktopUsage(_ history: URL, config: URL) -> UsageQuota? {
        desktopReadings(history, config: config).max { $0.capturedAt < $1.capturedAt }
    }

    static func desktopReadings(_ history: URL, config: URL) -> [UsageQuota] {
        func object(_ url: URL) -> [String: Any]? {
            (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        }
        guard let org = (object(config)?["oauthAccount"] as? [String: Any])?["organizationUuid"] as? String,
              let samples = object(history)?["samples"] as? [[String: Any]] else { return [] }
        return samples.compactMap { s -> UsageQuota? in
            guard s["org"] as? String == org, let t = (s["t"] as? NSNumber)?.doubleValue, let u = s["u"] as? [String: Any] else { return nil }
            func window(_ key: String) -> UsageQuota.Window? {
                (u[key] as? NSNumber).map { .init(usedPercentage: $0.doubleValue, resetsAt: nil) }
            }
            let quota = UsageQuota(capturedAt: Date(timeIntervalSince1970: t / 1000), fiveHour: window("fh"), sevenDay: window("sd"))
            return quota.fiveHour == nil && quota.sevenDay == nil ? nil : quota
        }
    }
}
