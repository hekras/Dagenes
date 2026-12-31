#if os(iOS)
import SwiftUI
import UIKit

/// The text editor on iPhone and iPad: a `UITextView` laid out with TextKit 1.
///
/// SwiftUI's `TextEditor` (TextKit 2) estimates the height of text it hasn't drawn yet, and after an edit near
/// the end of a long file the estimate comes out too low: the last lines can't be scrolled into view and stay
/// hidden behind the on-screen keyboard. TextKit 1 measures the whole text exactly, so the end can always be
/// reached and the cursor is kept visible above the keyboard.
struct PhoneTextEditor: UIViewRepresentable {
    @Binding var text: String
    /// The cursor or selection, as a UTF-16 range in `text`.
    @Binding var selection: NSRange
    var isEditable = true
    /// Called when `(@` has just been typed, with the UTF-16 offset just after it.
    var onDateTrigger: (Int) -> Void = { _ in }
    /// Called when `#` has just been typed at the start of a line or after a space, with where the `#` is
    /// (a UTF-16 offset) and where it's shown (in the editor's visible area), to offer the existing tags.
    var onTagTrigger: (_ offset: Int, _ rect: CGRect) -> Void = { _, _ in }
    /// Lets the tag suggestions replace text in the view.
    var controller: PhoneTextController? = nil

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        )
        textView.adjustsFontForContentSizeCategory = true
        textView.textColor = .label
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        textView.alwaysBounceVertical = true
        // Dragging the text down pulls the keyboard away.
        textView.keyboardDismissMode = .interactive
        textView.text = text
        textView.selectedRange = clamped(selection, in: text)
        controller?.textView = textView
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.parent = self
        controller?.textView = textView
        // Setting the text or cursor here calls the delegate back; that's not typing, so it's ignored.
        context.coordinator.isUpdatingView = true
        defer { context.coordinator.isUpdatingView = false }
        textView.isEditable = isEditable
        // Only text changed from outside (another file, a ticked checkbox, a template) is put in; what was typed
        // is already there, and putting it in again would move the cursor and the scroll position.
        if textView.text != text {
            textView.text = text
            textView.selectedRange = clamped(selection, in: text)
        } else if textView.selectedRange != selection {
            // Set from code (e.g. a heading chosen in the table of contents): show where the cursor went.
            let range = clamped(selection, in: text)
            textView.selectedRange = range
            textView.scrollRangeToVisible(range)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private func clamped(_ range: NSRange, in text: String) -> NSRange {
        let length = (text as NSString).length
        let location = min(max(0, range.location), length)
        return NSRange(location: location, length: min(range.length, length - location))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PhoneTextEditor
        var isUpdatingView = false
        /// Where `(@` will end, when the `@` about to be typed follows a `(`.
        private var pendingDateTrigger: Int?
        /// Where the `#` about to be typed goes, when it's at the start of a line or after a space.
        private var pendingTagTrigger: Int?

        init(parent: PhoneTextEditor) {
            self.parent = parent
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            pendingDateTrigger = nil
            if replacement == "@", range.location > 0,
               (textView.text as NSString).substring(with: NSRange(location: range.location - 1, length: 1)) == "(" {
                pendingDateTrigger = range.location + 1
            }
            pendingTagTrigger = nil
            if replacement == "#" {
                let isAfterSpace = range.location == 0
                    || (textView.text as NSString).substring(with: NSRange(location: range.location - 1, length: 1))
                        .allSatisfy(\.isWhitespace)
                if isAfterSpace {
                    pendingTagTrigger = range.location
                }
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            parent.selection = textView.selectedRange
            if let offset = pendingDateTrigger {
                pendingDateTrigger = nil
                parent.onDateTrigger(offset)
            }
            if let offset = pendingTagTrigger {
                pendingTagTrigger = nil
                if let start = textView.position(from: textView.beginningOfDocument, offset: offset),
                   let end = textView.position(from: start, offset: 1),
                   let range = textView.textRange(from: start, to: end) {
                    // Measured in the text view's content; moved by the scroll position into the visible area.
                    let rect = textView.firstRect(for: range)
                        .offsetBy(dx: -textView.contentOffset.x, dy: -textView.contentOffset.y)
                    parent.onTagTrigger(offset, rect)
                }
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            if !isUpdatingView, parent.selection != textView.selectedRange {
                parent.selection = textView.selectedRange
            }
        }
    }
}

/// Lets SwiftUI replace text in the editor as if it was typed, so it can be undone.
final class PhoneTextController {
    weak var textView: UITextView?

    /// Replaces the characters in `range` (UTF-16) with `text`, and puts the cursor after it.
    func replace(_ range: NSRange, with text: String) {
        guard let textView,
              let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
              let end = textView.position(from: start, offset: range.length),
              let textRange = textView.textRange(from: start, to: end)
        else { return }
        textView.replace(textRange, withText: text)
        // Changes made through `replace` aren't reported to the delegate.
        textView.delegate?.textViewDidChange?(textView)
    }
}
#endif
