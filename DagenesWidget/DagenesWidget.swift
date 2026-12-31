import WidgetKit
import SwiftUI

/// What the widget shows at a moment: the items on that day and the next days with something planned.
struct AgendaEntry: TimelineEntry {
    let date: Date
    /// `nil` before the app has written its first snapshot (it hasn't been opened since the widget was added).
    let snapshot: AgendaSnapshot?

    var today: [AgendaItem] { snapshot?.items(on: date) ?? [] }

    /// The next days (after today) with something planned, with their items.
    var upcoming: [(day: Date, items: [AgendaItem])] {
        guard let snapshot else { return [] }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        return (1...AgendaSnapshot.daysAhead).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            // Overdue to-dos are only listed under today.
            let items = snapshot.items(on: day).filter { !($0.kind == .due && $0.start < day) }
            return items.isEmpty ? nil : (day, items)
        }
    }
}

struct AgendaProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgendaEntry {
        AgendaEntry(date: .now, snapshot: .example)
    }

    func getSnapshot(in context: Context, completion: @escaping (AgendaEntry) -> Void) {
        completion(AgendaEntry(date: .now, snapshot: context.isPreview ? .example : AgendaSnapshot.read() ?? .example))
    }

    /// One entry now, and one at each coming reminder today (so the next one moves to the top) and at midnight.
    /// The app asks for a new timeline whenever its reminders and to-dos change.
    func getTimeline(in context: Context, completion: @escaping (Timeline<AgendaEntry>) -> Void) {
        let snapshot = AgendaSnapshot.read()
        let now = Date.now
        let calendar = Calendar.current
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let changes = (snapshot?.items ?? [])
            .flatMap { [$0.start, $0.end].compactMap { $0 } }
            .filter { $0 > now && $0 < midnight }
        let dates = ([now] + Set(changes).sorted() + [midnight])
        let entries = dates.map { AgendaEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(midnight)))
    }
}

struct AgendaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AgendaEntry

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryInline:
            if let first = remaining.first {
                Text("\(timeText(first)) \(first.title)")
                    .privacySensitive()
            } else {
                Text("Nothing planned")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("Today")
                    .font(.headline)
                    .widgetAccentable()
                if remaining.isEmpty {
                    Text("Nothing planned")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(remaining.prefix(2).enumerated()), id: \.offset) { _, item in
                        Text("\(timeText(item)) \(item.title)")
                            .lineLimit(1)
                            .privacySensitive()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        #endif
        default:
            list
        }
    }

    /// Today's items, without reminders that have passed (tidsrum stay until they end).
    private var remaining: [AgendaItem] {
        entry.today.filter { item in
            item.kind == .due || item.isAllDay || (item.end ?? item.start) >= entry.date
        }
    }

    /// How many lines fit in each size.
    private var maxLines: Int {
        switch family {
        case .systemSmall, .systemMedium: 4
        case .systemLarge: 11
        case .systemExtraLarge: 11
        default: 3
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.date, format: family == .systemSmall
                     ? .dateTime.weekday(.abbreviated).day().month(.abbreviated)
                     : .dateTime.weekday(.wide).day().month(.abbreviated))
                    .font(.subheadline.bold())
                    .foregroundStyle(.tint)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "book.closed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if entry.snapshot == nil {
                Text("Open Dagenes once to show your plans here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if remaining.isEmpty && (family == .systemSmall || entry.upcoming.isEmpty) {
                Text("Nothing planned today")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    switch line {
                    case .day(let day):
                        Text(day, format: .dateTime.weekday(.wide).day().month(.abbreviated))
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    case .item(let item):
                        row(item)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private enum Line {
        case day(Date)
        case item(AgendaItem)
    }

    /// Today's items, then (in the bigger sizes) the next days with their dates, as many as fit.
    private var lines: [Line] {
        var lines = remaining.map(Line.item)
        if family != .systemSmall {
            for (day, items) in entry.upcoming {
                guard lines.count + 2 <= maxLines else { break }
                lines.append(.day(day))
                lines += items.map(Line.item)
            }
        }
        return Array(lines.prefix(maxLines))
    }

    private func row(_ item: AgendaItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol(for: item))
                .font(.caption2)
                .foregroundStyle(color(for: item))
                .frame(width: 12)
            let time = timeText(item)
            if !time.isEmpty {
                Text(time)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(item.title)
                .font(.caption)
                .lineLimit(1)
                // Hidden on a locked iPhone, if the person has chosen so for widgets.
                .privacySensitive()
        }
    }

    private func symbol(for item: AgendaItem) -> String {
        switch item.kind {
        case .reminder: "bell"
        case .timeSpan: "clock"
        case .due: "circle"
        }
    }

    private func color(for item: AgendaItem) -> Color {
        if item.kind == .due, item.start < Calendar.current.startOfDay(for: entry.date) {
            return .red
        }
        switch item.kind {
        case .reminder: return .orange
        case .timeSpan: return .blue
        case .due: return .secondary
        }
    }

    /// "09:00" for a reminder or tidsrum; empty for all-day items, to-dos and tidsrum that began on an earlier day.
    private func timeText(_ item: AgendaItem) -> String {
        guard item.kind != .due, !item.isAllDay,
              item.start >= Calendar.current.startOfDay(for: entry.date)
        else { return "" }
        return item.start.formatted(date: .omitted, time: .shortened)
    }
}

struct DagenesWidget: Widget {
    let kind = "DagenesAgenda"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AgendaProvider()) { entry in
            AgendaWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Today in Dagenes")
        .description("Today's reminders, tidsrum and to-dos that are due, and what's coming up.")
        .supportedFamilies(Self.families)
    }

    private static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline]
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }
}

extension AgendaSnapshot {
    /// Shown in the widget gallery and before the app has written its first snapshot.
    static var example: AgendaSnapshot {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func at(_ day: Int, _ hour: Int) -> Date {
            calendar.date(byAdding: DateComponents(day: day, hour: hour), to: today) ?? today
        }
        return AgendaSnapshot(updated: .now, items: [
            AgendaItem(title: "Kaffe med Anna", kind: .reminder, start: at(0, 10), end: nil, isAllDay: false, path: ""),
            AgendaItem(title: "Undervisning", kind: .timeSpan, start: at(0, 14), end: at(0, 16), isAllDay: false, path: ""),
            AgendaItem(title: "Betal regning", kind: .due, start: at(0, 0), end: nil, isAllDay: true, path: ""),
            AgendaItem(title: "Tandlæge", kind: .reminder, start: at(1, 9), end: nil, isAllDay: false, path: ""),
        ])
    }
}

#Preview(as: .systemMedium) {
    DagenesWidget()
} timeline: {
    AgendaEntry(date: .now, snapshot: .example)
}

#Preview(as: .systemSmall) {
    DagenesWidget()
} timeline: {
    AgendaEntry(date: .now, snapshot: .example)
}
