import AppIntents
import Foundation

// Siri, Shortcuts, Spotlight and the Action button: add to today's page, add a to-do, hear what's planned today,
// and open today's page. The intents run in the app (started in the background if need be) and use its store.
//
// The intents' type names and the phrases below are used by saved shortcuts: add new ones rather than renaming.

/// Adds a line of text at the end of today's page.
struct AddToDiaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Today's Page"
    static let description = IntentDescription("Adds text at the end of today's page in the diary.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Text", requestValueDialog: "What do you want to write?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return .result(dialog: "Nothing was added.") }
        try DiaryStore.shared.appendToEntry(for: .now, line: line)
        return .result(dialog: "Added to today's page.")
    }
}

/// Adds an open to-do (`- [ ] …`) at the end of today's page.
struct AddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "Add To-Do"
    static let description = IntentDescription("Adds a to-do at the end of today's page in the diary.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "To-Do", requestValueDialog: "What's the to-do?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .result(dialog: "Nothing was added.") }
        try DiaryStore.shared.appendToEntry(for: .now, line: "- [ ] " + title)
        return .result(dialog: "Added the to-do “\(title)”.")
    }
}

/// Tells what's planned today: tidsrum, reminders and to-dos that are due.
struct TodayAgendaIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Planned Today"
    static let description = IntentDescription("Tells you today's reminders, tidsrum and to-dos that are due.")
    static var supportedModes: IntentModes { .background }
    /// The plan is private: Siri only reads it on an unlocked iPhone.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<[String]> {
        let items = AgendaSnapshot.read()?.items(on: .now) ?? []
        let lines = items.map(Self.spoken)
        guard !lines.isEmpty else {
            return .result(value: [], dialog: "Nothing is planned today.")
        }
        let list = lines.formatted(.list(type: .and))
        return .result(value: lines, dialog: "Today: \(list).")
    }

    /// "09:00 Dentist", or just the title for all-day items and to-dos.
    private static func spoken(_ item: AgendaItem) -> String {
        guard !item.isAllDay, item.kind != .due, Calendar.current.isDateInToday(item.start) else { return item.title }
        return item.start.formatted(date: .omitted, time: .shortened) + " " + item.title
    }
}

/// Opens the app on today's page.
struct OpenTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today's Page"
    static let description = IntentDescription("Opens Dagenes on today's page.")
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        // The window opens the page the store asks for (as when a reminder notification is tapped).
        DiaryStore.shared.notificationOpenPath = DiaryStore.key(for: .now) + ".md"
        return .result()
    }
}

/// The phrases Siri knows without setting anything up. Each must contain the app's name.
struct DagenesShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddToDiaryIntent(),
            phrases: [
                "Add to my diary in \(.applicationName)",
                "Write in \(.applicationName)",
                "Add to today in \(.applicationName)",
            ],
            shortTitle: "Add to Today",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: AddTodoIntent(),
            phrases: [
                "Add a to-do in \(.applicationName)",
                "New to-do in \(.applicationName)",
            ],
            shortTitle: "Add To-Do",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: TodayAgendaIntent(),
            phrases: [
                "What's planned today in \(.applicationName)",
                "What do I have today in \(.applicationName)",
            ],
            shortTitle: "Today's Plan",
            systemImageName: "calendar"
        )
        AppShortcut(
            intent: OpenTodayIntent(),
            phrases: [
                "Open today in \(.applicationName)",
                "Show today's page in \(.applicationName)",
            ],
            shortTitle: "Open Today",
            systemImageName: "book.closed"
        )
    }
}
