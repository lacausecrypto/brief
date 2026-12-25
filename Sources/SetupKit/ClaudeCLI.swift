import Foundation

/// Le CLI `claude`, résolu une fois et commun aux deux apps. Brief y ajoute la connexion, la mise à jour
/// (ClaudeSetup.swift) et le flux de réponse (Optimizer.swift) ; Usage Claude, le relevé de quota.
struct ClaudeCLI: Sendable {
    let executable: URL
    let environment: [String: String]
}

extension ClaudeCLI {
    /// Emplacements connus, installeur natif d'abord. L'installeur natif met `~/.local/bin`, que le shell
    /// de connexion ne connaît pas tant que l'utilisateur n'a pas édité son `.zshrc` : on ne compte pas dessus.
    static func candidates(home: URL) -> [URL] {
        [
            home.appending(path: ".local/bin/claude"),
            home.appending(path: ".claude/local/claude"),
            URL(filePath: "/opt/homebrew/bin/claude"),
            URL(filePath: "/usr/local/bin/claude"),
            home.appending(path: ".npm-global/bin/claude"),
            home.appending(path: ".bun/bin/claude"),
            home.appending(path: ".volta/bin/claude"),
        ]
    }

    /// `dir` en tête de `path`, sans doublon.
    static func path(prepending dir: String, to path: String) -> String {
        ([dir] + path.split(separator: ":").map(String.init).filter { $0 != dir && !$0.isEmpty }).joined(separator: ":")
    }

    /// Une app GUI n'hérite pas du PATH : on demande `claude` et le PATH à un shell interactif de connexion
    /// (`.zprofile` et `.zshrc` : npm, nvm, Homebrew…), puis on sonde les emplacements connus. Le PATH retenu
    /// sert aussi aux CLI qui dépendent de `node`. `nil` si `claude` est introuvable.
    static func locate(home: URL = SetupPaths.home) async -> ClaudeCLI? {
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home.path
        // Le PATH d'une app lancée par le Finder, pas celui du parent (Xcode, terminal) : le shell reconstruit
        // le reste depuis les fichiers de `home`, et seulement eux.
        env["PATH"] = SetupPaths.systemPath
        let probe = try? await Shell.run(
            URL(filePath: "/bin/zsh"), ["-ilc", #"printf '\n\#(shellMarker)\n%s\n%s\n' "$(command -v claude)" "$PATH""#],
            environment: env, timeout: .seconds(10)
        )
        let (fromShell, shellPath) = parseShellProbe(probe?.stdout ?? "")
        let fm = FileManager.default
        let found = fromShell.flatMap { fm.isExecutableFile(atPath: $0) ? URL(filePath: $0) : nil }
        guard let executable = found ?? candidates(home: home).first(where: { fm.isExecutableFile(atPath: $0.path) }) else {
            return nil
        }
        env["PATH"] = path(prepending: executable.deletingLastPathComponent().path, to: shellPath ?? SetupPaths.systemPath)
        return ClaudeCLI(executable: executable, environment: env)
    }

    static let shellMarker = "__BRIEF_PROBE__"

    /// Les deux lignes qui suivent le marqueur (un `.zshrc` bavard peut écrire avant) : chemin absolu de
    /// `claude` (un alias ou une fonction ne compte pas) et PATH.
    static func parseShellProbe(_ output: String) -> (claude: String?, path: String?) {
        let lines = output.components(separatedBy: "\n")
        guard let i = lines.lastIndex(of: shellMarker), i + 2 < lines.count else { return (nil, nil) }
        let claude = lines[i + 1].hasPrefix("/") ? lines[i + 1] : nil
        let path = lines[i + 2].isEmpty ? nil : lines[i + 2]
        return (claude, path)
    }

    /// Dossier de travail sans `CLAUDE.md` ni réglages de projet.
    static var neutralDirectory: URL { FileManager.default.temporaryDirectory }
}
