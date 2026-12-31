import Foundation
import UserNotifications

/// Local notifications for reminders: one at the time of each open reminder `(@2026-12-04 08:15)`.
/// Clicking a notification opens the entry or note the reminder is written in.
enum ReminderNotifications {
    /// Identifiers of the app's reminder notifications start with this.
    private static let identifierPrefix = "reminder."
    /// The system keeps at most 64 pending notifications per app; the soonest ones are scheduled.
    private static let maximumCount = 60
    /// The key in a notification's `userInfo` for the path of the file the reminder is in.
    nonisolated static let pathKey = "path"

    /// Handles clicks on notifications. Kept here because the notification center only holds it weakly.
    static let delegate = Delegate()

    /// Replaces the scheduled notifications with ones for the open reminders still to come.
    /// Asks for permission the first time there's a reminder to notify about.
    static func schedule(_ reminders: [DiaryTask], now: Date = .now) async {
        let upcoming = reminders
            .filter { !$0.isChecked && (notificationDate(for: $0) ?? .distantPast) > now }
            .prefix(maximumCount)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            guard !upcoming.isEmpty,
                  (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true
            else { return }
        case .denied:
            return
        default:
            break
        }

        let pending = await center.pendingNotificationRequests()
        let old = pending.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)

        for task in upcoming {
            guard let date = notificationDate(for: task) else { continue }
            let content = UNMutableNotificationContent()
            // Plain text: notifications can't show Markdown marks like ** or ==.
            content.title = task.isTimeSpan ? String(localized: "Tidsrum") : String(localized: "Reminder")
            content.body = plainText(task.title)
            if task.isTimeSpan, let reminderText = task.reminderText {
                content.body += "\n" + reminderText
            }
            content.subtitle = task.entryDate == nil ? task.fileTitle : ""
            content.sound = .default
            content.userInfo = [pathKey: task.path]
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            // The same reminder keeps the same identifier, even if lines are added above it.
            let identifier = identifierPrefix + "\(task.path)|\(task.title)|\(date.timeIntervalSince1970)"
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }
    }

    /// When to notify: at the reminder's time, or when a tidsrum starts. A tidsrum of whole days starts at
    /// midnight, so it notifies at 08:00 on its first day instead.
    private static func notificationDate(for task: DiaryTask) -> Date? {
        guard let start = task.reminderDate else { return nil }
        return task.isAllDay ? Calendar.current.date(byAdding: .hour, value: 8, to: start) : start
    }

    /// `markdown` without the usual inline marks.
    private static func plainText(_ markdown: String) -> String {
        markdown.replacing(/\*\*|__|==|~~|`|<\/?u>/, with: "")
    }

    /// Shows notifications while the app is in front too, and reports clicks on them.
    final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        /// Called with the path of the reminder's file when a notification is clicked.
        var onOpen: ((String) -> Void)?

        nonisolated func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions {
            [.banner, .list, .sound]
        }

        nonisolated func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            didReceive response: UNNotificationResponse
        ) async {
            guard let path = response.notification.request.content.userInfo[ReminderNotifications.pathKey] as? String
            else { return }
            await MainActor.run {
                onOpen?(path)
            }
        }
    }
}
