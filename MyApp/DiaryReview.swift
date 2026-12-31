import Foundation

/// What a review page shows: a week or a month (an overview and continuous reading of its entries),
/// or a tag (continuous reading of everything that uses it).
enum DiaryReview: Hashable {
    /// The week starting on this Monday.
    case week(Date)
    /// The month starting on this day.
    case month(Date)
    /// A tag, without `#`.
    case tag(String)

    /// ISO weeks: Monday to Sunday, week 1 is the first with four days in the new year (as in the calendar).
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .current
        return calendar
    }

    /// The week containing `date`.
    static func week(containing date: Date) -> DiaryReview {
        .week(calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date)
    }

    /// The month containing `date`.
    static func month(containing date: Date) -> DiaryReview {
        .month(calendar.dateInterval(of: .month, for: date)?.start ?? date)
    }

    /// The days covered, or `nil` for a tag.
    var interval: DateInterval? {
        switch self {
        case .week(let start): Self.calendar.dateInterval(of: .weekOfYear, for: start)
        case .month(let start): Self.calendar.dateInterval(of: .month, for: start)
        case .tag: nil
        }
    }

    /// The days covered (`yyyy-MM-dd`), in order. Empty for a tag.
    var dayKeys: [String] {
        guard let interval else { return [] }
        var keys: [String] = []
        var day = interval.start
        while day < interval.end {
            keys.append(DiaryStore.key(for: day))
            guard let next = Self.calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return keys
    }

    /// E.g. "Week 49, 2026", "December 2026" or "#idea".
    var title: String {
        switch self {
        case .week(let start):
            let week = Self.calendar.component(.weekOfYear, from: start)
            let year = Self.calendar.component(.yearForWeekOfYear, from: start)
            return String(localized: "Week \(week), \(String(year))")
        case .month(let start):
            return start.formatted(.dateTime.month(.wide).year()).localizedCapitalized
        case .tag(let tag):
            return "#" + tag
        }
    }

    /// The days covered, written out: "30 Nov – 6 Dec 2026". `nil` for months and tags.
    var subtitle: String? {
        guard case .week = self, let interval,
              let last = Self.calendar.date(byAdding: .day, value: -1, to: interval.end)
        else { return nil }
        return (interval.start..<last).formatted(.interval.day().month(.abbreviated).year())
    }

    /// The week or month before (`by: -1`) or after (`by: 1`). Tags stay the same.
    func moved(by offset: Int) -> DiaryReview {
        switch self {
        case .week(let start):
            .week(Self.calendar.date(byAdding: .weekOfYear, value: offset, to: start) ?? start)
        case .month(let start):
            .month(Self.calendar.date(byAdding: .month, value: offset, to: start) ?? start)
        case .tag:
            self
        }
    }

    /// The folder that review notes are written in.
    static let folder = "Reviews"

    /// The review note for a week or month: `Reviews/2026-W49.md` or `Reviews/2026-12.md`. `nil` for a tag.
    var notePath: String? {
        switch self {
        case .week(let start):
            let week = Self.calendar.component(.weekOfYear, from: start)
            let year = Self.calendar.component(.yearForWeekOfYear, from: start)
            return Self.folder + "/" + String(format: "%04d-W%02d.md", year, week)
        case .month(let start):
            let components = Self.calendar.dateComponents([.year, .month], from: start)
            return Self.folder + "/" + String(format: "%04d-%02d.md", components.year ?? 0, components.month ?? 0)
        case .tag:
            return nil
        }
    }

    /// The template the review note starts from.
    var templateName: String? {
        switch self {
        case .week: DiaryTemplates.weeklyReviewName
        case .month: DiaryTemplates.monthlyReviewName
        case .tag: nil
        }
    }

    /// Whether `task` belongs to the period: written in one of its days, due (or reminding) in it,
    /// or a tidsrum that's going on during it.
    func contains(_ task: DiaryTask) -> Bool {
        guard let interval else { return false }
        if let start = task.reminderDate, let end = task.reminderEnd, start < interval.end, end > interval.start {
            return true
        }
        return [task.entryDate, task.dueDate, task.reminderDate].contains { date in
            date.map { interval.contains($0) && $0 < interval.end } ?? false
        }
    }
}

/// A day entry in a review: its day, how many words, and its first line.
struct ReviewDay: Identifiable, Hashable {
    let key: String
    let date: Date
    let wordCount: Int
    let firstLine: String

    var id: String { key }
}

/// The first line of an entry worth showing as a summary, without list marks. Headings are only used
/// when there's nothing else (an entry's heading is often just its date).
func summaryLine(of markdown: String, maxLength: Int = 140) -> String {
    var firstHeading: String?
    for line in markdown.split(whereSeparator: \.isNewline) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let isHeading = trimmed.firstMatch(of: #/^#{1,6} /#) != nil
        let text = trimmed
            .replacing(/^(?:#{1,6} |[-*+] (?:\[.\] )?|\d+[.)] |> )/, with: "")
            .trimmingCharacters(in: .whitespaces)
        // Skip empty lines, dividers, table separators and image-only lines.
        guard !text.isEmpty, text.wholeMatch(of: /[-=*_|: ]+/) == nil, !text.hasPrefix("![") else { continue }
        if isHeading {
            firstHeading = firstHeading ?? text
            continue
        }
        return shortened(text, to: maxLength)
    }
    return firstHeading.map { shortened($0, to: maxLength) } ?? ""
}

private func shortened(_ text: String, to maxLength: Int) -> String {
    text.count > maxLength ? String(text.prefix(maxLength)) + "…" : text
}
