import Foundation

/// A checkbox item (`- [ ]` / `- [x]`) found in a diary entry.
/// Items with a timestamp like `(@2026-11-28 08:15)` are reminders; the rest are todos.
/// A reminder can also be a *tidsrum* (a period of time) with a start and an end:
/// `(@2026-12-10 09:00 - 11:30)`, `(@2026-12-10 09:00 - 2026-12-12 17:00)` or whole days `(@2026-12-22 - 2027-01-02)`.
///
/// A task line can also hold (compatible with the Obsidian Tasks plugin):
/// - a status: `[ ]` open, `[/]` in progress, `[x]` done, `[-]` cancelled,
/// - a due date: `📅 2026-12-10`, `due:2026-12-10`, or `(@2026-12-10)` (like a reminder, without the time),
/// - a priority: `🔺 ⏫ 🔼 🔽 ⏬` or `!highest !high !medium !low !lowest`,
/// - a project: a `#project/Name` (or `#projekt/Name`) tag,
/// - a repeat rule: `🔁 every week` or `repeat:every 2 weeks` (see `Recurrence`).
///
/// Checkboxes indented under a task are its subtasks.
nonisolated struct DiaryTask: Identifiable, Hashable, Sendable {
    /// How often a recurring task comes back: `every day`, `every 2 weeks`, `monthly`, …
    /// When it's ticked off, a new open copy with the next due date is added above it.
    struct Recurrence: Hashable {
        let unit: Calendar.Component
        let count: Int

        /// Matches a repeat rule: `🔁 every week`, `🔁 every 2 months`, `repeat:weekly`, `repeat:every 3 days`.
        static let pattern = /(?<marker>🔁\s*|repeat:)(?<rule>every\s+(?:\d+\s+)?(?:day|week|month|year)s?|daily|weekly|monthly|yearly)/
            .ignoresCase()

        init?(rule: Substring) {
            let words = rule.lowercased().split(separator: " ")
            switch words.first {
            case "daily": (unit, count) = (.day, 1)
            case "weekly": (unit, count) = (.weekOfYear, 1)
            case "monthly": (unit, count) = (.month, 1)
            case "yearly": (unit, count) = (.year, 1)
            case "every":
                let count = words.count == 3 ? Int(words[1]) ?? 1 : 1
                guard let word = words.last, count > 0 else { return nil }
                switch word.hasSuffix("s") ? word.dropLast() : word {
                case "day": unit = .day
                case "week": unit = .weekOfYear
                case "month": unit = .month
                case "year": unit = .year
                default: return nil
                }
                self.count = count
            default: return nil
            }
        }

        /// The date one repeat after `date`.
        func next(after date: Date) -> Date {
            Calendar.current.date(byAdding: unit, value: count, to: date) ?? date
        }

        var title: LocalizedStringResource {
            switch (unit, count) {
            case (.day, 1): "Every day"
            case (.weekOfYear, 1): "Every week"
            case (.month, 1): "Every month"
            case (.year, 1): "Every year"
            case (.day, _): "Every \(count) days"
            case (.weekOfYear, _): "Every \(count) weeks"
            case (.month, _): "Every \(count) months"
            default: "Every \(count) years"
            }
        }
    }

    enum Status: Hashable {
        case open, inProgress, done, cancelled

        /// The character between the brackets.
        var mark: Character {
            switch self {
            case .open: " "
            case .inProgress: "/"
            case .done: "x"
            case .cancelled: "-"
            }
        }

        init(mark: Character) {
            switch mark {
            case "/": self = .inProgress
            case "-": self = .cancelled
            case "x", "X": self = .done
            default: self = .open
            }
        }

        /// Done or cancelled: nothing left to do.
        var isClosed: Bool { self == .done || self == .cancelled }

        var title: LocalizedStringResource {
            switch self {
            // Its own key: in other languages the status ("not done yet") differs from the verb "Open".
            case .open: LocalizedStringResource("Open (task status)", defaultValue: "Open", comment: "Task status: not done yet")
            case .inProgress: "In Progress"
            case .done: "Done"
            case .cancelled: "Cancelled"
            }
        }

        var systemImage: String {
            switch self {
            case .open: "square"
            case .inProgress: "square.lefthalf.filled"
            case .done: "checkmark.square.fill"
            case .cancelled: "xmark.square"
            }
        }
    }

    enum Priority: Int, Comparable, CaseIterable {
        case lowest, low, normal, medium, high, highest

        static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }

        /// The Obsidian Tasks emoji.
        var emoji: String? {
            switch self {
            case .highest: "🔺"
            case .high: "⏫"
            case .medium: "🔼"
            case .normal: nil
            case .low: "🔽"
            case .lowest: "⏬"
            }
        }

        var title: LocalizedStringResource {
            switch self {
            case .highest: "Highest priority"
            case .high: "High priority"
            case .medium: "Medium priority"
            case .normal: "Normal priority"
            case .low: "Low priority"
            case .lowest: "Lowest priority"
            }
        }

        init?(word: Substring) {
            switch word.lowercased() {
            case "highest": self = .highest
            case "high": self = .high
            case "medium": self = .medium
            case "low": self = .low
            case "lowest": self = .lowest
            default: return nil
            }
        }

        init?(emojiScalar scalar: Unicode.Scalar) {
            guard let priority = Priority.allCases.first(where: { $0.emoji?.unicodeScalars.first == scalar }) else {
                return nil
            }
            self = priority
        }
    }

    /// The file the item is written in, relative to the diary folder,
    /// e.g. `"2026-11-24.md"` or `"Todos/Todos.md"`.
    let path: String
    /// The day, if the item is written in a day entry; `nil` for notes.
    let entryDate: Date?
    /// The item's line number (0-based) in the entry.
    let line: Int
    /// The item's text with any reminder timestamp, due date and priority removed.
    let title: String
    let status: Status
    /// When the reminder is due (for a tidsrum: when it starts), or `nil` for a plain todo.
    let reminderDate: Date?
    /// For a tidsrum: when it ends. For whole days, the start of the day after the last day.
    var reminderEnd: Date? = nil
    /// For a tidsrum of whole days (written without times).
    var isAllDay = false
    /// The day the task must be done by (start of that day), if it has a due date.
    let dueDate: Date?
    let priority: Priority
    /// The project the task belongs to, e.g. `"Website"`: from a `#project/…` tag on the line, else one
    /// anywhere in the note, else the note's top folder. `nil` for tasks in day entries without a project tag.
    /// Subtasks without a project tag of their own belong to their task's project.
    var project: String?
    let recurrence: Recurrence?
    /// For a subtask: the line and title of the task it's indented under.
    var parentLine: Int?
    var parentTitle: String?
    /// For a task with subtasks (at any depth): how many there are, and how many are done.
    /// Cancelled subtasks don't count.
    var subtaskCount = 0
    var subtasksDone = 0

    /// Done or cancelled.
    var isChecked: Bool { status.isClosed }

    /// The project's identity: the same project regardless of upper or lower case.
    var projectID: String? { project?.lowercased() }

    /// Whether this is a tidsrum: a reminder with a start and an end.
    var isTimeSpan: Bool { reminderEnd != nil }

    /// Open (or in progress), and due before today, or with a reminder time (for a tidsrum: its end) that
    /// has passed.
    func isOverdue(today: Date = AppClock.now) -> Bool {
        guard !status.isClosed else { return false }
        if let dueDate, dueDate < Calendar.current.startOfDay(for: today) {
            return true
        }
        if let end = reminderEnd ?? reminderDate, end < today {
            return true
        }
        return false
    }

    /// Whether the reminder is on `day`: due that day, or for a tidsrum, going on at some time that day.
    func isReminder(on day: Date) -> Bool {
        guard let reminderDate else { return false }
        guard let reminderEnd else { return Calendar.current.isDate(reminderDate, inSameDayAs: day) }
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        return reminderDate < dayEnd && reminderEnd > dayStart
    }

    /// The reminder's time for display: "8 Dec 2026 at 09:30", or for a tidsrum its start and end,
    /// "10 Dec 2026, 09:00 – 11:30" or, for whole days, "22 Dec 2026 – 2 Jan 2027". `nil` without a reminder.
    var reminderText: String? {
        guard let reminderDate else { return nil }
        guard let reminderEnd else { return reminderDate.formatted(date: .abbreviated, time: .shortened) }
        if isAllDay {
            let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: reminderEnd) ?? reminderEnd
            if Calendar.current.isDate(lastDay, inSameDayAs: reminderDate) {
                return reminderDate.formatted(date: .abbreviated, time: .omitted)
            }
            return (reminderDate..<lastDay).formatted(.interval.day().month(.abbreviated).year())
        }
        return (reminderDate..<reminderEnd).formatted(.interval.day().month(.abbreviated).year().hour().minute())
    }

    /// The reminder's time on `day`, short: "08:15", or for a tidsrum the part of it on that day:
    /// "09:00–11:30", "09:00–" (going on after the day), "–17:00" (started before it), or "" (all day).
    func timeText(on day: Date) -> String {
        guard let start = reminderDate else { return "" }
        guard let end = reminderEnd else { return start.formatted(date: .omitted, time: .shortened) }
        let calendar = Calendar.current
        let startsThatDay = calendar.isDate(start, inSameDayAs: day)
        // A tidsrum ending at midnight ends with the day before.
        let endsThatDay = calendar.isDate(end, inSameDayAs: day) && end > calendar.startOfDay(for: day)
        guard !isAllDay, startsThatDay || endsThatDay else { return "" }
        let startText = startsThatDay ? start.formatted(date: .omitted, time: .shortened) : ""
        let endText = endsThatDay ? end.formatted(date: .omitted, time: .shortened) : ""
        return startText + "–" + endText
    }

    /// The days the reminder is on: one day, or every day of a tidsrum (start of each day).
    var reminderDays: [Date] {
        guard let reminderDate else { return [] }
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: reminderDate)
        guard let reminderEnd else { return [day] }
        var days: [Date] = []
        // A tidsrum ending at midnight doesn't reach into that day. At most a year of days.
        while day < reminderEnd, days.count < 366 {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days.isEmpty ? [calendar.startOfDay(for: reminderDate)] : days
    }

    var id: String { "\(path):\(line)" }

    /// The file's name without folder or `.md`, e.g. `"Todos"`.
    var fileTitle: String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// Matches a task list item such as `- [ ] Buy milk`, `  * [x] Done` or `- [/] Started`.
    static let taskPattern = /^\s*[-*+] \[(?<mark>[ xX\/\-])\](?:\s+(?<label>.*))?$/

    /// Matches a due date, `📅 2026-12-10` or `due:2026-12-10`.
    static let duePattern = /(?:📅\s*|due:)(?<date>\d{4}-\d{2}-\d{2})/

    /// Matches a due date written like a reminder without the time, `(@2026-12-10)`.
    static let bracketedDuePattern = /\(@(?<date>\d{4}-\d{2}-\d{2})\)/

    /// Matches a written priority such as `!high`, with the space before it.
    static let priorityWordPattern = /(?:^|\s)!(?<level>highest|high|medium|lowest|low)(?=\s|$)/
        .ignoresCase()

    /// The name of the project a tag (without `#`) stands for: `project/Website` → `Website`.
    nonisolated static func projectName(fromTag tag: String) -> String? {
        let lowercased = tag.lowercased()
        for prefix in ["project/", "projekt/"] where lowercased.hasPrefix(prefix) && tag.count > prefix.count {
            return String(tag.dropFirst(prefix.count))
        }
        return nil
    }

    /// Matches a tidsrum: `(@2026-12-10 09:00 - 11:30)`, `(@2026-12-10 09:00 - 2026-12-12 17:00)` or
    /// whole days, `(@2026-12-22 - 2027-01-02)`. A dash, an en dash or `til` goes between start and end.
    static let timeSpanPattern = /\(@(?<start>\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?)\s*(?:-|–|til)\s*(?<end>\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?|\d{2}:\d{2})\)/

    /// The start and end of a tidsrum, or `nil` if it ends before it starts.
    /// An end without a date is on the start's day; whole days end at the start of the day after the last one.
    static func timeSpan(start: Substring, end: Substring) -> (start: Date, end: Date, isAllDay: Bool)? {
        let isAllDay = start.count == 10 && end.count == 10
        guard let startDate = start.count == 10 ? date(fromDay: start) : date(fromTimestamp: start) else { return nil }
        let endDate: Date?
        switch end.count {
        case 5: endDate = date(fromTimestamp: Substring(start.prefix(10) + " " + end))
        case 10: endDate = date(fromDay: end).flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0) }
        default: endDate = date(fromTimestamp: end)
        }
        guard let endDate, endDate > startDate else { return nil }
        return (startDate, endDate, isAllDay)
    }

    /// Matches a reminder timestamp on a task line, such as `(@2026-11-27 14:30)`.
    static let reminderPattern = /\(@(?<timestamp>\d{4}-\d{2}-\d{2} \d{2}:\d{2})\)/

    /// Finds all checkbox items in a file's Markdown. Checkboxes inside code blocks (```) don't count.
    static func tasks(in markdown: String, path: String, entryDate: Date?) -> [DiaryTask] {
        let codeLines = markdown.contains("```") || markdown.contains("~~~")
            ? MarkdownCodeBlock.lineIndices(in: markdown)
            : []
        // A note's tasks belong to the project tagged anywhere in it, else to the note's top folder.
        var fileProject: String?
        if entryDate == nil {
            fileProject = DiaryTags.tags(inMarkdown: markdown).lazy.compactMap(projectName(fromTag:)).first
            if fileProject == nil, let folder = path.split(separator: "/").dropLast().first {
                fileProject = String(folder)
            }
        }
        var tasks: [DiaryTask] = []
        // The tasks that later, further indented tasks can be subtasks of: (indent, index in `tasks`).
        var parents: [(indent: Int, index: Int)] = []
        for (index, range) in markdown.lineRanges.enumerated() where !codeLines.contains(index) {
            let line = markdown[range]
            guard !line.allSatisfy(\.isWhitespace) else { continue }
            // Any line ends the subtasks of tasks that aren't indented less than it.
            let indent = indentation(of: line)
            while let last = parents.last, last.indent >= indent {
                parents.removeLast()
            }
            // Empty checkboxes (`- [ ] ` with nothing after it, e.g. from a template) aren't tasks yet.
            guard var task = task(fromLine: line, index: index, path: path, entryDate: entryDate, fileProject: fileProject),
                  !task.title.isEmpty
            else { continue }
            if let parent = parents.last {
                task.parentLine = tasks[parent.index].line
                task.parentTitle = tasks[parent.index].title
                if task.project == fileProject, let parentProject = tasks[parent.index].project {
                    task.project = parentProject
                }
                if task.status != .cancelled {
                    for ancestor in parents {
                        tasks[ancestor.index].subtaskCount += 1
                        if task.status == .done {
                            tasks[ancestor.index].subtasksDone += 1
                        }
                    }
                }
            }
            parents.append((indent, tasks.count))
            tasks.append(task)
        }
        return tasks
    }

    /// The width of a line's leading whitespace, a tab counting as four spaces.
    private static func indentation(of line: Substring) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    /// The task on one line, or `nil` if it isn't a checkbox line.
    private static func task(
        fromLine line: Substring,
        index: Int,
        path: String,
        entryDate: Date?,
        fileProject: String?
    ) -> DiaryTask? {
        guard let match = line.wholeMatch(of: taskPattern) else { return nil }
        let label = String(match.output.label ?? "")
        let span = label.firstMatch(of: timeSpanPattern).flatMap { timeSpan(start: $0.output.start, end: $0.output.end) }
        let reminderDate = span?.start
            ?? label.firstMatch(of: reminderPattern).flatMap { date(fromTimestamp: $0.output.timestamp) }
        let dueDay = label.firstMatch(of: duePattern)?.output.date ?? label.firstMatch(of: bracketedDuePattern)?.output.date
        let dueDate = dueDay.flatMap { date(fromDay: $0) }
        let lineProject = label.contains("#")
            ? DiaryTags.tags(inLine: label).lazy.compactMap(projectName(fromTag:)).first
            : nil
        let title = removingPriorityEmoji(from: label)
            .replacing(timeSpanPattern, with: "")
            .replacing(reminderPattern, with: "")
            .replacing(duePattern, with: "")
            .replacing(bracketedDuePattern, with: "")
            .replacing(priorityWordPattern, with: "")
            .replacing(Recurrence.pattern, with: "")
            .replacing(/\s{2,}/, with: " ")
            .trimmingCharacters(in: .whitespaces)
        return DiaryTask(
            path: path,
            entryDate: entryDate,
            line: index,
            title: title,
            status: Status(mark: match.output.mark.first ?? " "),
            reminderDate: reminderDate,
            reminderEnd: span?.end,
            isAllDay: span?.isAllDay ?? false,
            dueDate: dueDate,
            priority: priority(in: label),
            project: lineProject ?? fileProject,
            recurrence: label.firstMatch(of: Recurrence.pattern).flatMap { Recurrence(rule: $0.output.rule) }
        )
    }

    /// The highest priority written on a task line, or `.normal`.
    static func priority(in label: String) -> Priority {
        var found: [Priority] = label.matches(of: priorityWordPattern).compactMap { Priority(word: $0.output.level) }
        for scalar in label.unicodeScalars {
            if let priority = Priority(emojiScalar: scalar) {
                found.append(priority)
            }
        }
        return found.max() ?? .normal
    }

    /// `label` without priority emoji (and the variation selector some keyboards add after them).
    private static func removingPriorityEmoji(from label: String) -> String {
        var scalars = String.UnicodeScalarView()
        var droppedPrevious = false
        for scalar in label.unicodeScalars {
            if Priority(emojiScalar: scalar) != nil {
                droppedPrevious = true
                continue
            }
            if droppedPrevious, scalar == "\u{FE0F}" {
                continue
            }
            droppedPrevious = false
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// Returns `markdown` with the checkbox on `line` flipped: open or in progress → done, done or
    /// cancelled → open. `nil` if that line isn't a checkbox item.
    static func toggling(line index: Int, in markdown: String) -> String? {
        let ranges = markdown.lineRanges
        guard ranges.indices.contains(index),
              let task = markdown[ranges[index]].wholeMatch(of: taskPattern)
        else { return nil }
        let status = Status(mark: task.output.mark.first ?? " ")
        return setting(status.isClosed ? .open : .done, line: index, in: markdown)
    }

    /// Returns `markdown` with the checkbox on `line` set to `status`, or `nil` if that line isn't a
    /// checkbox item. Everything else, including line endings, is left untouched.
    static func setting(_ status: Status, line index: Int, in markdown: String) -> String? {
        let ranges = markdown.lineRanges
        guard ranges.indices.contains(index),
              let task = markdown[ranges[index]].wholeMatch(of: taskPattern)
        else { return nil }
        // The match is on a substring of `markdown`, so its indices are valid in `markdown` itself.
        let mark = task.output.mark
        var updated = markdown
        updated.replaceSubrange(mark.startIndex..<mark.endIndex, with: String(status.mark))
        // Ticking off a recurring task adds the next one, open, above it.
        if status == .done, Status(mark: mark.first ?? " ") != .done,
           let next = nextOccurrence(ofLine: String(markdown[ranges[index]])) {
            let lineBreak = markdown.contains("\r\n") ? "\r\n" : "\n"
            updated.insert(contentsOf: next + lineBreak, at: ranges[index].lowerBound)
        }
        return updated
    }

    /// For a line with a repeat rule: the same line, open, with its due date and reminder time moved one
    /// repeat on. Without either, it gets a due date one repeat from today. `nil` if the line doesn't repeat.
    static func nextOccurrence(ofLine line: String, today: Date = .now) -> String? {
        guard let rule = line.firstMatch(of: Recurrence.pattern),
              let recurrence = Recurrence(rule: rule.output.rule),
              let task = line.wholeMatch(of: taskPattern)
        else { return nil }
        var next = line
        next.replaceSubrange(task.output.mark.startIndex..<task.output.mark.endIndex, with: " ")
        var hasDate = false
        next = next.replacing(duePattern) { match in
            hasDate = true
            guard let due = date(fromDay: match.output.date) else { return String(match.output.0) }
            return String(match.output.0).replacing(match.output.date, with: DiaryStore.key(for: recurrence.next(after: due)))
        }
        next = next.replacing(bracketedDuePattern) { match in
            hasDate = true
            guard let due = date(fromDay: match.output.date) else { return String(match.output.0) }
            return "(@\(DiaryStore.key(for: recurrence.next(after: due))))"
        }
        next = next.replacing(timeSpanPattern) { match in
            hasDate = true
            let start = match.output.start, end = match.output.end
            guard let startDate = start.count == 10 ? date(fromDay: start) : date(fromTimestamp: start) else {
                return String(match.output.0)
            }
            let newStart = recurrence.next(after: startDate)
            let newStartText = start.count == 10 ? DiaryStore.key(for: newStart) : timestamp(for: newStart)
            let newEndText: String
            switch end.count {
            case 5:
                newEndText = String(end)
            case 10:
                newEndText = date(fromDay: end).map { DiaryStore.key(for: recurrence.next(after: $0)) } ?? String(end)
            default:
                newEndText = date(fromTimestamp: end).map { timestamp(for: recurrence.next(after: $0)) } ?? String(end)
            }
            return "(@\(newStartText) - \(newEndText))"
        }
        next = next.replacing(reminderPattern) { match in
            hasDate = true
            guard let reminder = date(fromTimestamp: match.output.timestamp) else { return String(match.output.0) }
            return "(@\(timestamp(for: recurrence.next(after: reminder))))"
        }
        if !hasDate {
            // Same style as the repeat rule: `🔁 …` → `📅 …`, `repeat:…` → `due:…`.
            let day = DiaryStore.key(for: recurrence.next(after: Calendar.current.startOfDay(for: today)))
            next += rule.output.marker.hasPrefix("🔁") ? " 📅 \(day)" : " due:\(day)"
        }
        return next
    }

    /// Returns `markdown` with the time of the task on `line` changed, keeping the way it's written:
    /// a tidsrum gets `start` and `end` (whole days stay whole days, with `end` the start of the day after
    /// the last one; an end written as just a time stays that way while it's on the start's day), a reminder
    /// gets `start`, and a due date (`📅`, `due:` or `(@…)`) gets `start`'s day. `nil` if that line isn't a
    /// checkbox item with a time.
    static func rescheduling(line index: Int, in markdown: String, start: Date, end: Date?) -> String? {
        let ranges = markdown.lineRanges
        guard ranges.indices.contains(index) else { return nil }
        let line = markdown[ranges[index]]
        guard line.wholeMatch(of: taskPattern) != nil else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        let replacement: (range: Range<String.Index>, text: String)
        if let span = line.firstMatch(of: timeSpanPattern), let end {
            let oldStart = span.output.start, oldEnd = span.output.end
            // Keep the separator as written: `-`, `–` or `til`, with its spaces.
            let separator = String(line[oldStart.endIndex..<oldEnd.startIndex])
            let isAllDay = oldStart.count == 10 && oldEnd.count == 10
            let startText: String
            let endText: String
            if isAllDay {
                startText = DiaryStore.key(for: start)
                // Whole days end at the start of the day after the last one.
                let lastDay = calendar.date(byAdding: .day, value: -1, to: end) ?? end
                endText = DiaryStore.key(for: max(lastDay, start))
            } else {
                startText = oldStart.count == 10 ? DiaryStore.key(for: start) : timestamp(for: start)
                if oldEnd.count == 5, calendar.isDate(end, inSameDayAs: start) {
                    endText = String(timestamp(for: end).suffix(5))
                } else {
                    endText = timestamp(for: end)
                }
            }
            replacement = (span.range, "(@\(startText)\(separator)\(endText))")
        } else if let reminder = line.firstMatch(of: reminderPattern) {
            replacement = (reminder.output.timestamp.startIndex..<reminder.output.timestamp.endIndex, timestamp(for: start))
        } else if let due = line.firstMatch(of: duePattern) {
            replacement = (due.output.date.startIndex..<due.output.date.endIndex, DiaryStore.key(for: start))
        } else if let due = line.firstMatch(of: bracketedDuePattern) {
            replacement = (due.output.date.startIndex..<due.output.date.endIndex, DiaryStore.key(for: start))
        } else {
            return nil
        }
        // The matches are on a substring of `markdown`, so their indices are valid in `markdown` itself.
        var updated = markdown
        updated.replaceSubrange(replacement.range, with: replacement.text)
        return updated
    }

    /// `yyyy-MM-dd HH:mm` in the user's time zone.
    static func timestamp(for date: Date) -> String {
        let components = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "%04d-%02d-%02d %02d:%02d",
            components.year ?? 0, components.month ?? 0, components.day ?? 0, components.hour ?? 0, components.minute ?? 0
        )
    }

    /// For display: reminder timestamps like `(@2026-11-27 14:30)` become `⏰ 2026-11-27 14:30`,
    /// `due:2026-12-10` becomes `📅 2026-12-10`, and `!high` becomes `⏫`.
    static func formattingReminders(in label: Substring) -> Substring {
        let formatted = label
            .replacing(timeSpanPattern) { match in "⏳ \(match.output.start) – \(match.output.end)" }
            .replacing(reminderPattern) { match in "⏰ \(match.output.timestamp)" }
            .replacing(/due:(?<date>\d{4}-\d{2}-\d{2})/) { match in "📅 \(match.output.date)" }
            .replacing(bracketedDuePattern) { match in "📅 \(match.output.date)" }
            .replacing(/repeat:/) { _ in "🔁 " }
            .replacing(priorityWordPattern) { match in
                " " + (Priority(word: match.output.level)?.emoji ?? "")
            }
        return Substring(formatted)
    }

    /// Parses `yyyy-MM-dd` as the start of that day in the user's time zone.
    private static func date(fromDay day: Substring) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Parses `yyyy-MM-dd HH:mm` in the user's time zone.
    private static func date(fromTimestamp timestamp: Substring) -> Date? {
        let parts = timestamp.split { $0 == "-" || $0 == " " || $0 == ":" }.compactMap { Int($0) }
        guard parts.count == 5 else { return nil }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4])
        return Calendar(identifier: .gregorian).date(from: components)
    }
}

nonisolated extension String {
    /// The range of each line, excluding line breaks.
    /// Working with ranges lets callers edit lines in place while keeping the original line endings
    /// (`"\r\n"` is a single `Character` in Swift, so splitting on `"\n"` would miss it).
    var lineRanges: [Range<Index>] {
        var ranges: [Range<Index>] = []
        var start = startIndex
        for index in indices where self[index].isNewline {
            ranges.append(start..<index)
            start = self.index(after: index)
        }
        ranges.append(start..<endIndex)
        return ranges
    }
}
