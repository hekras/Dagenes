import Foundation
import CoreSpotlight
import UniformTypeIdentifiers

/// Makes the diary's day pages and notes findable in Spotlight (the system search on iPhone, iPad and Mac).
///
/// Each Markdown file is one item, identified by its path in the diary folder, so choosing it in Spotlight
/// opens it in the app (see `ContentView`). Only files changed since the last time are indexed again; what's
/// been indexed is remembered in a small file in the app's own folder. When the diary is locked with Face ID
/// (`AppLock`), only the titles are indexed, not the text.
nonisolated enum SpotlightIndexer {
    private static let domain = "diary"

    private struct State: Codable {
        var folder: String
        var includesText: Bool
        var modified: [String: Date]
    }

    private static var stateURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "Spotlight.json")
    }

    /// Brings the index up to date with the Markdown files in `folderURL` (`paths` relative to it).
    static func update(folderURL: URL, paths: [String], includesText: Bool) async {
        let index = CSSearchableIndex.default()
        var state = stateURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        let folder = folderURL.standardizedFileURL.path(percentEncoded: false)
        // Another diary folder, or the lock turned on or off: start over.
        if state?.folder != folder || state?.includesText != includesText {
            try? await index.deleteSearchableItems(withDomainIdentifiers: [domain])
            state = nil
        }
        var modified = state?.modified ?? [:]

        let current = Set(paths)
        let removed = modified.keys.filter { !current.contains($0) }
        if !removed.isEmpty {
            try? await index.deleteSearchableItems(withIdentifiers: removed)
            removed.forEach { modified[$0] = nil }
        }

        var items: [CSSearchableItem] = []
        var batchDates: [String: Date] = [:]
        for path in paths {
            if Task.isCancelled { break }
            let url = folderURL.appending(path: path)
            guard let date = CoordinatedFiles.modificationDate(url), modified[path] != date,
                  // Files still only in iCloud are indexed once they've been downloaded.
                  let text = CoordinatedFiles.stringForIndexing(at: url)
            else { continue }
            items.append(item(path: path, text: text, modified: date, includesText: includesText))
            batchDates[path] = date
            if items.count >= 100 {
                if (try? await index.indexSearchableItems(items)) != nil {
                    modified.merge(batchDates) { $1 }
                }
                items = []
                batchDates = [:]
            }
        }
        if !items.isEmpty, (try? await index.indexSearchableItems(items)) != nil {
            modified.merge(batchDates) { $1 }
        }

        let newState = State(folder: folder, includesText: includesText, modified: modified)
        if let url = stateURL, let data = try? JSONEncoder().encode(newState) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func item(path: String, text: String, modified: Date, includesText: Bool) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: UTType(filenameExtension: "md") ?? .plainText)
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        if let date = DiaryStore.entryDate(forPath: path) {
            // "23. december 2026", so it's found by the date as it's said, and by the file name.
            attributes.title = date.formatted(date: .long, time: .omitted)
            attributes.alternateNames = [name]
            attributes.contentCreationDate = date
        } else {
            attributes.title = name
        }
        attributes.displayName = attributes.title
        attributes.contentModificationDate = modified
        attributes.userCreated = true
        if includesText {
            attributes.textContent = text
            attributes.contentDescription = summary(of: text)
        }
        return CSSearchableItem(uniqueIdentifier: path, domainIdentifier: domain, attributeSet: attributes)
    }

    /// The first lines of text, without Markdown headings' `#`s and checkboxes, for Spotlight's preview.
    private static func summary(of text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.replacing(/^#+\s*/, with: "").replacing(/^[-*]\s+\[[ xX]\]\s*/, with: "") }
            .filter { !$0.isEmpty }
        return String(lines.prefix(4).joined(separator: " · ").prefix(300))
    }
}
