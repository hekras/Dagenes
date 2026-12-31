import Foundation
import WidgetKit

/// One reminder, tidsrum or due to-do, as shown in the widget and read out by Siri.
///
/// The widget has its own copy of this type (`DagenesWidget/AgendaSnapshot.swift`) that reads the same file:
/// keep the two in step.
nonisolated struct AgendaItem: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// A reminder at a moment (or on a day).
        case reminder
        /// A tidsrum, from `start` to `end`.
        case timeSpan
        /// A to-do without a reminder: due that day, or written on that day's page.
        case due
    }

    let title: String
    let kind: Kind
    let start: Date
    var end: Date?
    var isAllDay: Bool
    /// The file it's written in, relative to the diary folder.
    let path: String
}

/// The coming days' open reminders, tidsrum and due to-dos, written by the app to the app group's folder
/// so the widget (which can't read the diary folder) and Siri (which can't wait for the whole folder to be
/// read) can show them straight away.
nonisolated struct AgendaSnapshot: Codable, Sendable {
    var updated: Date
    var items: [AgendaItem]

    static let appGroup = "group.com.henryks.dagbog"
    /// How many days ahead are included.
    static let daysAhead = 14

    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "Agenda.json")
    }

    static func read() -> AgendaSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AgendaSnapshot.self, from: data)
    }

    /// Saves the snapshot and asks the widgets to redraw, if it differs from the saved one.
    static func save(_ snapshot: AgendaSnapshot) {
        guard let url = fileURL else { return }
        if let saved = read(), saved.items == snapshot.items { return }
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The open items among `reminders` and `todos` from today until `daysAhead` days ahead (to-dos by their
    /// due date or the day page they're on), plus overdue to-dos, earliest first.
    static func make(reminders: [DiaryTask], todos: [DiaryTask], now: Date = .now) -> AgendaSnapshot {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let horizon = calendar.date(byAdding: .day, value: daysAhead + 1, to: today) ?? today
        var items: [AgendaItem] = []
        for task in reminders where !task.isChecked {
            guard let start = task.reminderDate, start < horizon else { continue }
            // Still relevant today: a reminder from today on, or a tidsrum that hasn't ended.
            guard (task.reminderEnd ?? start) >= today else { continue }
            items.append(AgendaItem(
                title: task.title,
                kind: task.reminderEnd == nil ? .reminder : .timeSpan,
                start: start,
                end: task.reminderEnd,
                isAllDay: task.isAllDay,
                path: task.path
            ))
        }
        for task in todos where !task.isChecked {
            // A due date, or else the day of the page it's written on (from today on; older pages' open to-dos
            // without a due date aren't listed).
            let day: Date
            if let due = task.dueDate {
                day = due
            } else if let entryDate = task.entryDate, entryDate >= today {
                day = entryDate
            } else {
                continue
            }
            guard day < horizon else { continue }
            items.append(AgendaItem(title: task.title, kind: .due, start: day, end: nil, isAllDay: true, path: task.path))
        }
        items.sort { ($0.start, $0.title) < ($1.start, $1.title) }
        return AgendaSnapshot(updated: now, items: items)
    }

    /// The items on `day`: tidsrum covering it, reminders and due to-dos that day, and (for today) overdue to-dos.
    func items(on day: Date) -> [AgendaItem] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let isToday = calendar.isDateInToday(day)
        return items.filter { item in
            switch item.kind {
            case .timeSpan:
                item.start < end && (item.end ?? item.start) > start
            case .reminder:
                item.start >= start && item.start < end
            case .due:
                item.start < end && (isToday || item.start >= start)
            }
        }
    }
}
