import SwiftUI
import WidgetKit

struct UsageEntry: TimelineEntry {
    let date: Date
    let report: UsageReport
    let error: String?
}

struct UsageProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: .now, report: UsageReport(period: .week, scope: .all, now: .now, lastScan: nil), error: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) { completion(load()) }

    // L'app recharge la timeline après chaque scan (5 min) ; le délai ici est le filet si l'app ne tourne pas.
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        completion(Timeline(entries: [load()], policy: .after(.now.addingTimeInterval(15 * 60))))
    }

    private func load() -> UsageEntry {
        let period = UsageSettings.period, scope = UsageSettings.scope
        do {
            let store = try UsageStore.openDefault()
            return UsageEntry(date: .now, report: try store.report(period: period, scope: scope), error: nil)
        } catch {
            return UsageEntry(date: .now, report: UsageReport(period: period, scope: scope, now: .now, lastScan: nil),
                              error: error.localizedDescription)
        }
    }
}

struct UsageWidgetView: View {
    let entry: UsageEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let error = entry.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.secondary)
            } else if entry.report.lastScan == nil {
                Text("Pas encore de données : lance Usage Claude, il scanne les transcripts.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                UsageWidgetContent(report: entry.report, family: family)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(UsageShared.openURL)
    }
}

@main
struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: UsageSettings.widgetKind, provider: UsageProvider()) { UsageWidgetView(entry: $0) }
            .configurationDisplayName(Text(verbatim: "Usage Claude"))
            .description("Où partent tes tokens : coût, modèles, projets, contexte par appel.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}
