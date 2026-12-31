import Foundation

/// Remembers where the user was in each file, across launches: the preview's scroll position and the
/// editor's cursor position. Keyed by the file's path relative to the diary folder.
enum ReadingPositions {
    private static let previewOffsetsKey = "previewScrollOffsets"
    private static let cursorOffsetsKey = "editorCursorOffsets"

    /// How far down the preview was scrolled, in points, or `nil` if it was at the top.
    static func previewOffset(for path: String) -> CGFloat? {
        (UserDefaults.standard.dictionary(forKey: previewOffsetsKey)?[path] as? Double).map { CGFloat($0) }
    }

    static func setPreviewOffset(_ offset: CGFloat, for path: String) {
        update(previewOffsetsKey, path: path, value: offset > 1 ? Double(offset) : nil)
    }

    /// The cursor's position in the editor, as a character count from the start of the text.
    static func cursorOffset(for path: String) -> Int? {
        UserDefaults.standard.dictionary(forKey: cursorOffsetsKey)?[path] as? Int
    }

    static func setCursorOffset(_ offset: Int, for path: String) {
        update(cursorOffsetsKey, path: path, value: offset > 0 ? offset : nil)
    }

    private static func update(_ key: String, path: String, value: Any?) {
        var positions = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        positions[path] = value
        UserDefaults.standard.set(positions, forKey: key)
    }
}
