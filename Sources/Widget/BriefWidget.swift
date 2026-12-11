import SwiftUI
import WidgetKit

struct BriefProvider: TimelineProvider {
    func placeholder(in context: Context) -> BriefEntry {
        BriefEntry(date: .now, items: [.init(id: 0, text: String(localized: "Refonds la page Réglages, soit rigoureux."), project: "atlas")],
                   favorites: true, error: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (BriefEntry) -> Void) { completion(BriefEntry.load()) }

    // L'app recharge les timelines à chaque changement de la bibliothèque.
    func getTimeline(in context: Context, completion: @escaping (Timeline<BriefEntry>) -> Void) {
        completion(Timeline(entries: [BriefEntry.load()], policy: .never))
    }
}

struct BriefWidgetView: View {
    let entry: BriefEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        BriefWidgetContent(entry: entry, family: family)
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
