import SwiftUI

/// A folder tree of the notes, images and PDFs in the diary folder.
/// - Notes can be renamed by clicking the selected note again (like in Finder) or with Rename in the context menu.
/// - New notes can be added with the ＋ button (in the selected file's folder) or New Note in a folder's context menu.
/// - Files can be pinned to a Favorites list at the top with Add to Favorites in their context menu.
struct FilesPanel: View {
    let nodes: [FileNode]
    /// The path of the selected file, relative to the diary folder.
    @Binding var selectedPath: String?
    let onRefresh: () -> Void
    let onCollapse: () -> Void
    /// Renames the note at a path to a new name and returns its new path, or `nil` if that failed.
    let onRename: (_ path: String, _ newName: String) -> String?
    /// Creates a new note in a folder (`""` for the diary folder) and returns its path, or `nil` if that failed.
    let onCreateNote: (_ folder: String) -> String?
    /// Pinned files, in the order shown, as paths relative to the diary folder.
    let favorites: [String]
    /// Pins or unpins a file.
    let onToggleFavorite: (_ path: String) -> Void

    /// Paths of the expanded folders.
    @State private var expandedFolders: Set<String> = []
    /// The note whose name is being edited, if any.
    @State private var renamingPath: String?
    @State private var renameText = ""
    @FocusState private var isRenameFieldFocused: Bool
    /// When the selection last changed. A click on the selected note only starts renaming if the note was
    /// already selected before the click, not when the click itself selected it.
    @State private var selectionChangedAt = Date.distantPast

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Files")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    createNote(inFolder: folderOfSelection)
                } label: {
                    Label("New Note", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(folderOfSelection.isEmpty
                      ? Text("New note in the diary folder")
                      : Text("New note in “\(folderOfSelection)”"))

                Button {
                    onRefresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Reload the file list")

                Button {
                    onCollapse()
                } label: {
                    Label("Hide Files", systemImage: "sidebar.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Hide the files panel")
            }
            .padding(.horizontal)
            .padding(.vertical, 10)

            Divider()

            if nodes.isEmpty {
                ContentUnavailableView("No Files", systemImage: "folder", description: Text("Notes, images and PDFs appear here."))
            } else {
                // Favorites are a separate stack above the tree rather than rows in the same list: mixing them
                // with the expandable folder rows crashes the Mac list.
                if !favorites.isEmpty {
                    favoritesSection
                    Divider()
                }
                List(selection: $selectedPath) {
                    ForEach(nodes) { node in
                        tree(for: node)
                    }
                }
                // Show the selected file (e.g. the one reopened at launch) by expanding its folders.
                .onAppear {
                    if let selectedPath {
                        expandFolders(containing: selectedPath)
                    }
                }
                .onChange(of: selectedPath) {
                    selectionChangedAt = .now
                    // Selecting another file ends renaming, keeping the typed name.
                    if renamingPath != nil, renamingPath != selectedPath {
                        commitRename()
                    }
                }
            }
        }
    }

    /// The folder containing the selected file, or `""` (the diary folder) if nothing is selected.
    private var folderOfSelection: String {
        guard let selectedPath else { return "" }
        return (selectedPath as NSString).deletingLastPathComponent
    }

    /// The pinned files, in the order they were pinned. Clicking one opens it.
    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Favorites")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            ForEach(favorites, id: \.self) { path in
                favoriteRow(for: path)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }

    /// A pinned file: its name and the folder it's in. Renaming is done in the tree below.
    private func favoriteRow(for path: String) -> some View {
        let name = (path as NSString).lastPathComponent
        let folder = (path as NSString).deletingLastPathComponent
        let kind = FileNode.kind(forFileName: name) ?? .note
        let icon = FileNode(path: path, name: name, kind: kind, children: nil).systemImage
        let isSelected = selectedPath == path
        return Button {
            selectedPath = path
            expandFolders(containing: path)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind == .note ? (name as NSString).deletingPathExtension : name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !folder.isEmpty {
                        Text(folder)
                            .font(.caption)
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                            .lineLimit(1)
                    }
                }
            } icon: {
                Image(systemName: icon)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.accentColor : Color.clear, in: .rect(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Remove from Favorites", systemImage: "star.slash") { onToggleFavorite(path) }
        }
    }

    /// A node and, for expanded folders, everything inside it.
    private func tree(for node: FileNode) -> AnyView {
        if let children = node.children {
            AnyView(
                DisclosureGroup(isExpanded: expansionBinding(for: node.path)) {
                    ForEach(children) { child in
                        tree(for: child)
                    }
                } label: {
                    row(for: node)
                        // Folders only expand and collapse; they can't be opened.
                        .selectionDisabled()
                }
            )
        } else {
            AnyView(row(for: node).tag(node.path))
        }
    }

    private func expansionBinding(for folder: String) -> Binding<Bool> {
        Binding(
            get: { expandedFolders.contains(folder) },
            set: { isExpanded in
                if isExpanded {
                    expandedFolders.insert(folder)
                } else {
                    expandedFolders.remove(folder)
                }
            }
        )
    }

    @ViewBuilder
    private func row(for node: FileNode) -> some View {
        if renamingPath == node.path {
            HStack(spacing: 6) {
                Image(systemName: node.systemImage)
                    .foregroundStyle(.secondary)
                TextField("Name", text: $renameText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isRenameFieldFocused)
                    // A new note's row only exists after it's created, so focus the field once it appears.
                    .onAppear { isRenameFieldFocused = true }
                    .onSubmit(commitRename)
                    #if os(macOS)
                    .onExitCommand(perform: cancelRename)
                    #endif
                    .onChange(of: isRenameFieldFocused) {
                        // Clicking elsewhere finishes renaming, like in Finder.
                        if !isRenameFieldFocused {
                            commitRename()
                        }
                    }
                Text(".md")
                    .foregroundStyle(.secondary)
            }
        } else {
            Label(node.name, systemImage: node.systemImage)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(node.path)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .trailing) {
                    if favorites.contains(node.path) {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel(Text("Favorite"))
                    }
                }
                .contentShape(Rectangle())
                #if os(macOS)
                .simultaneousGesture(TapGesture().onEnded { clicked(node) })
                #else
                // On iPhone and iPad a tap opens the file straight away (the list's own selection doesn't react to
                // taps on the row). Renaming is in the menu shown by touching and holding.
                // Tapping a folder opens or closes it.
                .onTapGesture {
                    if node.kind == .folder {
                        withAnimation {
                            if expandedFolders.contains(node.path) {
                                expandedFolders.remove(node.path)
                            } else {
                                expandedFolders.insert(node.path)
                            }
                        }
                    } else {
                        selectedPath = node.path
                    }
                }
                .accessibilityAddTraits(.isButton)
                #endif
                .contextMenu {
                    switch node.kind {
                    case .folder:
                        Button("New Note") { createNote(inFolder: node.path) }
                    case .note:
                        favoriteButton(for: node)
                        Divider()
                        Button("Rename") { startRenaming(node) }
                        Button("New Note in This Folder") {
                            createNote(inFolder: (node.path as NSString).deletingLastPathComponent)
                        }
                    case .image, .pdf:
                        favoriteButton(for: node)
                        Divider()
                        Button("New Note in This Folder") {
                            createNote(inFolder: (node.path as NSString).deletingLastPathComponent)
                        }
                    }
                }
        }
    }

    private func favoriteButton(for node: FileNode) -> some View {
        favorites.contains(node.path)
            ? Button("Remove from Favorites", systemImage: "star.slash") { onToggleFavorite(node.path) }
            : Button("Add to Favorites", systemImage: "star") { onToggleFavorite(node.path) }
    }

    // MARK: - New notes

    /// Creates a note, shows it (expanding its folders), opens it and lets the user type its name.
    private func createNote(inFolder folder: String) {
        if renamingPath != nil {
            commitRename()
        }
        guard let path = onCreateNote(folder) else { return }

        expandFolders(containing: path)

        let name = (path as NSString).lastPathComponent
        startRenaming(FileNode(path: path, name: name, kind: .note, children: nil))
    }

    /// Expands every folder above `path`, so the file is visible in the tree.
    private func expandFolders(containing path: String) {
        var folder = (path as NSString).deletingLastPathComponent
        while !folder.isEmpty {
            expandedFolders.insert(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    // MARK: - Renaming

    /// A click on a note that was already selected starts renaming it.
    private func clicked(_ node: FileNode) {
        guard node.kind == .note,
              node.path == selectedPath,
              renamingPath == nil,
              Date.now.timeIntervalSince(selectionChangedAt) > 0.5
        else { return }
        startRenaming(node)
    }

    private func startRenaming(_ node: FileNode) {
        selectedPath = node.path
        renameText = (node.name as NSString).deletingPathExtension
        renamingPath = node.path
        isRenameFieldFocused = true
    }

    private func commitRename() {
        guard let path = renamingPath else { return }
        renamingPath = nil
        let wasSelected = selectedPath == path
        if let newPath = onRename(path, renameText), wasSelected {
            selectedPath = newPath
        }
    }

    private func cancelRename() {
        renamingPath = nil
    }
}

#Preview {
    @Previewable @State var selectedPath: String? = "Todos/Todos.md"
    let nodes = [
        FileNode(path: "Piraterne", name: "Piraterne", kind: .folder, children: [
            FileNode(path: "Piraterne/Clock Workshop.md", name: "Clock Workshop.md", kind: .note, children: nil),
        ]),
        FileNode(path: "Todos", name: "Todos", kind: .folder, children: [
            FileNode(path: "Todos/Todos.md", name: "Todos.md", kind: .note, children: nil),
        ]),
        FileNode(path: "74HC595.md", name: "74HC595.md", kind: .note, children: nil),
        FileNode(path: "74HC595.pdf", name: "74HC595.pdf", kind: .pdf, children: nil),
        FileNode(path: "si-eisa_5.jpg", name: "si-eisa_5.jpg", kind: .image, children: nil),
    ]
    FilesPanel(
        nodes: nodes,
        selectedPath: $selectedPath,
        onRefresh: {},
        onCollapse: {},
        onRename: { _, name in name },
        onCreateNote: { folder in folder + "/Untitled.md" },
        favorites: ["Todos/Todos.md", "74HC595.pdf"],
        onToggleFavorite: { _ in }
    )
    .frame(width: 260, height: 320)
}
