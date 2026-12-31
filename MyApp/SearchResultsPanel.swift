import SwiftUI

/// Lists the files and lines that match a search. Clicking a file or a line opens the file.
struct SearchResultsPanel: View {
    /// The text that was searched for.
    let query: String
    let results: [SearchFileResult]
    let isSearching: Bool
    let onOpen: (_ path: String) -> Void
    let onClose: () -> Void

    private var matchCount: Int {
        results.reduce(0) { $0 + $1.matches.count + $1.moreMatchCount }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Search Results")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    onClose()
                } label: {
                    Label("Hide Search Results", systemImage: "sidebar.right")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Hide the search results")
            }
            .padding(.horizontal)
            .padding(.vertical, 10)

            Divider()

            if isSearching {
                ProgressView("Searching…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if query.isEmpty {
                ContentUnavailableView("Search Your Diary", systemImage: "magnifyingglass",
                                       description: Text("Type in the search field and press Return."))
            } else if results.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                Text("\(matchCount) matches in \(results.count) files")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.vertical, 6)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(results) { result in
                            fileSection(result)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
                }
            }
        }
    }

    private func fileSection(_ result: SearchFileResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                onOpen(result.path)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(for: result.path))
                            .font(.subheadline.bold())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        let folder = (result.path as NSString).deletingLastPathComponent
                        if !folder.isEmpty {
                            Text(folder)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: icon(for: result.path))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(result.path)

            ForEach(result.matches, id: \.self) { match in
                Button {
                    onOpen(result.path)
                } label: {
                    Text(highlighted(match))
                        .font(.callout)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text("Line \(match.line)"))
            }

            if result.moreMatchCount > 0 {
                Text("and \(result.moreMatchCount) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 26)
            }
        }
    }

    /// Day entries show their date; other files their name (notes without `.md`).
    private func title(for path: String) -> String {
        if let key = DiarySearch.entryKey(of: path), let date = DiaryStore.date(forKey: key) {
            return date.formatted(date: .complete, time: .omitted)
        }
        let name = (path as NSString).lastPathComponent
        return name.lowercased().hasSuffix(".md") ? (name as NSString).deletingPathExtension : name
    }

    private func icon(for path: String) -> String {
        if DiarySearch.entryKey(of: path) != nil {
            return "calendar"
        }
        let name = (path as NSString).lastPathComponent
        return FileNode(path: path, name: name, kind: FileNode.kind(forFileName: name) ?? .note, children: nil).systemImage
    }

    /// The snippet with the search text highlighted.
    private func highlighted(_ match: SearchMatch) -> AttributedString {
        var text = AttributedString(match.snippet)
        let start = text.characters.index(text.startIndex, offsetBy: min(match.matchOffset, text.characters.count))
        let end = text.characters.index(start, offsetBy: min(match.matchLength, text.characters.distance(from: start, to: text.endIndex)))
        text[start..<end].backgroundColor = Color.yellow.opacity(0.4)
        text[start..<end].font = .callout.bold()
        return text
    }
}

#Preview {
    SearchResultsPanel(
        query: "Arduino",
        results: [
            SearchFileResult(path: "2026-09-14.md", nameMatches: false, matches: [
                SearchMatch(line: 9, snippet: "Tænk hvis jeg kunne leve af at undervise ESP32 og Arduino. Jeg kunne måske…", matchOffset: 50, matchLength: 7),
            ], moreMatchCount: 0),
            SearchFileResult(path: "Skriveværksted/KiCad setup ESP32-DevkitC.md", nameMatches: false, matches: [
                SearchMatch(line: 3, snippet: "Arduino IDE og KiCad på samme maskine", matchOffset: 0, matchLength: 7),
                SearchMatch(line: 12, snippet: "…flash fra Arduino uden at åbne KiCad", matchOffset: 11, matchLength: 7),
            ], moreMatchCount: 4),
        ],
        isSearching: false,
        onOpen: { _ in },
        onClose: {}
    )
    .frame(width: 320, height: 420)
}
