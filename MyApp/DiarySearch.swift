import Foundation

/// A line in a file that contains the search text.
struct SearchMatch: Hashable, Sendable {
    /// The line number, starting at 1.
    let line: Int
    /// The line, shortened around the match if it's long.
    let snippet: String
    /// Where the search text is in `snippet`, as character offsets.
    let matchOffset: Int
    let matchLength: Int
}

/// A file with search matches: in its text, its name, or both.
struct SearchFileResult: Identifiable, Hashable, Sendable {
    /// The file's path relative to the diary folder.
    let path: String
    let nameMatches: Bool
    let matches: [SearchMatch]
    /// Matches beyond the ones listed in `matches`.
    let moreMatchCount: Int

    var id: String { path }
}

/// Searches every file in the diary folder.
enum DiarySearch {
    /// At most this many matching lines are listed per file.
    private nonisolated static let maxMatchesPerFile = 20

    /// Files besides Markdown that can be found by name: the images and PDFs shown in the files panel.
    private nonisolated static let searchableExtensions: Set<String> = ["pdf", "png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff", "bmp"]

    /// Every place `query` is found in `text`, as the search finds it: ignoring upper/lower case, and for a
    /// single tag (e.g. `#idea`) only that tag. Used to highlight the search in the open file.
    nonisolated static func matchRanges(of query: String, in text: String) -> [Range<String.Index>] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        if let tag = DiaryTags.tagQuery(query) {
            return DiaryTags.tagRanges(in: text).filter { text[$0].dropFirst().lowercased() == tag }
        }
        var ranges: [Range<String.Index>] = []
        var start = text.startIndex
        while let range = text.range(of: query, options: .caseInsensitive, range: start..<text.endIndex) {
            ranges.append(range)
            start = range.upperBound
        }
        return ranges
    }

    /// Finds `query` (ignoring upper/lower case) in the text of all Markdown files and in the names of
    /// all files in `folderURL` and its subfolders. Day entries come first, newest first, then other files by name.
    /// Runs on a background thread; checks for cancellation between files.
    nonisolated static func search(_ query: String, in folderURL: URL) async -> [SearchFileResult] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        // A single tag (e.g. `#idea`) finds that tag, not other text that happens to contain "#idea".
        let tag = DiaryTags.tagQuery(query)

        let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        let rootPath = folderURL.standardizedFileURL.path(percentEncoded: false)
        var results: [SearchFileResult] = []

        while let url = enumerator?.nextObject() as? URL {
            if Task.isCancelled { return [] }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let path = String(url.standardizedFileURL.path(percentEncoded: false).dropFirst(rootPath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let name = url.lastPathComponent
            let isMarkdown = url.pathExtension.lowercased() == "md"
            guard isMarkdown || searchableExtensions.contains(url.pathExtension.lowercased()) else { continue }

            let nameMatches = tag == nil && name.range(of: query, options: .caseInsensitive) != nil
            var matches: [SearchMatch] = []
            var total = 0
            if isMarkdown, let text = CoordinatedFiles.stringForIndexing(at: url),
               text.range(of: query, options: .caseInsensitive) != nil {
                for (index, part) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    // Search a String copy of the line, so the match range belongs to the same string
                    // that the snippet is made from.
                    let line = String(part)
                    let found: Range<String.Index>?
                    if let tag {
                        found = DiaryTags.tagRanges(in: line).first { line[$0].dropFirst().lowercased() == tag }
                    } else {
                        found = line.range(of: query, options: .caseInsensitive)
                    }
                    guard let range = found else { continue }
                    total += 1
                    if matches.count < maxMatchesPerFile {
                        matches.append(match(in: line, range: range, lineNumber: index + 1))
                    }
                }
            }
            if nameMatches || total > 0 {
                results.append(SearchFileResult(path: path, nameMatches: nameMatches, matches: matches,
                                                moreMatchCount: total - matches.count))
            }
        }

        return results.sorted { a, b in
            let dateA = entryKey(of: a.path), dateB = entryKey(of: b.path)
            switch (dateA, dateB) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.path.localizedStandardCompare(b.path) == .orderedAscending
            }
        }
    }

    /// The entry key (`yyyy-MM-dd`) if `path` is a day entry directly in the diary folder.
    nonisolated static func entryKey(of path: String) -> String? {
        guard path.hasSuffix(".md"), !path.contains("/") else { return nil }
        let key = String(path.dropLast(3))
        return key.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil ? key : nil
    }

    /// The line as a snippet: trimmed, with `<br>` shown as spaces, and shortened around the match.
    private nonisolated static func match(in line: String, range: Range<String.Index>, lineNumber: Int) -> SearchMatch {
        let before = line[..<range.lowerBound]
        let found = line[range]
        let after = line[range.upperBound...]
        // Keep some context on each side of the match.
        let maxBefore = 50, maxAfter = 90
        var prefix = String(before.suffix(maxBefore))
        var suffix = String(after.prefix(maxAfter))
        if before.count > maxBefore { prefix = "…" + prefix }
        if after.count > maxAfter { suffix += "…" }
        let leading = prefix.replacingOccurrences(of: "<br>", with: " ")
        let trimmedLeading = leading.drop { $0 == " " || $0 == "\t" }
        let snippet = String(trimmedLeading) + found + suffix.replacingOccurrences(of: "<br>", with: " ")
        return SearchMatch(line: lineNumber, snippet: snippet.trimmingCharacters(in: .whitespaces),
                           matchOffset: trimmedLeading.count, matchLength: found.count)
    }
}
