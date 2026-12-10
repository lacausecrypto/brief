import SwiftUI
import WidgetKit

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
}

struct BriefProvider: TimelineProvider {
    func placeholder(in context: Context) -> BriefEntry {
        BriefEntry(date: .now, items: [.init(id: 0, text: String(localized: "Refonds la page Réglages, soit rigoureux."), project: "atlas")],
                   favorites: true, error: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (BriefEntry) -> Void) { completion(load()) }

    // L'app recharge les timelines à chaque changement de la bibliothèque.
    func getTimeline(in context: Context, completion: @escaping (Timeline<BriefEntry>) -> Void) {
        completion(Timeline(entries: [load()], policy: .never))
    }

    /// Favoris d'abord ; sans favori, les derniers prompts passés par Brief.
    private func load() -> BriefEntry {
        do {
            let store = try PromptStore(url: try BriefShared.databaseURL())
            var records = try store.list(filter: .favorites, limit: 6)
            let favorites = !records.isEmpty
            if !favorites { records = try store.list(filter: .brief, limit: 6) }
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

struct BriefWidgetView: View {
    let entry: BriefEntry
    @Environment(\.widgetFamily) private var family

    private let accent = Theme.accent
    private var limit: Int { family == .systemSmall ? 1 : family == .systemMedium ? 3 : 6 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: entry.favorites ? "star.fill" : "sparkles").foregroundStyle(accent)
                entry.favorites ? Text("Favoris") : Text("Récents")
                Spacer()
                Link(destination: BriefShared.openURL) {
                    Image(systemName: "plus.circle.fill").foregroundStyle(accent)
                }
            }
            .font(.system(size: 12, weight: .semibold))

            if let error = entry.error {
                Text(error).font(.system(size: 11)).foregroundStyle(.secondary)
            } else if entry.items.isEmpty {
                Text("Aucun prompt. Ton raccourci global ouvre Brief.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ForEach(entry.items.prefix(limit)) { item in
                    Link(destination: BriefShared.copyURL(id: item.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text)
                                .font(.system(size: family == .systemSmall ? 13 : 12))
                                .lineLimit(family == .systemSmall ? 5 : 2)
                            if !item.project.isEmpty && family != .systemSmall {
                                Text(item.project).font(.system(size: 10)).foregroundStyle(accent)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(BriefShared.openURL)
    }
}

@main
struct BriefWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BriefWidget", provider: BriefProvider()) { BriefWidgetView(entry: $0) }
            .configurationDisplayName(Text(verbatim: "Brief"))
            .description("Tes prompts favoris, copiés en un clic.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
