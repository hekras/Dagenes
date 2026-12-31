import SwiftUI

/// A fenced code block:
///
///     ```swift
///     let answer = 42
///     ```
///
/// Everything between the fences is shown exactly as written: no Markdown, checkboxes, links or tables.
nonisolated struct MarkdownCodeBlock: Hashable {
    /// The language after the opening fence (e.g. `swift`), if any.
    let language: String?
    let lines: [String]

    /// An opening or closing fence: up to 3 spaces, then 3 or more backticks or tildes, then optional info text.
    private static let fencePattern = /^ {0,3}(?<fence>`{3,}|~{3,})(?<info>.*)$/

    /// Parses a code block starting at `lines[start]`. Returns the block and the number of lines it spans
    /// (including both fences), or `nil` if no code block starts there. A block without a closing fence
    /// runs to the end of the text.
    static func parse(lines: [String], at start: Int) -> (block: MarkdownCodeBlock, lineCount: Int)? {
        guard start < lines.count, let opening = lines[start].wholeMatch(of: fencePattern) else { return nil }
        let fence = opening.output.fence
        // A backtick fence's info text can't contain backticks (that would be inline code).
        guard fence.first == "~" || !opening.output.info.contains("`") else { return nil }

        var end = start + 1
        while end < lines.count, !isClosingFence(lines[end], for: fence) {
            end += 1
        }
        let info = opening.output.info.trimmingCharacters(in: .whitespaces)
        let language = info.split(separator: " ").first.map(String.init)
        let block = MarkdownCodeBlock(language: language, lines: Array(lines[(start + 1)..<end]))
        // Include the closing fence, if there is one.
        return (block, min(end + 1, lines.count) - start)
    }

    /// The line numbers that are part of code blocks, fences included.
    static func lineIndices(in markdown: String) -> Set<Int> {
        let lines = markdown.lineRanges.map { String(markdown[$0]) }
        var indices: Set<Int> = []
        var index = 0
        while index < lines.count {
            if let (_, lineCount) = parse(lines: lines, at: index) {
                indices.formUnion(index..<(index + lineCount))
                index += lineCount
            } else {
                index += 1
            }
        }
        return indices
    }

    private static func isClosingFence(_ line: String, for opening: Substring) -> Bool {
        guard let match = line.wholeMatch(of: fencePattern) else { return false }
        let fence = match.output.fence
        return fence.first == opening.first
            && fence.count >= opening.count
            && match.output.info.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// Shows a code block in a fixed-width font on a light background. Long lines scroll sideways.
struct MarkdownCodeBlockView: View {
    let block: MarkdownCodeBlock

    var body: some View {
        ScrollView(.horizontal) {
            // `verbatim`, so the code is never treated as Markdown or looked up as a localized string.
            Text(verbatim: block.lines.joined(separator: "\n"))
                .font(.system(size: 15, design: .monospaced))
                .fixedSize(horizontal: true, vertical: false)
                .padding(12)
                // Room for the language label, so it doesn't cover the first line.
                .padding(.top, block.language == nil ? 0 : 10)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: 6))
        .overlay(alignment: .topTrailing) {
            if let language = block.language {
                Text(verbatim: language)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Code"))
        .accessibilityValue(Text(verbatim: block.lines.joined(separator: "\n")))
    }
}

#Preview {
    let lines = ["```javascript", "// Show individual points when zoomed in", "const layers = [", "  new ScatterplotLayer({ id: 'mood-points', visible: zoom > 5 }),", "];", "- [ ] not a checkbox", "```"]
    MarkdownCodeBlockView(block: MarkdownCodeBlock.parse(lines: lines, at: 0)!.block)
        .padding()
        .frame(width: 520)
}
