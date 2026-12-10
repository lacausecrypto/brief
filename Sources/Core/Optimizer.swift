import Foundation

/// Un événement utile du flux `claude -p --output-format stream-json --include-partial-messages`.
enum StreamEvent: Equatable {
    case delta(String)
    case result(isError: Bool, text: String)
    case other

    static func parse(_ line: some StringProtocol) throws -> StreamEvent {
        guard let data = String(line).data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String
        else { throw OptimizerError.badStreamLine(String(line.prefix(200))) }
        switch type {
        case "stream_event":
            guard let event = obj["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String
            else { return .other }
            return .delta(text)
        case "result":
            let isError = (obj["is_error"] as? Bool) ?? (obj["subtype"] as? String != "success")
            let text = (obj["result"] as? String) ?? (obj["subtype"] as? String) ?? ""
            return .result(isError: isError, text: text)
        default:
            return .other
        }
    }
}

/// La réponse de l'optimiseur, découpée dans ses balises. Tolère un flux incomplet.
struct BriefOutput: Equatable {
    var prompt = ""
    var criteria: [String] = []
    var questions: [String] = []

    static func parse(_ text: String) -> BriefOutput {
        guard text.contains("<prompt>") else {
            // Le modèle a ignoré le format : on montre ce qu'il a écrit plutôt que rien.
            return BriefOutput(prompt: trimPartialTag(text).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return BriefOutput(
            prompt: section("prompt", in: text) ?? "",
            criteria: bullets(section("criteres", in: text)),
            questions: bullets(section("questions", in: text))
        )
    }

    /// Contenu de `<tag>…</tag>`, ou jusqu'à la fin si la balise fermante n'est pas encore arrivée.
    static func section(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>") else { return nil }
        let rest = text[open.upperBound...]
        let body = rest.range(of: "</\(tag)>").map { rest[..<$0.lowerBound] } ?? Substring(trimPartialTag(String(rest)))
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Retire un début de balise coupé par le streaming (« …texte</pro »).
    static func trimPartialTag(_ s: String) -> String {
        guard let lt = s.lastIndex(of: "<") else { return s }
        let tail = s[lt...]
        return tail.contains(">") ? s : String(s[..<lt])
    }

    static func bullets(_ body: String?) -> [String] {
        guard let body else { return [] }
        return body.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.hasPrefix("- ") || $0.hasPrefix("• ") ? String($0.dropFirst(2)) : $0 }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !["aucune", "aucun", "aucune.", "aucun.", "none", "none.", "n/a", "-"].contains($0.lowercased()) }
    }
}

enum OptimizerError: LocalizedError, Equatable {
    case cliNotFound
    case badStreamLine(String)
    case cli(String)
    case exit(Int32, String)
    case noResult
    case timeout

    var errorDescription: String? {
        switch self {
        case .cliNotFound: String(localized: "CLI `claude` introuvable dans le PATH du shell de connexion.")
        case .badStreamLine(let l): String(localized: "Ligne de flux illisible : \(l)")
        case .cli(let m): String(localized: "Claude a renvoyé une erreur : \(m)")
        case .exit(let code, let err): String(localized: "`claude` s'est arrêté (code \(code)) : \(err.isEmpty ? String(localized: "sans message") : err)")
        case .noResult: String(localized: "Le flux s'est terminé sans résultat.")
        case .timeout: String(localized: "Pas de réponse depuis 60 s : appel annulé.")
        }
    }
}

enum BriefModel: String, CaseIterable, Sendable {
    case sonnet, haiku
    var label: String { self == .sonnet ? "Sonnet" : "Haiku" }
}

/// Langue du prompt système : celle de l'interface (français ou anglais).
enum PromptLanguage: String, CaseIterable, Sendable {
    case fr, en

    static var current: PromptLanguage {
        Bundle.main.preferredLocalizations.first?.hasPrefix("fr") == true ? .fr : .en
    }
}

/// Prompt système = instructions (éditables, une version par langue) + format de sortie (fixe : le parseur
/// en dépend) + jusqu'à 3 favoris comme exemples.
enum SystemPrompt {
    struct Example { let raw: String; let optimized: String }

    static func defaultsKey(_ language: PromptLanguage) -> String { "systemPrompt.\(language.rawValue)" }

    /// Instructions en vigueur : la version enregistrée par l'utilisateur, sinon celle livrée avec l'app.
    static func instructions(_ language: PromptLanguage, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: defaultsKey(language)) ?? defaultInstructions(language)
    }

    /// Enregistre une version personnalisée ; un texte vide ou identique au défaut revient au défaut.
    static func setInstructions(_ text: String, _ language: PromptLanguage, defaults: UserDefaults = .standard) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == defaultInstructions(language) {
            defaults.removeObject(forKey: defaultsKey(language))
        } else {
            defaults.set(trimmed, forKey: defaultsKey(language))
        }
    }

    static func isCustomized(_ language: PromptLanguage, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: defaultsKey(language)) != nil
    }

    static func build(examples: [Example] = [], language: PromptLanguage = .current, defaults: UserDefaults = .standard) -> String {
        var s = instructions(language, defaults: defaults) + "\n\n" + outputFormat(language)
        if !examples.isEmpty {
            s += language == .fr ? "\n\nExemples qu'il a validés (idée → demande) :" : "\n\nExamples they approved (idea → request):"
            for e in examples.prefix(3) {
                s += language == .fr ? "\n\nIdée : \(e.raw)\nDemande : \(e.optimized)" : "\n\nIdea: \(e.raw)\nRequest: \(e.optimized)"
            }
        }
        return s
    }

    static func defaultInstructions(_ language: PromptLanguage) -> String {
        switch language {
        case .fr: """
            Tu es Brief, l'optimiseur de demandes d'un développeur senior francophone. Il écrit vite, à Claude Code (un agent de code) ou à un autre LLM. Tu transformes son idée brute en une demande dense, précise, prête à coller.

            Règles :
            - Même langue que l'idée (français par défaut). La demande s'adresse à l'agent, à l'impératif (« fais », « vérifie »).
            - Garde son intention, ses contraintes et les noms propres (projets, fichiers, outils). N'invente ni périmètre, ni technologie, ni chiffre.
            - Son vocabulaire opérationnel a un sens précis que l'agent connaît déjà : « soit rigoureux », « soit complet », « plan », « critique », « redesign », « Apple-like / compact ». Emploie ces mots exactement ainsi quand ils s'appliquent, sans parenthèse ni explication.
            - Retire le remplissage : « soit smart », politesses, répétitions, hésitations.
            - Pas de titres ni de markdown décoratif. Des puces seulement si la demande a plusieurs parties distinctes.
            - Une idée déjà nette change peu. La demande fait au plus une fois et demie la longueur de l'idée, sauf si l'idée est trop vague pour être exécutée.
            - N'ajoute ni méthode, ni récapitulatif final, ni étapes de vérification que l'idée ne demande pas : l'agent a déjà ses propres règles (gate, worktree, vérification du rendu).
            """
        case .en: """
            You are Brief, the request optimizer of a senior developer. They write fast, to Claude Code (a coding agent) or another LLM. You turn their raw idea into a dense, precise request, ready to paste.

            Rules:
            - Same language as the idea (English by default). The request addresses the agent, in the imperative ("do", "check").
            - Keep their intent, constraints and proper nouns (projects, files, tools). Never invent scope, technology or numbers.
            - Strip the filler: pleasantries, repetition, hesitation.
            - No headings or decorative markdown. Bullets only when the request has several distinct parts.
            - An idea that is already clear barely changes. The request is at most one and a half times the length of the idea, unless the idea is too vague to act on.
            - Add no method, final recap or verification steps the idea does not ask for: the agent already has its own rules.
            """
        }
    }

    /// Balises fixes (`<criteres>` compris, en anglais aussi) : `BriefOutput.parse` les attend.
    static func outputFormat(_ language: PromptLanguage) -> String {
        switch language {
        case .fr: """
            Réponds exactement dans ce format, sans rien avant ni après :
            <prompt>
            la demande réécrite
            </prompt>
            <criteres>
            - 1 à 3 critères d'acceptation observables
            </criteres>
            <questions>
            - uniquement les décisions que lui seul peut trancher (goût, priorité, périmètre, argent, ce qui sort publiquement) ; laisse vide si rien n'est ambigu
            </questions>
            """
        case .en: """
            Reply in exactly this format, with nothing before or after:
            <prompt>
            the rewritten request
            </prompt>
            <criteres>
            - 1 to 3 observable acceptance criteria
            </criteres>
            <questions>
            - only the decisions they alone can make (taste, priority, scope, money, what goes public); leave empty if nothing is ambiguous
            </questions>
            """
        }
    }
}

/// Le CLI `claude`, résolu une fois via le shell de connexion (une app GUI n'hérite pas du PATH).
struct ClaudeCLI: Sendable {
    let executable: URL
    let environment: [String: String]

    static func resolve() async throws -> ClaudeCLI {
        let out = try await Shell.run("/bin/zsh", ["-lc", #"printf '%s\n%s' "$(command -v claude)" "$PATH""#])
        let lines = out.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count == 2, !lines[0].isEmpty, FileManager.default.isExecutableFile(atPath: lines[0]) else {
            throw OptimizerError.cliNotFound
        }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = lines[1]
        return ClaudeCLI(executable: URL(filePath: lines[0]), environment: env)
    }

    func arguments(system: String, model: BriefModel) -> [String] {
        [
            "-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--model", model.rawValue,
            "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence",
            "--system-prompt", system,
        ]
    }

    /// Flux des fragments de texte, livrés au fil de l'eau. Annuler la tâche consommatrice tue le process.
    func stream(idea: String, system: String, model: BriefModel, workDir: URL) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let box = ProcessBox()
            let state = StreamState(continuation: continuation, box: box)
            let process = box.process
            process.executableURL = executable
            process.arguments = arguments(system: system, model: model)
            process.environment = environment
            process.currentDirectoryURL = workDir
            let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = stderr
            // readabilityHandler et non FileHandle.bytes : ce dernier bufferise et ne rend tout qu'à la fin.
            stdout.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    state.stdoutClosed()
                } else {
                    state.consume(chunk)
                }
            }
            stderr.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil } else { state.appendError(chunk) }
            }
            process.terminationHandler = { p in state.terminated(status: p.terminationStatus) }
            continuation.onTermination = { _ in box.terminate() }
            do {
                try process.run()
                // L'idée passe par stdin : pas de limite de longueur ni d'échappement d'argument.
                stdin.fileHandleForWriting.write(Data(idea.utf8))
                try stdin.fileHandleForWriting.close()
            } catch {
                state.fail(error)
            }
        }
    }
}

/// État partagé entre les handlers de lecture (threads quelconques), protégé par un verrou.
final class StreamState: @unchecked Sendable {
    private let lock = NSLock()
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    private let box: ProcessBox
    private var buffer = Data()
    private var errors = Data()
    private var sawResult = false
    private var stdoutDone = false
    private var status: Int32?
    private var ended = false

    init(continuation: AsyncThrowingStream<String, Error>.Continuation, box: ProcessBox) {
        self.continuation = continuation
        self.box = box
    }

    func consume(_ chunk: Data) {
        lock.withLock {
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                guard !line.isEmpty, !ended else { continue }
                do {
                    switch try StreamEvent.parse(String(decoding: line, as: UTF8.self)) {
                    case .delta(let text): continuation.yield(text)
                    case .result(true, let text): endLocked(OptimizerError.cli(text))
                    case .result(false, _): sawResult = true
                    case .other: break
                    }
                } catch {
                    endLocked(error)
                }
            }
        }
    }

    func appendError(_ chunk: Data) { lock.withLock { errors.append(chunk) } }

    func stdoutClosed() { lock.withLock { stdoutDone = true; settleLocked() } }

    func terminated(status: Int32) { lock.withLock { self.status = status; settleLocked() } }

    func fail(_ error: Error) { lock.withLock { endLocked(error) } }

    /// Conclut quand stdout est épuisé et que le process est sorti.
    private func settleLocked() {
        guard stdoutDone, let status, !ended else { return }
        if status != 0 {
            let message = String(decoding: errors, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            endLocked(OptimizerError.exit(status, message))
        } else if !sawResult {
            endLocked(OptimizerError.noResult)
        } else {
            ended = true
            continuation.finish()
        }
    }

    private func endLocked(_ error: Error) {
        guard !ended else { return }
        ended = true
        continuation.finish(throwing: error)
        box.terminate()
    }
}

/// `Process` n'est pas Sendable ; on ne le touche hors du lancement que pour le terminer.
final class ProcessBox: @unchecked Sendable {
    let process = Process()
    func terminate() { if process.isRunning { process.terminate() } }
}

enum Shell {
    static func run(_ path: String, _ args: [String]) async throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = try out.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
