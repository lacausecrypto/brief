import Foundation

/// Valeurs de build et dossiers de données, communs aux deux apps.
enum AppIdentity {
    /// App Group écrit dans l'Info.plist au build (`Config/*.xcconfig`) : aucun identifiant d'équipe dans le code.
    static func appGroup(_ key: String) -> String {
        guard let group = Bundle.main.object(forInfoDictionaryKey: key) as? String, !group.hasPrefix(".") else {
            fatalError("\(key) absent ou sans DEVELOPMENT_TEAM : renseignez Config/Local.xcconfig puis relancez xcodegen")
        }
        return group
    }

    /// Dossier imposé par une variable d'environnement (données de démo, tests manuels), sinon `nil`.
    static func overrideDirectory(_ variable: String) -> URL? {
        ProcessInfo.processInfo.environment[variable].map { URL(filePath: ($0 as NSString).expandingTildeInPath, directoryHint: .isDirectory) }
    }

    /// Dossier de Claude Code : `$CLAUDE_CONFIG_DIR` comme le CLI, sinon `~/.claude`.
    static var claudeConfigDir: URL {
        overrideDirectory("CLAUDE_CONFIG_DIR") ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude")
    }

    /// Config globale de Claude Code : `$CLAUDE_CONFIG_DIR/.claude.json` comme le CLI, sinon `~/.claude.json`.
    static var claudeGlobalConfig: URL {
        overrideDirectory("CLAUDE_CONFIG_DIR")?.appending(path: ".claude.json")
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude.json")
    }

    /// Relevés de quota de l'app Claude Desktop.
    static var claudeDesktopUsage: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Claude/plan-usage-history.json")
    }
}
