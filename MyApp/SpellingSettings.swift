#if os(macOS)
import AppKit
import SwiftUI

/// The spelling options from Edit ▸ Spelling and Grammar, remembered across launches and applied to the
/// entry editor. Uses the Mac's built-in spell checker, which picks the language (e.g. Danish or English)
/// per paragraph, following System Settings ▸ Keyboard ▸ Text Input ▸ Spelling.
enum SpellingSettings {
    static let checkWhileTypingKey = "spellingCheckWhileTyping"
    static let checkGrammarKey = "spellingCheckGrammar"
    static let correctAutomaticallyKey = "spellingCorrectAutomatically"

    static var checksWhileTyping: Bool { UserDefaults.standard.object(forKey: checkWhileTypingKey) as? Bool ?? true }
    static var checksGrammar: Bool { UserDefaults.standard.bool(forKey: checkGrammarKey) }
    static var correctsAutomatically: Bool { UserDefaults.standard.bool(forKey: correctAutomaticallyKey) }

    /// Applies the settings to the text view that has keyboard focus, if any. The entry editor is a native
    /// text view underneath, so when it has focus it's the window's first responder.
    /// Used when a setting is changed in the menu; the editor also applies them itself when it updates.
    static func applyToFocusedTextView() {
        guard let textView = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
        if textView.isContinuousSpellCheckingEnabled != checksWhileTyping {
            textView.isContinuousSpellCheckingEnabled = checksWhileTyping
        }
        if textView.isGrammarCheckingEnabled != checksGrammar {
            textView.isGrammarCheckingEnabled = checksGrammar
        }
        if textView.isAutomaticSpellingCorrectionEnabled != correctsAutomatically {
            textView.isAutomaticSpellingCorrectionEnabled = correctsAutomatically
        }
    }
}

/// Edit ▸ Spelling and Grammar.
struct SpellingCommands: Commands {
    @AppStorage(SpellingSettings.checkWhileTypingKey) private var checksWhileTyping = true
    @AppStorage(SpellingSettings.checkGrammarKey) private var checksGrammar = false
    @AppStorage(SpellingSettings.correctAutomaticallyKey) private var correctsAutomatically = false

    /// A binding that also applies the change to the editor straight away.
    private func applying(_ setting: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { setting.wrappedValue },
            set: { newValue in
                setting.wrappedValue = newValue
                SpellingSettings.applyToFocusedTextView()
            }
        )
    }

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Menu("Spelling and Grammar") {
                Button("Show Spelling and Grammar") {
                    NSApp.sendAction(#selector(NSText.showGuessPanel(_:)), to: nil, from: nil)
                }
                .keyboardShortcut(":", modifiers: .command)

                Button("Check Document Now") {
                    NSApp.sendAction(#selector(NSText.checkSpelling(_:)), to: nil, from: nil)
                }
                .keyboardShortcut(";", modifiers: .command)

                Divider()

                Toggle("Check Spelling While Typing", isOn: applying($checksWhileTyping))
                Toggle("Check Grammar With Spelling", isOn: applying($checksGrammar))
                Toggle("Correct Spelling Automatically", isOn: applying($correctsAutomatically))
            }
        }
    }
}
#endif
