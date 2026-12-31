import Foundation

/// Something with a time on the timeline: a reminder (a milestone), a tidsrum (a bar from start to end),
/// or a to-do with a due date (a milestone on that day).
struct GanttItem: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A reminder at a moment in time.
        case milestone
        /// A tidsrum, from `start` to `end`.
        case span
        /// A to-do that must be done by a day. Shown in the middle of that day.
        case due
    }

    let task: DiaryTask
    let kind: Kind
    let start: Date
    /// The same as `start` for milestones and due dates.
    let end: Date

    var id: String { task.id }

    /// The item for a task, or `nil` if the task has no time (no reminder and no due date).
    init?(task: DiaryTask) {
        self.task = task
        if let start = task.reminderDate {
            self.start = start
            if let end = task.reminderEnd {
                kind = .span
                self.end = end
            } else {
                kind = .milestone
                self.end = start
            }
        } else if let dueDate = task.dueDate {
            kind = .due
            let middle = dueDate.addingTimeInterval(12 * 3600)
            start = middle
            end = middle
        } else {
            return nil
        }
    }
}

/// A project (or the items without a project) with its items, earliest first.
struct GanttGroup: Identifiable, Hashable {
    /// The project's identity (`DiaryTask.projectID`), or `""` for items without a project.
    let id: String
    /// The project's name, or `nil` for items without a project.
    let name: String?
    let items: [GanttItem]

    /// From the earliest start to the latest end of the items.
    var start: Date { items.map(\.start).min() ?? .now }
    var end: Date { items.map(\.end).max() ?? .now }
    var doneCount: Int { items.filter { $0.task.status == .done }.count }
    /// Cancelled items don't count, as in the projects panel.
    var countedItems: Int { items.filter { $0.task.status != .cancelled }.count }

    /// The tasks with a time, grouped by project. Projects come first, the one starting earliest first;
    /// items without a project come last. With `hidingClosed`, done and cancelled items are left out.
    static func groups(from tasks: [DiaryTask], hidingClosed: Bool) -> [GanttGroup] {
        var itemsByProject: [String: [GanttItem]] = [:]
        var names: [String: String] = [:]
        for task in tasks {
            guard !(hidingClosed && task.isChecked), let item = GanttItem(task: task) else { continue }
            let id = task.projectID ?? ""
            itemsByProject[id, default: []].append(item)
            if let project = task.project, names[id] == nil {
                names[id] = project
            }
        }
        let groups = itemsByProject.map { id, items in
            GanttGroup(
                id: id,
                name: id.isEmpty ? nil : names[id],
                items: items.sorted { ($0.start, $0.end, $0.task.title) < ($1.start, $1.end, $1.task.title) }
            )
        }
        return groups.sorted { first, second in
            if first.name == nil || second.name == nil {
                return second.name == nil && first.name != nil
            }
            return first.start < second.start
        }
    }
}

/// Converts between dates and horizontal positions on the timeline.
struct GanttScale {
    /// The date at the left edge (x = 0).
    let start: Date
    /// How wide one day is.
    let pointsPerDay: Double

    static let secondsPerDay = 86_400.0
    /// From about 60 years on screen to an hour filling a wide window.
    static let pointsPerDayRange = 0.05...4_000.0

    func x(for date: Date) -> CGFloat {
        CGFloat(date.timeIntervalSince(start) / Self.secondsPerDay * pointsPerDay)
    }

    func date(atX x: CGFloat) -> Date {
        start.addingTimeInterval(Double(x) / pointsPerDay * Self.secondsPerDay)
    }

    /// The steps of the time axis at this zoom: small steps (with grid lines) and the larger ones they're grouped in.
    var units: (minor: GanttAxisUnit, major: GanttAxisUnit?) {
        switch pointsPerDay {
        case 960...: (.hours(1), .day)
        case 320...: (.hours(3), .day)
        case 120...: (.hours(6), .day)
        case 16...: (.day, .month)
        case 3...: (.week, .month)
        case 0.9...: (.month, .year)
        case 0.3...: (.quarter, .year)
        default: (.year, nil)
        }
    }
}

/// A step of the time axis.
enum GanttAxisUnit: Hashable {
    case hours(Int)
    case day, week, month, quarter, year

    /// The start of every step that begins in `range`, and the one before (which may reach into it).
    /// At most 2000, so a very wide range can't hang the app.
    func ticks(in range: ClosedRange<Date>, calendar: Calendar) -> [Date] {
        guard var date = firstTick(atOrBefore: range.lowerBound, calendar: calendar) else { return [] }
        var ticks: [Date] = []
        while date <= range.upperBound, ticks.count < 2000 {
            ticks.append(date)
            guard let next = self.next(after: date, calendar: calendar), next > date else { break }
            date = next
        }
        return ticks
    }

    private func firstTick(atOrBefore date: Date, calendar: Calendar) -> Date? {
        switch self {
        case .hours(let step):
            let day = calendar.startOfDay(for: date)
            let hour = calendar.component(.hour, from: date)
            return calendar.date(byAdding: .hour, value: hour - hour % step, to: day)
        case .day:
            return calendar.startOfDay(for: date)
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start
        case .month:
            return calendar.dateInterval(of: .month, for: date)?.start
        case .quarter:
            guard let month = calendar.dateInterval(of: .month, for: date)?.start else { return nil }
            let monthNumber = calendar.component(.month, from: month)
            return calendar.date(byAdding: .month, value: -((monthNumber - 1) % 3), to: month)
        case .year:
            return calendar.dateInterval(of: .year, for: date)?.start
        }
    }

    private func next(after date: Date, calendar: Calendar) -> Date? {
        switch self {
        case .hours(let step): calendar.date(byAdding: .hour, value: step, to: date)
        case .day: calendar.date(byAdding: .day, value: 1, to: date)
        case .week: calendar.date(byAdding: .weekOfYear, value: 1, to: date)
        case .month: calendar.date(byAdding: .month, value: 1, to: date)
        case .quarter: calendar.date(byAdding: .month, value: 3, to: date)
        case .year: calendar.date(byAdding: .year, value: 1, to: date)
        }
    }

    /// The label of a step starting at `date`. `isMajor` gives the longer form used in the top row.
    func label(for date: Date, calendar: Calendar, isMajor: Bool, pointsPerDay: Double) -> String {
        switch self {
        case .hours:
            return date.formatted(date: .omitted, time: .shortened)
        case .day:
            if isMajor {
                return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
            }
            // Room for the weekday when days are wide enough.
            return pointsPerDay >= 44
                ? date.formatted(.dateTime.weekday(.abbreviated).day())
                : date.formatted(.dateTime.day())
        case .week:
            return String(localized: "W\(calendar.component(.weekOfYear, from: date))", comment: "Week number on the timeline axis")
        case .month:
            return isMajor
                ? date.formatted(.dateTime.month(.wide).year())
                : date.formatted(.dateTime.month(pointsPerDay >= 2.5 ? .wide : .abbreviated))
        case .quarter:
            return "Q\((calendar.component(.month, from: date) - 1) / 3 + 1)"
        case .year:
            return date.formatted(.dateTime.year())
        }
    }
}
