import SwiftUI

/// A GitHub-style Markdown table:
///
///     | Week | Date       | Text        |
///     |------|:----------:|-------------|
///     | 18   | 2026-05-01 | God dag…    |
struct MarkdownTable: Hashable {
    enum ColumnAlignment: Hashable {
        case leading, center, trailing
    }

    let header: [String]
    let alignments: [ColumnAlignment]
    let rows: [[String]]

    var columnCount: Int { alignments.count }

    /// Columns with long text or images. These get a fixed width and wrap; the rest keep their natural width.
    var wrappingColumns: Set<Int> {
        Set((0..<columnCount).filter { column in
            ([header] + rows).contains { row in row[column].count > 40 || row[column].contains("![") }
        })
    }

    /// Many imported tables have an empty header row (`|   |   |`); those are shown without a header.
    var hasHeader: Bool { header.contains { !$0.isEmpty } }

    /// A separator row such as `|---|:---:|---:|`. Must contain a pipe, so a plain `---` rule isn't mistaken for one.
    private static let separatorPattern = /^\s*\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?\s*$/

    /// Parses a table starting at `lines[start]`. Returns the table and the number of lines it spans,
    /// or `nil` if no table starts there.
    static func parse(lines: [String], at start: Int) -> (table: MarkdownTable, lineCount: Int)? {
        guard start + 1 < lines.count,
              lines[start].contains("|"),
              lines[start + 1].contains("|"),
              lines[start + 1].wholeMatch(of: separatorPattern) != nil
        else { return nil }

        let alignments = cells(in: lines[start + 1]).map(alignment(forSeparatorCell:))
        let width = alignments.count
        let header = padded(cells(in: lines[start]), to: width)

        var rows: [[String]] = []
        var end = start + 2
        while end < lines.count,
              lines[end].contains("|"),
              !lines[end].trimmingCharacters(in: .whitespaces).isEmpty {
            rows.append(padded(cells(in: lines[end]), to: width))
            end += 1
        }
        return (MarkdownTable(header: header, alignments: alignments, rows: rows), end - start)
    }

    /// Splits a row into trimmed cells. Leading and trailing pipes are optional, and `\|` is a literal pipe.
    static func cells(in line: String) -> [String] {
        var row = Substring(line.trimmingCharacters(in: .whitespaces))
        if row.hasPrefix("|") { row = row.dropFirst() }
        if row.hasSuffix("|") && !row.hasSuffix("\\|") { row = row.dropLast() }

        var cells: [String] = []
        var current = ""
        var isEscaped = false
        for character in row {
            if isEscaped {
                // Keep the backslash unless it escapes a pipe, so other Markdown escapes still work.
                if character != "|" { current.append("\\") }
                current.append(character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if isEscaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    nonisolated private static func alignment(forSeparatorCell cell: String) -> ColumnAlignment {
        let cell = cell.trimmingCharacters(in: .whitespaces)
        switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
        case (true, true): return .center
        case (false, true): return .trailing
        default: return .leading
        }
    }

    /// Pads short rows with empty cells and drops extra cells, so every row matches the separator's width.
    private static func padded(_ cells: [String], to width: Int) -> [String] {
        Array((cells + Array(repeating: "", count: max(0, width - cells.count))).prefix(width))
    }
}

/// Draws a `MarkdownTable` with a SwiftUI `Grid`. `cell` renders a cell's Markdown content.
struct MarkdownTableView<Cell: View>: View {
    let table: MarkdownTable
    @ViewBuilder let cell: (String) -> Cell

    /// Columns with long text or images wrap at this width instead of making the table extremely wide.
    private let wrappingColumnWidth: CGFloat = 420

    var body: some View {
        let wrappingColumns = table.wrappingColumns
        // Tables wider than the preview scroll sideways.
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                if table.hasHeader {
                    GridRow {
                        ForEach(0..<table.columnCount, id: \.self) { column in
                            cellView(table.header[column], column: column, wraps: wrappingColumns.contains(column))
                                .fontWeight(.semibold)
                                .background(Color.secondary.opacity(0.12))
                        }
                    }
                    .accessibilityAddTraits(.isHeader)
                    Divider()
                }

                ForEach(table.rows.indices, id: \.self) { rowIndex in
                    GridRow {
                        ForEach(0..<table.columnCount, id: \.self) { column in
                            cellView(table.rows[rowIndex][column], column: column, wraps: wrappingColumns.contains(column))
                        }
                    }
                    if rowIndex < table.rows.count - 1 {
                        Divider()
                    }
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.secondary.opacity(0.3))
            }
            .padding(.vertical, 4)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    @ViewBuilder
    private func cellView(_ text: String, column: Int, wraps: Bool) -> some View {
        let alignment = table.alignments[column]
        // A definite width for wrapping columns lets `Grid` measure the wrapped height correctly.
        Group {
            if wraps {
                cell(text)
                    .frame(width: wrappingColumnWidth, alignment: frameAlignment(for: alignment))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                cell(text)
                    .fixedSize()
            }
        }
        .multilineTextAlignment(textAlignment(for: alignment))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        // Fill the column's width, so alignment and the header background span the whole cell.
        .frame(maxWidth: .infinity, alignment: frameAlignment(for: alignment))
    }

    private func frameAlignment(for alignment: MarkdownTable.ColumnAlignment) -> Alignment {
        switch alignment {
        case .leading: .topLeading
        case .center: .top
        case .trailing: .topTrailing
        }
    }

    private func textAlignment(for alignment: MarkdownTable.ColumnAlignment) -> TextAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

#Preview {
    let markdown = """
    |   |   |   |   |
    |---|---|---|---|
    |18|2026-05-01|fr|God dag, med flow på jobbet. Der sker noget, og jeg har lige åbnet en Braustein Brown Ale, nok min yndlings.|
    |18|2026-05-02|lø|Morgenen er **lys** og smuk.|
    |18|2026-05-03|sø|Kort dag|

    | Name | Count | Note |
    |:-----|------:|:----:|
    | Kaffe | 3 | *god* |
    | Te | 12 | ok |
    """
    let lines = markdown.lineRanges.map { String(markdown[$0]) }
    let first = MarkdownTable.parse(lines: lines, at: 0)!.table
    let second = MarkdownTable.parse(lines: lines, at: 6)!.table
    VStack(alignment: .leading, spacing: 20) {
        MarkdownTableView(table: first) { Text(inlineMarkdown: $0) }
        MarkdownTableView(table: second) { Text(inlineMarkdown: $0) }
    }
    .padding()
    .frame(width: 600)
}
