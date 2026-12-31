import Foundation

/// Reads and writes files in the diary folder through file coordination (`NSFileCoordinator`), so iCloud Drive
/// and other apps using the same files (such as Obsidian) never see a half-written file, and changes don't
/// cross each other.
///
/// Files kept only in iCloud come in two forms: a hidden placeholder, `.name.md.icloud` (iPhone and iPad),
/// or a "dataless" file with the real name and no contents yet (Mac). Either way, reading such a file starts
/// downloading it. Text is read without waiting (`notDownloaded` is thrown, so the user sees that it's on
/// its way rather than an empty file they could overwrite); images and PDFs can wait for the download.
nonisolated enum CoordinatedFiles {
    enum FileError: LocalizedError {
        /// The file is in iCloud but not on this device yet. Its download has been started.
        case notDownloaded(name: String)

        var errorDescription: String? {
            switch self {
            case .notDownloaded(let name):
                String(localized: "“\(name)” is being downloaded from iCloud. It opens when it’s here.")
            }
        }
    }

    // MARK: iCloud

    /// The hidden placeholder iCloud uses for a file that isn't downloaded: `folder/.name.md.icloud`.
    static func placeholderURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: "." + url.lastPathComponent + ".icloud")
    }

    /// The real name for a name in a folder listing: `.name.md.icloud` → `name.md`. `nil` for other hidden
    /// files (starting with `.`), which the app ignores.
    static func visibleName(_ name: String) -> String? {
        if name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > ".icloud".count + 1 {
            return String(name.dropFirst().dropLast(".icloud".count))
        }
        return name.hasPrefix(".") ? nil : name
    }

    /// Whether there's a file at `url`, downloaded or not.
    static func exists(_ url: URL) -> Bool {
        let fileManager = FileManager.default
        return fileManager.fileExists(atPath: url.path(percentEncoded: false))
            || fileManager.fileExists(atPath: placeholderURL(for: url).path(percentEncoded: false))
    }

    /// Whether the file's contents are on this device. Files not in iCloud always are.
    static func isDownloaded(_ url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: placeholderURL(for: url).path(percentEncoded: false)),
           !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            return false
        }
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus else { return true }
        return status != .notDownloaded
    }

    /// Whether the file is the latest version iCloud knows of. False while a newer version (changed on another
    /// device) is on its way. Files not in iCloud always are.
    static func isLatest(_ url: URL) -> Bool {
        guard isDownloaded(url) else { return false }
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        guard values?.isUbiquitousItem == true, let status = values?.ubiquitousItemDownloadingStatus else { return true }
        return status == .current
    }

    /// When the file was changed on two devices before they synced, iCloud keeps one version as the file and
    /// the others as "conflict versions". This merges them all into the file (see `TextMerge`), saves it, and
    /// tells iCloud the conflict is resolved. Returns the merged text, or `nil` if there were no conflicts.
    static func resolveConflicts(at url: URL) throws -> (text: String, hasConflicts: Bool)? {
        guard let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !versions.isEmpty else { return nil }
        var text = try string(at: url)
        var hasConflicts = false
        for version in versions {
            guard let data = try? Data(contentsOf: version.url),
                  let other = String(data: data, encoding: .utf8),
                  other != text
            else { continue }
            let merged = TextMerge.merge(text, other)
            text = merged.text
            hasConflicts = hasConflicts || merged.hasConflicts
        }
        try write(text, to: url)
        for version in versions {
            version.isResolved = true
        }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
        return (text, hasConflicts)
    }

    /// When the file was last changed, or `nil` if it isn't on this device (yet).
    static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Asks iCloud to download the file at `url` if it isn't on this device. Does nothing for other files.
    static func startDownloading(_ url: URL) {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    /// Starts downloading every Markdown file in `folderURL` and its subfolders that's only in iCloud or has a
    /// newer version there (changed on another device), and returns how many are still waiting. Images and
    /// PDFs are downloaded when they're shown instead.
    static func downloadMissingTextFiles(in folderURL: URL) -> Int {
        let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsPackageDescendants]
        )
        var missing = 0
        while let url = enumerator?.nextObject() as? URL {
            let name = url.lastPathComponent
            guard let visible = visibleName(name) else {
                // Hidden folders (such as `.obsidian` or `.git`) aren't part of the diary.
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator?.skipDescendants()
                }
                continue
            }
            guard visible.lowercased().hasSuffix(".md") else { continue }
            let realURL = url.deletingLastPathComponent().appending(path: visible)
            if !isLatest(realURL) {
                startDownloading(realURL)
                missing += 1
            }
        }
        return missing
    }

    // MARK: Reading

    /// The file's contents. Without `waitingForDownload`, a file that's only in iCloud throws
    /// `FileError.notDownloaded` (after starting its download); with it, the call waits until it's here.
    static func data(at url: URL, waitingForDownload: Bool = false) throws -> Data {
        if !isDownloaded(url) {
            startDownloading(url)
            if !waitingForDownload {
                throw FileError.notDownloaded(name: url.lastPathComponent)
            }
        }
        return try coordinatedRead(url) { try Data(contentsOf: $0) }
    }

    /// The text of a UTF-8 file. See `data(at:waitingForDownload:)`.
    static func string(at url: URL) throws -> String {
        let data = try data(at: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    /// The text of a UTF-8 file, read directly without file coordination, or `nil` if it isn't on this device
    /// (its download is started) or can't be read. For reading the whole folder to collect tasks and tags:
    /// coordinating thousands of reads takes seconds, and isn't needed just to read, as the app (like other
    /// apps and iCloud) replaces files in one go, so a read never sees a half-written file. Editing and saving
    /// still coordinate.
    static func stringForIndexing(at url: URL) -> String? {
        guard isDownloaded(url) else {
            startDownloading(url)
            return nil
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Writing

    /// Writes `data` to `url`, replacing the file (atomically). With `overwriting: false`, fails if the file
    /// already exists (downloaded or not).
    static func write(_ data: Data, to url: URL, overwriting: Bool = true) throws {
        if !overwriting, exists(url) {
            throw CocoaError(.fileWriteFileExists)
        }
        try coordinatedWrite(url, options: .forReplacing) {
            // Foundation doesn't allow `.atomic` together with `.withoutOverwriting` (it stops the app).
            try data.write(to: $0, options: overwriting ? .atomic : .withoutOverwriting)
        }
    }

    static func write(_ text: String, to url: URL, overwriting: Bool = true) throws {
        try write(Data(text.utf8), to: url, overwriting: overwriting)
    }

    static func remove(_ url: URL) throws {
        try coordinatedWrite(url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
    }

    /// Moves (renames) a file, telling iCloud and other apps where it went.
    static func move(_ sourceURL: URL, to destinationURL: URL) throws {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var result: Result<Void, Error>?
        var coordinationError: NSError?
        coordinator.coordinate(
            writingItemAt: sourceURL, options: .forMoving,
            writingItemAt: destinationURL, options: .forReplacing,
            error: &coordinationError
        ) { source, destination in
            result = Result {
                try FileManager.default.moveItem(at: source, to: destination)
                coordinator.item(at: source, didMoveTo: destination)
            }
        }
        try finish(result, coordinationError)
    }

    static func createDirectory(_ url: URL) throws {
        try coordinatedWrite(url, options: []) {
            try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true)
        }
    }

    // MARK: Coordination

    private static func coordinatedRead<T>(_ url: URL, _ accessor: (URL) throws -> T) throws -> T {
        var result: Result<T, Error>?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try accessor(url) }
        }
        return try finish(result, coordinationError)
    }

    private static func coordinatedWrite(
        _ url: URL,
        options: NSFileCoordinator.WritingOptions,
        _ accessor: (URL) throws -> Void
    ) throws {
        var result: Result<Void, Error>?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: options, error: &coordinationError) { url in
            result = Result { try accessor(url) }
        }
        try finish(result, coordinationError)
    }

    /// The accessor's result, or the coordination's error if it never ran.
    private static func finish<T>(_ result: Result<T, Error>?, _ coordinationError: NSError?) throws -> T {
        if let coordinationError {
            throw coordinationError
        }
        guard let result else {
            throw CocoaError(.fileReadUnknown)
        }
        return try result.get()
    }
}
