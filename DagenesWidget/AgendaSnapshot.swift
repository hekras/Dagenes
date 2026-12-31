import Foundation

// A copy of the app's `MyApp/AgendaSnapshot.swift` (reading only): the app writes the file, the widget reads it.
// Keep the two in step.

/// One reminder, tidsrum or due to-do, as shown in the widget and read out by Siri.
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
