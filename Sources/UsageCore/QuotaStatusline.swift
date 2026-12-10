import Foundation

/// Quota 5 h / 7 j : Claude Code ne le transmet qu'à la statusline (`rate_limits` dans son JSON d'entrée).
/// L'activer branche un petit script, sans jq, qui écrit `state/rate-limits.json` pour `UsageScanner.readQuota`
/// puis affiche la statusline d'avant. La statusline d'avant est gardée à côté ; « Retirer » la remet.
enum QuotaStatusline {
    enum Feed: Equatable {
        /// Rien n'écrit le quota.
        case absent
        /// La statusline de l'utilisateur l'écrit déjà : on n'y touche pas.
        case existing
        /// Notre script est branché.
        case ours
    }

    struct Paths {
        let config: URL
        var settings: URL { config.appending(path: "settings.json") }
        var script: URL { config.appending(path: "usage-claude-statusline.sh") }
        var saved: URL { config.appending(path: "usage-claude-statusline.json") }
        var backup: URL { config.appending(path: "settings.json.usage-claude.bak") }
        var quota: URL { config.appending(path: "state/rate-limits.json") }

        static var current: Paths { Paths(config: AppIdentity.claudeConfigDir) }
    }

    enum Failure: LocalizedError, Equatable {
        case unreadableSettings(String)
        case notOurs
        case missingSaved

        var errorDescription: String? {
            switch self {
            case .unreadableSettings(let m): String(localized: "Réglages de Claude Code illisibles, rien n'a été modifié : \(m)")
            case .notOurs: String(localized: "La statusline a été changée depuis : Usage Claude n'y touche plus.")
            case .missingSaved: String(localized: "Statusline d'origine introuvable : rien n'a été modifié.")
            }
        }
    }

    // MARK: État

    static func feed(_ p: Paths) throws -> Feed {
        guard let command = try statusLine(in: readSettings(p))?["command"] as? String else { return .absent }
        if command == quotedScript(p) { return .ours }
        return mentionsQuotaFile(command) ? .existing : .absent
    }

    /// La commande, ou le script qu'elle lance (premier mot), parle de `rate-limits.json`.
    static func mentionsQuotaFile(_ command: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        if command.contains("rate-limits.json") { return true }
        guard let first = command.split(separator: " ").first else { return false }
        let path = String(first)
            .trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
            .replacingOccurrences(of: "${HOME}", with: home.path)
            .replacingOccurrences(of: "$HOME", with: home.path)
        let expanded = path.hasPrefix("~/") ? home.path + path.dropFirst(1) : path
        guard let data = FileManager.default.contents(atPath: expanded), data.count < 1_000_000 else { return false }
        return String(decoding: data, as: UTF8.self).contains("rate-limits.json")
    }

    // MARK: Activer, retirer

    static func install(_ p: Paths) throws {
        var settings = try readSettings(p)
        if try feed(p) == .ours { return }
        let previous = statusLine(in: settings)
        let fm = FileManager.default
        try fm.createDirectory(at: p.config, withIntermediateDirectories: true)
        if fm.fileExists(atPath: p.settings.path) {
            if fm.fileExists(atPath: p.backup.path) { try fm.removeItem(at: p.backup) }
            try fm.copyItem(at: p.settings, to: p.backup)
        }
        // `null` quand il n'y avait pas de statusline : « Retirer » supprime alors la clé.
        let saved: Any = previous.map { $0 as Any } ?? NSNull()
        try json(["previous": saved]).write(to: p.saved, options: .atomic)
        try Data(script(previous: previous?["command"] as? String, quota: p.quota).utf8).write(to: p.script, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p.script.path)
        var line = previous ?? [:]
        line["type"] = "command"
        line["command"] = quotedScript(p)
        settings["statusLine"] = line
        try json(settings).write(to: p.settings, options: .atomic)
    }

    static func remove(_ p: Paths) throws {
        guard try feed(p) == .ours else { throw Failure.notOurs }
        var settings = try readSettings(p)
        guard let data = FileManager.default.contents(atPath: p.saved.path),
              let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.missingSaved }
        if let previous = saved["previous"] as? [String: Any] {
            settings["statusLine"] = previous
        } else {
            settings.removeValue(forKey: "statusLine")
        }
        try json(settings).write(to: p.settings, options: .atomic)
        try FileManager.default.removeItem(at: p.script)
        try FileManager.default.removeItem(at: p.saved)
    }

    // MARK: Script

    /// `sh` et `/usr/bin/plutil` seulement : lus champ par champ, un `null` voisin ne fait rien échouer.
    static func script(previous: String?, quota: URL) -> String {
        var s = """
        #!/bin/sh
        # Écrit par Usage Claude. Copie le quota que Claude Code transmet à la statusline (rate_limits)
        # dans rate-limits.json, puis affiche la statusline d'avant. Usage Claude → Assistant → Retirer.
        input=$(cat)
        quota=\(shellQuote(quota.path))
        field() { printf '%s' "$input" | /usr/bin/plutil -extract "rate_limits.$1" raw -o - - 2>/dev/null; }
        window() {
          pct=$(field "$1.used_percentage")
          case "$pct" in ''|*[!0-9.eE+-]*) return ;; esac
          reset=$(field "$1.resets_at" | tr -d '"\\\\')
          printf ',"%s":{"used_percentage":%s,"resets_at":"%s"}' "$1" "$pct" "$reset"
        }
        windows="$(window five_hour)$(window seven_day)"
        if [ -n "$windows" ]; then
          mkdir -p "$(dirname "$quota")" && printf '{"ts":%s%s}\\n' "$(date +%s)" "$windows" > "$quota.$$" && mv -f "$quota.$$" "$quota"
        fi

        """
        if let previous, !previous.isEmpty {
            s += "printf '%s' \"$input\" | /bin/sh -c \(shellQuote(previous))\n"
        }
        return s
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: settings.json

    private static func quotedScript(_ p: Paths) -> String { shellQuote(p.script.path) }

    private static func statusLine(in settings: [String: Any]) -> [String: Any]? {
        settings["statusLine"] as? [String: Any]
    }

    /// Absent : réglages vides. Présent mais pas un objet JSON : refus, on n'écrase rien.
    private static func readSettings(_ p: Paths) throws -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: p.settings.path) else { return [:] }
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure.unreadableSettings(String(localized: "ce n'est pas un objet JSON"))
            }
            return object
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreadableSettings(error.localizedDescription)
        }
    }

    private static func json(_ object: Any) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }
}
