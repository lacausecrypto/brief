import AppKit
import Observation
import SwiftUI
import WidgetKit

@MainActor @Observable
final class AppModel {
    enum Phase: Equatable { case idle, thinking, streaming, done, failed(String) }

    var input = ""
    var phase: Phase = .idle
    var output = BriefOutput()
    var currentID: Int64?
    var currentFavorite = false
    var resultInput = "" // l'idée telle qu'elle était quand le résultat a été produit
    var showLibrary = false
    var query = "" { didSet { refreshLibrary() } }
    var filter: LibraryFilter = .all { didSet { refreshLibrary() } }
    var library: [PromptRecord] = []
    var libraryTotal = 0
    var selection: Int64?
    var toast: String?
    var focusToken = 0
    /// La dernière erreur relève de l'assistant (CLI absent, compte déconnecté) : le panneau propose de l'ouvrir.
    var needsSetup = false
    var model: BriefModel { didSet { UserDefaults.standard.set(model.rawValue, forKey: "model") } }

    @ObservationIgnored let store: PromptStore
    @ObservationIgnored var onClose: () -> Void = {}
    @ObservationIgnored var onPaste: (String) -> Void = { _ in }
    @ObservationIgnored var onSetup: () -> Void = {}
    @ObservationIgnored private var cli: ClaudeCLI?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var lastActivity = Date.now
    @ObservationIgnored private var timedOut = false

    init(store: PromptStore) {
        self.store = store
        model = BriefModel(rawValue: UserDefaults.standard.string(forKey: "model") ?? "") ?? .sonnet
        refreshLibrary()
    }

    var isBusy: Bool { phase == .thinking || phase == .streaming }
    var resultIsFresh: Bool { phase == .done && input == resultInput }

    // MARK: Optimisation

    /// ↩ : copie un résultat à jour, sinon lance l'optimisation.
    func submit() {
        if resultIsFresh { copyAndClose() } else { optimize() }
    }

    func optimize(fast: Bool = false) {
        let idea = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idea.isEmpty, !isBusy else { return }
        let model = fast ? BriefModel.haiku : self.model
        let id: Int64
        do {
            id = try store.insert(raw: idea, tags: Tags.extract(from: idea), model: model.rawValue)
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        withAnimation(.snappy) {
            showLibrary = false
            output = BriefOutput()
            phase = .thinking
        }
        currentID = id
        currentFavorite = false
        resultInput = input
        let system = SystemPrompt.build(examples: favoriteExamples())
        task = Task { await run(idea: idea, id: id, model: model, system: system) }
    }

    private func run(idea: String, id: Int64, model: BriefModel, system: String) async {
        timedOut = false
        needsSetup = false
        lastActivity = .now
        let watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if Date.now.timeIntervalSince(self.lastActivity) > 60 {
                    self.timedOut = true
                    self.task?.cancel()
                    return
                }
            }
        }
        defer { watchdog.cancel() }
        var text = ""
        do {
            let cli = try await resolvedCLI()
            for try await chunk in cli.stream(idea: idea, system: system, model: model, workDir: try Self.workDir()) {
                lastActivity = .now
                text += chunk
                let parsed = BriefOutput.parse(text)
                withAnimation(.smooth(duration: 0.25)) {
                    if phase == .thinking { phase = .streaming }
                    output = parsed
                }
            }
            if Task.isCancelled { throw timedOut ? OptimizerError.timeout : CancellationError() }
            let final = BriefOutput.parse(text)
            try store.saveResult(
                id: id, optimized: final.prompt,
                criteria: final.criteria.map { "- \($0)" }.joined(separator: "\n"),
                questions: final.questions.map { "- \($0)" }.joined(separator: "\n"),
                model: model.rawValue
            )
            withAnimation(.snappy) {
                output = final
                phase = .done
            }
            didChangeLibrary()
        } catch is CancellationError {
            withAnimation(.snappy) { phase = .failed(String(localized: "Annulé.")) }
        } catch {
            needsSetup = (error as? OptimizerError)?.needsSetup == true
            if needsSetup { cli = nil }
            withAnimation(.snappy) { phase = .failed(error.localizedDescription) }
        }
    }

    private func resolvedCLI() async throws -> ClaudeCLI {
        if let cli { return cli }
        let resolved = try await ClaudeCLI.resolve()
        cli = resolved
        return resolved
    }

    /// Dossier neutre : aucun CLAUDE.md de projet n'est chargé par l'appel.
    static func workDir() throws -> URL {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "Brief/run")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func favoriteExamples() -> [SystemPrompt.Example] {
        let favorites = (try? store.list(filter: .favorites, limit: 30)) ?? []
        return favorites
            .filter { $0.source == .brief && !$0.optimized.isEmpty }
            .prefix(3)
            .map { SystemPrompt.Example(raw: $0.raw, optimized: $0.optimized) }
    }

    // MARK: Actions

    func escape() {
        if isBusy { task?.cancel() } else if showLibrary { withAnimation(.snappy) { showLibrary = false } } else { onClose() }
    }

    func copyAndClose() {
        guard copyResult() else { return }
        onClose()
    }

    @discardableResult
    func copyResult() -> Bool {
        guard !output.prompt.isEmpty else { return false }
        copy(output.prompt)
        return true
    }

    func pasteResult() {
        guard !output.prompt.isEmpty else { return }
        onPaste(output.prompt)
    }

    func toggleFavorite() {
        guard let id = currentID else { return }
        setFavorite(id: id, !currentFavorite)
    }

    func setFavorite(id: Int64, _ value: Bool) {
        do {
            try store.setFavorite(id: id, value)
            if id == currentID { currentFavorite = value }
            didChangeLibrary()
            flash(value ? String(localized: "Ajouté aux favoris") : String(localized: "Retiré des favoris"))
        } catch { flash(error.localizedDescription) }
    }

    func delete(_ record: PromptRecord) {
        do {
            try store.delete(id: record.id)
            if record.id == currentID { reset() }
            didChangeLibrary()
        } catch { flash(error.localizedDescription) }
    }

    /// Clic sur une ligne de la bibliothèque : copie et ferme.
    func use(_ record: PromptRecord) {
        copy(record.text)
        onClose()
    }

    /// Recharge un prompt dans le composeur pour le retravailler.
    func load(_ record: PromptRecord) {
        withAnimation(.snappy) {
            input = record.raw
            resultInput = record.raw
            currentID = record.id
            currentFavorite = record.favorite
            output = BriefOutput(
                prompt: record.optimized,
                criteria: BriefOutput.bullets(record.criteria),
                questions: BriefOutput.bullets(record.questions)
            )
            phase = record.optimized.isEmpty ? .idle : .done
            showLibrary = false
        }
        focusToken += 1
    }

    func reset() {
        task?.cancel()
        withAnimation(.snappy) {
            input = ""
            output = BriefOutput()
            phase = .idle
            currentID = nil
        }
    }

    func toggleLibrary() {
        withAnimation(.snappy) { showLibrary.toggle() }
        if showLibrary { refreshLibrary() }
    }

    func moveSelection(_ delta: Int) {
        guard !library.isEmpty else { return }
        let idx = library.firstIndex { $0.id == selection } ?? (delta > 0 ? -1 : library.count)
        selection = library[max(0, min(library.count - 1, idx + delta))].id
    }

    func useSelection() {
        guard let record = library.first(where: { $0.id == selection }) ?? library.first else { return }
        use(record)
    }

    // MARK: Bibliothèque

    func refreshLibrary() {
        do {
            library = try store.search(query, filter: filter, limit: 400)
            libraryTotal = try store.count(filter: filter)
            if !library.contains(where: { $0.id == selection }) { selection = library.first?.id }
        } catch { flash(error.localizedDescription) }
    }

    private func didChangeLibrary() {
        refreshLibrary()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Menu « Importer l'historique » : résultat en toast.
    func importHistory() async {
        flash(String(localized: "Import des transcripts…"))
        do {
            let (added, found) = try await importPrompts()
            flash(String(localized: "\(added) prompts importés (\(found) trouvés)"))
        } catch { flash(String(localized: "Import impossible : \(error.localizedDescription)")) }
    }

    /// Import idempotent des transcripts Claude Code : (ajoutés, trouvés).
    func importPrompts() async throws -> (added: Int, found: Int) {
        let prompts = try await Task.detached(priority: .userInitiated) { try TranscriptImporter.scan() }.value
        let added = try store.importPrompts(prompts)
        didChangeLibrary()
        return (added, prompts.count)
    }

    // MARK: Utilitaires

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flash(String(localized: "Copié"))
    }

    func flash(_ message: String) {
        toastTask?.cancel()
        withAnimation(.snappy) { toast = message }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { self?.toast = nil }
        }
    }
}

