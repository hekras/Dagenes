import SwiftUI
import ImageIO
import UniformTypeIdentifiers

// Exporting is only in the Mac version.
#if os(macOS)

extension UTType {
    /// OpenDocument Text, the format of LibreOffice Writer.
    static let openDocumentText = UTType("org.oasis-open.opendocument.text")
        ?? UTType(filenameExtension: "odt", conformingTo: .data)
        ?? .data
}

/// Turns a Markdown file into an OpenDocument Text file (`.odt`) that opens in LibreOffice Writer.
/// Uses the same parsing as the preview. Headings use Writer's own heading styles (so they show up in the
/// Navigator), and local images are embedded in the file.
@MainActor
enum MarkdownODT {
    /// The finished `.odt` file. `imageBaseURL` is the diary folder that image paths are relative to.
    static func document(markdown: String, title: String, imageBaseURL: URL?) -> Data {
        var builder = Builder(imageBaseURL: imageBaseURL)
        builder.paragraph(style: "Title", content: odfText(title))
        builder.add(markdown: markdown)
        builder.closeLists(above: -1)

        var zip = ZipWriter()
        // The mimetype must come first and be stored uncompressed, so other apps can recognise the file.
        zip.add("mimetype", Data("application/vnd.oasis.opendocument.text".utf8))
        zip.add("content.xml", Data(contentXML(body: builder.output.joined(separator: "\n")).utf8))
        zip.add("styles.xml", Data(stylesXML.utf8))
        zip.add("meta.xml", Data(metaXML(title: title).utf8))
        for picture in builder.pictures {
            zip.add(picture.name, picture.data)
        }
        zip.add("META-INF/manifest.xml", Data(manifestXML(pictures: builder.pictures).utf8))
        return zip.finish()
    }

    // MARK: - Building the text

    /// An image embedded in the file, in its `Pictures` folder.
    private struct Picture {
        let name: String
        let data: Data
        let mediaType: String
    }

    /// The kinds of list a list item can be in. Each has its own list style.
    private enum ListKind: String {
        case bullets = "Bullets", numbers = "Numbering", tasks = "Tasks"
    }

    private struct Builder {
        let imageBaseURL: URL?
        /// The text's elements, in order.
        var output: [String] = []
        var pictures: [Picture] = []
        /// The picture already embedded for each image path, so an image used twice is stored once.
        private var pictureNames: [String: String] = [:]
        /// The lists currently open, innermost last. Their last item is left open, so nested lists go inside it.
        private var openLists: [(kind: ListKind, level: Int)] = []
        /// How many images have been placed, for their frame names.
        private var frameCount = 0
        /// The widest an image may be, in centimetres: the text area (17 cm on A4 with 2 cm margins),
        /// or a table column while a table is being written.
        private var maxImageWidth = 17.0
        /// The tallest an image may be, in centimetres. The text area is 25.7 cm high; an image taller than
        /// a page can't be placed and leaves empty pages, so images stay well below that.
        private let maxImageHeight = 20.0

        init(imageBaseURL: URL?) {
            self.imageBaseURL = imageBaseURL
        }

        mutating func paragraph(style: String, content: String) {
            output.append("<text:p text:style-name=\"\(style)\">\(content)</text:p>")
        }

        mutating func closeLists(above level: Int) {
            while let last = openLists.last, last.level > level {
                output.append("</text:list-item></text:list>")
                openLists.removeLast()
            }
        }

        /// Starts a list item at `level` (from the indentation), opening or closing lists around it as needed.
        mutating func startItem(_ kind: ListKind, level: Int) {
            closeLists(above: level)
            if let last = openLists.last, last.level == level, last.kind != kind {
                closeLists(above: level - 1)
            }
            if let last = openLists.last, last.level == level {
                output.append("</text:list-item><text:list-item>")
            } else {
                output.append("<text:list text:style-name=\"\(kind.rawValue)\"><text:list-item>")
                openLists.append((kind, level))
            }
        }

        mutating func add(markdown: String) {
            for block in MarkdownPreview.blocks(in: markdown) {
                switch block {
                case .line(let line, _):
                    addLine(line)
                case .table(let table):
                    closeLists(above: -1)
                    addTable(table)
                case .code(let code):
                    closeLists(above: -1)
                    for line in code.lines {
                        paragraph(style: "Preformatted_20_Text", content: MarkdownODT.odfText(line, keepingLeadingSpaces: true))
                    }
                case .underlinedHeading(let text, let level):
                    closeLists(above: -1)
                    heading(text, level: level)
                }
            }
        }

        private mutating func addLine(_ line: String) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            // Leading spaces (a tab counts as four) nest list items, four to a level, as in the preview.
            let spaces = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let level = (spaces + 3) / 4
            if let task = trimmed.wholeMatch(of: DiaryTask.taskPattern) {
                let status = DiaryTask.Status(mark: task.output.mark.first ?? " ")
                startItem(.tasks, level: level)
                var label = MarkdownODT.inline(String(DiaryTask.formattingReminders(in: task.output.label ?? "")))
                if status == .cancelled {
                    label = "<text:span text:style-name=\"Strikethrough\">\(label)</text:span>"
                }
                paragraph(style: "List_20_Contents", content: MarkdownODT.checkbox(for: status) + " " + label)
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                startItem(.bullets, level: level)
                paragraph(style: "List_20_Contents", content: segmented(String(trimmed.dropFirst(2))))
            } else if let item = trimmed.wholeMatch(of: MarkdownPreview.numberedItemPattern) {
                startItem(.numbers, level: level)
                paragraph(style: "List_20_Contents", content: segmented(String(item.output.text)))
            } else {
                closeLists(above: -1)
                if trimmed.isEmpty {
                    return
                } else if trimmed.wholeMatch(of: MarkdownPreview.dividerPattern) != nil {
                    paragraph(style: "Horizontal_20_Line", content: "")
                } else if let heading = trimmed.wholeMatch(of: MarkdownAnchor.headingPattern) {
                    self.heading(String(heading.output.text), level: heading.output.marks.count)
                } else if trimmed.hasPrefix("> ") {
                    paragraph(style: "Quotations", content: segmented(String(trimmed.dropFirst(2))))
                } else {
                    paragraph(style: "Text_20_body", content: segmented(trimmed))
                }
            }
        }

        private mutating func heading(_ text: String, level: Int) {
            output.append("<text:h text:style-name=\"Heading_20_\(level)\" text:outline-level=\"\(level)\">\(MarkdownODT.inline(text))</text:h>")
        }

        private mutating func addTable(_ table: MarkdownTable) {
            output.append("<table:table table:style-name=\"Table\">")
            output.append("<table:table-column table:number-columns-repeated=\"\(table.columnCount)\"/>")
            // The table is as wide as the text and its columns equally wide; images must fit inside their cell.
            maxImageWidth = 17.0 / Double(max(table.columnCount, 1)) - 0.3
            defer { maxImageWidth = 17.0 }
            func row(_ cells: [String], isHeader: Bool) -> String {
                let cellsXML = cells.indices.map { column in
                    let alignment = switch table.alignments[column] {
                    case .leading: ""
                    case .center: "_Center"
                    case .trailing: "_Right"
                    }
                    let style = (isHeader ? "Table_20_Heading" : "Table_20_Contents") + alignment
                    return "<table:table-cell table:style-name=\"Cell\" office:value-type=\"string\">"
                        + "<text:p text:style-name=\"\(style)\">\(segmented(cells[column]))</text:p></table:table-cell>"
                }
                return "<table:table-row>" + cellsXML.joined() + "</table:table-row>"
            }
            if table.hasHeader {
                output.append("<table:table-header-rows>" + row(table.header, isHeader: true) + "</table:table-header-rows>")
            }
            for cells in table.rows {
                output.append(row(cells, isHeader: false))
            }
            output.append("</table:table>")
        }

        /// Text that may contain images and `<br>` line breaks (see `MarkdownSegment`).
        private mutating func segmented(_ text: String) -> String {
            guard MarkdownSegment.needsSegmenting(text) else { return MarkdownODT.inline(text) }
            var parts: [String] = []
            for segment in MarkdownSegment.segments(in: text) {
                switch segment {
                case .text(let text):
                    parts.append(MarkdownODT.inline(text))
                case .image(let alt, let target):
                    parts.append(image(alt: alt, target: target))
                }
            }
            return parts.joined(separator: "<text:line-break/>")
        }

        /// An image embedded in the file, at most as wide as the page. Images on the internet (which the
        /// sandboxed app can't download) and missing images become their description as a link or text.
        private mutating func image(alt: String, target: String) -> String {
            if target.hasPrefix("http://") || target.hasPrefix("https://") {
                let label = MarkdownODT.odfText(alt.isEmpty ? target : alt)
                return "<text:a xlink:type=\"simple\" xlink:href=\"\(MarkdownODT.escaped(target))\">\(label)</text:a>"
            }
            let path = (target.removingPercentEncoding ?? target).trimmingPrefix("/")
            guard !path.split(separator: "/").contains(".."),
                  let imageBaseURL,
                  let data = try? CoordinatedFiles.data(at: imageBaseURL.appending(path: String(path)), waitingForDownload: true),
                  let size = MarkdownODT.pixelSize(of: data)
            else {
                return MarkdownODT.odfText("[\(alt.isEmpty ? String(path) : alt)]")
            }
            let name: String
            if let existing = pictureNames[String(path)] {
                name = existing
            } else {
                let fileExtension = (String(path) as NSString).pathExtension.lowercased()
                name = "Pictures/\(pictures.count + 1).\(fileExtension.isEmpty ? "png" : fileExtension)"
                let mediaType = UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "image/png"
                pictures.append(Picture(name: name, data: data, mediaType: mediaType))
                pictureNames[String(path)] = name
            }
            frameCount += 1
            // 96 pixels to the inch, scaled down to fit the text area, table column or list item
            // (each list level is indented 0.65 cm, plus a little room so the image stays on the marker's line)
            // and the height limit.
            let availableWidth = maxImageWidth - (openLists.isEmpty ? 0 : 0.65 * Double(openLists.count) + 0.3)
            let naturalWidth = size.width / 96 * 2.54
            let naturalHeight = size.height / 96 * 2.54
            let scale = min(1, availableWidth / naturalWidth, maxImageHeight / naturalHeight)
            let width = naturalWidth * scale
            let height = naturalHeight * scale
            return "<draw:frame draw:style-name=\"Image\" draw:name=\"Image\(frameCount)\" text:anchor-type=\"as-char\" "
                + "svg:width=\"\(MarkdownODT.centimetres(width))\" svg:height=\"\(MarkdownODT.centimetres(height))\">"
                + "<draw:image xlink:href=\"\(name)\" xlink:type=\"simple\" xlink:show=\"embed\" xlink:actuate=\"onLoad\"/>"
                + "<svg:title>\(MarkdownODT.escaped(alt))</svg:title></draw:frame>"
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

    private static func pixelSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        // Photos turned on their side (EXIF orientations 5–8) are shown with width and height swapped.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    private static func centimetres(_ value: Double) -> String {
        String(format: "%.3fcm", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: - Inline text

    /// Inline Markdown (bold, italic, code, links, highlights, underlines, tags), parsed as the preview does.
    /// Each format is a span with one of the character styles in `stylesXML`; spans can be nested.
    static func inline(_ source: String) -> String {
        let attributed = Text.inlineMarkdownString(source)
        var xml = ""
        for run in attributed.runs {
            var text = odfText(String(attributed[run.range].characters))
            func span(_ style: String) {
                text = "<text:span text:style-name=\"\(style)\">\(text)</text:span>"
            }
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) { span("Source_20_Text") }
            if intent.contains(.stronglyEmphasized) { span("Strong_20_Emphasis") }
            if intent.contains(.emphasized) { span("Emphasis") }
            if intent.contains(.strikethrough) { span("Strikethrough") }
            if run.underlineStyle != nil { span("Underline") }
            if let link = run.link {
                if DiaryTagLink.tag(from: link) != nil {
                    span("Tag")
                } else {
                    text = "<text:a xlink:type=\"simple\" xlink:href=\"\(escaped(link.absoluteString))\" "
                        + "text:style-name=\"Internet_20_link\">\(text)</text:a>"
                }
            } else if run.backgroundColor != nil {
                span("Highlight")
            }
            xml += text
        }
        return xml
    }

    /// Text for a paragraph: XML-escaped, with line breaks, tabs and repeated spaces written the ODF way
    /// (otherwise they'd be collapsed into one space). With `keepingLeadingSpaces` (code), spaces at the
    /// start are written so they're kept at the start of the paragraph too.
    static func odfText(_ text: String, keepingLeadingSpaces: Bool = false) -> String {
        var xml = ""
        var spaces = 0
        var isStart = true
        func flushSpaces() {
            guard spaces > 0 else { return }
            if isStart && keepingLeadingSpaces {
                xml += "<text:s text:c=\"\(spaces)\"/>"
            } else {
                // One ordinary space (needed between a formatted part and the text after it), then the rest.
                xml += " " + (spaces > 1 ? "<text:s text:c=\"\(spaces - 1)\"/>" : "")
            }
            spaces = 0
        }
        for character in text {
            switch character {
            case " ":
                spaces += 1
                continue
            case "\t":
                flushSpaces()
                xml += "<text:tab/>"
            case "\n", "\r\n":
                flushSpaces()
                xml += "<text:line-break/>"
            default:
                flushSpaces()
                xml += escaped(String(character))
            }
            isStart = false
        }
        flushSpaces()
        return xml
    }

    static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;")
            .replacing("<", with: "&lt;")
            .replacing(">", with: "&gt;")
            .replacing("\"", with: "&quot;")
    }

    // MARK: - The files in the package

    private static let namespaces = """
    xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
    xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
    xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" \
    xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
    xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" \
    xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" \
    xmlns:xlink="http://www.w3.org/1999/xlink" \
    xmlns:dc="http://purl.org/dc/elements/1.1/" \
    xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" \
    xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" \
    office:version="1.3"
    """

    private static func contentXML(body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content \(namespaces)>
        <office:automatic-styles>
        <style:style style:name="Table" style:family="table">
        <style:table-properties style:width="17cm" table:align="left" fo:margin-top="0.1cm" fo:margin-bottom="0.3cm"/>
        </style:style>
        <style:style style:name="Cell" style:family="table-cell">
        <style:table-cell-properties fo:padding="0.1cm" fo:border="0.5pt solid #c0c0c0"/>
        </style:style>
        <style:style style:name="Image" style:family="graphic">
        <style:graphic-properties style:vertical-pos="top" style:vertical-rel="baseline"/>
        </style:style>
        </office:automatic-styles>
        <office:body>
        <office:text>
        \(body)
        </office:text>
        </office:body>
        </office:document-content>
        """
    }

    private static func metaXML(title: String) -> String {
        let date = Date.now.formatted(.iso8601)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-meta \(namespaces)>
        <office:meta>
        <meta:generator>Dagenes</meta:generator>
        <dc:title>\(escaped(title))</dc:title>
        <meta:creation-date>\(date)</meta:creation-date>
        </office:meta>
        </office:document-meta>
        """
    }

    private static func manifestXML(pictures: [Picture]) -> String {
        let pictureEntries = pictures.map {
            "<manifest:file-entry manifest:full-path=\"\($0.name)\" manifest:media-type=\"\($0.mediaType)\"/>"
        }.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">
        <manifest:file-entry manifest:full-path="/" manifest:version="1.3" manifest:media-type="application/vnd.oasis.opendocument.text"/>
        <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>
        <manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>
        <manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>
        \(pictureEntries)
        </manifest:manifest>
        """
    }

    /// The list styles: bullets (• ◦ ▪ by level), numbers, and tasks (no marker; the checkbox is in the text).
    private static var listStyles: String {
        func levels(_ level: (Int) -> String) -> String {
            (1...10).map(level).joined(separator: "\n")
        }
        func position(_ level: Int) -> String {
            let indent = String(format: "%.2fcm", locale: Locale(identifier: "en_US_POSIX"), 0.65 * Double(level))
            return """
            <style:list-level-properties text:list-level-position-and-space-mode="label-alignment">\
            <style:list-level-label-alignment text:label-followed-by="listtab" text:list-tab-stop-position="\(indent)" \
            fo:text-indent="-0.5cm" fo:margin-left="\(indent)"/></style:list-level-properties>
            """
        }
        let bullets = levels { level in
            let bullet = ["•", "◦", "▪"][(level - 1) % 3]
            return "<text:list-level-style-bullet text:level=\"\(level)\" text:bullet-char=\"\(bullet)\">\(position(level))</text:list-level-style-bullet>"
        }
        let numbers = levels { level in
            "<text:list-level-style-number text:level=\"\(level)\" style:num-format=\"1\" style:num-suffix=\".\">\(position(level))</text:list-level-style-number>"
        }
        let tasks = levels { level in
            "<text:list-level-style-number text:level=\"\(level)\" style:num-format=\"\">\(position(level))</text:list-level-style-number>"
        }
        return """
        <text:list-style style:name="Bullets">
        \(bullets)
        </text:list-style>
        <text:list-style style:name="Numbering" style:display-name="Numbering 123">
        \(numbers)
        </text:list-style>
        <text:list-style style:name="Tasks">
        \(tasks)
        </text:list-style>
        """
    }

    /// Writer's standard paragraph and character styles (with their usual names, so they're easy to change
    /// in LibreOffice), sized like the preview, on A4 pages.
    private static var stylesXML: String {
        let headingSizes = ["19pt", "16pt", "14pt", "12pt", "11pt", "10pt"]
        let headings = headingSizes.indices.map { index in
            """
            <style:style style:name="Heading_20_\(index + 1)" style:display-name="Heading \(index + 1)" style:family="paragraph" \
            style:parent-style-name="Heading" style:next-style-name="Text_20_body" style:default-outline-level="\(index + 1)" style:class="text">\
            <style:text-properties fo:font-size="\(headingSizes[index])" fo:font-weight="bold"/></style:style>
            """
        }.joined(separator: "\n")
        // Table cell paragraphs, plain and bold (header), each aligned left, centred and right.
        func tableParagraph(name: String, displayName: String, textProperties: String, alignment: Int) -> String {
            let suffixes: [(name: String, displayName: String, align: String)] = [("", "", "start"), ("_Center", " Center", "center"), ("_Right", " Right", "end")]
            let suffix = suffixes[alignment]
            let styleName = name + suffix.name
            let styleDisplayName = displayName + suffix.displayName
            return "<style:style style:name=\"\(styleName)\" style:display-name=\"\(styleDisplayName)\" style:family=\"paragraph\" "
                + "style:parent-style-name=\"Standard\" style:class=\"extra\">"
                + "<style:paragraph-properties fo:text-align=\"\(suffix.align)\"/>\(textProperties)</style:style>"
        }
        var tableParagraphStyles: [String] = []
        for alignment in 0..<3 {
            tableParagraphStyles.append(tableParagraph(name: "Table_20_Contents", displayName: "Table Contents", textProperties: "", alignment: alignment))
            tableParagraphStyles.append(tableParagraph(name: "Table_20_Heading", displayName: "Table Heading",
                                                       textProperties: "<style:text-properties fo:font-weight=\"bold\"/>", alignment: alignment))
        }
        let tableParagraphs = tableParagraphStyles.joined(separator: "\n")
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-styles \(namespaces)>
        <office:font-face-decls>
        <style:font-face style:name="Liberation Sans" svg:font-family="'Liberation Sans'" style:font-family-generic="swiss" style:font-pitch="variable"/>
        <style:font-face style:name="Liberation Mono" svg:font-family="'Liberation Mono'" style:font-family-generic="modern" style:font-pitch="fixed"/>
        </office:font-face-decls>
        <office:styles>
        <style:default-style style:family="paragraph">
        <style:paragraph-properties fo:margin-top="0cm" fo:margin-bottom="0cm"/>
        <style:text-properties style:font-name="Liberation Sans" fo:font-size="11pt"/>
        </style:default-style>
        <style:style style:name="Standard" style:family="paragraph" style:class="text"/>
        <style:style style:name="Text_20_body" style:display-name="Text Body" style:family="paragraph" style:parent-style-name="Standard" style:class="text">
        <style:paragraph-properties fo:margin-bottom="0.2cm" fo:line-height="125%"/>
        </style:style>
        <style:style style:name="List_20_Contents" style:display-name="List Contents" style:family="paragraph" style:parent-style-name="Standard" style:class="list">
        <style:paragraph-properties fo:margin-bottom="0.1cm" fo:line-height="125%"/>
        </style:style>
        <style:style style:name="Heading" style:family="paragraph" style:parent-style-name="Standard" style:next-style-name="Text_20_body" style:class="text">
        <style:paragraph-properties fo:margin-top="0.4cm" fo:margin-bottom="0.2cm" fo:keep-with-next="always"/>
        </style:style>
        \(headings)
        <style:style style:name="Title" style:family="paragraph" style:parent-style-name="Heading" style:next-style-name="Text_20_body" style:class="chapter">
        <style:paragraph-properties fo:margin-top="0cm" fo:margin-bottom="0.4cm"/>
        <style:text-properties fo:font-size="22pt" fo:font-weight="bold"/>
        </style:style>
        <style:style style:name="Quotations" style:family="paragraph" style:parent-style-name="Standard" style:class="html">
        <style:paragraph-properties fo:margin-left="0.2cm" fo:margin-bottom="0.2cm" fo:padding-left="0.25cm" fo:border-left="1.5pt solid #c0c0c0" fo:border-right="none" fo:border-top="none" fo:border-bottom="none"/>
        <style:text-properties fo:font-style="italic" fo:color="#666666"/>
        </style:style>
        <style:style style:name="Preformatted_20_Text" style:display-name="Preformatted Text" style:family="paragraph" style:parent-style-name="Standard" style:class="html">
        <style:paragraph-properties fo:background-color="#f2f2f2" fo:padding-left="0.2cm" fo:padding-right="0.2cm"/>
        <style:text-properties style:font-name="Liberation Mono" fo:font-size="9.5pt"/>
        </style:style>
        <style:style style:name="Horizontal_20_Line" style:display-name="Horizontal Line" style:family="paragraph" style:parent-style-name="Standard" style:class="html">
        <style:paragraph-properties fo:margin-top="0.1cm" fo:margin-bottom="0.3cm" fo:padding-bottom="0.1cm" fo:border-bottom="0.75pt solid #c0c0c0" fo:border-top="none" fo:border-left="none" fo:border-right="none"/>
        <style:text-properties fo:font-size="4pt"/>
        </style:style>
        \(tableParagraphs)
        <style:style style:name="Strong_20_Emphasis" style:display-name="Strong Emphasis" style:family="text">
        <style:text-properties fo:font-weight="bold"/>
        </style:style>
        <style:style style:name="Emphasis" style:family="text">
        <style:text-properties fo:font-style="italic"/>
        </style:style>
        <style:style style:name="Source_20_Text" style:display-name="Source Text" style:family="text">
        <style:text-properties style:font-name="Liberation Mono" fo:font-size="95%" fo:background-color="#f2f2f2"/>
        </style:style>
        <style:style style:name="Strikethrough" style:family="text">
        <style:text-properties style:text-line-through-style="solid" style:text-line-through-type="single"/>
        </style:style>
        <style:style style:name="Underline" style:family="text">
        <style:text-properties style:text-underline-style="solid" style:text-underline-width="auto" style:text-underline-color="font-color"/>
        </style:style>
        <style:style style:name="Highlight" style:family="text">
        <style:text-properties fo:background-color="#ffe680"/>
        </style:style>
        <style:style style:name="Tag" style:family="text">
        <style:text-properties fo:color="#0a64d2" fo:background-color="#e2edfb"/>
        </style:style>
        <style:style style:name="Internet_20_link" style:display-name="Internet Link" style:family="text">
        <style:text-properties fo:color="#0a64d2" style:text-underline-style="solid" style:text-underline-width="auto" style:text-underline-color="font-color"/>
        </style:style>
        \(listStyles)
        </office:styles>
        <office:automatic-styles>
        <style:page-layout style:name="A4">
        <style:page-layout-properties fo:page-width="21cm" fo:page-height="29.7cm" style:print-orientation="portrait" fo:margin-top="2cm" fo:margin-bottom="2cm" fo:margin-left="2cm" fo:margin-right="2cm"/>
        </style:page-layout>
        </office:automatic-styles>
        <office:master-styles>
        <style:master-page style:name="Standard" style:page-layout-name="A4"/>
        </office:master-styles>
        </office:document-styles>
        """
    }
}

// MARK: - Zip

/// Writes a zip archive with uncompressed ("stored") entries, which is all an `.odt` file needs.
struct ZipWriter {
    private var archive = Data()
    private var centralDirectory = Data()
    private var entryCount = 0

    mutating func add(_ name: String, _ data: Data) {
        let nameData = Data(name.utf8)
        let crc = Self.crc32(data)
        let offset = UInt32(archive.count)
        // Local file header.
        archive.append(le32(0x04034b50))
        archive.append(le16(20))          // version needed to extract
        archive.append(le16(0x0800))      // flags: the name is UTF-8
        archive.append(le16(0))           // method: stored
        archive.append(le16(0))           // modification time
        archive.append(le16(0x21))        // modification date: 1 January 1980
        archive.append(le32(crc))
        archive.append(le32(UInt32(data.count)))
        archive.append(le32(UInt32(data.count)))
        archive.append(le16(UInt16(nameData.count)))
        archive.append(le16(0))           // extra field length
        archive.append(nameData)
        archive.append(data)
        // The entry in the central directory at the end.
        centralDirectory.append(le32(0x02014b50))
        centralDirectory.append(le16(20))  // version made by
        centralDirectory.append(le16(20))  // version needed to extract
        centralDirectory.append(le16(0x0800))
        centralDirectory.append(le16(0))
        centralDirectory.append(le16(0))
        centralDirectory.append(le16(0x21))
        centralDirectory.append(le32(crc))
        centralDirectory.append(le32(UInt32(data.count)))
        centralDirectory.append(le32(UInt32(data.count)))
        centralDirectory.append(le16(UInt16(nameData.count)))
        centralDirectory.append(le16(0))   // extra field length
        centralDirectory.append(le16(0))   // comment length
        centralDirectory.append(le16(0))   // disk number
        centralDirectory.append(le16(0))   // internal attributes
        centralDirectory.append(le32(0))   // external attributes
        centralDirectory.append(le32(offset))
        centralDirectory.append(nameData)
        entryCount += 1
    }

    /// The finished archive.
    func finish() -> Data {
        var result = archive
        result.append(centralDirectory)
        result.append(le32(0x06054b50))
        result.append(le16(0))
        result.append(le16(0))
        result.append(le16(UInt16(entryCount)))
        result.append(le16(UInt16(entryCount)))
        result.append(le32(UInt32(centralDirectory.count)))
        result.append(le32(UInt32(archive.count)))
        result.append(le16(0))
        return result
    }

    private func le16(_ value: UInt16) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private func le32(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var crc = UInt32(index)
        for _ in 0..<8 {
            crc = crc & 1 == 1 ? 0xEDB88320 ^ (crc >> 1) : crc >> 1
        }
        return crc
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

#endif
