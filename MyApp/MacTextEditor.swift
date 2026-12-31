#if os(macOS)
import AppKit
import SwiftUI

/// The entry editor on the Mac: a native text view (`NSTextView`) wrapped for SwiftUI.
///
/// Used instead of SwiftUI's `TextEditor`, which resets the text's formatting whenever it updates (even when
/// the cursor moves). That removed the spell checker's marks, and made typing slower. Here SwiftUI only hands
/// over text when it changed somewhere else, so marks stay, and typing goes straight into the native view.
struct MacTextEditor: NSViewRepresentable {
    @Binding var text: String
    /// The cursor or selection, as a UTF-16 range in `text` (like `NSString`).
    @Binding var selection: NSRange
    /// Saves images on the clipboard and returns the Markdown links to insert, or `nil` for a normal paste.
    var imagePasteHandler: () -> String?
    /// Called right away on every change by the user, before SwiftUI gets to update anything, so the latest
    /// text is available even if the app quits immediately after a keystroke.
    var onTextChange: (String) -> Void = { _ in }
    /// Lets the formatting toolbar reach the text view.
    var formatController: TextFormatController? = nil
    /// Where the selected text is, in the editor's own coordinates (top-left origin), while a range is selected;
    /// `nil` without a selection. The formatting toolbar is shown just above it.
    var selectionRect: Binding<CGRect?>? = nil
    /// The current search, highlighted in the text. Empty for none.
    var searchHighlight = ""
    /// Called when `(@` has just been typed, with where the cursor is (in the editor's own coordinates,
    /// top-left origin), to offer a date and time picker there.
    var onDateTrigger: ((CGRect) -> Void)? = nil
    /// Called when `#` has just been typed at the start of a line or after a space, with where the `#` is
    /// (a UTF-16 offset) and where it's shown (in the editor's own coordinates), to offer the existing tags.
    var onTagTrigger: ((_ offset: Int, _ rect: CGRect) -> Void)? = nil
    /// Arrow keys, Return, Tab and Escape while the tag suggestions are shown. Returns `true` if it handled
    /// the key, so the text view doesn't.
    var onCompletionCommand: ((CompletionCommand) -> Bool)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = DiaryTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textColor = .textColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        // Markdown is plain text: don't turn quotes, dashes or "..." into typographic characters.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.smartInsertDeleteEnabled = false
        // Wrap lines at the width of the view.
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        textView.string = text
        context.coordinator.lastTextFromView = text
        applySpellingSettings(to: textView)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.documentView = textView

        formatController?.textView = textView
        context.coordinator.textView = textView
        let coordinator = context.coordinator
        textView.onMouseDown = { [weak coordinator] in coordinator?.mouseSelectionStarted() }
        textView.onMouseSelectionEnded = { [weak coordinator] point in coordinator?.mouseSelectionEnded(at: point) }
        textView.onFormatApplied = { [weak coordinator] in coordinator?.formatApplied() }
        textView.onContextClickInSelection = { [weak coordinator] point in coordinator?.showToolbar(at: point) }
        // Follow scrolling, so the formatting toolbar stays next to the selection.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.visibleAreaChanged(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? DiaryTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        // Changes made here come from SwiftUI; don't report them back to it.
        coordinator.isApplyingUpdate = true
        defer { coordinator.isApplyingUpdate = false }
        textView.imagePasteHandler = imagePasteHandler
        formatController?.textView = textView
        applySpellingSettings(to: textView)

        // Only take over text that changed elsewhere (another file opened, a checkbox ticked in the lists).
        // Comparing with what the view itself last reported avoids putting back text from a moment ago.
        if text != coordinator.lastTextFromView, text != textView.string {
            let previousSelection = textView.selectedRange()
            coordinator.lastTextFromView = text
            textView.string = text
            // Undo steps from before refer to the old text.
            textView.undoManager?.removeAllActions()
            let length = (text as NSString).length
            let clamped = NSRange(location: min(previousSelection.location, length), length: 0)
            textView.setSelectedRange(clamped)
            coordinator.lastSelectionFromView = clamped
        }
        // Likewise, only move the cursor when it was set from code (e.g. restoring the reading position).
        if selection != coordinator.lastSelectionFromView, selection != textView.selectedRange() {
            let length = (textView.string as NSString).length
            let location = min(selection.location, length)
            let range = NSRange(location: location, length: min(selection.length, length - location))
            coordinator.lastSelectionFromView = range
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
        }
        coordinator.updateSearchHighlight(in: textView)
    }

    /// The options from Edit ▸ Spelling and Grammar. Only changed values are set, because turning spell
    /// checking on makes the view re-check all of its text.
    private func applySpellingSettings(to textView: NSTextView) {
        if textView.isContinuousSpellCheckingEnabled != SpellingSettings.checksWhileTyping {
            textView.isContinuousSpellCheckingEnabled = SpellingSettings.checksWhileTyping
        }
        if textView.isGrammarCheckingEnabled != SpellingSettings.checksGrammar {
            textView.isGrammarCheckingEnabled = SpellingSettings.checksGrammar
        }
        if textView.isAutomaticSpellingCorrectionEnabled != SpellingSettings.correctsAutomatically {
            textView.isAutomaticSpellingCorrectionEnabled = SpellingSettings.correctsAutomatically
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacTextEditor
        /// The text and selection the view last reported, to tell them apart from changes made elsewhere.
        var lastTextFromView = ""
        var lastSelectionFromView = NSRange(location: 0, length: 0)
        /// True while `updateNSView` changes the view, so those changes aren't reported back to SwiftUI.
        var isApplyingUpdate = false
        weak var textView: NSTextView?
        /// True while the mouse button is down in the text (selecting by dragging): no toolbar yet.
        private var isMouseSelecting = false
        /// Where the mouse was released after selecting, in the text view's coordinates. The toolbar opens
        /// there; `nil` for selections made with the keyboard, where it opens above the selected text.
        private var mouseAnchor: CGPoint?
        /// True after a format was applied, until the selection is changed again.
        private var isToolbarDismissed = false
        /// The search and text the highlights were last drawn for, to skip redrawing when neither changed.
        private var highlightedSearch = ""
        private var highlightedText = ""

        init(parent: MacTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingUpdate, let textView = notification.object as? NSTextView else { return }
            lastTextFromView = textView.string
            parent.onTextChange(textView.string)
            parent.text = textView.string
            updateSearchHighlight(in: textView)
            if isDateTriggerPending {
                isDateTriggerPending = false
                if let rect = rectInEditor(textView, for: textView.selectedRange()) {
                    parent.onDateTrigger?(rect)
                }
            }
            if let offset = pendingTagTrigger {
                pendingTagTrigger = nil
                if let rect = rectInEditor(textView, for: NSRange(location: offset, length: 1)) {
                    parent.onTagTrigger?(offset, rect)
                }
            }
        }

        /// Where `#` is being typed at the start of a line or after a space; the tags are offered once the
        /// text has changed.
        private var pendingTagTrigger: Int?

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            let command: CompletionCommand? = switch commandSelector {
            case #selector(NSResponder.moveUp(_:)): .up
            case #selector(NSResponder.moveDown(_:)): .down
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): .accept
            case #selector(NSResponder.cancelOperation(_:)): .cancel
            default: nil
            }
            guard let command, let handler = parent.onCompletionCommand else { return false }
            return handler(command)
        }

        /// Set when `@` is typed right after `(`; the date picker is offered once the text has changed.
        private var isDateTriggerPending = false

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            if replacementString == "@", range.location > 0, parent.onDateTrigger != nil,
               (textView.string as NSString).substring(with: NSRange(location: range.location - 1, length: 1)) == "(" {
                isDateTriggerPending = true
            }
            pendingTagTrigger = nil
            if replacementString == "#", parent.onTagTrigger != nil {
                let string = textView.string as NSString
                let isAfterSpace = range.location == 0
                    || string.substring(with: NSRange(location: range.location - 1, length: 1))
                        .allSatisfy(\.isWhitespace)
                if isAfterSpace {
                    pendingTagTrigger = range.location
                }
            }
            return true
        }

        /// Where the characters in `range` (or the cursor) are, measured from the top-left of the visible part of
        /// the editor. `nil` if that's scrolled out of view.
        private func rectInEditor(_ textView: NSTextView, for range: NSRange) -> CGRect? {
            guard let clipView = textView.enclosingScrollView?.contentView, let window = textView.window else { return nil }
            let inWindow = window.convertFromScreen(textView.firstRect(forCharacterRange: range, actualRange: nil))
            let inClip = clipView.convert(inWindow, from: nil)
            let topLeft = inClip.offsetBy(dx: -clipView.bounds.minX, dy: -clipView.bounds.minY)
            guard topLeft.maxY >= 0, topLeft.minY <= clipView.bounds.height else { return nil }
            return topLeft
        }

        /// Marks every match of the search with a background. Uses temporary attributes, which only change
        /// how the text is drawn: the text itself, undo and saving aren't affected.
        func updateSearchHighlight(in textView: NSTextView) {
            let search = parent.searchHighlight
            let text = textView.string
            guard search != highlightedSearch || text != highlightedText,
                  let layoutManager = textView.layoutManager else { return }
            highlightedSearch = search
            highlightedText = text
            let whole = NSRange(location: 0, length: (text as NSString).length)
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
            for range in DiarySearch.matchRanges(of: search, in: text) {
                layoutManager.addTemporaryAttribute(
                    .backgroundColor,
                    value: NSColor(searchHighlightColor),
                    forCharacterRange: NSRange(range, in: text)
                )
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingUpdate, let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            lastSelectionFromView = range
            if parent.selection != range {
                parent.selection = range
            }
            // Applying a format selects the formatted text; that doesn't bring the toolbar back.
            if (textView as? DiaryTextView)?.isFormatting == true { return }
            if !isMouseSelecting {
                // Selected with the keyboard: show the toolbar above the selection.
                mouseAnchor = nil
                isToolbarDismissed = false
            }
            updateSelectionRect(textView)
        }

        func mouseSelectionStarted() {
            isMouseSelecting = true
            isToolbarDismissed = false
            mouseAnchor = nil
            setSelectionRect(nil)
        }

        func mouseSelectionEnded(at point: CGPoint) {
            isMouseSelecting = false
            mouseAnchor = point
            if let textView {
                updateSelectionRect(textView)
            }
        }

        func formatApplied() {
            isToolbarDismissed = true
            setSelectionRect(nil)
        }

        /// Right-click in the selection: opens the toolbar there, also after it was closed.
        func showToolbar(at point: CGPoint) {
            isMouseSelecting = false
            isToolbarDismissed = false
            mouseAnchor = point
            if let textView {
                updateSelectionRect(textView)
            }
        }

        private func setSelectionRect(_ rect: CGRect?) {
            if let binding = parent.selectionRect, binding.wrappedValue != rect {
                binding.wrappedValue = rect
            }
        }

        @objc func visibleAreaChanged(_ notification: Notification) {
            if let textView {
                updateSelectionRect(textView)
            }
        }

        /// Reports where the selection is (for the formatting toolbar), or `nil` without a selection or
        /// when it's scrolled out of view.
        private func updateSelectionRect(_ textView: NSTextView) {
            guard parent.selectionRect != nil else { return }
            var rect: CGRect?
            let range = textView.selectedRange()
            if isMouseSelecting || isToolbarDismissed {
                rect = nil
            } else if range.length > 0 {
                // Measured from the top-left of the clip view (the visible part of the editor, which fills the
                // SwiftUI frame). The clip view is always flipped (y grows downwards), so no flipping by hand, and
                // its bounds origin is the scroll position, including any content inset under the title bar.
                if let clipView = textView.enclosingScrollView?.contentView {
                    var inWindow: CGRect?
                    if let mouseAnchor {
                        // Where the mouse was released.
                        inWindow = CGRect(origin: textView.convert(mouseAnchor, to: nil), size: .zero)
                    } else if let window = textView.window {
                        // Selected with the keyboard: the first line of the selection.
                        inWindow = window.convertFromScreen(textView.firstRect(forCharacterRange: range, actualRange: nil))
                    }
                    if let inWindow {
                        let inClip = clipView.convert(inWindow, from: nil)
                        let topLeft = inClip.offsetBy(dx: -clipView.bounds.minX, dy: -clipView.bounds.minY)
                        if topLeft.maxY >= 0, topLeft.minY <= clipView.bounds.height {
                            rect = topLeft
                        }
                    }
                }
            }
            setSelectionRect(rect)
        }
    }
}

/// The native text view behind the entry editor, with the app's Edit menu behaviour:
/// - ⌘X / ⌘C with only a cursor (no selection) cut or copy the whole current line, including its line break.
/// - ⌘V with an image on the clipboard saves it in the diary folder and inserts a link to it.
/// All of these can be undone with ⌘Z.
final class DiaryTextView: NSTextView {
    var imagePasteHandler: (() -> String?)?
    /// Called when the mouse button goes down in the text, and when it's released (with where, in this view's
    /// coordinates), so the formatting toolbar can open next to the mouse after selecting.
    var onMouseDown: (() -> Void)?
    var onMouseSelectionEnded: ((CGPoint) -> Void)?
    /// Called after a format from the toolbar was applied, to close the toolbar.
    var onFormatApplied: (() -> Void)?
    /// Called on a right-click (or Control-click) in the selected text, with where (in this view's
    /// coordinates), to open the formatting toolbar there instead of the context menu.
    var onContextClickInSelection: ((CGPoint) -> Void)?
    /// True while a format is being applied.
    private(set) var isFormatting = false

    override func rightMouseDown(with event: NSEvent) {
        if !openToolbarIfInSelection(event) {
            super.rightMouseDown(with: event)
        }
    }

    /// Whether `event` is in the selected text; if so, the formatting toolbar is opened there.
    private func openToolbarIfInSelection(_ event: NSEvent) -> Bool {
        let selection = selectedRange()
        guard selection.length > 0, let onContextClickInSelection else { return false }
        let point = convert(event.locationInWindow, from: nil)
        // The character under the pointer (not the nearest gap between characters).
        let index = characterIndexForInsertion(at: point)
        guard let layoutManager, let textContainer else { return false }
        let glyphIndex = layoutManager.glyphIndex(for: CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y),
                                                  in: textContainer)
        let lineRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        guard index >= selection.location, index <= NSMaxRange(selection),
              lineRect.minY <= point.y, point.y <= lineRect.maxY
        else { return false }
        onContextClickInSelection(point)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        // Control-click is a right-click.
        if event.modifierFlags.contains(.control), openToolbarIfInSelection(event) {
            return
        }
        onMouseDown?()
        // Returns once the mouse button is released (the text view tracks the drag itself).
        super.mouseDown(with: event)
        if let window {
            onMouseSelectionEnded?(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
    }

    // MARK: Formatting (Markdown)

    /// Applies a format to the selection by adding Markdown around it, or removes the format if the selection
    /// already has it. Inline formats wrap each selected line separately (the preview shows lines one by one);
    /// lists and code blocks work on whole lines. Can be undone.
    func applyFormat(_ format: TextFormat) {
        isFormatting = true
        defer {
            isFormatting = false
            // Indenting is often done a few times in a row, so the toolbar stays open for it.
            if !format.keepsToolbarOpen {
                onFormatApplied?()
            }
        }
        switch format {
        case .bold: toggleInline(prefix: "**", suffix: "**")
        case .italic: toggleInline(prefix: "_", suffix: "_")
        case .underline: toggleInline(prefix: "<u>", suffix: "</u>")
        case .strikethrough: toggleInline(prefix: "~~", suffix: "~~")
        case .highlight: toggleInline(prefix: "==", suffix: "==")
        case .bulletList: toggleList(numbered: false)
        case .numberedList: toggleList(numbered: true)
        case .indent: shiftLines(indenting: true)
        case .outdent: shiftLines(indenting: false)
        case .code:
            if (string as NSString).substring(with: selectedRange()).contains("\n") {
                toggleCodeBlock()
            } else {
                toggleInline(prefix: "`", suffix: "`")
            }
        }
        window?.makeFirstResponder(self)
    }

    /// Replaces text through the text system (so it can be undone) and selects `selection` afterwards.
    private func replace(_ range: NSRange, with text: String, selecting selection: NSRange, actionName: String) {
        guard shouldChangeText(in: range, replacementString: text) else { return }
        replaceCharacters(in: range, with: text)
        didChangeText()
        undoManager?.setActionName(actionName)
        setSelectedRange(selection)
    }

    /// A line split into its list/heading/quote marker (e.g. "- ", "1. ", "- [ ] ", "## "), its content and
    /// trailing spaces, so inline formats go around the content only.
    private func lineParts(_ line: String) -> (marker: String, content: String, trailing: String) {
        let match = line.wholeMatch(of: /(?<marker>\s*(?:[-*+] (?:\[[ xX]\] )?|\d+[.)] |#{1,6} |> )?)(?<content>.*?)(?<trailing>\s*)/)
        guard let match else { return ("", line, "") }
        return (String(match.output.marker), String(match.output.content), String(match.output.trailing))
    }

    private func isWrapped(_ text: String, prefix: String, suffix: String) -> Bool {
        text.count >= prefix.count + suffix.count && text.hasPrefix(prefix) && text.hasSuffix(suffix)
    }

    private func toggleInline(prefix: String, suffix: String) {
        let text = string as NSString
        let range = selectedRange()
        guard range.length > 0 else { return }
        let selected = text.substring(with: range)
        let actionName = String(localized: "Format")

        // Several lines: format (or unformat) the content of each non-empty line.
        if selected.contains("\n") {
            let lines = selected.components(separatedBy: "\n")
            let contents = lines.map { lineParts($0).content }.filter { !$0.isEmpty }
            let removing = !contents.isEmpty && contents.allSatisfy { isWrapped($0, prefix: prefix, suffix: suffix) }
            let result = lines.map { line -> String in
                let parts = lineParts(line)
                guard !parts.content.isEmpty else { return line }
                let content = removing
                    ? String(parts.content.dropFirst(prefix.count).dropLast(suffix.count))
                    : prefix + parts.content + suffix
                return parts.marker + content + parts.trailing
            }.joined(separator: "\n")
            replace(range, with: result, selecting: NSRange(location: range.location, length: (result as NSString).length), actionName: actionName)
            return
        }

        let prefixLength = (prefix as NSString).length
        let suffixLength = (suffix as NSString).length
        // The selection includes the marks: remove them.
        if isWrapped(selected, prefix: prefix, suffix: suffix) {
            let inner = String(selected.dropFirst(prefix.count).dropLast(suffix.count))
            replace(range, with: inner, selecting: NSRange(location: range.location, length: (inner as NSString).length), actionName: actionName)
            return
        }
        // The marks are just around the selection: remove them.
        if range.location >= prefixLength, NSMaxRange(range) + suffixLength <= text.length,
           text.substring(with: NSRange(location: range.location - prefixLength, length: prefixLength)) == prefix,
           text.substring(with: NSRange(location: NSMaxRange(range), length: suffixLength)) == suffix {
            let outer = NSRange(location: range.location - prefixLength, length: range.length + prefixLength + suffixLength)
            replace(outer, with: selected, selecting: NSRange(location: outer.location, length: range.length), actionName: actionName)
            return
        }
        // Otherwise add them, keeping the text selected.
        replace(range, with: prefix + selected + suffix,
                selecting: NSRange(location: range.location + prefixLength, length: range.length), actionName: actionName)
    }

    /// The selection extended to whole lines, without the final line break.
    private func selectedLines() -> (range: NSRange, lines: [String]) {
        let text = string as NSString
        var range = text.lineRange(for: selectedRange())
        var block = text.substring(with: range)
        if block.hasSuffix("\n") {
            block.removeLast()
            range.length -= 1
        }
        return (range, block.components(separatedBy: "\n"))
    }

    /// The indentation added or removed per level: four spaces, which is also what makes a task a subtask.
    private static let indentUnit = "    "

    /// Indents the selected lines one level, or outdents them (removing up to four spaces or a tab).
    /// Empty lines are left alone. The changed lines stay selected.
    private func shiftLines(indenting: Bool) {
        let (range, lines) = selectedLines()
        let result = lines.map { line -> String in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            if indenting {
                return Self.indentUnit + line
            }
            if line.hasPrefix("\t") {
                return String(line.dropFirst())
            }
            return String(line.dropFirst(min(Self.indentUnit.count, line.prefix { $0 == " " }.count)))
        }.joined(separator: "\n")
        guard result != lines.joined(separator: "\n") else { return }
        replace(range, with: result, selecting: NSRange(location: range.location, length: (result as NSString).length),
                actionName: String(localized: indenting ? "Indent" : "Outdent"))
    }

    private func toggleList(numbered: Bool) {
        let (range, lines) = selectedLines()
        let bullet = #/^(?<indent>\s*)[-*+] /#
        let number = #/^(?<indent>\s*)\d+[.)] /#
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let removing = !nonEmpty.isEmpty && nonEmpty.allSatisfy {
            numbered ? $0.firstMatch(of: number) != nil : $0.firstMatch(of: bullet) != nil
        }
        var counter = 0
        let result = lines.map { line -> String in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            // Take off an existing bullet or number first.
            var indent = ""
            var rest = line
            if let match = line.firstMatch(of: bullet) ?? line.firstMatch(of: number) {
                indent = String(match.output.indent)
                rest = String(line[match.range.upperBound...])
            } else {
                indent = String(line.prefix { $0 == " " || $0 == "\t" })
                rest = String(line.dropFirst(indent.count))
            }
            if removing { return indent + rest }
            counter += 1
            return indent + (numbered ? "\(counter). " : "- ") + rest
        }.joined(separator: "\n")
        replace(range, with: result, selecting: NSRange(location: range.location, length: (result as NSString).length),
                actionName: String(localized: "Format"))
    }

    private func toggleCodeBlock() {
        let (range, lines) = selectedLines()
        let isFence: (String) -> Bool = { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        let result: String
        if lines.count >= 2, let first = lines.first, let last = lines.last, isFence(first), isFence(last) {
            result = lines.dropFirst().dropLast().joined(separator: "\n")
        } else {
            result = (["```"] + lines + ["```"]).joined(separator: "\n")
        }
        replace(range, with: result, selecting: NSRange(location: range.location, length: (result as NSString).length),
                actionName: String(localized: "Format"))
    }

    override func cut(_ sender: Any?) {
        if selectedRange().length == 0 {
            cutCurrentLine()
        } else {
            super.cut(sender)
        }
    }

    override func copy(_ sender: Any?) {
        if selectedRange().length == 0 {
            copyCurrentLine()
        } else {
            super.copy(sender)
        }
    }

    override func paste(_ sender: Any?) {
        if let markdown = imagePasteHandler?() {
            if !markdown.isEmpty {
                insertText(markdown, replacementRange: selectedRange())
            }
        } else {
            super.paste(sender)
        }
    }

    /// Cut and Copy work without a selection (they use the current line), and Paste also accepts images.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(cut(_:)):
            return isEditable && !string.isEmpty
        case #selector(copy(_:)):
            return !string.isEmpty
        case #selector(paste(_:)):
            return isEditable
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    /// The current line: its range including the line break, and its text with a line break at the end.
    private func currentLine() -> (range: NSRange, text: String) {
        let text = string as NSString
        let range = text.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        var line = text.substring(with: range)
        if !line.hasSuffix("\n") {
            line += "\n"
        }
        return (range, line)
    }

    private func copyCurrentLine() {
        guard !string.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(currentLine().text, forType: .string)
    }

    private func cutCurrentLine() {
        guard !string.isEmpty else { return }
        let (lineRange, lineText) = currentLine()
        var removeRange = lineRange
        // The last line has no line break of its own: remove the one before it, so no empty line is left.
        let text = string as NSString
        if NSMaxRange(lineRange) == text.length, !text.substring(with: lineRange).hasSuffix("\n"), lineRange.location > 0 {
            removeRange = NSRange(location: lineRange.location - 1, length: lineRange.length + 1)
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(lineText, forType: .string)

        // Through the text system, so it can be undone like any other edit.
        guard shouldChangeText(in: removeRange, replacementString: "") else { return }
        textStorage?.replaceCharacters(in: removeRange, with: "")
        didChangeText()
        undoManager?.setActionName(String(localized: "Cut Line"))
        setSelectedRange(NSRange(location: min(removeRange.location, (string as NSString).length), length: 0))
    }
}

/// The formats offered by the formatting toolbar.
enum TextFormat: CaseIterable {
    case bold, italic, underline, strikethrough, highlight, bulletList, numberedList, outdent, indent, code

    /// Indent and outdent leave the toolbar open; the other formats close it.
    var keepsToolbarOpen: Bool { self == .indent || self == .outdent }

    /// A divider follows these buttons in the toolbar.
    var isEndOfGroup: Bool { self == .highlight || self == .indent }

    var title: LocalizedStringKey {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strikethrough: "Strikethrough"
        case .highlight: "Highlight"
        case .bulletList: "Bulleted List"
        case .numberedList: "Numbered List"
        case .outdent: "Outdent"
        case .indent: "Indent"
        case .code: "Code"
        }
    }

    var systemImage: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        case .highlight: "highlighter"
        case .bulletList: "list.bullet"
        case .numberedList: "list.number"
        case .outdent: "decrease.indent"
        case .indent: "increase.indent"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// Connects the formatting toolbar (SwiftUI) to the native text view.
final class TextFormatController {
    weak var textView: DiaryTextView?

    func apply(_ format: TextFormat) {
        textView?.applyFormat(format)
    }

    /// Replaces the characters in `range` with `text`, as if typed, so it can be undone.
    func replace(_ range: NSRange, with text: String) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        textView.insertText(text, replacementRange: range)
    }

    /// Inserts `text` at the cursor (replacing any selection), as if typed, so it can be undone.
    /// Returns `false` if there's no text view.
    func insert(_ text: String) -> Bool {
        guard let textView else { return false }
        textView.window?.makeFirstResponder(textView)
        textView.insertText(text, replacementRange: textView.selectedRange())
        return true
    }
}

/// The small toolbar shown above selected text in the editor.
struct FormatToolbar: View {
    let onFormat: (TextFormat) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TextFormat.allCases, id: \.self) { format in
                Button {
                    onFormat(format)
                } label: {
                    Label(format.title, systemImage: format.systemImage)
                        .labelStyle(.iconOnly)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(format.title)
                if format.isEndOfGroup {
                    Divider().frame(height: 18)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25))
        }
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 16) {
        FormatToolbar { _ in }
        Text(inlineMarkdown: "**Fed**, _kursiv_, <u>understreget</u>, ~~overstreget~~, ==fremhævet== og `kode`")
    }
    .padding()
}
#endif
