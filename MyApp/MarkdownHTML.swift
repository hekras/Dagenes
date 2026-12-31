import SwiftUI

// Exporting is only in the Mac version.
#if os(macOS)

/// Turns a Markdown file into a web page: a folder with `index.html`, `style.css` and the file's local images.
/// Uses the same parsing as the preview, so the page shows what the preview shows.
@MainActor
enum MarkdownHTML {
    /// The web page as a folder, ready to save. `imageBaseURL` is the diary folder that image paths are relative to.
    static func webPage(markdown: String, title: String, imageBaseURL: URL?) -> FileWrapper {
        var imagePaths: Set<String> = []
        let body = html(for: markdown, imagePaths: &imagePaths)
        let page = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escaped(title))</title>
        <link rel="stylesheet" href="style.css">
        </head>
        <body>
        <main>
        <h1 class="title">\(escaped(title))</h1>
        \(body)
        </main>
        </body>
        </html>

        """

        var files: [String: FileWrapper] = [
            "index.html": FileWrapper(regularFileWithContents: Data(page.utf8)),
            "style.css": FileWrapper(regularFileWithContents: Data(stylesheet.utf8)),
        ]
        // Copy the local images, keeping their paths so the links in the page work.
        if let imageBaseURL {
            for path in imagePaths.sorted() {
                guard let data = try? CoordinatedFiles.data(at: imageBaseURL.appending(path: path), waitingForDownload: true) else { continue }
                add(FileWrapper(regularFileWithContents: data), at: path.split(separator: "/").map(String.init), to: &files)
            }
        }
        return FileWrapper(directoryWithFileWrappers: files)
    }

    /// Puts `file` into the folder tree at `components` (e.g. `["Images", "photo.png"]`), creating folders as needed.
    private static func add(_ file: FileWrapper, at components: [String], to files: inout [String: FileWrapper]) {
        guard let first = components.first else { return }
        if components.count == 1 {
            file.preferredFilename = first
            files[first] = file
            return
        }
        var children = files[first]?.fileWrappers ?? [:]
        add(file, at: Array(components.dropFirst()), to: &children)
        files[first] = FileWrapper(directoryWithFileWrappers: children)
    }

    // MARK: - Blocks

    /// The kinds of list a list item can be in.
    private enum ListKind: String {
        case unordered = "ul", ordered = "ol"
    }

    /// The HTML for the whole file. Local image paths (relative to the diary folder) are collected in `imagePaths`.
    static func html(for markdown: String, imagePaths: inout Set<String>) -> String {
        let anchors = MarkdownAnchor.headingAnchors(in: markdown)
        var output: [String] = []
        // The lists currently open, innermost last. Their last `<li>` is left open, so nested lists go inside it.
        var openLists: [(kind: ListKind, level: Int)] = []

        func closeLists(above level: Int) {
            while let last = openLists.last, last.level > level {
                output.append("</li></\(last.kind.rawValue)>")
                openLists.removeLast()
            }
        }

        /// Starts a list item at `level` (from the indentation), opening or closing lists around it as needed.
        func startItem(_ kind: ListKind, level: Int, number: Int? = nil, cssClass: String? = nil) {
            closeLists(above: level)
            if let last = openLists.last, last.level == level, last.kind != kind {
                closeLists(above: level - 1)
            }
            let itemTag = cssClass.map { "<li class=\"\($0)\">" } ?? "<li>"
            if let last = openLists.last, last.level == level {
                output.append("</li>" + itemTag)
            } else {
                let start = if let number, kind == .ordered, number != 1 { " start=\"\(number)\"" } else { "" }
                output.append("<\(kind.rawValue)\(start)>" + itemTag)
                openLists.append((kind, level))
            }
        }

        for block in MarkdownPreview.blocks(in: markdown) {
            switch block {
            case .line(let line, let index):
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                // Leading spaces (a tab counts as four) nest list items, four to a level, as in the preview.
                let spaces = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                let level = (spaces + 3) / 4
                if let task = trimmed.wholeMatch(of: DiaryTask.taskPattern) {
                    let status = DiaryTask.Status(mark: task.output.mark.first ?? " ")
                    startItem(.unordered, level: level, cssClass: "task " + cssClass(for: status))
                    output.append("<span class=\"checkbox\" aria-hidden=\"true\">\(checkbox(for: status))</span> "
                        + inline(String(DiaryTask.formattingReminders(in: task.output.label ?? ""))))
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                    startItem(.unordered, level: level)
                    output.append(segmented(String(trimmed.dropFirst(2)), imagePaths: &imagePaths))
                } else if let item = trimmed.wholeMatch(of: MarkdownPreview.numberedItemPattern) {
                    startItem(.ordered, level: level, number: Int(item.output.number))
                    output.append(segmented(String(item.output.text), imagePaths: &imagePaths))
                } else {
                    closeLists(above: -1)
                    if trimmed.isEmpty {
                        continue
                    } else if trimmed.wholeMatch(of: MarkdownPreview.dividerPattern) != nil {
                        output.append("<hr>")
                    } else if let heading = trimmed.wholeMatch(of: MarkdownAnchor.headingPattern) {
                        let text = String(heading.output.text)
                        output.append(headingHTML(text, level: heading.output.marks.count,
                                                  anchor: anchors[index] ?? MarkdownAnchor.slug(text)))
                    } else if trimmed.hasPrefix("> ") {
                        output.append("<blockquote>\(segmented(String(trimmed.dropFirst(2)), imagePaths: &imagePaths))</blockquote>")
                    } else {
                        output.append("<p>\(segmented(trimmed, imagePaths: &imagePaths))</p>")
                    }
                }
            case .table(let table):
                closeLists(above: -1)
                output.append(tableHTML(table, imagePaths: &imagePaths))
            case .code(let code):
                closeLists(above: -1)
                let language = code.language.map { " class=\"language-\(escaped($0))\"" } ?? ""
                output.append("<pre><code\(language)>\(escaped(code.lines.joined(separator: "\n")))</code></pre>")
            case .underlinedHeading(let text, let level):
                closeLists(above: -1)
                output.append(headingHTML(text, level: level, anchor: MarkdownAnchor.slug(text)))
            }
        }
        closeLists(above: -1)
        return output.joined(separator: "\n")
    }

    private static func headingHTML(_ text: String, level: Int, anchor: String) -> String {
        "<h\(level) id=\"\(escaped(anchor))\">\(inline(text))</h\(level)>"
    }

    private static func tableHTML(_ table: MarkdownTable, imagePaths: inout Set<String>) -> String {
        func row(_ cells: [String], tag: String) -> String {
            let cellsHTML = cells.indices.map { column in
                let align = switch table.alignments[column] {
                case .leading: ""
                case .center: " style=\"text-align: center\""
                case .trailing: " style=\"text-align: right\""
                }
                return "<\(tag)\(align)>\(segmented(cells[column], imagePaths: &imagePaths))</\(tag)>"
            }
            return "<tr>" + cellsHTML.joined() + "</tr>"
        }
        var html = "<div class=\"table\"><table>\n"
        if table.hasHeader {
            html += "<thead>" + row(table.header, tag: "th") + "</thead>\n"
        }
        html += "<tbody>\n" + table.rows.map { row($0, tag: "td") }.joined(separator: "\n") + "\n</tbody>"
        return html + "</table></div>"
    }

    private static func cssClass(for status: DiaryTask.Status) -> String {
        switch status {
        case .open: "open"
        case .inProgress: "in-progress"
        case .done: "done"
        case .cancelled: "cancelled"
        }
    }

    private static func checkbox(for status: DiaryTask.Status) -> String {
        switch status {
        case .open: "☐"
        case .inProgress: "◐"
        case .done: "☑"
        case .cancelled: "☒"
        }
    }

    // MARK: - Inline

    /// Text that may contain images and `<br>` line breaks (see `MarkdownSegment`).
    private static func segmented(_ text: String, imagePaths: inout Set<String>) -> String {
        guard MarkdownSegment.needsSegmenting(text) else { return inline(text) }
        return MarkdownSegment.segments(in: text).map { segment in
            switch segment {
            case .text(let text):
                inline(text).replacing("\n", with: "<br>")
            case .image(let alt, let target):
                imageHTML(alt: alt, target: target, imagePaths: &imagePaths)
            }
        }.joined(separator: "<br>")
    }

    /// An image. Local ones are copied along with the page (see `webPage`), so their paths stay the same.
    private static func imageHTML(alt: String, target: String, imagePaths: inout Set<String>) -> String {
        var source = target
        if !target.hasPrefix("http://") && !target.hasPrefix("https://") {
            let path = (target.removingPercentEncoding ?? target).trimmingPrefix("/")
            // Only images inside the diary folder are copied.
            guard !path.split(separator: "/").contains("..") else { return escaped(alt) }
            imagePaths.insert(String(path))
            source = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(path)
        }
        return "<img src=\"\(escaped(source))\" alt=\"\(escaped(alt))\">"
    }

    /// Inline Markdown (bold, italic, code, links, highlights, underlines, tags), parsed as the preview does.
    static func inline(_ source: String) -> String {
        let attributed = Text.inlineMarkdownString(source)
        var html = ""
        for run in attributed.runs {
            var text = escaped(String(attributed[run.range].characters)).replacing("\n", with: "<br>")
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) { text = "<code>\(text)</code>" }
            if intent.contains(.stronglyEmphasized) { text = "<strong>\(text)</strong>" }
            if intent.contains(.emphasized) { text = "<em>\(text)</em>" }
            if intent.contains(.strikethrough) { text = "<del>\(text)</del>" }
            if run.underlineStyle != nil { text = "<u>\(text)</u>" }
            if let link = run.link {
                if DiaryTagLink.tag(from: link) != nil {
                    text = "<span class=\"tag\">\(text)</span>"
                } else {
                    text = "<a href=\"\(escaped(webLink(link)))\">\(text)</a>"
                }
            } else if run.backgroundColor != nil {
                text = "<mark>\(text)</mark>"
            }
            html += text
        }
        return html
    }

    /// A link for the web page. Links to other Markdown files point to their web pages (`Note.md` → `Note.html`).
    private static func webLink(_ url: URL) -> String {
        let link = url.absoluteString
        guard url.scheme == nil else { return link }
        let parts = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let path = parts.first, path.lowercased().hasSuffix(".md") else { return link }
        let page = path.dropLast(3) + ".html"
        return parts.count > 1 ? page + "#" + parts[1] : String(page)
    }

    static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;")
            .replacing("<", with: "&lt;")
            .replacing(">", with: "&gt;")
            .replacing("\"", with: "&quot;")
    }

    // MARK: - Style

    /// The page's look, close to the preview, in light and dark.
    static let stylesheet = """
    :root {
      color-scheme: light dark;
      --text: #1d1d1f;
      --secondary: #6e6e73;
      --line: #d2d2d7;
      --code-background: #f5f5f7;
      --accent: #007aff;
      --highlight: rgba(255, 214, 10, 0.4);
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --text: #f5f5f7;
        --secondary: #a1a1a6;
        --line: #424245;
        --code-background: #1c1c1e;
        --accent: #0a84ff;
      }
    }
    body {
      margin: 0;
      font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Helvetica Neue", Helvetica, Arial, sans-serif;
      color: var(--text);
      background: Canvas;
    }
    main { max-width: 720px; margin: 0 auto; padding: 32px 20px 64px; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1em 0 0.4em; }
    h1 { font-size: 1.75em; }
    h2 { font-size: 1.45em; }
    h3 { font-size: 1.25em; }
    h4 { font-size: 1.1em; font-weight: 600; }
    h5 { font-size: 1em; }
    h6 { font-size: 0.9em; }
    h1.title { margin-top: 0; }
    p { margin: 0.4em 0; }
    a { color: var(--accent); }
    ul, ol { margin: 0.4em 0; padding-left: 1.6em; }
    li { margin: 0.2em 0; }
    li.task { list-style: none; }
    li.task > .checkbox { display: inline-block; width: 1.1em; margin-left: -1.3em; color: var(--secondary); }
    li.task.done > .checkbox { color: var(--accent); }
    li.task.in-progress > .checkbox { color: orange; }
    li.task.cancelled { color: var(--secondary); text-decoration: line-through; }
    blockquote {
      margin: 0.4em 0;
      padding-left: 10px;
      border-left: 3px solid var(--line);
      color: var(--secondary);
      font-style: italic;
    }
    hr { border: none; border-top: 1px solid var(--line); margin: 1em 0; }
    code { font: 0.9em ui-monospace, SFMono-Regular, Menlo, monospace; }
    :not(pre) > code { background: var(--code-background); padding: 0.1em 0.3em; border-radius: 4px; }
    pre { background: var(--code-background); padding: 10px 12px; border-radius: 6px; overflow-x: auto; }
    mark { background: var(--highlight); color: inherit; }
    .tag {
      color: var(--accent);
      background: color-mix(in srgb, var(--accent) 15%, transparent);
      border-radius: 4px;
      padding: 0 0.2em;
    }
    img { max-width: 100%; height: auto; border-radius: 6px; }
    .table { overflow-x: auto; margin: 0.4em 0; }
    table { border-collapse: collapse; border: 1px solid var(--line); }
    th, td { padding: 5px 8px; border-top: 1px solid var(--line); vertical-align: top; text-align: left; }
    th { font-weight: 600; background: color-mix(in srgb, var(--secondary) 12%, transparent); }

    """
}

#endif
