import AppIntents
import SwiftUI
import WidgetKit
import UsageCore
import UsageUI

enum Choice: String, AppEnum {
    case codex, gemini, grok, claude, custom
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Subscription"
    static let caseDisplayRepresentations: [Choice: DisplayRepresentation] = [
        .codex: "Codex", .gemini: "Gemini", .grok: "Grok", .claude: "Claude", .custom: "Custom"
    ]
}

struct SelectSubscription: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a subscription"
    @Parameter(title: "Subscription", default: .codex) var subscription: Choice
}

struct Entry: TimelineEntry {
    let date: Date
    let provider: Provider
    let snapshot: UsageSnapshot
}

struct TimelineSource: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), provider: .codex, snapshot: UsageSnapshot())
    }

    func snapshot(for configuration: SelectSubscription, in context: Context) async -> Entry {
        let provider = Provider(rawValue: configuration.subscription.rawValue)!
        var value = UsageSnapshot()
        do { value = try SnapshotStore.shared(provider).load() }
        catch { value.fail(.storage) }
        return Entry(date: Date(), provider: provider, snapshot: value)
    }

    func timeline(for configuration: SelectSubscription, in context: Context) async -> Timeline<Entry> {
        let first = await snapshot(for: configuration, in: context)
        let entries = first.snapshot.timelineDates(from: first.date).map {
            Entry(date: $0, provider: first.provider, snapshot: first.snapshot)
        }
        return Timeline(entries: entries, policy: .after(first.date.addingTimeInterval(UsageSnapshot.refreshInterval)))
    }
}

struct Card: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry
    var body: some View {
        UsageCard(provider: entry.provider, snapshot: entry.snapshot,
            date: UsageSnapshot.widgetEvaluationDate(entryDate: entry.date, renderedAt: Date()), compact: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(for: .widget) { ValhallaSurface() }
    }
}

@main struct AIUsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AIUsage", intent: SelectSubscription.self,
                               provider: TimelineSource()) { entry in Card(entry: entry) }
            .configurationDisplayName("AI Usage")
            .description("Edit the widget to choose a subscription enabled in AI Usage.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
