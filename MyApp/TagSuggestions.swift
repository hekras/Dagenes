import SwiftUI

/// A key pressed in the editor while a list of suggestions is shown.
enum CompletionCommand {
    case up, down, accept, cancel
}

/// The tag being typed in the editor, from the moment `#` was typed at the start of a line or after a space.
struct TagCompletion: Equatable {
    /// Where the `#` is, as a UTF-16 offset in the text.
    let start: Int
    /// Where the `#` is shown, in the editor's own coordinates (top-left origin).
    let anchor: CGRect
    /// The tags in the diary when `#` was typed (so the half-typed tag itself never turns up), most used first.
    let tags: [String]

    /// The part of the tag typed after `#`, or `nil` once the cursor has left the tag: a space or a second
    /// `#` right after the first makes it a heading, and a space later ends the tag.
    func query(in text: String, cursor: NSRange) -> String? {
        let string = text as NSString
        let queryStart = start + 1
        guard cursor.length == 0, start < string.length, cursor.location >= queryStart, cursor.location <= string.length,
              string.substring(with: NSRange(location: start, length: 1)) == "#"
        else { return nil }
        let query = string.substring(with: NSRange(location: queryStart, length: cursor.location - queryStart))
        guard !query.contains(where: { $0.isWhitespace || $0 == "#" }) else { return nil }
        return query
    }

    /// The tags matching what's been typed: those starting with it first, then those containing it.
    func suggestions(for query: String, limit: Int = 8) -> [String] {
        guard !query.isEmpty else { return Array(tags.prefix(limit)) }
        let typed = query.lowercased()
        let others = tags.filter { $0.lowercased() != typed }
        let starting = others.filter { $0.lowercased().hasPrefix(typed) }
        let containing = others.filter { !$0.lowercased().hasPrefix(typed) && $0.lowercased().contains(typed) }
        return Array((starting + containing).prefix(limit))
    }
}

/// The drop-down list of existing tags shown under a `#` being typed in the editor.
struct TagSuggestionsList: View {
    let tags: [String]
    /// The highlighted row, chosen with the arrow keys (Mac).
    let selectedIndex: Int
    let onSelect: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(tags.enumerated()), id: \.element) { index, tag in
                Button {
                    onSelect(tag)
                } label: {
                    Text(verbatim: "#" + tag)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(index == selectedIndex ? Color.white : Color.primary)
                        .background(index == selectedIndex ? Color.accentColor : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(width: 220)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tags"))
    }
}

/// Places the tag suggestions just below the `#` (or above it when there's no room below), inside the editor.
struct TagSuggestionsOverlay: View {
    let completion: TagCompletion?
    let suggestions: [String]
    let selectedIndex: Int
    let onSelect: (String) -> Void

    var body: some View {
        GeometryReader { geometry in
            if let completion, !suggestions.isEmpty {
                let size = CGSize(width: 220, height: CGFloat(suggestions.count) * 26 + 8)
                let anchor = completion.anchor
                let fitsBelow = anchor.maxY + 4 + size.height <= geometry.size.height
                let y = fitsBelow ? anchor.maxY + 4 : max(4, anchor.minY - 4 - size.height)
                let x = min(max(4, anchor.minX), max(4, geometry.size.width - size.width - 4))
                TagSuggestionsList(tags: suggestions, selectedIndex: selectedIndex, onSelect: onSelect)
                    .fixedSize()
                    .offset(x: x, y: y)
            }
        }
    }
}

#Preview {
    TagSuggestionsList(tags: ["idé", "project/Hjemmeside", "ferie🌴", "løb"], selectedIndex: 1) { _ in }
        .padding()
}
