import Foundation

/// A project and how far along its tasks are, for the projects panel.
/// Projects come from `#project/Name` tags and note folders (see `DiaryTask.project`).
struct ProjectSummary: Identifiable, Hashable {
    /// The project's name as first written, e.g. `"Website"`.
    let name: String
    /// Tasks that count towards the project: all except cancelled ones.
    let total: Int
    let done: Int
    let inProgress: Int
    /// Open or in-progress tasks that are due before today, or whose reminder time has passed.
    let overdue: Int
    /// The earliest due date (or reminder time) of the open tasks.
    let nextDue: Date?

    /// Projects are the same regardless of upper or lower case.
    var id: String { name.lowercased() }

    /// Tasks still to do (open or in progress).
    var remaining: Int { total - done }

    /// The share of tasks done, 0…1.
    var progress: Double { total == 0 ? 0 : Double(done) / Double(total) }

    /// One summary per project, projects with tasks left first, then by name.
    static func summaries(of tasks: [DiaryTask], today: Date = AppClock.now) -> [ProjectSummary] {
        var names: [String: String] = [:]
        var tasksByProject: [String: [DiaryTask]] = [:]
        for task in tasks {
            guard let project = task.project, let id = task.projectID else { continue }
            names[id] = names[id] ?? project
            tasksByProject[id, default: []].append(task)
        }
        return tasksByProject.map { id, tasks in
            let counted = tasks.filter { $0.status != .cancelled }
            return ProjectSummary(
                name: names[id] ?? id,
                total: counted.count,
                done: counted.filter { $0.status == .done }.count,
                inProgress: counted.filter { $0.status == .inProgress }.count,
                overdue: counted.filter { $0.isOverdue(today: today) }.count,
                nextDue: counted.filter { !$0.isChecked }.compactMap { $0.dueDate ?? $0.reminderDate }.min()
            )
        }
        .sorted { ($0.remaining == 0 ? 1 : 0, $0.name.lowercased()) < ($1.remaining == 0 ? 1 : 0, $1.name.lowercased()) }
    }
}

/// The groups of the smart to-do list, by due date.
enum TaskDueGroup: CaseIterable, Hashable {
    case overdue, today, thisWeek, later, earlier, noDate

    var title: LocalizedStringResource {
        switch self {
        case .overdue: "Overdue"
        case .today: "Today"
        case .thisWeek: "This Week"
        case .later: "Later"
        case .earlier: "Earlier"
        case .noDate: "No Due Date"
        }
    }

    /// The group a task belongs in. Done tasks that were due before today go in `.earlier`, not `.overdue`.
    static func group(of task: DiaryTask, today: Date = AppClock.now) -> TaskDueGroup {
        guard let dueDate = task.dueDate else { return .noDate }
        var calendar = Calendar(identifier: .gregorian)
        // Weeks run Monday to Sunday, as in the calendar.
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        let startOfToday = calendar.startOfDay(for: today)
        if dueDate < startOfToday {
            return task.isChecked ? .earlier : .overdue
        }
        if calendar.isDate(dueDate, inSameDayAs: today) {
            return .today
        }
        if let week = calendar.dateInterval(of: .weekOfYear, for: today), dueDate < week.end {
            return .thisWeek
        }
        return .later
    }

    /// `tasks` in groups (in the order of `allCases`, empty groups left out). Within a group, the highest
    /// priority comes first, then the earliest due date, then the order of `tasks`.
    static func grouped(_ tasks: [DiaryTask], today: Date = AppClock.now) -> [(group: TaskDueGroup, tasks: [DiaryTask])] {
        var byGroup: [TaskDueGroup: [(offset: Int, task: DiaryTask)]] = [:]
        for (offset, task) in tasks.enumerated() {
            byGroup[group(of: task, today: today), default: []].append((offset, task))
        }
        return allCases.compactMap { group in
            guard let items = byGroup[group] else { return nil }
            let sorted = items.sorted {
                let lhs = ($0.task.priority.rawValue, $1.task.dueDate ?? .distantFuture, $1.offset)
                let rhs = ($1.task.priority.rawValue, $0.task.dueDate ?? .distantFuture, $0.offset)
                return lhs > rhs
            }
            return (group, sorted.map(\.task))
        }
    }
}
