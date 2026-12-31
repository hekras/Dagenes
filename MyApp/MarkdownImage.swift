import SwiftUI
import ImageIO

/// A piece of a Markdown line: either text or an image link like `![alt](file.png)`.
enum MarkdownSegment: Hashable {
    case text(String)
    case image(alt: String, target: String)

    /// Matches `![alt](target)`, `![alt](<target with spaces>)` and `![alt](target "title")`.
    private static let imagePattern = /!\[(?<alt>[^\]]*)\]\((?:<(?<angled>[^>]+)>|(?<plain>[^)\s]+))(?:\s+"[^"]*")?\)/

    /// HTML line breaks, which many imported entries use instead of real newlines.
    private static let lineBreakPattern = /<br\s*\/?>/.ignoresCase()

    /// Splits a line into text and image segments. `<br>` in the text becomes a line break.
    static func segments(in line: String) -> [MarkdownSegment] {
        var segments: [MarkdownSegment] = []
        var rest = line[...]
        func appendText(_ text: Substring) {
            let cleaned = String(text)
                .replacing(lineBreakPattern, with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                segments.append(.text(cleaned))
            }
        }
        while let match = rest.firstMatch(of: imagePattern) {
            appendText(rest[..<match.range.lowerBound])
            let target = match.output.angled ?? match.output.plain ?? ""
            segments.append(.image(alt: String(match.output.alt), target: String(target)))
            rest = rest[match.range.upperBound...]
        }
        appendText(rest)
        return segments
    }

    /// Whether the line needs more than plain inline-text rendering.
    static func needsSegmenting(_ line: String) -> Bool {
        line.contains("![") || line.firstMatch(of: lineBreakPattern) != nil
    }
}

/// Shows an image linked from an entry. Local images are loaded from the diary folder;
/// web images are shown as a link, because the sandboxed app has no network access.
struct MarkdownImageView: View {
    let alt: String
    let target: String
    /// The diary folder that relative image paths are resolved against.
    let baseURL: URL?

    @State private var image: CGImage?
    @State private var didFail = false
    @Environment(\.rendersImagesSynchronously) private var rendersImagesSynchronously

    /// Images are decoded at most this many pixels wide: sharp at the editor's width without wasting memory.
    private static let maxDecodedWidth = 2000.0
    /// And with at most this many pixels in total, so very large photos don't use too much memory.
    private static let maxDecodedPixels = 16_000_000.0

    private var webURL: URL? {
        guard target.hasPrefix("http://") || target.hasPrefix("https://") else { return nil }
        return URL(string: target)
    }

    private var fileURL: URL? {
        guard webURL == nil, let baseURL else { return nil }
        let path = target.removingPercentEncoding ?? target
        return baseURL.appending(path: path)
    }

    var body: some View {
        if let webURL {
            Link(destination: webURL) {
                Label(alt.isEmpty ? webURL.absoluteString : alt, systemImage: "link")
            }
        } else {
            content
                .task(id: fileURL) {
                    guard !rendersImagesSynchronously else { return }
                    await load()
                }
        }
    }

    /// The image loaded straight away, for rendering to a PDF (see `rendersImagesSynchronously`).
    private var synchronousImage: CGImage? {
        guard let fileURL else { return nil }
        return Self.downsampledImage(at: fileURL, maxWidth: Self.maxDecodedWidth, maxPixels: Self.maxDecodedPixels)
    }

    @ViewBuilder
    private var content: some View {
        let image = rendersImagesSynchronously ? synchronousImage : image
        let didFail = rendersImagesSynchronously ? image == nil : didFail
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                // Fill the editor's width (tall images just get tall), but don't enlarge small images
                // beyond their natural size, which would make them blurry.
                .frame(maxWidth: CGFloat(image.width), alignment: .leading)
                .clipShape(.rect(cornerRadius: 6))
                .accessibilityElement()
                .accessibilityLabel(alt.isEmpty ? Text("Image") : Text(alt))
                .accessibilityAddTraits(.isImage)
        } else if didFail {
            Label {
                Text("Image not found: \(target.removingPercentEncoding ?? target)")
            } icon: {
                Image(systemName: "photo.badge.exclamationmark")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 80)
        }
    }

    private func load() async {
        guard let fileURL else {
            didFail = true
            return
        }
        let maxWidth = Self.maxDecodedWidth
        let maxPixels = Self.maxDecodedPixels
        // Decode off the main thread; some images are many megabytes.
        let loaded = await Task.detached(priority: .userInitiated) {
            Self.downsampledImage(at: fileURL, maxWidth: maxWidth, maxPixels: maxPixels)
        }.value
        image = loaded
        didFail = loaded == nil
    }

    /// Decodes the image, scaled down so it's at most `maxWidth` pixels wide and `maxPixels` in total.
    /// The limit is based on the width rather than the longest side, so tall screenshots stay sharp.
    /// Images only in iCloud are downloaded first (this waits for them).
    nonisolated static func downsampledImage(at url: URL, maxWidth: Double, maxPixels: Double) -> CGImage? {
        guard let data = try? CoordinatedFiles.data(at: url, waitingForDownload: true),
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = Double(properties?[kCGImagePropertyPixelWidth] as? Int ?? 0)
        let height = Double(properties?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        var maxPixelSize = 2000
        if width > 0, height > 0 {
            let scale = min(1, maxWidth / width, (maxPixels / (width * height)).squareRoot())
            maxPixelSize = max(1, Int((max(width, height) * scale).rounded()))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
