import Foundation

/// Un prompt importé d'un transcript Claude Code. `extID` (uuid du message) rend l'import idempotent.
struct ImportedPrompt: Sendable, Equatable {
    let extID: String
    let date: Date
    let text: String
    let project: String
}

/// Extrait les prompts tapés à la main dans les transcripts Claude Code (`~/.claude/projects/*/*.jsonl`).
/// Exclut les sessions automatisées avec les mêmes règles que `cc-usage --human`.
enum TranscriptImporter {
    static let autoEntrypoints: Set<String> = ["sdk-cli"]
    static let autoProjects = ["quota-probe", "scratchpad"]
    static let routinePrompts = ["Mets à jour les données du dashboard", "Mets à jour le dashboard"]
    static let notPrompt = ["<local-command", "<system-reminder>", "<task-notification>", "Caveat:", "<bash-", "<user-memory", "<command-", "[Request interrupted"]

    static var defaultRoot: URL { AppIdentity.claudeConfigDir.appending(path: "projects") }

    static func scan(root: URL = defaultRoot) throws -> [ImportedPrompt] {
        let fm = FileManager.default
        // Claude Code jamais utilisé sur ce Mac : rien à importer, ce n'est pas une erreur.
        guard fm.fileExists(atPath: root.path) else { return [] }
        var out: [ImportedPrompt] = []
        for projectDir in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            let dirName = projectDir.lastPathComponent
            guard !autoProjects.contains(where: dirName.contains) else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: projectDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            for file in try fm.contentsOfDirectory(at: projectDir, includingPropertiesForKeys: nil) where file.pathExtension == "jsonl" {
                let data = try Data(contentsOf: file, options: .alwaysMapped)
                out += session(lines: data.split(separator: UInt8(ascii: "\n")), projectDir: dirName)
            }
        }
        return out.sorted { $0.date < $1.date }
    }

    /// Les prompts humains d'une session, ou rien si la session est automatisée.
    static func session(lines: some Sequence<Substring>, projectDir: String) -> [ImportedPrompt] {
        session(lines: lines.map { Data($0.utf8) }, projectDir: projectDir)
    }

    private static let userMark = Data(#""type":"user""#.utf8)
    private static let toolResultMark = Data(#""type":"tool_result""#.utf8)
    private static let entrypointMark = Data(#""entrypoint""#.utf8)

    static func session(lines: some Sequence<Data>, projectDir: String) -> [ImportedPrompt] {
        var entry: String?
        var sessionCwd: String?
        var prompts: [ImportedPrompt] = []
        for line in lines {
            // Préfiltre structurel (non échappé, donc hors du texte des messages) : évite de parser
            // les lignes assistant et tool_result, qui font l'essentiel du volume.
            let isUser = line.range(of: userMark) != nil && line.range(of: toolResultMark) == nil
            guard isUser || (entry == nil && line.range(of: entrypointMark) != nil) else { continue }
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
            else { continue } // ligne de transcript tronquée : ignorée comme le fait Claude Code
            if entry == nil { entry = obj["entrypoint"] as? String }
            guard obj["type"] as? String == "user",
                  obj["isMeta"] as? Bool != true,
                  obj["isSidechain"] as? Bool != true,
                  let uuid = obj["uuid"] as? String,
                  let stamp = obj["timestamp"] as? String,
                  let date = parseDate(stamp),
                  let raw = promptText((obj["message"] as? [String: Any])?["content"])
            else { continue }
            let text = clean(raw)
            guard !text.isEmpty, !notPrompt.contains(where: text.hasPrefix) else { continue }
            if sessionCwd == nil { sessionCwd = obj["cwd"] as? String }
            prompts.append(ImportedPrompt(extID: uuid, date: date, text: text, project: ""))
        }
        // Le projet est le dossier de départ de la session (le cwd d'un message suit les `cd` de l'agent).
        let project = projectName(cwd: sessionCwd, projectDir: projectDir)
        prompts = prompts.map { ImportedPrompt(extID: $0.extID, date: $0.date, text: $0.text, project: project) }
        if let entry, autoEntrypoints.contains(entry) { return [] }
        if let first = prompts.first, routinePrompts.contains(where: first.text.hasPrefix) { return [] }
        return prompts
    }

    /// Dossier de la session, lisible ; vide pour le dossier personnel (pas un projet).
    static func projectName(cwd: String?, projectDir: String) -> String {
        guard let cwd else { return projectDir }
        if cwd == FileManager.default.homeDirectoryForCurrentUser.path || cwd == "/" { return "" }
        return URL(filePath: cwd).lastPathComponent
    }

    /// Texte d'un message user ; `nil` pour un `tool_result`.
    static func promptText(_ content: Any?) -> String? {
        if let s = content as? String { return s }
        guard let blocks = content as? [[String: Any]] else { return nil }
        var parts: [String] = []
        for b in blocks {
            switch b["type"] as? String {
            case "tool_result": return nil
            case "text": parts.append(b["text"] as? String ?? "")
            default: break
            }
        }
        return parts.joined(separator: "\n")
    }

    /// Retire le contexte que l'IDE injecte (sélection, fichier ouvert) : ce n'est pas ce qui a été tapé.
    static func clean(_ text: String) -> String {
        text.replacing(/<ide_(selection|opened_file)>[\s\S]*?<\/ide_\1>/, with: "")
            .replacing(/<\/?pasted_content[^>]*>/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}
