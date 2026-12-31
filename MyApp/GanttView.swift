import SwiftUI

/// A Gantt chart of projects, reminders and tidsrum: one row per item, grouped by project. Reminders are
/// milestones (◆), tidsrum are bars from start to end, and to-dos with a due date are open milestones (◇).
/// Zoom with pinch, ⌘-scroll or the buttons; pan by dragging or scrolling sideways.
struct GanttView: View {
    /// All tasks; the ones with a time are shown.
    let tasks: [DiaryTask]
    let onOpen: (DiaryTask) -> Void
    let onSetStatus: (DiaryTask, DiaryTask.Status) -> Void
    /// Moves a task to a new time: a start, and an end for a tidsrum (see `DiaryStore.reschedule`).
    let onReschedule: (DiaryTask, Date, Date?) -> Void
    let onClose: () -> Void

    /// The zoom and the date at the left edge, remembered across launches.
    @AppStorage("ganttPointsPerDay") private var pointsPerDay = 24.0
    @AppStorage("ganttStart") private var startTime = Date.now.addingTimeInterval(-7 * GanttScale.secondsPerDay).timeIntervalSinceReferenceDate
    @AppStorage("ganttHidesClosed") private var hidesClosed = false
    /// Projects folded up to their summary row.
    @State private var collapsedGroups: Set<String> = []

    /// The width of the chart (right of the labels).
    @State private var chartWidth: CGFloat = 600
    /// The left-edge date when a drag began, and the zoom and left edge when a pinch began.
    @State private var dragStartTime: Double?
    @State private var magnifyStart: (pointsPerDay: Double, startTime: Double)?
    /// Where the pointer is, in the timeline's coordinates, for zooming around it.
    @State private var hoverLocation: CGPoint?
    /// On iPhone and iPad: whether a sideways pan is going on (vertical scrolling is paused meanwhile).
    @State private var isPanningSideways = false
    /// The item being moved or resized, with its new times while the drag goes on.
    @State private var editing: (id: String, start: Date, end: Date)?
    #if os(macOS)
    @State private var scrollMonitor: Any?
    #endif

    private static let labelWidth: CGFloat = 260
    private static let rowHeight: CGFloat = 26
    private static let axisHeight: CGFloat = 44
    private static let coordinateSpace = "gantt"

    private var calendar: Calendar { DiaryReview.calendar }

    private var scale: GanttScale {
        GanttScale(start: Date(timeIntervalSinceReferenceDate: startTime), pointsPerDay: pointsPerDay)
    }

    /// What dragging an item changes: the whole item, or (for a tidsrum) just its start or end.
    private enum DragHandle {
        case move, start, end
    }

    /// A row of the chart: a project's summary, or an item in it.
    private enum Row: Identifiable {
        case group(GanttGroup)
        case item(GanttItem)

        var id: String {
            switch self {
            case .group(let group): "group:" + group.id
            case .item(let item): "item:" + item.id
            }
        }
    }

    var body: some View {
        let groups = GanttGroup.groups(from: tasks, hidingClosed: hidesClosed)
        VStack(spacing: 0) {
            header(groups: groups)
                .padding()
            Divider()
            if groups.isEmpty {
                ContentUnavailableView(
                    "Nothing on the Timeline",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Reminders, tidsrum and to-dos with a due date appear here.")
                )
            } else {
                timeline(rows: rows(for: groups))
            }
        }
    }

    private func rows(for groups: [GanttGroup]) -> [Row] {
        groups.flatMap { group in
            [Row.group(group)] + (collapsedGroups.contains(group.id) ? [] : group.items.map(Row.item))
        }
    }

    // MARK: Header

    private func header(groups: [GanttGroup]) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Timeline")
                .font(.title2.bold())

            Spacer()

            Toggle("Hide Done", isOn: $hidesClosed)
                .help("Hide done and cancelled items")

            ControlGroup {
                Button {
                    zoom(by: 1 / 1.5, anchorX: chartWidth / 2)
                } label: {
                    Label("Zoom Out", systemImage: "minus.magnifyingglass")
                }
                .help("Zoom out (or pinch, or ⌘-scroll)")
                Button {
                    zoom(by: 1.5, anchorX: chartWidth / 2)
                } label: {
                    Label("Zoom In", systemImage: "plus.magnifyingglass")
                }
                .help("Zoom in (or pinch, or ⌘-scroll)")
            }
            .fixedSize()

            Button("Today", action: showToday)
                .help("Go to today")
            Button("Show All") { showAll(groups) }
                .help("Zoom to show every item")

            Button {
                onClose()
            } label: {
                Label("Close", systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Close and go back to the diary")
            .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Timeline

    private func timeline(rows: [Row]) -> some View {
        let scale = scale
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Project / Item")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(width: Self.labelWidth, alignment: .leading)
                Divider()
                axis(scale: scale)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chartWidth = $0 }
            }
            .frame(height: Self.axisHeight)
            Divider()

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 0) {
                            label(for: row)
                                .frame(width: Self.labelWidth, height: Self.rowHeight, alignment: .leading)
                            Divider()
                            // The cell keeps its size even when nothing in it is in view.
                            ZStack(alignment: .leading) {
                                Color.clear
                                bar(for: row, scale: scale)
                            }
                            .frame(width: chartWidth, height: Self.rowHeight, alignment: .leading)
                            .clipped()
                        }
                        .background(isGroup(row) ? Color.secondary.opacity(0.08) : Color.clear)
                    }
                }
                // Grid lines, weekends and today behind the rows, under the chart part only.
                .background(alignment: .topLeading) {
                    grid(scale: scale)
                        .frame(width: chartWidth)
                        .padding(.leading, Self.labelWidth + 1)
                }
            }
        }
        .coordinateSpace(.named(Self.coordinateSpace))
        .onContinuousHover(coordinateSpace: .named(Self.coordinateSpace)) { phase in
            switch phase {
            case .active(let location): hoverLocation = location
            case .ended: hoverLocation = nil
            }
        }
        #if os(iOS)
        // On iPhone and iPad the list's vertical scrolling takes a finger's movement, so a SwiftUI drag never
        // gets to pan. This UIKit pan only starts on sideways movement and works alongside the scrolling,
        // which is paused while panning so the rows don't drift.
        .gesture(HorizontalPanGesture(onChanged: panSideways, onEnded: endPanningSideways))
        .scrollDisabled(isPanningSideways)
        #else
        .gesture(panGesture)
        #endif
        .simultaneousGesture(magnifyGesture)
        #if os(macOS)
        .onAppear(perform: startScrollMonitor)
        .onDisappear(perform: stopScrollMonitor)
        #endif
    }

    private func isGroup(_ row: Row) -> Bool {
        if case .group = row { return true }
        return false
    }

    // MARK: Rows

    @ViewBuilder
    private func label(for row: Row) -> some View {
        switch row {
        case .group(let group):
            let isCollapsed = collapsedGroups.contains(group.id)
            Button {
                if isCollapsed {
                    collapsedGroups.remove(group.id)
                } else {
                    collapsedGroups.insert(group.id)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Image(systemName: group.name == nil ? "tray" : "briefcase")
                        .foregroundStyle(.secondary)
                    Text(group.name ?? String(localized: "No Project"))
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(group.doneCount)/\(group.countedItems)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help("Done")
                }
                .padding(.horizontal, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(group.name ?? String(localized: "No Project")))
            .accessibilityValue(isCollapsed ? Text("Collapsed") : Text("Expanded"))
        case .item(let item):
            let task = item.task
            Button {
                onOpen(task)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: task.status.systemImage)
                        .foregroundStyle(color(for: task))
                    Text(cachedInlineMarkdown: task.title)
                        .strikethrough(task.status == .cancelled)
                        .foregroundStyle(task.isChecked ? .secondary : .primary)
                        .lineLimit(1)
                }
                .padding(.leading, 28)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(helpText(for: item))
            .contextMenu { statusMenu(for: task) }
        }
    }

    @ViewBuilder
    private func bar(for row: Row, scale: GanttScale) -> some View {
        switch row {
        case .group(let group):
            // The project's whole span: a thin dark bar with small ends.
            let startX = scale.x(for: group.start)
            let width = scale.x(for: group.end) - startX
            if width < 10 {
                // Everything at (almost) the same time: a small mark instead of a bar.
                if isVisible(from: startX - 5, width: 10) {
                    Diamond()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: 10, height: 10)
                        .offset(x: startX - 5)
                        .help(group.name ?? String(localized: "No Project"))
                }
            } else if isVisible(from: startX, width: width) {
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: width, height: 6)
                    HStack {
                        SummaryEnd()
                        Spacer(minLength: 0)
                        SummaryEnd()
                    }
                    .frame(width: width)
                }
                .offset(x: startX)
                .help(group.name ?? String(localized: "No Project"))
            }
        case .item(let item):
            let times = displayedTimes(of: item)
            let startX = scale.x(for: times.start)
            let width = item.kind == .span ? max(scale.x(for: times.end) - startX, 3) : 0
            let isEditing = editing?.id == item.id
            if isEditing || isVisible(from: startX - 8, width: width + 16 + 300) {
                HStack(spacing: 6) {
                    marker(for: item, width: width, isEditing: isEditing)
                    Group {
                        // While moving: the new time instead of the title.
                        if isEditing {
                            Text(timeText(for: item, start: times.start, end: times.end))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        } else {
                            Text(cachedInlineMarkdown: item.task.title)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                    .lineLimit(1)
                    .fixedSize()
                    .contentShape(Rectangle())
                    .onTapGesture { onOpen(item.task) }
                }
                // Milestones are centred on their time; bars start at theirs.
                .offset(x: item.kind == .span ? startX : startX - 6)
                .help(helpText(for: item))
                .contextMenu { statusMenu(for: item.task) }
            }
        }
    }

    /// The item's mark: a bar (drag the middle to move it, an end to move just that end) or a diamond
    /// (drag to move). Clicking opens the item.
    @ViewBuilder
    private func marker(for item: GanttItem, width: CGFloat, isEditing: Bool) -> some View {
        let color = color(for: item.task)
        Group {
            switch item.kind {
            case .span:
                RoundedRectangle(cornerRadius: 4)
                    .fill(color.opacity(item.task.isChecked ? 0.35 : 0.85))
                    .frame(width: width, height: 14)
                    .overlay {
                        if isEditing {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color.primary.opacity(0.6), lineWidth: 1.5)
                        }
                    }
                    .frame(height: 20)
                    .contentShape(Rectangle())
                    .gesture(editGesture(for: item, handle: .move))
                    .overlay(alignment: .leading) { resizeHandle(for: item, handle: .start, barWidth: width) }
                    .overlay(alignment: .trailing) { resizeHandle(for: item, handle: .end, barWidth: width) }
            case .milestone:
                Diamond()
                    .fill(color)
                    .frame(width: 12, height: 12)
                    .scaleEffect(isEditing ? 1.3 : 1)
                    .frame(width: 16, height: 20)
                    .contentShape(Rectangle())
                    .gesture(editGesture(for: item, handle: .move))
            case .due:
                Diamond()
                    .strokeBorder(color, lineWidth: 2)
                    .frame(width: 12, height: 12)
                    .scaleEffect(isEditing ? 1.3 : 1)
                    .frame(width: 16, height: 20)
                    .contentShape(Rectangle())
                    .gesture(editGesture(for: item, handle: .move))
            }
        }
        .onTapGesture { onOpen(item.task) }
    }

    /// The grip at one end of a bar, for moving just the start or the end.
    private func resizeHandle(for item: GanttItem, handle: DragHandle, barWidth: CGFloat) -> some View {
        // Narrow bars keep a middle part for moving the whole bar.
        let handleWidth = min(8, barWidth / 3)
        return Capsule()
            .fill(Color.white.opacity(barWidth >= 30 ? 0.8 : 0))
            .frame(width: 2, height: 8)
            .frame(width: handleWidth, height: 20)
            .contentShape(Rectangle())
            .gesture(editGesture(for: item, handle: handle))
            #if os(macOS)
            .pointerStyle(.frameResize(position: handle == .start ? .leading : .trailing))
            #endif
            .help(handle == .start ? Text("Drag to change the start") : Text("Drag to change the end"))
    }

    // MARK: Moving items

    /// The item's start and end: the new ones while it's being dragged.
    private func displayedTimes(of item: GanttItem) -> (start: Date, end: Date) {
        if let editing, editing.id == item.id {
            return (editing.start, editing.end)
        }
        return (item.start, item.end)
    }

    /// The step items move in: whole days for due dates and tidsrum of whole days; otherwise as fine as the
    /// zoom allows (quarter hours, hours, or whole days, which keep the time of day).
    private func editStep(for item: GanttItem) -> (unit: Calendar.Component, value: Int, seconds: Double) {
        if item.kind == .due || item.task.isAllDay || pointsPerDay < 120 {
            return (.day, 1, GanttScale.secondsPerDay)
        }
        if pointsPerDay < 480 {
            return (.hour, 1, 3600)
        }
        return (.minute, 15, 900)
    }

    /// The item's times after dragging `handle` by `dx` points, in whole steps. A tidsrum stays at least one
    /// step long.
    private func moved(_ item: GanttItem, handle: DragHandle, by dx: CGFloat) -> (start: Date, end: Date) {
        let step = editStep(for: item)
        let steps = Int((Double(dx) / pointsPerDay * GanttScale.secondsPerDay / step.seconds).rounded())
        func shifted(_ date: Date, by count: Int) -> Date {
            calendar.date(byAdding: step.unit, value: count * step.value, to: date) ?? date
        }
        switch handle {
        case .move:
            return (shifted(item.start, by: steps), shifted(item.end, by: steps))
        case .start:
            return (min(shifted(item.start, by: steps), shifted(item.end, by: -1)), item.end)
        case .end:
            return (item.start, max(shifted(item.end, by: steps), shifted(item.start, by: 1)))
        }
    }

    private func editGesture(for item: GanttItem, handle: DragHandle) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.coordinateSpace))
            .onChanged { value in
                let times = moved(item, handle: handle, by: value.translation.width)
                editing = (item.id, times.start, times.end)
            }
            .onEnded { value in
                let times = moved(item, handle: handle, by: value.translation.width)
                editing = nil
                guard times.start != item.start || times.end != item.end else { return }
                onReschedule(item.task, times.start, item.kind == .span ? times.end : nil)
            }
    }

    /// The time shown while an item is being moved, e.g. "10 Dec 14:15", "📅 Thu 10 Dec" or
    /// "10 Dec 09:00 – 11 Dec 16:00".
    private func timeText(for item: GanttItem, start: Date, end: Date) -> String {
        switch item.kind {
        case .milestone:
            return start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        case .due:
            return "📅 " + start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        case .span:
            if item.task.isAllDay {
                // Whole days end at the start of the day after the last one.
                let lastDay = calendar.date(byAdding: .day, value: -1, to: end) ?? end
                if calendar.isDate(lastDay, inSameDayAs: start) {
                    return start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                }
                return (start..<lastDay).formatted(.interval.day().month(.abbreviated))
            }
            return (start..<end).formatted(.interval.day().month(.abbreviated).hour().minute())
        }
    }

    /// Whether something from `x` and `width` wide is (partly) in the visible part of the chart.
    private func isVisible(from x: CGFloat, width: CGFloat) -> Bool {
        x + width >= 0 && x <= chartWidth
    }

    private func color(for task: DiaryTask) -> Color {
        switch task.status {
        case .done, .cancelled: .secondary
        case .inProgress: .orange
        case .open: task.isOverdue() ? .red : .accentColor
        }
    }

    private func helpText(for item: GanttItem) -> String {
        let when: String = switch item.kind {
        case .span, .milestone: item.task.reminderText ?? ""
        case .due: "📅 " + (item.task.dueDate ?? item.start).formatted(date: .abbreviated, time: .omitted)
        }
        return "\(item.task.title)\n\(when)\n\(item.task.fileTitle)"
    }

    @ViewBuilder
    private func statusMenu(for task: DiaryTask) -> some View {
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

    // MARK: Axis and grid

    /// Two rows of labels: the larger steps (e.g. months) on top, the smaller ones (e.g. days) below.
    private func axis(scale: GanttScale) -> some View {
        Canvas { context, size in
            let range = scale.start...scale.date(atX: size.width)
            let units = scale.units
            let rowHeight = size.height / 2
            if let major = units.major {
                let ticks = major.ticks(in: range, calendar: calendar)
                for (index, tick) in ticks.enumerated() {
                    let x = scale.x(for: tick)
                    let nextX = index + 1 < ticks.count ? scale.x(for: ticks[index + 1]) : size.width
                    // The label stays at the left edge while its period is on screen.
                    let labelX = max(x, 0) + 6
                    guard labelX < nextX - 20 else { continue }
                    let text = major.label(for: tick, calendar: calendar, isMajor: true, pointsPerDay: scale.pointsPerDay)
                    context.draw(Text(text).font(.caption.weight(.semibold)), at: CGPoint(x: labelX, y: rowHeight / 2), anchor: .leading)
                    if x > 0 {
                        context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.secondary.opacity(0.5)))
                    }
                }
            }
            let minorY = units.major == nil ? size.height / 2 : rowHeight * 1.5
            let ticks = units.minor.ticks(in: range, calendar: calendar)
            for (index, tick) in ticks.enumerated() {
                let x = scale.x(for: tick)
                let nextX = index + 1 < ticks.count ? scale.x(for: ticks[index + 1]) : x + 1000
                let text = units.minor.label(for: tick, calendar: calendar, isMajor: false, pointsPerDay: scale.pointsPerDay)
                // Periods (days, weeks, months…) are labelled in their middle; times of day at their line.
                // Labels are skipped when the steps are too narrow for them.
                let resolved = context.resolve(Text(text).font(.caption).foregroundStyle(.secondary))
                let textWidth = resolved.measure(in: size).width
                guard nextX - x >= textWidth + 4 else { continue }
                if case .hours = units.minor {
                    context.draw(resolved, at: CGPoint(x: x + 3, y: minorY), anchor: .leading)
                } else {
                    context.draw(resolved, at: CGPoint(x: (x + nextX) / 2, y: minorY), anchor: .center)
                }
            }
        }
    }

    /// Lines between the steps, shaded weekends (when days are shown) and a red line at the current time.
    private func grid(scale: GanttScale) -> some View {
        Canvas { context, size in
            let range = scale.start...scale.date(atX: size.width)
            let units = scale.units
            let showsDays = scale.pointsPerDay >= 16
            if showsDays {
                for day in GanttAxisUnit.day.ticks(in: range, calendar: calendar) where calendar.isDateInWeekend(day) {
                    let x = scale.x(for: day)
                    context.fill(Path(CGRect(x: x, y: 0, width: scale.pointsPerDay, height: size.height)), with: .color(.secondary.opacity(0.07)))
                }
            }
            for tick in units.minor.ticks(in: range, calendar: calendar) {
                let x = scale.x(for: tick)
                context.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(.secondary.opacity(0.2)))
            }
            if let major = units.major {
                for tick in major.ticks(in: range, calendar: calendar) {
                    let x = scale.x(for: tick)
                    context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.secondary.opacity(0.35)))
                }
            }
            let nowX = scale.x(for: AppClock.now)
            context.fill(Path(CGRect(x: nowX - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(.red.opacity(0.8)))
        }
        .allowsHitTesting(false)
    }

    // MARK: Zooming and panning

    /// Zooms by `factor` (above 1 zooms in), keeping the date at `anchorX` (in the chart) where it is.
    private func zoom(by factor: Double, anchorX: CGFloat) {
        let anchorDate = scale.date(atX: anchorX)
        let newPointsPerDay = min(max(pointsPerDay * factor, GanttScale.pointsPerDayRange.lowerBound), GanttScale.pointsPerDayRange.upperBound)
        pointsPerDay = newPointsPerDay
        startTime = anchorDate.timeIntervalSinceReferenceDate - Double(anchorX) / newPointsPerDay * GanttScale.secondsPerDay
    }

    /// Moves the timeline `dx` points to the right (showing earlier dates).
    private func pan(by dx: CGFloat) {
        startTime -= Double(dx) / pointsPerDay * GanttScale.secondsPerDay
    }

    private func showToday() {
        // Today a quarter of the way in, so what's coming is in view.
        startTime = AppClock.now.timeIntervalSinceReferenceDate - Double(chartWidth) * 0.25 / pointsPerDay * GanttScale.secondsPerDay
    }

    private func showAll(_ groups: [GanttGroup]) {
        guard let first = groups.map(\.start).min(), let last = groups.map(\.end).max() else { return }
        let days = max(last.timeIntervalSince(first) / GanttScale.secondsPerDay, 1)
        // A little room at both ends, so the first and last items aren't on the edge.
        let fitted = Double(chartWidth) * 0.9 / days
        pointsPerDay = min(max(fitted, GanttScale.pointsPerDayRange.lowerBound), GanttScale.pointsPerDayRange.upperBound)
        startTime = first.timeIntervalSinceReferenceDate - Double(chartWidth) * 0.05 / pointsPerDay * GanttScale.secondsPerDay
    }

    /// The pointer's position in the chart part, if it's over it.
    private func chartX(_ location: CGPoint) -> CGFloat? {
        let x = location.x - Self.labelWidth - 1
        return x >= 0 ? x : nil
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.coordinateSpace))
            .onChanged { value in
                guard chartX(value.startLocation) != nil else { return }
                if dragStartTime == nil {
                    dragStartTime = startTime
                }
                if let dragStartTime {
                    startTime = dragStartTime - Double(value.translation.width) / pointsPerDay * GanttScale.secondsPerDay
                }
            }
            .onEnded { _ in dragStartTime = nil }
    }

    /// A sideways pan on iPhone and iPad, `dx` points since it began. Ignored while an item is being moved,
    /// so dragging a bar moves the bar rather than the timeline.
    private func panSideways(by dx: CGFloat) {
        guard editing == nil else {
            endPanningSideways()
            return
        }
        if dragStartTime == nil {
            dragStartTime = startTime
            isPanningSideways = true
        }
        if let dragStartTime {
            startTime = dragStartTime - Double(dx) / pointsPerDay * GanttScale.secondsPerDay
        }
    }

    private func endPanningSideways() {
        dragStartTime = nil
        isPanningSideways = false
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if magnifyStart == nil {
                    magnifyStart = (pointsPerDay, startTime)
                }
                guard let magnifyStart else { return }
                // Zoom around where the pinch began.
                let anchorX = hoverLocation.flatMap(chartX) ?? chartWidth / 2
                let startScale = GanttScale(start: Date(timeIntervalSinceReferenceDate: magnifyStart.startTime), pointsPerDay: magnifyStart.pointsPerDay)
                let anchorDate = startScale.date(atX: anchorX)
                let newPointsPerDay = min(max(magnifyStart.pointsPerDay * value.magnification, GanttScale.pointsPerDayRange.lowerBound), GanttScale.pointsPerDayRange.upperBound)
                pointsPerDay = newPointsPerDay
                startTime = anchorDate.timeIntervalSinceReferenceDate - Double(anchorX) / newPointsPerDay * GanttScale.secondsPerDay
            }
            .onEnded { _ in magnifyStart = nil }
    }

    #if os(macOS)
    /// Scrolling sideways (trackpad, or shift with a mouse wheel) pans; ⌘- or ⌥-scrolling zooms around the
    /// pointer. Scrolling up and down is left to the list, so it scrolls through the rows as usual.
    private func startScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let isHandled = MainActor.assumeIsolated { handleScroll(event) }
            return isHandled ? nil : event
        }
    }

    private func stopScrollMonitor() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        scrollMonitor = nil
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard let location = hoverLocation, let x = chartX(location) else { return false }
        // A mouse wheel moves in lines rather than points.
        let lineScale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        let dx = event.scrollingDeltaX * lineScale
        let dy = event.scrollingDeltaY * lineScale
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
            zoom(by: exp(Double(dy) * 0.01), anchorX: x)
            return true
        }
        if abs(dx) > abs(dy) {
            pan(by: dx)
            return true
        }
        return false
    }
    #endif
}

/// A diamond: the usual Gantt mark for a milestone.
private struct Diamond: InsettableShape {
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> Diamond {
        var diamond = self
        diamond.insetAmount += amount
        return diamond
    }
}

/// The small downward point at each end of a project's summary bar.
private struct SummaryEnd: View {
    var body: some View {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 5, y: 0))
            path.addLine(to: CGPoint(x: 2.5, y: 5))
            path.closeSubpath()
        }
        .fill(Color.primary.opacity(0.55))
        .frame(width: 5, height: 5)
        .offset(y: 5)
    }
}

#if os(iOS)
/// A pan that only starts on mostly sideways movement and works alongside other gestures, such as a scroll
/// view's vertical scrolling. Reports how far it has moved sideways since it began.
private struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed:
            onChanged(pan.translation(in: pan.view).x)
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Only sideways movement pans; up and down is left to the scroll view.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
#endif
