import Foundation

/// A heading the preview should scroll to: `anchor` in the file at `path` (relative to the diary folder).
struct PreviewScrollTarget: Equatable {
    let path: String
    let anchor: String
}

/// A `#` heading in a Markdown text.
struct MarkdownHeading: Identifiable, Equatable {
    /// The line number (from 0).
    let line: Int
    /// Where the line starts, as a UTF-16 offset (like `NSString`), for putting the editor's cursor there.
    let offset: Int
    /// 1 for `#`, 2 for `##` and so on.
    let level: Int
    /// The heading's text, without the `#`s.
    let text: String
    /// The anchor the preview scrolls to.
    let anchor: String

    var id: Int { line }
}

/// Headings and their link anchors, the way GitHub creates them:
/// `## Getting started` can be linked to with `[…](#getting-started)`.
enum MarkdownAnchor {
    /// A heading: 1–6 `#` followed by at least one space, e.g. `## Plan for dagen`.
    /// Optional closing `#`s (`## Plan ##`) aren't part of the text. `#tag` (no space) isn't a heading.
    static let headingPattern = /(?<marks>#{1,6})[ \t]+(?<text>.*?)(?:[ \t]+#+)?[ \t]*/

    /// The anchor for a heading's text: lowercased, links reduced to their text, punctuation removed
    /// (except `-` and `_`), and spaces turned into `-`. Letters like æ, ø and å are kept.
    static func slug(_ heading: String) -> String {
        let text = heading
            .replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }
            .lowercased()
        var slug = ""
        for character in text {
            if character.isLetter || character.isNumber || character == "-" || character == "_" {
                slug.append(character)
            } else if character == " " {
                slug.append("-")
            }
        }
        return slug
    }

    /// The anchor of every heading in `markdown`, keyed by line number. Repeated headings get `-1`, `-2`, …
    /// added, as on GitHub. Headings inside fenced code blocks don't count.
    static func headingAnchors(in markdown: String) -> [Int: String] {
        Dictionary(uniqueKeysWithValues: headings(in: markdown).map { ($0.line, $0.anchor) })
    }

    /// Every `#` heading in `markdown`, in order, for the document's table of contents.
    /// Headings inside fenced code blocks don't count.
    static func headings(in markdown: String) -> [MarkdownHeading] {
        var headings: [MarkdownHeading] = []
        var seen: [String: Int] = [:]
        var isInCodeBlock = false
        for (index, range) in markdown.lineRanges.enumerated() {
            let line = markdown[range].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                isInCodeBlock.toggle()
                continue
            }
            guard !isInCodeBlock, let heading = line.wholeMatch(of: headingPattern) else { continue }
            let text = String(heading.output.text)
            let base = slug(text)
            let count = seen[base, default: 0]
            seen[base] = count + 1
            headings.append(MarkdownHeading(
                line: index,
                offset: markdown.utf16.distance(from: markdown.startIndex, to: range.lowerBound),
                level: heading.output.marks.count,
                text: text,
                anchor: count == 0 ? base : "\(base)-\(count)"
            ))
        }
        return headings
    }

    /// The anchor in `anchors` that a link's fragment refers to. Accepts the exact anchor (`getting-started`)
    /// as well as heading text (`Getting started`, e.g. from `#Getting%20started`).
    static func matchingAnchor(for fragment: String, in anchors: some Collection<String>) -> String? {
        let candidates = [fragment.lowercased(), slug(fragment)]
        return candidates.first { anchors.contains($0) }
    }
}

extension DiaryStore {
    /// The file a relative link in the file at `currentPath` points to, as a path relative to the diary folder.
    ///
    /// The link is looked up next to the current file first, then from the diary folder itself.
    /// Links without an extension also match `.md` files (`[…](Todos)` finds `Todos.md`).
    /// Returns `nil` if no such file exists.
    func resolveLink(_ linkPath: String, from currentPath: String?) -> String? {
        guard let folderURL else { return nil }
        let currentFolder = currentPath.map { ($0 as NSString).deletingLastPathComponent } ?? ""
        var candidates: [String] = []
        if !currentFolder.isEmpty && !linkPath.hasPrefix("/") {
            candidates.append(currentFolder + "/" + linkPath)
        }
        candidates.append(linkPath)

        for candidate in candidates {
            guard let normalized = Self.normalizedPath(candidate) else { continue }
            for path in [normalized, normalized + ".md"] {
                let url = folderURL.appending(path: path)
                var isDirectory: ObjCBool = false
                let isDownloadedFile = FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
                    && !isDirectory.boolValue
                // A file only in iCloud has just its placeholder; it's downloaded when it's opened.
                let isFileInICloud = FileManager.default.fileExists(
                    atPath: CoordinatedFiles.placeholderURL(for: url).path(percentEncoded: false)
                )
                if isDownloadedFile || isFileInICloud {
                    return path
                }
            }
        }
        return nil
    }

    /// Resolves `.` and `..` in a relative path. Returns `nil` for paths that would leave the diary folder.
    private static func normalizedPath(_ path: String) -> String? {
        var components: [Substring] = []
        for component in path.split(separator: "/") {
            switch component {
            case ".":
                continue
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default:
                components.append(component)
            }
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }
}
