import Foundation

/// Quota en direct : `claude -p "/usage"` est une commande locale du CLI (aucun appel au modèle, 0 token) qui
/// interroge Anthropic et réécrit `cachedUsageUtilization` dans `.claude.json`. L'app ne touche à aucun identifiant.
enum QuotaRefresh {
    /// Quand un scan doit aussi demander un relevé neuf.
    enum Policy: Sendable { case never, whenStale, always }

    enum Failure: LocalizedError, Equatable {
        case cliNotFound
        case cli(String)
        case noReading

        var errorDescription: String? {
            switch self {
            case .cliNotFound: String(localized: "Claude Code n'est pas installé sur ce Mac.")
            case .cli(let m): String(localized: "Claude a renvoyé une erreur : \(m)")
            case .noReading: String(localized: "Claude Code n'a pas rendu de relevé à jour (abonnement déconnecté ou hors ligne).")
            }
        }
    }

    /// Ni réglages, ni hooks, ni MCP, ni outils, ni transcript : la commande seule.
    static let arguments = [
        "-p", "/usage", "--output-format", "json",
        "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence",
    ]

    /// Un relevé plus vieux que ça est périmé (`Gauge.isStale`) ; c'est aussi l'écart minimal entre deux essais automatiques.
    static let interval: TimeInterval = 3600
    /// Claude Code garde son cache environ une minute : un relevé de cet âge est à jour.
    static let freshness: TimeInterval = 300

    /// Sans aucun relevé (facturation à l'API, par exemple), rien d'automatique : seul un clic essaie.
    static func isDue(_ policy: Policy, capturedAt: Date?, lastAttempt: Date?, now: Date = .now) -> Bool {
        switch policy {
        case .never: return false
        case .always: return true
        case .whenStale:
            guard let capturedAt, now.timeIntervalSince(capturedAt) >= interval else { return false }
            return lastAttempt.map { now.timeIntervalSince($0) >= interval } ?? true
        }
    }

    /// Le CLI peut sortir en code 0 sans avoir joint Anthropic : seule la date du relevé fait foi.
    static func run(_ cli: ClaudeCLI, config: URL = AppIdentity.claudeGlobalConfig, timeout: Duration = .seconds(20)) async throws {
        var environment = cli.environment
        environment["DISABLE_AUTOUPDATER"] = "1"
        let out = try await Shell.run(cli.executable, arguments, environment: environment,
                                      directory: ClaudeCLI.neutralDirectory, timeout: timeout)
        let reply = (try? JSONSerialization.jsonObject(with: Data(out.stdout.utf8))) as? [String: Any]
        guard out.status == 0, reply?["is_error"] as? Bool != true else {
            throw Failure.cli(reply?["result"] as? String ?? out.tail(1))
        }
        guard let quota = UsageScanner.readCachedUsage(config), Date.now.timeIntervalSince(quota.capturedAt) < freshness else {
            throw Failure.noReading
        }
    }
}
