import SwiftUI
import WidgetKit

struct WakeEntry: TimelineEntry {
    let date: Date
    let numbers: WidgetNumbers
}

struct WakeProvider: TimelineProvider {
    static func empty(_ d: Date) -> WidgetNumbers { WidgetNumbers(day: WidgetNumbers.dayKey(d), sleep: "–", recovery: "–", strain: "–", at: 0) }
    static let example = WidgetNumbers(day: "", sleep: "82", recovery: "74", strain: "9.3", at: 0)

    func placeholder(in context: Context) -> WakeEntry { WakeEntry(date: Date(), numbers: Self.example) }

    func getSnapshot(in context: Context, completion: @escaping (WakeEntry) -> Void) {
        let now = Date()
        completion(WakeEntry(date: now, numbers: context.isPreview ? Self.example : today(now)))
    }

    // Today's numbers now, and dashes from midnight on: a new day starts empty, like in the app.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WakeEntry>) -> Void) {
        let now = Date()
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now.addingTimeInterval(86400)
        completion(Timeline(entries: [WakeEntry(date: now, numbers: today(now)), WakeEntry(date: midnight, numbers: Self.empty(midnight))], policy: .atEnd))
    }

    private func today(_ now: Date) -> WidgetNumbers {
        guard let n = WidgetShare.read(), n.day == WidgetNumbers.dayKey(now) else { return Self.empty(now) }
        return n
    }
}

extension View {
    @ViewBuilder func wakeGround() -> some View {
        if #available(iOS 17.0, *) { containerBackground(Color.black, for: .widget) } else { background(Color.black) }
    }
}

extension WidgetConfiguration {
    func wakeMargins() -> some WidgetConfiguration {
        if #available(iOS 17.0, *) { return contentMarginsDisabled() } else { return self }
    }
}

struct WakeOneView: View {
    @Environment(\.widgetFamily) private var family
    let metric: WakeMetric
    let numbers: WidgetNumbers
    var body: some View {
        if family == .accessoryCircular { WakeRoundView(metric: metric, numbers: numbers).wakeGround() }
        else { WakeSmallView(metric: metric, numbers: numbers).wakeGround() }
    }
}

struct WakeAllWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WakeAll", provider: WakeProvider()) { WakeWideView(numbers: $0.numbers).wakeGround() }
            .configurationDisplayName("Today")
            .description("Sleep, recovery and strain.")
            .supportedFamilies([.systemMedium])
            .wakeMargins()
    }
}

struct WakeRecoveryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WakeRecovery", provider: WakeProvider()) { WakeOneView(metric: .recovery, numbers: $0.numbers) }
            .configurationDisplayName("Recovery")
            .description("How recovered you are today.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
            .wakeMargins()
    }
}

struct WakeSleepWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WakeSleep", provider: WakeProvider()) { WakeOneView(metric: .sleep, numbers: $0.numbers) }
            .configurationDisplayName("Sleep")
            .description("How much of the sleep you needed you got.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
            .wakeMargins()
    }
}

struct WakeStrainWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WakeStrain", provider: WakeProvider()) { WakeOneView(metric: .strain, numbers: $0.numbers) }
            .configurationDisplayName("Strain")
            .description("How hard your day has been so far.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
            .wakeMargins()
    }
}

@main
struct WakeWidgets: WidgetBundle {
    var body: some Widget {
        WakeAllWidget()
        WakeRecoveryWidget()
        WakeSleepWidget()
        WakeStrainWidget()
    }
}
