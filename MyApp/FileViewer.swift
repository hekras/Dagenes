import SwiftUI
import PDFKit

/// Shows an image or PDF from the diary folder.
struct FileViewer: View {
    let node: FileNode
    let fileURL: URL?
    /// The diary folder, used to load images.
    let baseURL: URL?

    /// The PDF, once loaded (and downloaded from iCloud if needed), and whether that failed.
    @State private var pdfDocument: PDFDocument?
    @State private var pdfFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(node.name)
                .font(.title2.bold())
                .lineLimit(1)
                .truncationMode(.middle)
                .padding()

            Divider()

            switch node.kind {
            case .image:
                ScrollView {
                    MarkdownImageView(alt: node.name, target: node.path, baseURL: baseURL)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .pdf:
                Group {
                    if let pdfDocument {
                        PDFKitView(document: pdfDocument)
                    } else if pdfFailed {
                        ContentUnavailableView("Could Not Open PDF", systemImage: "exclamationmark.triangle")
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .task(id: fileURL) { await loadPDF() }
            case .note, .folder:
                EmptyView()
            }
        }
    }

    /// Reads the PDF off the main thread: a PDF only in iCloud is downloaded first, which can take a while.
    private func loadPDF() async {
        pdfDocument = nil
        pdfFailed = false
        guard let fileURL else {
            pdfFailed = true
            return
        }
        let data = await Task.detached(priority: .userInitiated) {
            try? CoordinatedFiles.data(at: fileURL, waitingForDownload: true)
        }.value
        guard !Task.isCancelled else { return }
        pdfDocument = data.flatMap(PDFDocument.init(data:))
        pdfFailed = pdfDocument == nil
    }
}

#if os(macOS)
/// A PDF viewer backed by PDFKit.
private struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
        }
    }
}
#else
/// A PDF viewer backed by PDFKit.
private struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
        }
    }
}
#endif
