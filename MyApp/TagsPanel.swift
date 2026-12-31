import SwiftUI

/// Lists all tags in the diary, most used first. Clicking a tag shows everywhere it's used.
struct TagsPanel: View {
    let tags: [TagSummary]
    let isIndexing: Bool
    let onSelect: (_ tag: String) -> Void
    /// Shows all entries and notes with the tag in one page.
    var onRead: ((_ tag: String) -> Void)? = nil
    let onCollapse: () -> Void

    @State private var filter = ""

    private var visibleTags: [TagSummary] {
        let filter = filter.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !filter.isEmpty else { return tags }
        return tags.filter { $0.name.range(of: filter, options: .caseInsensitive) != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Tags")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    onCollapse()
                } label: {
                    Label("Hide Tags", systemImage: "sidebar.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Hide the tags panel")
            }
            .padding(.horizontal)
            .padding(.vertical, 10)

            Divider()

            if isIndexing && tags.isEmpty {
                ProgressView("Collecting tags…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if tags.isEmpty {
                ContentUnavailableView(
                    "No Tags",
                    systemImage: "number",
                    description: Text("Write a tag like #idea in an entry or note.")
                )
            } else {
                TextField("Filter tags", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal)
                    .padding(.vertical, 8)

                List(visibleTags) { tag in
                    HStack {
                        Button {
                            onSelect(tag.name)
                        } label: {
                            HStack {
                                Text("#\(tag.name)")
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(tag.fileCount, format: .number)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(Text("\(tag.fileCount) files"))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(Text("Show everywhere #\(tag.name) is used"))

                        if let onRead {
                            Button {
                                onRead(tag.name)
                            } label: {
                                Label("Read", systemImage: "book")
                                    .labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                            .help(Text("Read everything with #\(tag.name) in one page"))
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    TagsPanel(
        tags: [
            TagSummary(name: "mail", fileCount: 10),
            TagSummary(name: "Coding-Pirates", fileCount: 5),
            TagSummary(name: "idea", fileCount: 5),
            TagSummary(name: "ferie🌴", fileCount: 1),
        ],
        isIndexing: false,
        onSelect: { _ in },
        onRead: { _ in },
        onCollapse: {}
    )
    .frame(width: 260, height: 360)
}
