import Foundation

/// A tag and how many files use it, for the tags panel.
struct TagSummary: Identifiable, Hashable, Sendable {
    /// The tag without `#`, as first written (e.g. `Idea`).
    let name: String
    let fileCount: Int

    /// Tags are the same regardless of upper or lower case.
    var id: String { name.lowercased() }
}

/// Tags like `#idea`, `#Coding-Pirates` or `#ferie🌴`.
///
/// A tag is a `#` at the start of a line or after a space, followed straight away by a letter or number,
/// and then anything except spaces and `#` up to the next space or the end of the line. Tags inside code
/// (`` `…` `` or fenced code blocks) don't count. So `# Heading`, `C#`, `page.html#section` and `##` aren't tags.
enum DiaryTags {
    /// The ranges of the tags in a line of text, `#` included.
    nonisolated static func tagRanges(in text: String) -> [Range<String.Index>] {
        guard text.contains("#") else { return [] }
        let codeSpans = text.ranges(of: /(`+).+?\1/)
        var ranges: [Range<String.Index>] = []
        var index = text.startIndex
        var previous: Character?
        while index < text.endIndex {
            let character = text[index]
            if character == "#", previous == nil || previous?.isWhitespace == true {
                let next = text.index(after: index)
                if next < text.endIndex, text[next].isLetter || text[next].isNumber {
                    var end = next
                    while end < text.endIndex, !text[end].isWhitespace, text[end] != "#" {
                        end = text.index(after: end)
                    }
                    let range = index..<end
                    if !codeSpans.contains(where: { $0.overlaps(range) }) {
                        ranges.append(range)
                    }
                    previous = text[text.index(before: end)]
                    index = end
                    continue
                }
            }
            previous = character
            index = text.index(after: index)
        }
        return ranges
    }

    /// The tags (without `#`) in a line of text.
    nonisolated static func tags(inLine line: String) -> [String] {
        tagRanges(in: line).map { String(line[$0].dropFirst()) }
    }

    /// The tags (without `#`) in a whole Markdown text, skipping fenced code blocks.
    nonisolated static func tags(inMarkdown text: String) -> [String] {
        guard text.contains("#") else { return [] }
        var tags: [String] = []
        var fence: Character?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " }
            if let fenceCharacter = trimmed.first, fenceCharacter == "`" || fenceCharacter == "~",
               trimmed.hasPrefix(String(repeating: String(fenceCharacter), count: 3)) {
                if fence == nil {
                    fence = fenceCharacter
                } else if fence == fenceCharacter {
                    fence = nil
                }
                continue
            }
            if fence == nil {
                tags += self.tags(inLine: String(line))
            }
        }
        return tags
    }

    /// The tag `query` stands for, if it's written as a single tag (e.g. `#idea`), lowercased and without `#`.
    nonisolated static func tagQuery(_ query: String) -> String? {
        let ranges = tagRanges(in: query)
        guard ranges.count == 1, ranges[0] == query.startIndex..<query.endIndex else { return nil }
        return String(query.dropFirst()).lowercased()
    }

    /// The tags of every Markdown file in `folderURL` and its subfolders, by path relative to the folder.
    /// Runs on a background thread.
    nonisolated static func index(of folderURL: URL) -> [String: [String]] {
        let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        let rootPath = folderURL.standardizedFileURL.path(percentEncoded: false)
        var index: [String: [String]] = [:]
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension.lowercased() == "md",
                  let text = CoordinatedFiles.stringForIndexing(at: url)
            else { continue }
            let tags = tags(inMarkdown: text)
            guard !tags.isEmpty else { continue }
            let path = String(url.standardizedFileURL.path(percentEncoded: false).dropFirst(rootPath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            index[path] = tags
        }
        return index
    }

    /// Turns per-file tags into a list of tags with the number of files using each, most used first.
    nonisolated static func summaries(of index: [String: [String]]) -> [TagSummary] {
        var names: [String: String] = [:]
        var files: [String: Set<String>] = [:]
        for (path, tags) in index {
            for tag in tags {
                let key = tag.lowercased()
                names[key] = names[key] ?? tag
                files[key, default: []].insert(path)
            }
        }
        return files
            .map { TagSummary(name: names[$0.key] ?? $0.key, fileCount: $0.value.count) }
            .sorted { ($1.fileCount, $0.name.lowercased()) < ($0.fileCount, $1.name.lowercased()) }
    }
}
