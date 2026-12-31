import SwiftUI

/// Picks the time for a reminder, a tidsrum or a due date, shown after typing `(@` in the editor, and gives back
/// the rest of the markup to insert after it, e.g. `2026-12-22 14:00)` for `(@2026-12-22 14:00)`.
struct ReminderPicker: View {
    enum Kind: Hashable {
        case reminder, timeSpan, dueDate
    }

    /// Called with the text to insert after `(@`, or `nil` when cancelled.
    let onDone: (String?) -> Void

    @State private var kind = Kind.reminder
    @State private var start: Date
    @State private var end: Date
    @State private var isAllDay = false

    /// Starts on `day` (the open entry's day, or today in a note): at the next full hour today, else at 09:00.
    init(day: Date, onDone: @escaping (String?) -> Void) {
        self.onDone = onDone
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: day)
        let start: Date
        if AppClock.isToday(day, calendar: calendar) {
            let hour = calendar.component(.hour, from: AppClock.now)
            start = calendar.date(byAdding: .hour, value: min(hour + 1, 23), to: dayStart) ?? AppClock.now
        } else {
            start = calendar.date(byAdding: .hour, value: 9, to: dayStart) ?? dayStart
        }
        _start = State(initialValue: start)
        _end = State(initialValue: start.addingTimeInterval(3600))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Type", selection: $kind) {
                Text("Reminder").tag(Kind.reminder)
                Text("Tidsrum").tag(Kind.timeSpan)
                Text("Due Date").tag(Kind.dueDate)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch kind {
            case .reminder:
                DatePicker("Time", selection: $start)
            case .timeSpan:
                Toggle("All Day", isOn: $isAllDay)
                DatePicker("Start", selection: $start, displayedComponents: isAllDay ? .date : [.date, .hourAndMinute])
                DatePicker("End", selection: $end, in: start..., displayedComponents: isAllDay ? .date : [.date, .hourAndMinute])
            case .dueDate:
                DatePicker("Date", selection: $start, displayedComponents: .date)
            }

            // What will be written, so the format is easy to learn.
            Text(verbatim: "(@" + markup)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { onDone(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Insert") { onDone(markup) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        #if os(macOS)
        .frame(width: 340)
        #endif
        // A tidsrum always ends after it starts.
        .onChange(of: start) {
            if end <= start {
                end = isAllDay ? start : start.addingTimeInterval(3600)
            }
        }
    }

    /// The markup after `(@`: `2026-12-22 14:00)`, `2026-12-22 09:00 - 11:30)`, `2026-12-22 - 2026-12-24)`
    /// or `2026-12-22)`.
    private var markup: String {
        switch kind {
        case .reminder:
            return DiaryTask.timestamp(for: start) + ")"
        case .dueDate:
            return DiaryStore.key(for: start) + ")"
        case .timeSpan:
            if isAllDay {
                // Whole days: the first and the last day, both included.
                return DiaryStore.key(for: start) + " - " + DiaryStore.key(for: max(end, start)) + ")"
            }
            let endTime = DiaryTask.timestamp(for: end)
            // Ending the same day: just the time, as people usually write it.
            let endText = Calendar.current.isDate(end, inSameDayAs: start) ? String(endTime.suffix(5)) : endTime
            return DiaryTask.timestamp(for: start) + " - " + endText + ")"
        }
    }
}

#Preview {
    ReminderPicker(day: .now) { _ in }
}
