import Foundation

/// A file or folder in the diary folder's file tree.
nonisolated struct FileNode: Identifiable, Hashable, Sendable {
    enum Kind: Hashable {
        case folder, note, image, pdf
    }

    /// The path relative to the diary folder, e.g. `"Templates/TableSplitter.md"`.
    let path: String
    let name: String
    let kind: Kind
    /// The folder's contents, or `nil` for files (so `List` shows no disclosure arrow for them).
    var children: [FileNode]?

    var id: String { path }

    var systemImage: String {
        switch kind {
        case .folder: "folder"
        case .note: "doc.text"
        case .image: "photo"
        case .pdf: "doc.richtext"
        }
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff", "bmp"]

    /// The kind of file for a file name, or `nil` for files the panel doesn't show.
    static func kind(forFileName name: String) -> Kind? {
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "md" { return .note }
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        return nil
    }

    /// Builds the tree of notes, images and PDFs in `folderURL`, leaving out day entries (`yyyy-MM-dd.md`).
    /// Folders come first, then files, each sorted the way Finder sorts names. Empty folders are left out.
    static func tree(in folderURL: URL) -> [FileNode] {
        scan(folderURL, relativePath: "")
    }

    private static func scan(_ url: URL, relativePath: String) -> [FileNode] {
        // Hidden files aren't skipped here, so files only in iCloud (`.name.png.icloud`) are listed by their real name.
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsPackageDescendants]
        )) ?? []

        var folders: [FileNode] = []
        var files: [FileNode] = []
        // While iCloud downloads or removes a file, both it and its placeholder can be there: list it once.
        var seenNames: Set<String> = []
        for item in contents {
            guard let name = CoordinatedFiles.visibleName(item.lastPathComponent),
                  seenNames.insert(name.lowercased()).inserted
            else { continue }
            let path = relativePath.isEmpty ? name : relativePath + "/" + name
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory {
                let children = scan(item, relativePath: path)
                if !children.isEmpty {
                    folders.append(FileNode(path: path, name: name, kind: .folder, children: children))
                }
            } else if let kind = kind(forFileName: name), !isDayEntry(name) {
                files.append(FileNode(path: path, name: name, kind: kind, children: nil))
            }
        }
        let byName: (FileNode, FileNode) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return folders.sorted(by: byName) + files.sorted(by: byName)
    }

    private static func isDayEntry(_ name: String) -> Bool {
        name.hasSuffix(".md") && DiaryStore.date(forKey: String(name.dropLast(3))) != nil
    }
}
