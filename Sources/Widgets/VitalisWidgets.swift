import AppIntents
import SwiftUI
import WidgetKit

// Home Screen and Lock Screen widgets. What they show is the person's choice: touch and hold, then Edit Widget.

extension TodayStat: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Number"
    static let caseDisplayRepresentations: [TodayStat: DisplayRepresentation] = [
        .calories: "Calories", .protein: "Protein", .carbs: "Carbs", .fat: "Fat", .water: "Water", .sun: "Sunlight", .burned: "Burned",
    ]
}

extension TodayLook: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Background"
    static let caseDisplayRepresentations: [TodayLook: DisplayRepresentation] = [.aurora: "Aurora", .ink: "Ink", .paper: "Paper"]
}

struct TodayOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Today"
    static let description = IntentDescription("Choose what the widget shows.")

    @Parameter(title: "In the ring", default: .calories) var main: TodayStat
    @Parameter(title: "First", default: .protein) var first: TodayStat
    @Parameter(title: "Second", default: .water) var second: TodayStat
    @Parameter(title: "Third", default: .sun) var third: TodayStat
    @Parameter(title: "Background", default: .aurora) var look: TodayLook
}

struct TodayEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let options: TodayOptions
}

struct TodayProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: .now, snapshot: .placeholder, options: TodayOptions()) }

    func snapshot(for options: TodayOptions, in context: Context) async -> TodayEntry {
        TodayEntry(date: .now, snapshot: context.isPreview ? .placeholder : (WidgetSnapshot.load() ?? .empty), options: options)
    }

    func timeline(for options: TodayOptions, in context: Context) async -> Timeline<TodayEntry> {
        // The app reloads timelines when numbers change; also refresh just after midnight to start the new day.
        let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400)).addingTimeInterval(60)
        return Timeline(entries: [TodayEntry(date: .now, snapshot: WidgetSnapshot.load() ?? .empty, options: options)], policy: .after(midnight))
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry
    private var s: WidgetSnapshot { entry.snapshot }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: entry.options.main.share(s)) {
                EmptyView()
            } currentValueLabel: {
                AlgizMark().fill(.primary).padding(13)
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel(s.isEmpty ? "Open Avalon to start" : "\(Int(s.caloriesLeft)) kilocalories left")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    AlgizMark().fill(.primary).frame(width: 10, height: 13)
                    Text(s.isEmpty ? "Avalon" : "\(Int(s.caloriesLeft).formatted()) kcal left").font(.headline).widgetAccentable()
                }
                Text(s.isEmpty ? "Open the app to start" : "\(String(format: "%.1f", s.waterLitres)) L water · \(Int(s.sunMinutes)) min sun").font(.caption)
                Gauge(value: s.progress) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity)
            }
        default:
            let o = entry.options
            TodayFace(snapshot: s, main: o.main, rows: [o.first, o.second, o.third], look: o.look, wide: family == .systemMedium,
                      addURL: family == .systemMedium ? WidgetSnapshot.addFoodURL : nil)
        }
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "VitalisToday", intent: TodayOptions.self, provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { entry.options.look.background }
        }
        .configurationDisplayName("Today")
        .description("Your day at a glance. Touch and hold to choose what it shows.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct VitalisWidgets: WidgetBundle {
    var body: some Widget { TodayWidget() }
}
