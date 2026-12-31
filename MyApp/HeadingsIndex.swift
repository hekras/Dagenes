import SwiftUI

/// The table of contents of a document: its headings, each indented one step further for every level
/// below `#` (`#` not indented, `##` one step, `###` two steps, …). Choosing one calls `onSelect`.
struct HeadingsIndex: View {
    let headings: [MarkdownHeading]
    let onSelect: (MarkdownHeading) -> Void

    /// How far one level is indented.
    @ScaledMetric(relativeTo: .body) private var indentStep: CGFloat = 16

    var body: some View {
        Group {
            if headings.isEmpty {
                ContentUnavailableView(
                    "No Headings",
                    systemImage: "list.bullet.indent",
                    description: Text("Lines starting with #, ## or ### are listed here.")
                )
                .padding()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(headings) { heading in
                            Button {
                                onSelect(heading)
                            } label: {
                                Text(Self.displayText(heading.text))
                                    .fontWeight(heading.level == 1 ? .semibold : .regular)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, CGFloat(heading.level - 1) * indentStep)
                                    .padding(.vertical, 4)
                                    .padding(.horizontal, 8)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(Self.displayText(heading.text)))
                            .accessibilityValue(Text("Level \(heading.level)"))
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(minWidth: 240, idealWidth: 300, maxWidth: 400, maxHeight: 500)
    }

    /// The heading's text with its inline Markdown (bold, links, code) shown as formatting, not as marks.
    private static func displayText(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

#Preview {
    HeadingsIndex(headings: MarkdownAnchor.headings(in: """
    # Torsdag 2026-12-03
    ## Dagens fokus
    ### Hjemmeside
    ### **Haven**
    ## Noter
    """)) { _ in }
}
