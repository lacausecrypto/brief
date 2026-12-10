import Foundation

// Socle de configuration commun à Brief et Usage Claude, sans AppKit : chemins, process avec délai,
// sortie de l'app d'un volume en lecture seule.

// MARK: Chemins

enum SetupPaths {
    /// Dossier personnel où chercher et installer le CLI ; `$BRIEF_HOME` le redirige (tests sans toucher au vrai système).
    static var home: URL {
        AppIdentity.overrideDirectory("BRIEF_HOME") ?? FileManager.default.homeDirectoryForCurrentUser
    }

    /// Destination du déplacement de l'app ; `$BRIEF_APPLICATIONS_DIR` la redirige.
    static var applications: URL {
        AppIdentity.overrideDirectory("BRIEF_APPLICATIONS_DIR") ?? URL(filePath: "/Applications", directoryHint: .isDirectory)
    }

    static let systemPath = "/usr/bin:/bin:/usr/sbin:/sbin"
}

// MARK: Process

enum Shell {
    struct Output: Sendable {
        let status: Int32
        let stdout: String
        let stderr: String

        /// Dernières lignes non vides de stderr, sinon de stdout : ce qu'on montre quand ça échoue.
        func tail(_ n: Int = 3) -> String {
            let source = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stdout : stderr
            return source.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .suffix(n)
                .joined(separator: "\n")
        }
    }

    struct Timeout: LocalizedError {
        let command: String
        let seconds: Int
        var errorDescription: String? { String(localized: "`\(command)` n'a pas répondu en \(seconds) s.") }
    }

    /// Lance `executable` stdin fermé et rend toute sa sortie. Au-delà de `timeout`, le process est tué
    /// et `Timeout` levé ; annuler la tâche appelante le tue aussi. `onOutput` reçoit stdout au fil de l'eau.
    static func run(
        _ executable: URL, _ arguments: [String],
        environment: [String: String]? = nil, directory: URL? = nil,
        timeout: Duration = .seconds(30),
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let directory { process.currentDirectoryURL = directory }
        process.standardInput = FileHandle.nullDevice
        let run = ProcessRun(process: process, onOutput: onOutput)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                run.start(continuation, timeout: timeout, label: executable.lastPathComponent)
            }
        } onCancel: {
            run.cancel()
        }
    }
}

/// Un lancement de `Shell.run` : tuyaux, fin du process et délai, sous verrou.
private final class ProcessRun: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private let onOutput: (@Sendable (String) -> Void)?
    private var out = Data()
    private var err = Data()
    private var openPipes = 2
    private var status: Int32?
    private var continuation: CheckedContinuation<Shell.Output, Error>?

    init(process: Process, onOutput: (@Sendable (String) -> Void)?) {
        self.process = process
        self.onOutput = onOutput
    }

    func start(_ continuation: CheckedContinuation<Shell.Output, Error>, timeout: Duration, label: String) {
        lock.withLock { self.continuation = continuation }
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { [self] handle in read(handle, isError: false) }
        errPipe.fileHandleForReading.readabilityHandler = { [self] handle in read(handle, isError: true) }
        process.terminationHandler = { [self] p in terminated(p.terminationStatus) }
        do {
            try process.run()
        } catch {
            finish(throwing: error)
            return
        }
        Task { [self] in
            try? await Task.sleep(for: timeout)
            finish(throwing: Shell.Timeout(command: label, seconds: Int(timeout.components.seconds)))
        }
    }

    func cancel() { finish(throwing: CancellationError()) }

    private func read(_ handle: FileHandle, isError: Bool) {
        let chunk = handle.availableData
        if chunk.isEmpty {
            handle.readabilityHandler = nil
            lock.withLock {
                openPipes -= 1
                settleLocked()
            }
            return
        }
        lock.withLock { if isError { err.append(chunk) } else { out.append(chunk) } }
        if !isError { onOutput?(String(decoding: chunk, as: UTF8.self)) }
    }

    private func terminated(_ code: Int32) {
        lock.withLock {
            status = code
            settleLocked()
        }
        // Un petit-fils qui garde les tuyaux ouverts ne doit pas bloquer l'appel : une seconde de grâce.
        Task { [self] in
            try? await Task.sleep(for: .seconds(1))
            lock.withLock {
                openPipes = 0
                settleLocked()
            }
        }
    }

    private func settleLocked() {
        guard let status, openPipes <= 0, let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: Shell.Output(
            status: status,
            stdout: String(decoding: out, as: UTF8.self),
            stderr: String(decoding: err, as: UTF8.self)
        ))
    }

    private func finish(throwing error: Error) {
        let pending: CheckedContinuation<Shell.Output, Error>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        guard let pending else { return }
        if process.isRunning { process.terminate() }
        pending.resume(throwing: error)
    }
}

// MARK: Emplacement de l'app

enum AppLocation: Equatable {
    case ok
    /// Lancée depuis un DMG ou mise en quarantaine sur place (App Translocation) : le widget n'est pas
    /// enregistré et l'ouverture à la session casse au démontage.
    case needsMove

    static func check(_ bundle: URL) -> AppLocation {
        if bundle.path.contains("/AppTranslocation/") { return .needsMove }
        let readOnly = (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        return readOnly ? .needsMove : .ok
    }
}

enum AppMover {
    /// Copie `bundle` dans `directory` (remplace une version existante), retire la quarantaine : la copie est
    /// celle que l'utilisateur a déjà acceptée en lançant l'app. Rend l'emplacement final.
    static func move(_ bundle: URL, to directory: URL) async throws -> URL {
        let fm = FileManager.default
        let destination = directory.appending(path: bundle.lastPathComponent, directoryHint: .isDirectory)
        let staging = directory.appending(path: ".\(bundle.lastPathComponent).\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try fm.copyItem(at: bundle, to: staging)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: staging)
            } else {
                try fm.moveItem(at: staging, to: destination)
            }
        } catch {
            try? fm.removeItem(at: staging)
            throw AppMoveError(app: bundle.deletingPathExtension().lastPathComponent, reason: error.localizedDescription)
        }
        let out = try await Shell.run(URL(filePath: "/usr/bin/xattr"), ["-dr", "com.apple.quarantine", destination.path], timeout: .seconds(30))
        // `-r` rend 0 même quand l'attribut est absent : tout autre code est un vrai échec.
        guard out.status == 0 else { throw AppMoveError(app: bundle.deletingPathExtension().lastPathComponent, reason: out.tail(1)) }
        return destination
    }
}

struct AppMoveError: LocalizedError, Equatable {
    let app: String
    let reason: String
    var errorDescription: String? { String(localized: "Impossible de copier \(app) dans Applications : \(reason)") }
}
