import SwiftUI

/// Lists the projects with how far along they are. Clicking a project shows all its tasks, from every
/// day entry and note, grouped by status.
struct ProjectsPanel: View {
    let projects: [ProjectSummary]
    /// All tasks of a project, by `ProjectSummary.id`.
    let tasksInProject: (String) -> [DiaryTask]
    let onOpen: (DiaryTask) -> Void
    let onToggle: (DiaryTask) -> Void
    let onSetStatus: (DiaryTask, DiaryTask.Status) -> Void
    /// Creates a note for a new project from the `Project` template.
    var onCreateProject: (String) -> Void = { _ in }
    let onCollapse: () -> Void

    @State private var isNamingProject = false
    @State private var newProjectName = ""

    /// The project being shown (its id), or `nil` for the list of projects. Remembered across launches.
    @AppStorage("selectedProject") private var selectedProjectID = ""
    @AppStorage("hideDoneProjectTasks") private var hidesDone = false

    private var selectedProject: ProjectSummary? {
        projects.first { $0.id == selectedProjectID }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                if let project = selectedProject {
                    projectDetail(project)
                } else {
                    projectList
                }
            }
        }
    }

    private var header: some View {
        HStack {
            if let project = selectedProject {
                Button {
                    withAnimation { selectedProjectID = "" }
                } label: {
                    Label("Projects", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Back to all projects")

                Text(project.name)
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Text("Projects")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if selectedProject != nil {
                Toggle(isOn: $hidesDone) {
                    Label(
                        "Hide Done",
                        systemImage: hidesDone
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle"
                    )
                    .labelStyle(.iconOnly)
                }
                .toggleStyle(.button)
                .buttonStyle(.borderless)
                .help(hidesDone ? "Show all tasks" : "Hide done and cancelled tasks")
            }
            if selectedProject == nil {
                Button {
                    newProjectName = ""
                    isNamingProject = true
                } label: {
                    Label("New Project", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("New project from the Project template")
            }
            Button(action: onCollapse) {
                Label("Hide Projects", systemImage: "sidebar.left")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Hide the projects")
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .alert("New Project", isPresented: $isNamingProject) {
            TextField("Name", text: $newProjectName)
            Button("Create") {
                let name = newProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    onCreateProject(name)
                }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A note is created in the Projects folder from Templates/Project.md.")
        }
    }

    // MARK: All projects

    @ViewBuilder
    private var projectList: some View {
        if projects.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("No projects yet")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Add a tag like `#project/Website` to a task or a note, or put notes with tasks in a folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        } else {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(projects) { project in
                    Button {
                        withAnimation { selectedProjectID = project.id }
                    } label: {
                        ProjectRow(project: project)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: One project

    private func projectDetail(_ project: ProjectSummary) -> some View {
        let tasks = tasksInProject(project.id)
        let visible = hidesDone ? tasks.filter { !$0.isChecked } : tasks
        return LazyVStack(alignment: .leading, spacing: 8) {
            ProjectProgress(project: project)
                .padding(.bottom, 4)

            if visible.isEmpty {
                Text(tasks.isEmpty ? "No tasks" : "No open tasks")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            // One flat list of headers and rows (not a list per status inside the lazy stack), with each
            // row's identity including its status, so a task that changes status gets a fresh row.
            ForEach(Self.items(for: visible)) { item in
                switch item {
                case .header(let status, let count):
                    HStack(spacing: 4) {
                        Text(status?.title ?? "Overdue")
                        Text(count, format: .number)
                            .foregroundStyle(.tertiary)
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(status == nil ? Color.red : Color.secondary)
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)
                case .task(let task, _):
                    TaskRow(task: task, onOpen: onOpen, onToggle: onToggle, onSetStatus: onSetStatus, showsProject: false)
                }
            }
        }
        .padding()
    }
}

extension ProjectsPanel {
    /// A line in a project's task list: a status heading, or a task.
    enum Item: Identifiable {
        /// A heading: a status, or "Overdue" when `status` is `nil`.
        case header(DiaryTask.Status?, count: Int)
        case task(DiaryTask, isOverdue: Bool)

        var id: String {
            switch self {
            case .header(let status, _): "header-\(status.map { "\($0)" } ?? "overdue")"
            case .task(let task, let isOverdue): "\(isOverdue ? "overdue" : "\(task.status)")-\(task.id)"
            }
        }
    }

    /// The tasks grouped: overdue first, then in progress, open, done and cancelled. Open tasks by due date,
    /// highest priority first; the rest as written.
    static func items(for tasks: [DiaryTask], now: Date = AppClock.now) -> [Item] {
        var items: [Item] = []
        let overdue = tasks.filter { $0.isOverdue(today: now) }
        if !overdue.isEmpty {
            items.append(.header(nil, count: overdue.count))
            items += sortedByDue(overdue).map { .task($0, isOverdue: true) }
        }
        for status in [DiaryTask.Status.inProgress, .open, .done, .cancelled] {
            let inStatus = tasks.filter { $0.status == status && !$0.isOverdue(today: now) }
            guard !inStatus.isEmpty else { continue }
            let sorted = status.isClosed ? inStatus : sortedByDue(inStatus)
            items.append(.header(status, count: sorted.count))
            items += sorted.map { .task($0, isOverdue: false) }
        }
        return items
    }

    /// Highest priority first, then the earliest due date or reminder time.
    private static func sortedByDue(_ tasks: [DiaryTask]) -> [DiaryTask] {
        tasks.enumerated().sorted { lhs, rhs in
            let lhsDate = lhs.element.dueDate ?? lhs.element.reminderDate ?? .distantFuture
            let rhsDate = rhs.element.dueDate ?? rhs.element.reminderDate ?? .distantFuture
            return (rhs.element.priority.rawValue, lhsDate, lhs.offset) < (lhs.element.priority.rawValue, rhsDate, rhs.offset)
        }
        .map(\.element)
    }
}

/// A project in the list: name, progress bar, and counts.
private struct ProjectRow: View {
    let project: ProjectSummary

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: project.remaining == 0 ? "checkmark.circle.fill" : "briefcase")
                .foregroundStyle(project.remaining == 0 ? Color.accentColor : Color.secondary)
                .frame(width: 20)
            ProjectProgress(project: project, showsName: true)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// A project's progress bar with "7 of 12 done", overdue tasks and the next due date.
private struct ProjectProgress: View {
    let project: ProjectSummary
    var showsName = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsName {
                Text(project.name)
                    .lineLimit(1)
            }
            ProgressView(value: project.progress)
                .progressViewStyle(.linear)
                .tint(project.overdue > 0 ? .red : .accentColor)
            HStack(spacing: 8) {
                Text("\(project.done)/\(project.total) done")
                // In the list there's only room for the most important counts.
                if project.inProgress > 0, !showsName {
                    Text("\(project.inProgress) in progress")
                        .foregroundStyle(.orange)
                }
                if project.overdue > 0 {
                    Text("\(project.overdue) overdue")
                        .foregroundStyle(.red)
                }
                Spacer(minLength: 0)
                if let nextDue = project.nextDue {
                    Text("📅 \(nextDue.formatted(.dateTime.day().month(.abbreviated)))")
                        .help("Next due date")
                }
            }
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    let markdown = """
    - [ ] Ny forside #project/Website due:2026-11-30 ⏫
    - [/] Tekster #project/Website 📅 2026-12-20
    - [x] Domæne #project/Website
    - [-] Gammel idé #project/Website
    - [ ] Pakke til ferien #project/Ferie !low
    """
    let tasks = DiaryTask.tasks(in: markdown, path: "2026-11-27.md", entryDate: .now)
    ProjectsPanel(
        projects: ProjectSummary.summaries(of: tasks),
        tasksInProject: { id in tasks.filter { $0.projectID == id } },
        onOpen: { _ in },
        onToggle: { _ in },
        onSetStatus: { _, _ in },
        onCollapse: {}
    )
    .frame(width: 300, height: 500)
}
