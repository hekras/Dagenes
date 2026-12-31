import SwiftUI

/// Lists the reminders and todos from all diary entries.
/// Clicking the checkbox toggles the item; clicking the text opens the file it's written in.
/// The to-dos are grouped by due date (Overdue, Today, This Week, …), highest priority first,
/// and can be filtered by project.
struct TasksPanel: View {
    let reminders: [DiaryTask]
    let todos: [DiaryTask]
    var projects: [ProjectSummary] = []
    let onOpen: (DiaryTask) -> Void
    let onToggle: (DiaryTask) -> Void
    var onSetStatus: (DiaryTask, DiaryTask.Status) -> Void = { _, _ in }

    /// When on, checked items are hidden. Remembered across launches, separately for each list.
    @AppStorage("hideCheckedReminders") private var hideCheckedReminders = false
    @AppStorage("hideCheckedTodos") private var hideCheckedTodos = false
    /// The project the to-dos are filtered by: a `ProjectSummary.id`, `noProjectFilter`, or empty for all.
    @AppStorage("todoProjectFilter") private var projectFilter = ""

    private static let noProjectFilter = "\u{0}none"

    // A plain stack rather than a `List`, so the panel can scroll together with the calendar above it.
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            section(
                "Reminders",
                tasks: reminders,
                hidesChecked: $hideCheckedReminders,
                emptyText: "No reminders",
                allCheckedText: "No open reminders"
            ) {
                EmptyView()
            }
            section(
                "To-dos",
                tasks: filteredTodos,
                hidesChecked: $hideCheckedTodos,
                emptyText: projectFilter.isEmpty ? "No to-dos" : "No to-dos in this project",
                allCheckedText: "No open to-dos",
                groupsByDueDate: true
            ) {
                projectMenu
            }
        }
        .padding()
    }

    private var filteredTodos: [DiaryTask] {
        switch projectFilter {
        case "": todos
        case Self.noProjectFilter: todos.filter { $0.project == nil }
        default: todos.filter { $0.projectID == projectFilter }
        }
    }

    /// Chooses the project the to-dos are filtered by.
    private var projectMenu: some View {
        Menu {
            Picker("Project", selection: $projectFilter) {
                Text("All Projects").tag("")
                Text("No Project").tag(Self.noProjectFilter)
                if !projects.isEmpty {
                    Divider()
                    ForEach(projects) { project in
                        Text(project.name).tag(project.id)
                    }
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Project", systemImage: projectFilter.isEmpty ? "briefcase" : "briefcase.fill")
                .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(projectFilterHelp)
    }

    private var projectFilterHelp: Text {
        switch projectFilter {
        case "": Text("Show the to-dos of one project")
        case Self.noProjectFilter: Text("Showing to-dos without a project")
        default: Text("Showing project: \(projects.first { $0.id == projectFilter }?.name ?? projectFilter)")
        }
    }

    private func section(
        _ title: LocalizedStringKey,
        tasks: [DiaryTask],
        hidesChecked: Binding<Bool>,
        emptyText: LocalizedStringKey,
        allCheckedText: LocalizedStringKey,
        groupsByDueDate: Bool = false,
        @ViewBuilder accessory: () -> some View
    ) -> some View {
        let visible = hidesChecked.wrappedValue ? tasks.filter { !$0.isChecked } : tasks
        // Lazy, so only the rows scrolled into view are built.
        return LazyVStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                Spacer()

                accessory()

                Toggle(isOn: hidesChecked) {
                    Label(
                        "Hide Checked",
                        systemImage: hidesChecked.wrappedValue
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle"
                    )
                    .labelStyle(.iconOnly)
                }
                .toggleStyle(.button)
                .buttonStyle(.borderless)
                .help(hidesChecked.wrappedValue ? "Show all items" : "Show only unchecked items")
            }

            if tasks.isEmpty {
                emptyRow(emptyText)
            } else if visible.isEmpty {
                emptyRow(allCheckedText)
            }
            if groupsByDueDate {
                ForEach(TaskDueGroup.grouped(visible), id: \.group) { group, tasks in
                    TaskGroupHeader(group: group, count: tasks.count)
                    ForEach(tasks) { task in
                        row(for: task)
                    }
                }
            } else {
                ForEach(visible) { task in
                    row(for: task)
                }
            }
        }
    }

    private func row(for task: DiaryTask) -> some View {
        TaskRow(task: task, onOpen: onOpen, onToggle: onToggle, onSetStatus: onSetStatus)
            // A task that changes status (or moves to another group) gets a fresh row, never a stale one.
            .id("\(task.status)-\(task.id)")
    }

    private func emptyRow(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

/// The small title above a group of to-dos, e.g. "Overdue · 3".
struct TaskGroupHeader: View {
    let group: TaskDueGroup
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Text(group.title)
            Text(count, format: .number)
                .foregroundStyle(.tertiary)
        }
        .font(.caption.weight(.semibold))
        .textCase(.uppercase)
        .foregroundStyle(group == .overdue ? Color.red : Color.secondary)
        .padding(.top, 4)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One task in a list: its checkbox, text, and a line with its due date, priority, project or source.
/// Right-click for the other statuses (in progress, cancelled).
struct TaskRow: View {
    let task: DiaryTask
    let onOpen: (DiaryTask) -> Void
    let onToggle: (DiaryTask) -> Void
    let onSetStatus: (DiaryTask, DiaryTask.Status) -> Void
    /// Off in a project's own list, where the project name would repeat on every row.
    var showsProject = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                onToggle(task)
            } label: {
                Image(systemName: task.status.systemImage)
                    .foregroundStyle(checkboxColor)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(task.title))
            .accessibilityValue(Text(task.status.title))

            Button {
                onOpen(task)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if let symbol = prioritySymbol {
                            Image(systemName: symbol)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(priorityColor)
                                .help(Text(task.priority.title))
                                .accessibilityLabel(Text(task.priority.title))
                        }
                        Text(cachedInlineMarkdown: task.title)
                            .strikethrough(task.isChecked)
                            .foregroundStyle(task.isChecked ? .secondary : .primary)
                    }
                    details
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(task.entryDate == nil ? Text("Opens the note") : Text("Opens the entry"))
        }
        .contextMenu {
            ForEach([DiaryTask.Status.open, .inProgress, .done, .cancelled], id: \.self) { status in
                Button {
                    onSetStatus(task, status)
                } label: {
                    Label {
                        Text(status.title)
                    } icon: {
                        Image(systemName: status.systemImage)
                    }
                }
                .disabled(status == task.status)
            }
            Divider()
            Button("Open") { onOpen(task) }
        }
    }

    /// Due date or reminder time, repeat, subtasks, project, and where the task is written.
    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let parentTitle = task.parentTitle {
                // A subtask: the task it belongs to.
                HStack(spacing: 3) {
                    Image(systemName: "arrow.turn.down.right")
                    Text(cachedInlineMarkdown: parentTitle)
                }
                .lineLimit(1)
                .help("Subtask")
            }
            dateAndSource
        }
    }

    private var dateAndSource: some View {
        HStack(spacing: 8) {
            if let reminderText = task.reminderText {
                // ⏳ for a tidsrum (a period with a start and an end), ⏰ for a reminder at one time.
                Text("\(task.isTimeSpan ? "⏳" : "⏰") \(reminderText)")
                    .foregroundStyle(task.isOverdue() ? Color.red : Color.secondary)
                    .help(task.isTimeSpan ? Text("Tidsrum") : Text("Reminder"))
            }
            if let dueDate = task.dueDate {
                Text("📅 \(dueDate.formatted(.dateTime.day().month(.abbreviated)))")
                    .help(dueDate.formatted(date: .complete, time: .omitted))
                    .foregroundStyle(task.isOverdue() ? Color.red : Color.secondary)
            }
            if let recurrence = task.recurrence {
                Image(systemName: "repeat")
                    .help(Text(recurrence.title))
                    .accessibilityLabel(Text(recurrence.title))
            }
            if task.subtaskCount > 0 {
                Label("\(task.subtasksDone)/\(task.subtaskCount)", systemImage: "checklist")
                    .foregroundStyle(task.subtasksDone == task.subtaskCount ? Color.accentColor : Color.secondary)
                    .help("Subtasks done")
            }
            if showsProject, let project = task.project {
                Label(project, systemImage: "briefcase")
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
            if task.reminderDate == nil, task.dueDate == nil {
                if let entryDate = task.entryDate {
                    Text(entryDate.formatted(date: .abbreviated, time: .omitted))
                } else if !showsProject || task.project == nil {
                    Label(task.fileTitle, systemImage: "doc.text")
                        .lineLimit(1)
                        .help(task.path)
                }
            }
        }
    }

    private var checkboxColor: Color {
        switch task.status {
        case .open: .secondary
        case .inProgress: .orange
        case .done: .accentColor
        case .cancelled: .secondary
        }
    }

    private var prioritySymbol: String? {
        switch task.priority {
        case .highest: "exclamationmark.3"
        case .high: "exclamationmark.2"
        case .medium: "exclamationmark"
        case .normal: nil
        case .low: "arrow.down"
        case .lowest: "arrow.down.to.line"
        }
    }

    private var priorityColor: Color {
        switch task.priority {
        case .highest: .red
        case .high: .orange
        case .medium: .yellow
        case .normal, .low, .lowest: .secondary
        }
    }
}

#Preview {
    let markdown = """
    - [ ] Læge (@2026-11-28 08:15)
    - [x] Tandlæge (@2026-11-20 10:00)
    - [ ] Købe **mælk** 📅 2026-12-01 ⏫
    - [/] Ny forside #project/Website due:2026-12-04
    - [ ] Tekster til siden #project/Website !low
        - [x] Forside
        - [ ] Om os
    - [ ] Ugentlig oprydning 🔁 every week 📅 2026-12-05
    - [-] Gammel idé
    - [x] Vaske tøj
    """
    let tasks = DiaryTask.tasks(in: markdown, path: "2026-11-27.md", entryDate: .now)
    TasksPanel(
        reminders: tasks.filter { $0.reminderDate != nil },
        todos: tasks.filter { $0.reminderDate == nil },
        projects: ProjectSummary.summaries(of: tasks),
        onOpen: { _ in },
        onToggle: { _ in }
    )
    .frame(width: 300)
}
