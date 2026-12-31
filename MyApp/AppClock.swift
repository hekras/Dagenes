import Foundation

/// The current moment, for everything on screen that depends on "now" or "today": overdue tasks, the
/// calendar's today ring, the timeline's now line and so on.
///
/// In debug builds the guide's previews (`GuideScreenshots.swift`) pin it to their example day, so the
/// pictures in the user guide look the same whenever they are made.
enum AppClock {
    #if DEBUG
    /// When set, the moment the app pretends it is.
    nonisolated(unsafe) static var fixedNow: Date?
    #endif

    nonisolated static var now: Date {
        #if DEBUG
        fixedNow ?? Date.now
        #else
        Date.now
        #endif
    }

    /// Whether `date` is on the same day as `now`.
    nonisolated static func isToday(_ date: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(date, inSameDayAs: now)
    }
}
