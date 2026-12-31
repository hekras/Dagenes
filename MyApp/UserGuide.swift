import Foundation

/// The user guide (`Assets/README.md` and its pictures), which comes with the app and is put into the diary
/// folder when one is chosen, so it can be read in the app like any other note.
enum UserGuide {
    /// The guide's name in the diary folder.
    static let fileName = "README.md"
    /// The folder, next to the guide, that its pictures go into. The guide links to them as `images/…`.
    static let imagesFolderName = "images"

    /// Copies the guide and its pictures into `folderURL`. Does nothing if the folder already has a
    /// `README.md` (the guide from before, or the user's own), so nothing the user wrote is replaced.
    static func install(in folderURL: URL) {
        let guideURL = folderURL.appending(path: fileName)
        guard !CoordinatedFiles.exists(guideURL),
              let bundledURL = Bundle.main.url(forResource: "README", withExtension: "md"),
              let text = try? String(contentsOf: bundledURL, encoding: .utf8)
        else { return }

        // The pictures are in the app's resources by name (Xcode copies them there without their folder).
        let imageNames = Set(text.matches(of: /\(images\/([^)\s]+)\)/).map { String($0.1) })
        let imagesURL = folderURL.appending(path: imagesFolderName)
        if !imageNames.isEmpty {
            try? CoordinatedFiles.createDirectory(imagesURL)
        }
        for name in imageNames {
            let destination = imagesURL.appending(path: name)
            guard !CoordinatedFiles.exists(destination),
                  let source = Bundle.main.url(forResource: name, withExtension: nil),
                  let data = try? Data(contentsOf: source)
            else { continue }
            try? CoordinatedFiles.write(data, to: destination, overwriting: false)
        }

        try? CoordinatedFiles.write(text, to: guideURL, overwriting: false)
    }
}
