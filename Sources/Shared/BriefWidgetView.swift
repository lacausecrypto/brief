import SwiftUI
import WidgetKit

// Vue et données du widget Brief : partagées avec l'app pour `--demo-widget` (captures).

struct BriefEntry: TimelineEntry {
    struct Item: Identifiable {
        let id: Int64
        let text: String
        let project: String
    }

    let date: Date
    let items: [Item]
    let favorites: Bool
    let error: String?

    /// Favoris d'abord ; sans favori, les derniers prompts passés par Brief.
    static func load() -> BriefEntry {
        do {
            let store = try PromptStore(url: try BriefShared.databaseURL())
            var records = try store.list(filter: .favorites, limit: BriefWidgetContent.maxItems)
            let favorites = !records.isEmpty
            if !favorites { records = try store.list(filter: .brief, limit: BriefWidgetContent.maxItems) }
            return BriefEntry(
                date: .now,
                items: records.map { .init(id: $0.id, text: $0.text, project: $0.project) },
                favorites: favorites, error: nil
            )
        } catch {
            return BriefEntry(date: .now, items: [], favorites: false, error: error.localizedDescription)
        }
    }
}

/// Rendu commun widget ↔ démo pour une taille donnée. Encre neutre : ni l'accent de l'app, ni le bleu
/// que le système donne aux liens.
struct BriefWidgetContent: View {
    static let maxItems = 8

    let entry: BriefEntry
    let family: WidgetFamily

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: entry.favorites ? "star.fill" : "sparkles").foregroundStyle(.secondary)
                (entry.favorites ? Text("Favoris") : Text("Récents")).foregroundStyle(.primary)
                Spacer()
                Link(destination: BriefShared.openURL) {
                    Image(systemName: "plus.circle.fill").font(.system(size: 15)).foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Ouvrir Brief"))
            }
            .font(.system(size: 12, weight: .semibold))

            if let error = entry.error {
                Text(error).font(.system(size: 11)).foregroundStyle(.secondary)
            } else if entry.items.isEmpty {
                Text("Aucun prompt. Ton raccourci global ouvre Brief.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                // Autant de prompts entiers que la hauteur en tient : jamais une ligne coupée en bas.
                ViewThatFits(in: .vertical) {
                    ForEach(counts, id: \.self) { n in list(Array(entry.items.prefix(n))) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var counts: [Int] {
        let top = min(entry.items.count, family == .systemSmall ? 1 : family == .systemMedium ? 3 : Self.maxItems)
        return Array((1...top).reversed())
    }

    private func list(_ items: [BriefEntry.Item]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                if i > 0 { Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5).padding(.vertical, 5) }
                row(item)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: BriefEntry.Item) -> some View {
        Link(destination: BriefShared.copyURL(id: item.id)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text)
                    .font(.system(size: family == .systemSmall ? 13 : 12))
                    .foregroundStyle(.primary)
                    .lineLimit(family == .systemSmall ? 6 : 2)
                if !item.project.isEmpty {
                    Text(item.project).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain) // sinon macOS dessine le texte en lien bleu
    }
}
