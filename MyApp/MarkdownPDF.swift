import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// Whether images in Markdown are loaded straight away instead of in the background.
    /// Needed when rendering to a PDF, which doesn't wait for background loading.
    @Entry var rendersImagesSynchronously = false
}

// Exporting (PDF, web page, OpenDocument text) is only in the Mac version.
#if os(macOS)

/// Renders a Markdown file to a PDF with A4 pages, looking like the preview.
@MainActor
enum MarkdownPDF {
    /// An A4 page in points.
    static let pageSize = CGSize(width: 595, height: 842)
    static let margin: CGFloat = 36

    static func render(markdown: String, title: String, imageBaseURL: URL?) -> Data? {
        let contentWidth = pageSize.width - 2 * margin
        let content = VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: MarkdownPreview.bodySize * 1.75, weight: .bold))
                .padding(.horizontal)
            MarkdownPreview(
                markdown: markdown,
                path: nil,
                imageBaseURL: imageBaseURL,
                scrollTarget: .constant(nil),
                onToggleTask: { _ in },
                scrolls: false
            )
        }
        .frame(width: contentWidth, alignment: .leading)
        .environment(\.colorScheme, .light)
        .environment(\.rendersImagesSynchronously, true)

        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: contentWidth, height: nil)

        let data = NSMutableData()
        var didRender = false
        renderer.render { size, draw in
            var mediaBox = CGRect(origin: .zero, size: pageSize)
            guard let consumer = CGDataConsumer(data: data),
                  let pdf = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
            else { return }
            // The content is drawn as one tall view and split into pages: each page shows the next
            // slice of it, clipped to the area inside the margins.
            let printableHeight = pageSize.height - 2 * margin
            let pageCount = max(1, Int((size.height / printableHeight).rounded(.up)))
            for page in 0..<pageCount {
                pdf.beginPDFPage(nil)
                pdf.saveGState()
                pdf.clip(to: CGRect(x: margin, y: margin, width: contentWidth, height: printableHeight))
                // Core Graphics counts from the bottom: move the top of this page's slice to the top margin.
                pdf.translateBy(x: margin, y: pageSize.height - margin - size.height + CGFloat(page) * printableHeight)
                draw(pdf)
                pdf.restoreGState()
                pdf.endPDFPage()
            }
            pdf.closePDF()
            didRender = true
        }
        return didRender ? data as Data : nil
    }
}

/// An exported file or folder (a PDF, a web page or an OpenDocument text) to save with `fileExporter`.
struct ExportedFile: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf, .folder, .openDocumentText]

    var fileWrapper: FileWrapper
    /// What `fileWrapper` holds, for the save dialog.
    var contentType: UTType

    init(fileWrapper: FileWrapper, contentType: UTType) {
        self.fileWrapper = fileWrapper
        self.contentType = contentType
    }

    init(configuration: ReadConfiguration) throws {
        fileWrapper = configuration.file
        contentType = configuration.contentType
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        fileWrapper
    }
}

#endif
