import Foundation

// Ce que l'assistant de Brief automatise autour du CLI `claude` : le trouver, l'installer, le mettre à jour
// et le connecter. Sans AppKit : testable. Le socle commun aux deux apps est dans `SetupKit`.

// MARK: Trouver le CLI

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
    /// sert aussi aux CLI qui dépendent de `node`.
    static func resolve(home: URL = SetupPaths.home) async throws -> ClaudeCLI {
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
            throw OptimizerError.cliNotFound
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

    private static var neutralDirectory: URL { FileManager.default.temporaryDirectory }

    /// « 2.1.341 » ou `nil` si le CLI ne répond pas comme prévu.
    func version() async -> String? {
        guard let out = try? await Shell.run(executable, ["--version"], environment: environment, directory: Self.neutralDirectory, timeout: .seconds(15)),
              out.status == 0 else { return nil }
        return ClaudeVersion.parse(out.stdout)
    }

    /// `claude auth status --json` (code 1 quand déconnecté, JSON quand même). Un CLI trop ancien ne connaît pas
    /// la commande : sortie illisible → `SetupError.cliTooOld`.
    func authStatus() async throws -> AuthStatus {
        let out = try await Shell.run(executable, ["auth", "status", "--json"], environment: environment, directory: Self.neutralDirectory, timeout: .seconds(20))
        guard let status = AuthStatus.parse(out.stdout) else { throw SetupError.cliTooOld(out.tail(1)) }
        return status
    }

    /// `claude update` : installeur natif ou gestionnaire de paquets, selon l'installation.
    func update() async throws {
        let out = try await Shell.run(executable, ["update"], environment: environment, directory: Self.neutralDirectory, timeout: .seconds(600))
        guard out.status == 0 else { throw SetupError.updateFailed(out.tail()) }
    }
}

enum ClaudeVersion {
    /// Premier mot qui ressemble à une version (`2.1.341 (Claude Code)` → `2.1.341`).
    static func parse(_ text: String) -> String? {
        text.split(whereSeparator: \.isWhitespace).map(String.init).first { word in
            let parts = word.split(separator: ".")
            return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
        }
    }
}

// MARK: Compte

struct AuthStatus: Decodable, Equatable, Sendable {
    let loggedIn: Bool
    var authMethod: String?
    var subscriptionType: String?

    /// Le JSON de `claude auth status --json`, même précédé d'avertissements.
    static func parse(_ text: String) -> AuthStatus? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return try? JSONDecoder().decode(AuthStatus.self, from: Data(text[start...end].utf8))
    }

    /// « Max », « Pro », « API »… ou `nil` si le CLI ne le dit pas.
    var plan: String? {
        if let s = subscriptionType?.trimmingCharacters(in: .whitespaces), !s.isEmpty { return s.prefix(1).uppercased() + s.dropFirst() }
        if let m = authMethod?.lowercased(), m.contains("console") || m.contains("api") { return "API" }
        return nil
    }
}

enum LoginOutput {
    /// URL de secours imprimée par `claude auth login` (« If the browser didn't open, visit: https://… ») :
    /// elle mène à une page qui affiche un code à recoller, quand le retour automatique vers le CLI échoue.
    static func manualURL(in text: String) -> URL? {
        guard let marker = text.range(of: "visit:", options: .caseInsensitive) else { return nil }
        let rest = text[marker.upperBound...].drop(while: \.isWhitespace)
        let token = rest.prefix { !$0.isWhitespace }
        guard token.hasPrefix("https://"), let url = URL(string: String(token)) else { return nil }
        return url
    }
}

/// `claude auth login` : ouvre le navigateur, attend le retour de la page de connexion sur localhost.
/// Le seul geste de l'utilisateur est de se connecter dans son navigateur.
final class LoginSession: @unchecked Sendable {
    private let lock = NSLock()
    private let process = Process()
    private let input = Pipe()
    private var text = ""
    private var announced = false

    /// Attend la fin de la connexion. `onManualURL` reçoit l'URL de secours dès qu'elle est imprimée.
    func run(_ cli: ClaudeCLI, console: Bool, onManualURL: @escaping @Sendable (URL) -> Void) async throws {
        process.executableURL = cli.executable
        process.arguments = ["auth", "login"] + (console ? ["--console"] : [])
        process.environment = cli.environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.standardInput = input
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        out.fileHandleForReading.readabilityHandler = { [self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let url: URL? = lock.withLock {
                text += String(decoding: chunk, as: UTF8.self)
                guard !announced, let url = LoginOutput.manualURL(in: text) else { return nil }
                announced = true
                return url
            }
            if let url { onManualURL(url) }
        }
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try process.run() } catch { continuation.resume(throwing: error) }
            }
        } onCancel: { [self] in
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        guard status == 0 else {
            let output = lock.withLock { text }
            throw SetupError.loginFailed(Shell.Output(status: status, stdout: output, stderr: "").tail(1))
        }
    }

    /// Code recopié depuis la page de secours.
    func submit(code: String) {
        let line = code.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        try? input.fileHandleForWriting.write(contentsOf: Data(line.utf8))
    }

    func cancel() { if process.isRunning { process.terminate() } }
}

// MARK: Installation

enum ClaudeInstaller {
    static let scriptURL = URL(string: "https://claude.ai/install.sh")!

    enum Stage: Sendable { case downloading, settingUp }

    /// Installeur officiel, sans terminal : binaire vérifié par somme de contrôle dans `~/.local/bin/claude`.
    /// Ne touche qu'au dossier personnel, ni sudo ni fichiers shell.
    static func install(home: URL, stage: @escaping @Sendable (Stage) -> Void) async throws {
        stage(.downloading)
        let (downloaded, response) = try await URLSession.shared.download(from: scriptURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SetupError.installFailed(String(localized: "téléchargement refusé (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))"))
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: "brief-install-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appending(path: "install.sh")
        try FileManager.default.moveItem(at: downloaded, to: script)
        // Une page d'erreur HTML servie avec un 200 ne doit pas partir dans bash.
        guard let head = try? FileHandle(forReadingFrom: script).read(upToCount: 2), head == Data("#!".utf8) else {
            throw SetupError.installFailed(String(localized: "le script téléchargé n'est pas un installeur"))
        }
        let env = [
            "HOME": home.path,
            "PATH": SetupPaths.systemPath,
            "USER": NSUserName(),
            "LOGNAME": NSUserName(),
            "LANG": "en_US.UTF-8",
            "TMPDIR": FileManager.default.temporaryDirectory.path,
        ]
        let out = try await Shell.run(URL(filePath: "/bin/bash"), [script.path], environment: env, directory: dir, timeout: .seconds(600)) { chunk in
            if chunk.contains("Setting up Claude Code") { stage(.settingUp) }
        }
        guard out.status == 0 else { throw SetupError.installFailed(out.tail()) }
    }
}

// MARK: Erreurs

enum SetupError: LocalizedError, Equatable {
    case installFailed(String)
    case updateFailed(String)
    case cliTooOld(String)
    case loginFailed(String)

    var errorDescription: String? {
        switch self {
        case .installFailed(let m): String(localized: "L'installation de Claude Code a échoué : \(m)")
        case .updateFailed(let m): String(localized: "La mise à jour de Claude Code a échoué : \(m)")
        case .cliTooOld: String(localized: "Cette version de Claude Code est trop ancienne.")
        case .loginFailed(let m): String(localized: "La connexion n'a pas abouti : \(m)")
        }
    }
}
