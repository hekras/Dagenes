import SwiftUI

/// Shows two consecutive months, each with weeks as rows (Monday–Sunday) and weekdays as columns.
/// Day names and month titles follow the user's locale settings.
struct CalendarView: View {
    @Binding var selectedDate: Date
    /// File names (`yyyy-MM-dd`) of days that have a diary entry; these get a dot.
    let entryKeys: Set<String>
    /// Days (`yyyy-MM-dd`) with an unchecked reminder due; these get a dark blue circle.
    var reminderKeys: Set<String> = []
    /// Days (`yyyy-MM-dd`) whose reminders are all checked; these get a dark gray ring.
    var checkedReminderKeys: Set<String> = []
    /// The reminders and tidsrum on each day (`yyyy-MM-dd`), shown in a tooltip when hovering a day.
    var remindersByDay: [String: [DiaryTask]] = [:]
    /// Opens the review of a week (clicking its number) or a month (clicking its name).
    var onOpenReview: ((DiaryReview) -> Void)? = nil
    /// The day of the open document (a day entry, or a note named like a day), if any. The calendar opens
    /// at its month, and moves there when it changes to a day that isn't shown.
    var focusDate: Date? = nil
    /// The to-dos (items without a reminder time), for the box shown when holding a finger on a day on iPhone.
    var todos: [DiaryTask] = []

    @State private var displayedMonth = AppClock.now

    /// How long the pointer must rest on a day before its tooltip appears.
    static let tooltipDelay: Duration = .milliseconds(250)

    /// The day under the pointer, and the day whose tooltip is shown (`yyyy-MM-dd`).
    @State private var hoveredDayKey: String?
    @State private var tooltipDayKey: String?
    /// Waits `tooltipDelay` before showing the tooltip.
    @State private var tooltipTask: Task<Void, Never>?
    /// When a tooltip was last hidden: moving straight on to the next day shows its tooltip at once,
    /// like the system's tooltips.
    @State private var tooltipHiddenAt = Date.distantPast
    @State private var tooltipSize = CGSize.zero

    /// The user's calendar and locale, but with ISO 8601 weeks: weeks start on Monday (so they end on Sunday)
    /// and week 1 is the first week with at least four days in the new year.
    private var calendar: Calendar {
        var calendar = Calendar.autoupdatingCurrent
        calendar.locale = .autoupdatingCurrent
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    private var months: [Date] {
        (0..<2).compactMap { calendar.date(byAdding: .month, value: $0, to: displayedMonth) }
    }

    var body: some View {
        VStack(spacing: 20) {
            navigation

            ForEach(months, id: \.self) { month in
                MonthView(
                    month: month,
                    calendar: calendar,
                    selectedDate: $selectedDate,
                    entryKeys: entryKeys,
                    reminderKeys: reminderKeys,
                    checkedReminderKeys: checkedReminderKeys,
                    remindersByDay: remindersByDay,
                    todos: todos,
                    tooltipDayKey: tooltipDayKey,
                    onHoverDay: hover,
                    onOpenReview: onOpenReview
                )
            }
        }
        .padding()
        // The hovered day's tidsrum and reminders, drawn over the calendar (and what's below it).
        .overlayPreferenceValue(TooltipAnchorKey.self) { anchor in
            tooltipOverlay(anchor: anchor)
        }
        // Opening the calendar shows the month of the open document.
        .onAppear {
            if let focusDate {
                displayedMonth = focusDate
            }
        }
        // When a day outside the two visible months is selected (e.g. from the to-do list), jump to it.
        .onChange(of: selectedDate) { _, newDate in
            show(newDate)
            // Clicking a day hides its tooltip, like the system's tooltips.
            hideTooltip()
        }
        .onChange(of: focusDate) { _, newDate in
            if let newDate {
                show(newDate)
            }
        }
    }

    /// Moves to `date`'s month, unless it's one of the two months shown.
    private func show(_ date: Date) {
        let isVisible = months.contains { calendar.isDate($0, equalTo: date, toGranularity: .month) }
        if !isVisible {
            displayedMonth = date
        }
    }

    // MARK: Tooltip

    /// The pointer entered (`isInside`) or left a day.
    private func hover(_ key: String, isInside: Bool) {
        if isInside {
            hoveredDayKey = key
            tooltipTask?.cancel()
            guard !(remindersByDay[key] ?? []).isEmpty else {
                hideTooltip()
                return
            }
            // Moving on from a day whose tooltip was showing: show the next one at once.
            if tooltipDayKey != nil || Date.now.timeIntervalSince(tooltipHiddenAt) < 0.3 {
                showTooltip(for: key)
                return
            }
            tooltipTask = Task {
                try? await Task.sleep(for: Self.tooltipDelay)
                guard !Task.isCancelled, hoveredDayKey == key else { return }
                showTooltip(for: key)
            }
        } else if hoveredDayKey == key {
            hoveredDayKey = nil
            tooltipTask?.cancel()
            if tooltipDayKey != nil {
                tooltipHiddenAt = .now
            }
            tooltipDayKey = nil
        }
    }

    private func showTooltip(for key: String) {
        if tooltipDayKey != key {
            tooltipSize = .zero
        }
        tooltipDayKey = key
    }

    private func hideTooltip() {
        tooltipTask?.cancel()
        tooltipDayKey = nil
        tooltipHiddenAt = .distantPast
    }

    /// The tooltip under the hovered day, kept inside the calendar's width.
    @ViewBuilder
    private func tooltipOverlay(anchor: Anchor<CGRect>?) -> some View {
        if let anchor, let key = tooltipDayKey, let tasks = remindersByDay[key], !tasks.isEmpty,
           let date = DiaryStore.date(forKey: key) {
            GeometryReader { proxy in
                let cell = proxy[anchor]
                let x = min(max(8, cell.midX - tooltipSize.width / 2), max(8, proxy.size.width - tooltipSize.width - 8))
                DayTooltip(date: date, tasks: tasks)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { tooltipSize = $0 }
                    // Hidden until measured, so it doesn't jump into place.
                    .opacity(tooltipSize == .zero ? 0 : 1)
                    .offset(x: x, y: cell.maxY + 4)
            }
            // The tooltip never takes clicks: clicking the day underneath still selects it.
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private var navigation: some View {
        HStack {
            Button {
                changeMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
            }

            Spacer()

            Button {
                changeMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
            }
        }
        .buttonStyle(.borderless)
    }

    private func changeMonth(by value: Int) {
        if let newMonth = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
            displayedMonth = newMonth
        }
    }
}

/// A single month grid with week numbers to the left of each week.
private struct MonthView: View {
    let month: Date
    let calendar: Calendar
    @Binding var selectedDate: Date
    let entryKeys: Set<String>
    let reminderKeys: Set<String>
    let checkedReminderKeys: Set<String>
    let remindersByDay: [String: [DiaryTask]]
    let todos: [DiaryTask]
    /// The day whose tooltip is shown; it reports where it is, so the tooltip can be placed under it.
    let tooltipDayKey: String?
    /// The pointer entered or left a day.
    let onHoverDay: (_ key: String, _ isInside: Bool) -> Void
    let onOpenReview: ((DiaryReview) -> Void)?

    /// The to-dos of a day: due that day, or written in that day's entry without a due date.
    private func todos(on date: Date) -> [DiaryTask] {
        todos.filter { task in
            if let dueDate = task.dueDate {
                return calendar.isDate(dueDate, inSameDayAs: date)
            }
            return task.entryDate.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        }
    }

    /// A day's tidsrum and reminders as plain text, for VoiceOver.
    private func remindersSummary(for date: Date) -> String {
        (remindersByDay[DiaryStore.key(for: date)] ?? []).map { task in
            let title = String(Text.inlineMarkdownString(task.title).characters)
            return [task.timeText(on: date), title].filter { !$0.isEmpty }.joined(separator: " ")
        }
        .joined(separator: ", ")
    }

    /// Dark blue fill for days with a reminder due.
    private static let reminderFill = Color(red: 0.05, green: 0.15, blue: 0.45)

    /// Dark gray ring for days whose reminders are all done.
    private static let checkedReminderRing = Color(white: 0.35)

    /// Short weekday names ordered Monday → Sunday.
    /// `shortWeekdaySymbols` always starts with Sunday, so rotate it by one.
    private var weekdaySymbols: [String] {
        let symbols = calendar.shortWeekdaySymbols
        return Array(symbols[1...] + symbols[..<1])
    }

    /// The days of the month grouped into weeks. `nil` entries are padding outside the month.
    private var weeks: [[Date?]] {
        guard
            let monthInterval = calendar.dateInterval(of: .month, for: month),
            let dayRange = calendar.range(of: .day, in: .month, for: month)
        else { return [] }

        let firstDay = monthInterval.start
        // Convert the weekday (1 = Sunday … 7 = Saturday) to a Monday-based offset (0 = Monday … 6 = Sunday).
        let leadingBlanks = (calendar.component(.weekday, from: firstDay) + 5) % 7

        var days: [Date?] = Array(repeating: nil, count: leadingBlanks)
        days += dayRange.compactMap { day in
            calendar.date(byAdding: .day, value: day - 1, to: firstDay)
        }
        let trailingBlanks = (7 - days.count % 7) % 7
        days += Array(repeating: nil, count: trailingBlanks)

        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<$0 + 7]) }
    }

    var body: some View {
        VStack(spacing: 8) {
            Button {
                onOpenReview?(DiaryReview.month(containing: month))
            } label: {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.headline)
            }
            .buttonStyle(.plain)
            .disabled(onOpenReview == nil)
            .help("Review this month")

            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    // Empty corner above the week number column.
                    Color.clear
                        .gridCellUnsizedAxes([.horizontal, .vertical])

                    ForEach(weekdaySymbols, id: \.self) { symbol in
                        Text(symbol)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }

                ForEach(weeks.indices, id: \.self) { weekIndex in
                    let week = weeks[weekIndex]
                    GridRow {
                        weekNumberCell(for: week)

                        ForEach(0..<7, id: \.self) { dayIndex in
                            dayCell(for: week[dayIndex])
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func weekNumberCell(for week: [Date?]) -> some View {
        if let firstDate = week.compactMap({ $0 }).first {
            Button {
                onOpenReview?(DiaryReview.week(containing: firstDate))
            } label: {
                Text(calendar.component(.weekOfYear, from: firstDate), format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(minWidth: 20, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onOpenReview == nil)
            .help("Review this week")
        } else {
            Color.clear
                .frame(width: 20)
        }
    }

    @ViewBuilder
    private func dayCell(for date: Date?) -> some View {
        if let date {
            let isToday = AppClock.isToday(date, calendar: calendar)
            let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
            let hasEntry = entryKeys.contains(DiaryStore.key(for: date))
            let hasReminder = reminderKeys.contains(DiaryStore.key(for: date))
            let hasCheckedReminder = checkedReminderKeys.contains(DiaryStore.key(for: date))

            Button {
                selectedDate = date
            } label: {
                VStack(spacing: 2) {
                    // Just the number: formatted as a date, Danish adds a period ("23.").
                    Text(String(Calendar.current.component(.day, from: date)))
                        .font(.body.monospacedDigit())
                        .frame(width: 28, height: 28)
                        .foregroundStyle(isToday || hasReminder ? Color.white : Color.primary)
                        .background {
                            if isToday {
                                Circle().fill(Color.accentColor)
                            } else if hasReminder {
                                Circle()
                                    .fill(Self.reminderFill)
                                    .strokeBorder(Color.blue, lineWidth: 2)
                            } else if isSelected {
                                Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                            } else if hasCheckedReminder {
                                Circle().strokeBorder(Self.checkedReminderRing, lineWidth: 2)
                            }
                        }
                        .overlay {
                            // Show selection on filled circles (today, reminders) too.
                            if (isToday || hasReminder) && isSelected {
                                Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: 2)
                            }
                        }

                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 4, height: 4)
                        .opacity(hasEntry ? 1 : 0)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            #if os(iOS)
            // Holding a finger on a day (about half a second) shows its tidsrum, reminders and to-dos.
            .contextMenu {
                Button {
                    selectedDate = date
                } label: {
                    Label("Open", systemImage: "doc.text")
                }
            } preview: {
                DayTooltip(
                    date: date,
                    tasks: remindersByDay[DiaryStore.key(for: date)] ?? [],
                    todos: todos(on: date),
                    showsEmptyMessage: true
                )
                .padding(8)
            }
            #endif
            // Hovering a day shows its tidsrum and reminders (see `CalendarView.hover`).
            .onHover { isInside in
                onHoverDay(DiaryStore.key(for: date), isInside)
            }
            .anchorPreference(key: TooltipAnchorKey.self, value: .bounds) { anchor in
                DiaryStore.key(for: date) == tooltipDayKey ? anchor : nil
            }
            .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
            .accessibilityHint(remindersSummary(for: date))
            .accessibilityValue(accessibilityValue(hasEntry: hasEntry, hasReminder: hasReminder, hasCheckedReminder: hasCheckedReminder))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 34)
        }
    }

    private func accessibilityValue(hasEntry: Bool, hasReminder: Bool, hasCheckedReminder: Bool) -> Text {
        // Whole phrases, so each can be translated as a unit.
        if hasReminder {
            return hasEntry ? Text("Has entry, reminder due") : Text("Reminder due")
        }
        if hasCheckedReminder {
            return hasEntry ? Text("Has entry, reminders done") : Text("Reminders done")
        }
        return hasEntry ? Text("Has entry") : Text(verbatim: "")
    }
}

#Preview {
    @Previewable @State var selectedDate = Date.now
    CalendarView(selectedDate: $selectedDate, entryKeys: [DiaryStore.key(for: .now)], reminderKeys: [DiaryStore.key(for: .now.addingTimeInterval(5 * 86_400))], checkedReminderKeys: [DiaryStore.key(for: .now.addingTimeInterval(8 * 86_400))])
        .frame(width: 300)
}

/// Where the day with the tooltip is, so the calendar can place the tooltip under it.
private struct TooltipAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// The tooltip for a day: the day, then one line per tidsrum (⏳) and reminder (⏰) with its time on that day,
/// then the day's to-dos. Done ones are crossed out.
private struct DayTooltip: View {
    let date: Date
    let tasks: [DiaryTask]
    /// To-dos due that day (shown when holding a finger on a day on iPhone).
    var todos: [DiaryTask] = []
    /// Says so when the day has nothing, instead of showing just the date.
    var showsEmptyMessage = false

    /// At most this many lines.
    private static let maxLines = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(tasks.prefix(Self.maxLines)) { task in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(task.isTimeSpan ? "⏳" : "⏰")
                    let time = task.timeText(on: date)
                    if !time.isEmpty {
                        Text(time)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Text(cachedInlineMarkdown: task.title)
                        .strikethrough(task.isChecked)
                        .foregroundStyle(task.isChecked ? .secondary : .primary)
                        .lineLimit(2)
                }
            }
            ForEach(todos.prefix(max(0, Self.maxLines - tasks.count))) { task in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: task.status.systemImage)
                        .foregroundStyle(task.status == .inProgress ? Color.orange : Color.secondary)
                    Text(cachedInlineMarkdown: task.title)
                        .strikethrough(task.isChecked)
                        .foregroundStyle(task.isChecked ? .secondary : .primary)
                        .lineLimit(2)
                }
            }
            if tasks.count + todos.count > Self.maxLines {
                Text("and \(tasks.count + todos.count - Self.maxLines) more")
                    .foregroundStyle(.secondary)
            }
            if showsEmptyMessage, tasks.isEmpty, todos.isEmpty {
                Text("Nothing planned")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: 270, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25))
        }
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}

#Preview("Day tooltip") {
    let day = DiaryStore.date(forKey: "2026-12-10") ?? .now
    let tasks = DiaryTask.tasks(in: """
    - [ ] Konference (@2026-12-10 09:00 - 2026-12-12 17:00)
    - [ ] Kursus i **SwiftUI** (@2026-12-10 13:00 - 15:30)
    - [x] Tandlæge (@2026-12-10 08:15)
    - [ ] Ring til Anna (@2026-12-10 18:00)
    """, path: "2026-12-09.md", entryDate: nil)
    let todos = DiaryTask.tasks(in: """
    - [ ] Køb gave til Anna 📅 2026-12-10 ⏫
    - [/] Skriv **referat** 📅 2026-12-10
    """, path: "2026-12-09.md", entryDate: nil)
    DayTooltip(date: day, tasks: tasks.filter(\.isTimeSpan) + tasks.filter { !$0.isTimeSpan }, todos: todos)
        .padding(30)
}
