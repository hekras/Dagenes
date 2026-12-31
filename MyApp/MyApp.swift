import SwiftUI

@main struct DagenesApp: App {
    #if os(macOS)
    /// Owns the store on the Mac, so it can save when the app quits.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #else
    @State private var store = DiaryStore.shared
    #endif

    private var diaryStore: DiaryStore {
        #if os(macOS)
        appDelegate.store
        #else
        store
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if os(macOS)
            ContentView(store: diaryStore)
                .modifier(AppLockModifier())
            #else
            // On iPhone and iPad the toolbar and search field only appear inside a navigation container.
            NavigationStack {
                ContentView(store: diaryStore)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .modifier(AppLockModifier())
            #endif
        }
        #if os(macOS)
        .commands {
            PasteboardCommands()
            SpellingCommands()
            // Under the app menu, after Settings: turning the lock on and off, and locking now.
            CommandGroup(after: .appSettings) {
                AppLockToggle()
                AppLockNowButton()
                    .keyboardShortcut("l", modifiers: [.command, .control])
            }
        }
        #endif
    }
}

#if os(macOS)
/// Makes sure the latest changes are saved when the app quits.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = DiaryStore.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Don't let macOS end the app silently (e.g. at log out, or when it looks idle), which would skip
        // `applicationWillTerminate` and could lose what was typed in the last moment.
        ProcessInfo.processInfo.disableSuddenTermination()
        ProcessInfo.processInfo.automaticTerminationSupportEnabled = false
    }

    /// Closing the window (the red button) quits the app, so it doesn't stay in the Dock and ⌘Tab with no window.
    /// The text is saved first, in `applicationWillTerminate`. Reminder notifications still arrive when it's quit.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// ⌘Q, Quit in the Dock, shutting down: save what's in the editor, including text typed a moment ago
    /// that hasn't been auto-saved yet.
    func applicationWillTerminate(_ notification: Notification) {
        store.saveOpenEntryIfNeeded()
    }
}

/// The Edit menu's Cut, Copy and Paste items, sent to whatever has keyboard focus.
///
/// In the entry editor they do a little more (see `DiaryTextView`): with only a cursor, Cut and Copy act on the
/// whole current line, and Paste saves clipboard images in the diary folder and inserts links to them.
struct PasteboardCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { send(#selector(NSText.cut(_:))) }
                .keyboardShortcut("x")

            Button("Copy") { send(#selector(NSText.copy(_:))) }
                .keyboardShortcut("c")

            Button("Paste") { send(#selector(NSText.paste(_:))) }
                .keyboardShortcut("v")

            Button("Paste and Match Style") { send(#selector(NSTextView.pasteAsPlainText(_:))) }
                .keyboardShortcut("v", modifiers: [.command, .option, .shift])

            Button("Delete") { send(#selector(NSText.delete(_:))) }

            Button("Select All") { send(#selector(NSText.selectAll(_:))) }
                .keyboardShortcut("a")
        }
    }

    /// Sends a standard edit action to whatever has keyboard focus (text editor, text field, …).
    private func send(_ action: Selector) {
        NSApp.sendAction(action, to: nil, from: nil)
    }
}
#endif
