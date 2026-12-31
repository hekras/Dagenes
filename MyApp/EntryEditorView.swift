import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

/// Edits a Markdown file (a day's entry or a note), with a preview mode and automatic saving.
/// The text lives in `DiaryStore`, so checkbox changes from the task lists show up here immediately.
struct EntryEditorView: View {
    @Bindable var store: DiaryStore
    /// The file to edit, relative to the diary folder, e.g. `"2026-11-24.md"`.
    let path: String
    let title: String
    /// A heading to scroll to in the preview, e.g. after following a link to `Note.md#section`.
    @Binding var scrollTarget: PreviewScrollTarget?
    /// Opens another file from a link in the preview: its path (relative to the diary folder)
    /// and the heading anchor to scroll to, if any.
    let onOpenLink: (_ path: String, _ anchor: String?) -> Void
    /// Renames the file to a new title. `nil` for day entries, whose title is their date and can't be changed.
    var onRename: ((_ newTitle: String) -> Void)? = nil
    /// Shows everywhere a tag is used, after clicking a tag (without `#`) in the preview.
    var onOpenTag: (_ tag: String) -> Void = { _ in }

    /// Edit or Preview. Remembered across files and launches, so following a link from the preview
    /// shows the linked file in the preview too.
    @AppStorage("editorShowsPreview") private var showsPreview = false
    /// The editor's own copy of the text. Typing changes this first; the store gets it as a draft and,
    /// shortly after typing stops, as its text. Kept in sync with `store.openText` in both directions.
    @State private var editorText = ""
    /// The cursor or selection as a UTF-16 range in `editorText`, for restoring the reading position.
    @State private var selectedRange = NSRange(location: 0, length: 0)
    #if os(macOS)
    /// For the formatting toolbar shown above selected text.
    @State private var formatController = TextFormatController()
    @State private var selectionRect: CGRect?
    /// Where `(@` was just typed, to show the date and time picker there.
    @State private var dateAnchor: CGRect?
    #else
    /// Where to insert the picked date and time (a character offset, just after `(@`), while the picker is shown.
    @State private var dateInsertionOffset: Int?
    /// Photos being chosen from the photo library, and whether the library or the camera is shown.
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var isPickingPhotos = false
    @State private var isTakingPhoto = false
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.searchHighlight) private var searchHighlight

    /// Whether the title is being edited (notes only).
    @State private var isEditingTitle = false
    @State private var titleText = ""
    @FocusState private var isTitleFieldFocused: Bool

    /// The tag being typed after `#`, while the existing tags are offered; `nil` otherwise.
    @State private var tagCompletion: TagCompletion?
    /// The highlighted tag in the suggestions (arrow keys on the Mac).
    @State private var tagSuggestionIndex = 0
    #if os(iOS)
    @State private var phoneTextController = PhoneTextController()
    #endif

    /// Whether the table of contents (the document's headings) is shown.
    @State private var isShowingContents = false

    /// The exported PDF or web page waiting to be saved, while the save dialog is shown.
    #if os(macOS)
    @State private var exportedFile: ExportedFile?
    @State private var isExporting = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title and buttons on one line when they fit (as on the Mac); on a narrow screen such as an
            // iPhone's, the buttons go on a line of their own under the title.
            ViewThatFits(in: .horizontal) {
                HStack {
                    titleView
                    Spacer()
                    headerControls
                }
                VStack(alignment: .leading, spacing: 8) {
                    titleView
                    HStack {
                        Spacer()
                        headerControls
                    }
                }
            }
            .padding()

            Divider()

            // A newer version from another device is on its way: wait for it rather than edit the old one.
            if store.isUpdatingOpenFile, store.openPath == path {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Getting the latest version from iCloud…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.yellow.opacity(0.15))
                Divider()
            }

            if let loadError = store.openLoadError {
                ContentUnavailableView(
                    "Could Not Open Entry",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
            } else if !showsPreview {
                #if os(macOS)
                // The native Mac text view: keeps spelling marks, and handles ⌘X / ⌘C on the current line
                // and pasting images itself.
                MacTextEditor(
                    text: $editorText,
                    selection: $selectedRange,
                    imagePasteHandler: pasteImagesIfAvailable,
                    onTextChange: { store.setDraft($0) },
                    formatController: formatController,
                    selectionRect: $selectionRect,
                    searchHighlight: searchHighlight,
                    onDateTrigger: { dateAnchor = $0 },
                    onTagTrigger: startTagCompletion,
                    onCompletionCommand: handleCompletionCommand
                )
                // Typing `#` offers the tags already in the diary, below the `#`.
                .overlay(alignment: .topLeading) { tagSuggestionsOverlay }
                // Typing `(@` offers a date and time picker at the cursor, which writes the rest.
                .popover(
                    isPresented: Binding(get: { dateAnchor != nil }, set: { if !$0 { dateAnchor = nil } }),
                    attachmentAnchor: .rect(.rect(dateAnchor ?? .zero)),
                    arrowEdge: .bottom
                ) {
                    ReminderPicker(day: DiaryStore.entryDate(forPath: path) ?? .now) { markup in
                        dateAnchor = nil
                        if let markup {
                            _ = formatController.insert(markup)
                        }
                    }
                }
                // A small formatting toolbar just above the selected text (below it near the top edge).
                .overlay(alignment: .topLeading) {
                    GeometryReader { geometry in
                        if let rect = selectionRect {
                            // At the mouse (a zero-size rect): the toolbar's top-left corner 10 points right of and
                            // 10 points above the pointer. Keyboard selections: above the selected text, or below it
                            // near the top edge. Always kept inside the editor.
                            let toolbarSize = CGSize(width: 300, height: 30)
                            let isMouse = rect.width == 0
                            let preferredX = isMouse ? rect.minX + 10 : rect.minX
                            let preferredY = isMouse
                                ? rect.minY - 10
                                : (rect.minY >= toolbarSize.height + 6 ? rect.minY - toolbarSize.height - 6 : rect.maxY + 6)
                            let x = min(max(4, preferredX), max(4, geometry.size.width - toolbarSize.width - 4))
                            let y = min(max(4, preferredY), max(4, geometry.size.height - toolbarSize.height - 4))
                            FormatToolbar { format in formatController.apply(format) }
                                .fixedSize()
                                .offset(x: x, y: y)
                                .transition(.opacity)
                        }
                    }
                }
                    .padding(.horizontal, 4)
                #else
                PhoneTextEditor(
                    text: $editorText,
                    selection: $selectedRange,
                    isEditable: !store.isUpdatingOpenFile,
                    // Typing `(@` offers a date and time picker, which writes the rest.
                    onDateTrigger: { dateInsertionOffset = $0 },
                    // Typing `#` offers the tags already in the diary, below the `#`.
                    onTagTrigger: startTagCompletion,
                    controller: phoneTextController
                )
                    .overlay(alignment: .topLeading) { tagSuggestionsOverlay }
                    .padding(.horizontal, 4)
                    .sheet(isPresented: Binding(get: { dateInsertionOffset != nil }, set: { if !$0 { dateInsertionOffset = nil } })) {
                        ReminderPicker(day: DiaryStore.entryDate(forPath: path) ?? .now) { markup in
                            if let markup {
                                insertAfterDateTrigger(markup)
                            }
                            dateInsertionOffset = nil
                        }
                        .presentationDetents([.medium])
                    }
                #endif
            } else {
                MarkdownPreview(
                    markdown: store.openText,
                    path: store.openPath,
                    imageBaseURL: store.folderURL,
                    scrollTarget: $scrollTarget
                ) { line in
                    store.toggleOpenEntryTask(atLine: line)
                }
                .environment(\.openURL, OpenURLAction(handler: openLink))
            }
        }
        // An empty day: offer to start from the daily template.
        .overlay {
            if showsDailyTemplateButton {
                Button {
                    insertTemplate(named: DiaryTemplates.dailyName)
                } label: {
                    Label("Start with the Daily Template", systemImage: "doc.badge.plus")
                }
                .controlSize(.large)
                .help("Fill in the day from Templates/Daily.md")
            }
        }
        #if os(macOS)
        .fileExporter(
            isPresented: $isExporting,
            document: exportedFile,
            contentType: exportedFile?.contentType ?? .pdf,
            defaultFilename: title
        ) { _ in
            exportedFile = nil
        }
        #endif
        // Switching files: the store saves the previous file's unsaved changes, then loads the new one.
        .task(id: path) {
            isEditingTitle = false
            // Already open (e.g. the view was recreated): keep the text and the cursor as they are.
            if store.openPath == path {
                store.commitDraft()
                if editorText != store.openText {
                    editorText = store.openText
                }
                return
            }
            store.open(path: path)
            editorText = store.openText
            // Put the cursor back where it was the last time this file was edited.
            let length = (editorText as NSString).length
            selectedRange = NSRange(location: min(ReadingPositions.cursorOffset(for: path) ?? 0, length), length: 0)
        }
        // Typing: give the store the latest text as a draft, which doesn't redraw anything else…
        .onChange(of: editorText) {
            store.setDraft(editorText)
        }
        // …and hand it over shortly after typing stops, updating the task lists and calendar marks.
        .task(id: editorText) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            store.commitDraft()
        }
        // The preview shows the store's text, so make it current when switching to the preview.
        .onChange(of: showsPreview) {
            store.commitDraft()
            tagCompletion = nil
        }
        // The suggestions close once the cursor leaves the tag (a space, or `#` / space right after the
        // first `#`, which makes it a heading), and start from the top whenever the typed text changes.
        .onChange(of: tagQuery) {
            if tagQuery == nil {
                tagCompletion = nil
            }
            tagSuggestionIndex = 0
        }
        // Changes from elsewhere (a checkbox ticked in the lists or the preview, undo): show them in the editor.
        .onChange(of: store.openText) {
            if editorText != store.openText {
                editorText = store.openText
            }
        }
        // Remember the cursor position shortly after it stops moving.
        .task(id: cursorOffset) {
            guard let cursorOffset else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            ReadingPositions.setCursorOffset(cursorOffset, for: path)
        }
        // Auto-save one second after the last keystroke.
        .task(id: store.openText) {
            guard store.hasUnsavedChanges else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            store.saveOpenEntryIfNeeded()
        }
        .onDisappear {
            store.saveOpenEntryIfNeeded()
            if let cursorOffset {
                ReadingPositions.setCursorOffset(cursorOffset, for: path)
            }
        }
        // Leaving the app or closing the window: remember the cursor position straight away too.
        .onChange(of: scenePhase) {
            if scenePhase != .active, let cursorOffset {
                ReadingPositions.setCursorOffset(cursorOffset, for: path)
            }
        }
    }

    /// The template menu, the Edit / Preview switch and the export menu.
    @ViewBuilder
    private var headerControls: some View {
        templateMenu
        #if os(iOS)
        photoMenu
        #endif

        Button {
            isShowingContents = true
        } label: {
            Label("Contents", systemImage: "list.bullet.indent")
                .labelStyle(.iconOnly)
        }
        .fixedSize()
        .help("Show the document's headings")
        .disabled(store.openPath != path || store.openLoadError != nil)
        .popover(isPresented: $isShowingContents, arrowEdge: .bottom) {
            HeadingsIndex(headings: MarkdownAnchor.headings(in: editorText)) { heading in
                isShowingContents = false
                goToHeading(heading)
            }
            .presentationDetents([.medium, .large])
        }

        Picker("Mode", selection: $showsPreview) {
            Text("Edit").tag(false)
            Text("Preview").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()

        // Exporting is only in the Mac version.
        #if os(macOS)
        Menu {
            Button("PDF…", action: exportPDF)
            Button("Web Page (HTML + CSS)…", action: exportWebPage)
            Button("OpenDocument Text (.odt)…", action: exportODT)
        } label: {
            Label("Export", systemImage: "arrow.down.document")
                .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Export as a PDF, a web page or an OpenDocument text")
        .disabled(store.openPath != path || store.openLoadError != nil)
        #endif
    }

    #if !os(macOS)
    /// Adds a photo from the photo library or the camera, at the cursor.
    private var photoMenu: some View {
        Menu {
            Button("Photo Library", systemImage: "photo.on.rectangle") { isPickingPhotos = true }
            if CameraPicker.isAvailable {
                Button("Take Photo", systemImage: "camera") { isTakingPhoto = true }
            }
        } label: {
            Label("Insert Photo", systemImage: "photo.badge.plus")
                .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(store.openPath != path || store.openLoadError != nil || store.isUpdatingOpenFile)
        .photosPicker(isPresented: $isPickingPhotos, selection: $pickedPhotos, maxSelectionCount: 10,
                      selectionBehavior: .ordered, matching: .images)
        .onChange(of: pickedPhotos) {
            let items = pickedPhotos
            guard !items.isEmpty else { return }
            pickedPhotos = []
            Task { await insertPhotos(items) }
        }
        .fullScreenCover(isPresented: $isTakingPhoto) {
            CameraPicker { image in
                isTakingPhoto = false
                if let image, let data = DiaryPhoto.jpegData(from: image) {
                    insertPhotoFiles([data])
                }
            }
            .ignoresSafeArea()
        }
    }

    /// Loads the chosen photos (from iCloud Photos, if need be) and inserts them in the order they were chosen.
    private func insertPhotos(_ items: [PhotosPickerItem]) async {
        var photos: [Data] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            if let jpeg = await Task.detached(operation: { DiaryPhoto.jpegData(from: data) }).value {
                photos.append(jpeg)
            }
        }
        insertPhotoFiles(photos)
    }

    /// Saves the photos in the diary folder, named like pasted images on the Mac (`yyyy-MM-dd HHmmssSSS.jpg`),
    /// and inserts a link to each on a line of its own: below the cursor's line in the editor, at the end in the preview.
    private func insertPhotoFiles(_ photos: [Data]) {
        guard store.openPath == path, !photos.isEmpty else { return }
        let names = photos.compactMap { store.saveImage($0, baseName: Self.timestamp(), fileExtension: "jpg") }
        guard !names.isEmpty else { return }
        let links = names.map(DiaryStore.imageMarkdown(forFileName:)).joined(separator: "\n")

        let text = editorText as NSString
        // In the editor: below the line with the cursor, so a line (such as a heading) is never split in two.
        // In the preview: at the end.
        let cursor = min(selectedRange.location, text.length)
        let line = text.lineRange(for: NSRange(location: cursor, length: 0))
        let isEmptyLine = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // On an empty line, the photo goes on that line.
        let location = showsPreview ? text.length : (isEmptyLine ? line.location : line.upperBound)
        let replaced = NSRange(location: location, length: 0)
        let atLineStart = location == 0 || text.substring(with: NSRange(location: location - 1, length: 1)) == "\n"
        let insertion = (atLineStart ? "" : "\n") + links + "\n"
        editorText = text.replacingCharacters(in: replaced, with: insertion)
        selectedRange = NSRange(location: location + (insertion as NSString).length, length: 0)
    }

    /// Inserts what the date picker gave back just after `(@`, and puts the cursor after it.
    private func insertAfterDateTrigger(_ markup: String) {
        let text = editorText as NSString
        guard let offset = dateInsertionOffset, offset <= text.length else { return }
        editorText = text.replacingCharacters(in: NSRange(location: offset, length: 0), with: markup)
        selectedRange = NSRange(location: offset + (markup as NSString).length, length: 0)
    }
    #endif

    /// Inserts a template (see `DiaryTemplates`): at the cursor in the editor, or as the whole text of an
    /// empty file. In the preview it's added at the end.
    private func insertTemplate(named name: String) {
        Task {
            guard store.openPath == path, let text = await store.filledTemplate(named: name),
                  // Another file may have been opened while the weather and events were looked up.
                  store.openPath == path
            else { return }
            insertFilledTemplate(text)
        }
    }

    private func insertFilledTemplate(_ text: String) {
        if editorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            editorText = text
            return
        }
        #if os(macOS)
        if !showsPreview, formatController.insert(text) {
            return
        }
        #endif
        editorText += (editorText.hasSuffix("\n") ? "\n" : "\n\n") + text
    }

    #if os(macOS)
    /// Renders the file as it looks in the preview and asks where to save the PDF.
    private func exportPDF() {
        guard store.openPath == path else { return }
        store.commitDraft()
        guard let data = MarkdownPDF.render(markdown: store.openText, title: title, imageBaseURL: store.folderURL) else { return }
        exportedFile = ExportedFile(fileWrapper: FileWrapper(regularFileWithContents: data), contentType: .pdf)
        isExporting = true
    }

    /// Turns the file into a web page, a folder with `index.html`, `style.css` and its images, and asks where to save it.
    private func exportWebPage() {
        guard store.openPath == path else { return }
        store.commitDraft()
        let folder = MarkdownHTML.webPage(markdown: store.openText, title: title, imageBaseURL: store.folderURL)
        exportedFile = ExportedFile(fileWrapper: folder, contentType: .folder)
        isExporting = true
    }

    /// Turns the file into an OpenDocument text (`.odt`) for LibreOffice, and asks where to save it.
    private func exportODT() {
        guard store.openPath == path else { return }
        store.commitDraft()
        let data = MarkdownODT.document(markdown: store.openText, title: title, imageBaseURL: store.folderURL)
        exportedFile = ExportedFile(fileWrapper: FileWrapper(regularFileWithContents: data), contentType: .openDocumentText)
        isExporting = true
    }
    #endif

    /// Lists the templates; choosing one inserts it. "Edit Templates…" creates the template files
    /// (if they aren't there yet) and opens the daily one.
    private var templateMenu: some View {
        Menu {
            ForEach(store.templateNames, id: \.self) { name in
                Button(name) { insertTemplate(named: name) }
            }
            Divider()
            Button("Edit Templates…") {
                if let templatePath = store.createTemplateFiles() {
                    onOpenLink(templatePath, nil)
                }
            }
        } label: {
            Label("Insert Template", systemImage: "doc.badge.plus")
                .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Insert a template")
    }

    /// What's been typed after `#` while the tags are offered.
    private var tagQuery: String? {
        tagCompletion?.query(in: editorText, cursor: selectedRange)
    }

    /// The tags matching what's been typed after `#`.
    private var tagSuggestions: [String] {
        guard let tagCompletion, let tagQuery else { return [] }
        return tagCompletion.suggestions(for: tagQuery)
    }

    private var tagSuggestionsOverlay: some View {
        TagSuggestionsOverlay(
            completion: tagCompletion,
            suggestions: tagSuggestions,
            selectedIndex: tagSuggestionIndex,
            onSelect: completeTag
        )
    }

    /// `#` was typed at the start of a line or after a space: offer the tags in the diary.
    private func startTagCompletion(at offset: Int, anchor: CGRect) {
        guard !store.tags.isEmpty else { return }
        tagCompletion = TagCompletion(start: offset, anchor: anchor, tags: store.tags.map(\.name))
        tagSuggestionIndex = 0
    }

    /// Writes the chosen tag in place of what's been typed after `#`, followed by a space.
    private func completeTag(_ tag: String) {
        guard let tagCompletion, let tagQuery else { return }
        let range = NSRange(location: tagCompletion.start + 1, length: (tagQuery as NSString).length)
        self.tagCompletion = nil
        #if os(macOS)
        formatController.replace(range, with: tag + " ")
        #else
        phoneTextController.replace(range, with: tag + " ")
        #endif
    }

    /// The arrow keys move through the suggestions, Return or Tab picks one, and Escape closes them.
    /// Returns `false` for keys the editor should handle as usual.
    private func handleCompletionCommand(_ command: CompletionCommand) -> Bool {
        guard tagCompletion != nil else { return false }
        let suggestions = tagSuggestions
        switch command {
        case .cancel:
            tagCompletion = nil
            return true
        case _ where suggestions.isEmpty:
            return false
        case .up:
            tagSuggestionIndex = (tagSuggestionIndex - 1 + suggestions.count) % suggestions.count
        case .down:
            tagSuggestionIndex = (tagSuggestionIndex + 1) % suggestions.count
        case .accept:
            completeTag(suggestions[min(tagSuggestionIndex, suggestions.count - 1)])
        }
        return true
    }

    /// Jumps to a heading chosen in the table of contents: the preview scrolls to it, and the editor
    /// puts the cursor at the start of its line.
    private func goToHeading(_ heading: MarkdownHeading) {
        if showsPreview {
            scrollTarget = PreviewScrollTarget(path: path, anchor: heading.anchor)
        } else {
            selectedRange = NSRange(location: min(heading.offset, (editorText as NSString).length), length: 0)
        }
    }

    /// Whether the open file is a day entry that's still empty.
    private var showsDailyTemplateButton: Bool {
        store.openPath == path
            && store.openLoadError == nil
            && DiaryStore.entryDate(forPath: path) != nil
            && editorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The cursor's position (UTF-16 offset), once the open file is the one shown.
    private var cursorOffset: Int? {
        store.openPath == path ? selectedRange.location : nil
    }

    /// The note's title, which can be clicked to rename the note. Day entries just show their date.
    @ViewBuilder
    private var titleView: some View {
        if isEditingTitle, onRename != nil {
            TextField("Title", text: $titleText)
                .font(.title2.bold())
                .textFieldStyle(.plain)
                .focused($isTitleFieldFocused)
                .onAppear { isTitleFieldFocused = true }
                .onSubmit(commitTitle)
                #if os(macOS)
                .onExitCommand { isEditingTitle = false }
                #endif
                .onChange(of: isTitleFieldFocused) {
                    // Clicking elsewhere finishes renaming.
                    if !isTitleFieldFocused {
                        commitTitle()
                    }
                }
        } else {
            Text(title)
                .font(.title2.bold())
                .lineLimit(1)
                .truncationMode(.middle)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard onRename != nil else { return }
                    titleText = title
                    isEditingTitle = true
                }
                .help(onRename != nil ? Text("Click to rename the note") : Text(""))
                .accessibilityAddTraits(onRename != nil ? .isButton : [])
                .accessibilityHint(onRename != nil ? Text("Renames the note and its file") : Text(""))
        }
    }

    private func commitTitle() {
        guard isEditingTitle else { return }
        isEditingTitle = false
        let newTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newTitle.isEmpty, newTitle != title else { return }
        onRename?(newTitle)
    }

    /// Handles a link clicked in the preview. Web and mail links open as usual; links to headings
    /// (`#section`) scroll the preview; links to files in the diary folder (`Note.md`, `Note.md#section`,
    /// `photo.png`) open them in the app.
    private func openLink(_ url: URL) -> OpenURLAction.Result {
        if let tag = DiaryTagLink.tag(from: url) {
            onOpenTag(tag)
            return .handled
        }
        // Links with a scheme (http, https, mailto, file, …) are handled by the system.
        if url.scheme != nil {
            return .systemAction
        }
        let linkPath = url.path(percentEncoded: false)
        let anchor = url.fragment(percentEncoded: false).flatMap { $0.isEmpty ? nil : $0 }

        if linkPath.isEmpty {
            if let anchor {
                scrollTarget = PreviewScrollTarget(path: path, anchor: anchor)
            }
            return .handled
        }
        guard let target = store.resolveLink(linkPath, from: path) else {
            store.errorMessage = "The linked file “\(linkPath)” wasn't found in the diary folder."
            return .handled
        }
        if target == path {
            if let anchor {
                scrollTarget = PreviewScrollTarget(path: path, anchor: anchor)
            }
        } else {
            onOpenLink(target, anchor)
        }
        return .handled
    }

}

// MARK: - Pasting images

extension EntryEditorView {
    /// If the clipboard holds images, saves them in the diary folder and returns Markdown image links for the
    /// editor to insert at the cursor (an empty string if saving failed; the store shows why). Returns `nil`
    /// when there's nothing image-like to paste, so a normal paste happens instead.
    ///
    /// Saved images are named after the moment they're inserted, `yyyy-MM-dd HHmmssSSS`
    /// (e.g. `2026-11-27 102530123.png`):
    /// - Image files (e.g. copied in Finder) keep their own file type.
    /// - Image data without text (screenshots, "Copy Image" in a browser) is saved as PNG.
    private func pasteImagesIfAvailable() -> String? {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        var fileNames: [String] = []

        let imageFiles = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]) as? [URL] ?? []

        if !imageFiles.isEmpty {
            fileNames = imageFiles.compactMap { store.addImageFile(at: $0, baseName: Self.timestamp()) }
        } else if pasteboard.string(forType: .string) == nil, let png = Self.pngData(from: pasteboard) {
            // Text on the clipboard wins: images that come with text (e.g. from a web page) paste as text.
            if let name = store.saveImage(png, baseName: Self.timestamp(), fileExtension: "png") {
                fileNames = [name]
            }
        } else {
            return nil
        }
        return fileNames.map(DiaryStore.imageMarkdown(forFileName:)).joined(separator: "\n")
        #else
        return nil
        #endif
    }

    #if os(macOS)
    /// The clipboard's image as PNG data, converting other formats (TIFF, …) if needed.
    private static func pngData(from pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png) {
            return png
        }
        guard let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff)
        else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
    #endif

    /// The current local time as `yyyy-MM-dd HHmmssSSS` (date, then hours, minutes, seconds and milliseconds),
    /// used as the file name for inserted images. Images inserted in the same millisecond get " 2", " 3", … added.
    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HHmmssSSS"
        return formatter.string(from: .now)
    }

}

/// Writes plain text to the system clipboard.
enum Clipboard {
    static func setString(_ string: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #else
        UIPasteboard.general.string = string
        #endif
    }
}

extension EnvironmentValues {
    /// The search shown in the search results panel, highlighted in the open file. Empty when there's none.
    @Entry var searchHighlight = ""
}

/// The background of search matches in the open file. Orange, so it stands apart from `==highlights==`.
let searchHighlightColor = Color.orange.opacity(0.45)

/// A simple rendering of Markdown.
/// Handles headings, bullet lists, task lists, quotes, tables, images and inline formatting (bold, italic, code, links).
/// Task list checkboxes (`- [ ]` / `- [x]`) can be toggled; `onToggleTask` gets the item's line number.
struct MarkdownPreview: View {
    let markdown: String
    /// The file being shown, relative to the diary folder; scroll targets for other files are ignored.
    let path: String?
    /// The folder that image links like `![](photo.png)` are resolved against.
    let imageBaseURL: URL?
    /// A heading to scroll to. Cleared once the preview has scrolled (or the heading doesn't exist).
    @Binding var scrollTarget: PreviewScrollTarget?
    let onToggleTask: (Int) -> Void
    /// Off when the preview is one of several in a page that scrolls as a whole (continuous reading).
    var scrolls = true

    @Environment(\.searchHighlight) private var searchHighlight

    /// The scroll position, used to return to where the user was reading in each file.
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var scrollOffset: CGFloat = 0

    /// A piece of the preview: a single line, or a table or code block spanning several lines.
    /// Lines keep their line number in the source, which checkbox toggling relies on.
    enum Block {
        case line(String, index: Int)
        case table(MarkdownTable)
        case code(MarkdownCodeBlock)
        /// A heading written as text with a line of `===` (level 1) or `---` (level 2) under it.
        case underlinedHeading(String, level: Int)
    }

    /// The checkbox items by line number, for showing how many of a task's subtasks are done.
    private static func tasksByLine(in markdown: String) -> [Int: DiaryTask] {
        Dictionary(
            DiaryTask.tasks(in: markdown, path: "", entryDate: .now).map { ($0.line, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Splits Markdown into blocks. Also used by the web page export (`MarkdownHTML`).
    static func blocks(in markdown: String) -> [Block] {
        let lines = markdown.lineRanges.map { String(markdown[$0]) }
        var blocks: [Block] = []
        var index = 0
        while index < lines.count {
            // Code blocks come first: nothing inside them is Markdown, not even tables.
            if let (code, lineCount) = MarkdownCodeBlock.parse(lines: lines, at: index) {
                blocks.append(.code(code))
                index += lineCount
            } else if let (table, lineCount) = MarkdownTable.parse(lines: lines, at: index) {
                blocks.append(.table(table))
                index += lineCount
            } else if index + 1 < lines.count,
                      let level = Self.underlinedHeadingLevel(line: lines[index], underline: lines[index + 1]) {
                blocks.append(.underlinedHeading(lines[index].trimmingCharacters(in: .whitespaces), level: level))
                index += 2
            } else {
                blocks.append(.line(lines[index], index: index))
                index += 1
            }
        }
        return blocks
    }

    var body: some View {
        let blocks = Self.blocks(in: markdown)
        let anchors = MarkdownAnchor.headingAnchors(in: markdown)
        let tasksByLine = markdown.contains("[") ? Self.tasksByLine(in: markdown) : [:]
        if scrolls {
            scrollingBody(blocks: blocks, anchors: anchors, tasksByLine: tasksByLine)
        } else {
            content(blocks: blocks, anchors: anchors, tasksByLine: tasksByLine)
        }
    }

    /// The rendered Markdown, without scrolling.
    private func content(blocks: [Block], anchors: [Int: String], tasksByLine: [Int: DiaryTask]) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(blocks.indices, id: \.self) { blockIndex in
                    switch blocks[blockIndex] {
                    case .line(let line, let index):
                        lineView(line, at: index, anchor: anchors[index], task: tasksByLine[index])
                    case .table(let table):
                        MarkdownTableView(table: table) { cell in
                            cellView(cell)
                        }
                    case .code(let code):
                        MarkdownCodeBlockView(block: code)
                    case .underlinedHeading(let text, let level):
                        headingView(Substring(text), level: level, anchor: nil)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .font(.system(size: Self.bodySize))
            .textSelection(.enabled)
    }

    /// The rendered Markdown in a scroll view that remembers the reading position and follows heading links.
    private func scrollingBody(blocks: [Block], anchors: [Int: String], tasksByLine: [Int: DiaryTask]) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            content(blocks: blocks, anchors: anchors, tasksByLine: tasksByLine)
        }
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            scrollOffset = offset
        }
        // Remember the reading position whenever scrolling comes to rest.
        .onScrollPhaseChange { _, phase in
            if phase == .idle {
                saveReadingPosition()
            }
        }
        .onDisappear(perform: saveReadingPosition)
        // Return to where the user was reading this file last time.
        .task(id: path) {
            await restoreReadingPosition()
        }
        // Scroll when a link asks for a heading, and again once a newly opened file's text has loaded.
        .onChange(of: scrollTarget, initial: true) {
            scrollToTarget(using: proxy, anchors: anchors)
        }
        .onChange(of: markdown) {
            scrollToTarget(using: proxy, anchors: MarkdownAnchor.headingAnchors(in: markdown))
        }
        }
    }

    private func saveReadingPosition() {
        guard let path else { return }
        ReadingPositions.setPreviewOffset(scrollOffset, for: path)
    }

    private func restoreReadingPosition() async {
        guard let path else { return }
        // A followed link scrolls to its heading instead.
        guard scrollTarget?.path != path else { return }
        // Let the content lay out first, so there's something to scroll to.
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }
        if let offset = ReadingPositions.previewOffset(for: path) {
            scrollPosition.scrollTo(y: offset)
        } else {
            scrollPosition.scrollTo(edge: .top)
        }
    }

    private static func headingID(_ anchor: String) -> String {
        "heading:" + anchor
    }

    private func scrollToTarget(using proxy: ScrollViewProxy, anchors: [Int: String]) {
        // Wait until the target's file is the one shown (it may still be loading).
        guard let target = scrollTarget, target.path == path else { return }
        scrollTarget = nil
        guard let anchor = MarkdownAnchor.matchingAnchor(for: target.anchor, in: Set(anchors.values)) else { return }
        // Let the new content lay out before scrolling.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation {
                proxy.scrollTo(Self.headingID(anchor), anchor: .top)
            }
        }
    }

    @ViewBuilder
    private func lineView(_ line: String, at index: Int, anchor: String?, task parsedTask: DiaryTask? = nil) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        // Leading spaces (a tab counts as four) indent list items and tasks further.
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        if let task = trimmed.wholeMatch(of: DiaryTask.taskPattern) {
            let status = DiaryTask.Status(mark: task.output.mark.first ?? " ")
            let isChecked = status.isClosed
            let label = HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: status.systemImage)
                    .foregroundStyle(status == .done ? Color.accentColor : status == .inProgress ? Color.orange : Color.secondary)
                    .imageScale(.large)
                inline(DiaryTask.formattingReminders(in: task.output.label ?? ""))
                if let parsedTask, parsedTask.subtaskCount > 0 {
                    Label("\(parsedTask.subtasksDone)/\(parsedTask.subtaskCount)", systemImage: "checklist")
                        .font(.caption)
                        .foregroundStyle(parsedTask.subtasksDone == parsedTask.subtaskCount ? Color.accentColor : Color.secondary)
                        .help("Subtasks done")
                }
            }
            .contentShape(Rectangle())
            #if os(iOS)
            // A tap, not a button: a button would also fire when a sideways swipe (to the next day or note)
            // starts on the row, ticking the box by accident. A tap gesture gives up as soon as the finger moves.
            label
                .onTapGesture { onToggleTask(index) }
                .padding(.leading, Self.listIndent(indent))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isChecked ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { onToggleTask(index) }
            #else
            Button {
                onToggleTask(index)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .padding(.leading, Self.listIndent(indent))
            .accessibilityAddTraits(isChecked ? .isSelected : [])
            #endif
        } else if trimmed.isEmpty {
            Spacer().frame(height: 4)
        } else if trimmed.wholeMatch(of: Self.dividerPattern) != nil {
            Divider()
                .padding(.vertical, 8)
        } else if let heading = trimmed.wholeMatch(of: MarkdownAnchor.headingPattern) {
            headingView(heading.output.text, level: heading.output.marks.count, anchor: anchor)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            listItem(marker: Self.bullet(forIndent: indent), text: trimmed.dropFirst(2), indent: indent)
        } else if let item = trimmed.wholeMatch(of: Self.numberedItemPattern) {
            listItem(marker: String(item.output.number) + String(item.output.delimiter), text: item.output.text, indent: indent)
        } else if trimmed.hasPrefix("> ") {
            inline(trimmed.dropFirst(2))
                .italic()
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(.tertiary).frame(width: 3)
                }
        } else if MarkdownSegment.needsSegmenting(trimmed) {
            paragraph(trimmed)
        } else {
            inline(Substring(trimmed))
        }
    }

    /// The size of ordinary text in the preview; headings and code are sized to match.
    static let bodySize: CGFloat = 16

    /// A numbered list item, e.g. `1. Text` or `2) Text`.
    static let numberedItemPattern = /(?<number>\d{1,9})(?<delimiter>[.)]) (?<text>.*)/

    /// How far a list item or task is indented: a little for every list, plus for each leading space.
    private static func listIndent(_ spaces: Int) -> CGFloat {
        16 + CGFloat(min(spaces, 32)) * 6
    }

    /// The bullet for a list item: • at the top level, then ◦ and ▪ for nested lists (by four spaces or a tab).
    private static func bullet(forIndent spaces: Int) -> String {
        let level = (spaces + 3) / 4
        return ["•", "◦", "▪"][level % 3]
    }

    /// A bullet or numbered list item. The marker has its own column, so wrapped lines line up with the text.
    private func listItem(marker: String, text: Substring, indent: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: marker)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 14, alignment: .trailing)
            if MarkdownSegment.needsSegmenting(String(text)) {
                paragraph(String(text))
            } else {
                inline(text)
            }
        }
        .padding(.leading, Self.listIndent(indent))
    }

    /// A divider line: three or more `-`, `*` or `_` (spaces between them allowed), e.g. `---` or `* * *`.
    static let dividerPattern = /(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,}/

    /// The underline of a heading written as text with a line of `=` (level 1) or `-` (level 2) under it.
    private static let underlinedHeadingPattern = /=+|-+/

    /// Whether `line` with `underline` below it forms an underlined heading:
    ///
    ///     Title          Subtitle
    ///     =====          --------
    ///
    /// Returns the level (1 or 2), or `nil`. Only ordinary text lines qualify, not list items, quotes or headings.
    fileprivate static func underlinedHeadingLevel(line: String, underline: String) -> Int? {
        let text = line.trimmingCharacters(in: .whitespaces)
        let mark = underline.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, mark.count >= 2, mark.wholeMatch(of: underlinedHeadingPattern) != nil,
              text.wholeMatch(of: MarkdownAnchor.headingPattern) == nil,
              text.wholeMatch(of: DiaryTask.taskPattern) == nil,
              text.wholeMatch(of: dividerPattern) == nil,
              !text.hasPrefix("- "), !text.hasPrefix("* "), !text.hasPrefix("+ "), !text.hasPrefix(">"), !text.hasPrefix("|")
        else { return nil }
        return mark.first == "=" ? 1 : 2
    }

    private func headingView(_ text: Substring, level: Int, anchor: String?) -> some View {
        inline(text)
            .font(Self.headingFont(level: level))
            .padding(.top, level <= 2 ? 8 : 4)
            .accessibilityAddTraits(.isHeader)
            .id(Self.headingID(anchor ?? MarkdownAnchor.slug(String(text))))
    }

    /// Heading sizes, all larger than (or, for the smallest levels, as large as) the body text.
    private static func headingFont(level: Int) -> Font {
        switch level {
        case 1: .system(size: bodySize * 1.75, weight: .bold)
        case 2: .system(size: bodySize * 1.45, weight: .bold)
        case 3: .system(size: bodySize * 1.25, weight: .bold)
        case 4: .system(size: bodySize * 1.1, weight: .semibold)
        case 5: .system(size: bodySize, weight: .bold)
        default: .system(size: bodySize * 0.9, weight: .bold)
        }
    }

    /// A table cell: inline Markdown, plus images and `<br>` line breaks.
    @ViewBuilder
    private func cellView(_ text: String) -> some View {
        if MarkdownSegment.needsSegmenting(text) {
            paragraph(text)
        } else {
            inline(Substring(text))
        }
    }

    /// A line with images and/or `<br>` line breaks, rendered as a column of text and images.
    private func paragraph(_ line: String) -> some View {
        let segments = MarkdownSegment.segments(in: line)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(segments.indices, id: \.self) { index in
                switch segments[index] {
                case .text(let text):
                    inline(Substring(text))
                case .image(let alt, let target):
                    MarkdownImageView(alt: alt, target: target, baseURL: imageBaseURL)
                }
            }
        }
    }

    /// Renders inline Markdown such as `**bold**`, `*italic*`, `` `code` `` and links,
    /// with the current search highlighted.
    private func inline(_ text: Substring) -> Text {
        guard !searchHighlight.isEmpty else { return Text(inlineMarkdown: String(text)) }
        var attributed = Text.inlineMarkdownString(String(text))
        // Search the text as shown (without Markdown marks), so matches across formatting are found too.
        let plain = String(attributed.characters)
        for range in DiarySearch.matchRanges(of: searchHighlight, in: plain) {
            let start = attributed.characters.index(attributed.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let end = attributed.characters.index(start, offsetBy: plain.distance(from: range.lowerBound, to: range.upperBound))
            attributed[start..<end].backgroundColor = searchHighlightColor
        }
        return Text(attributed)
    }
}

extension Text {
    /// Renders inline Markdown such as `**bold**`, `*italic*`, `~~strikethrough~~`, `` `code` ``, links,
    /// and Obsidian-style `==highlights==`.
    init(inlineMarkdown source: String) {
        self.init(Self.inlineMarkdownString(source))
    }

    /// Renders inline Markdown, reusing earlier results. For text shown again and again, such as the
    /// titles in the task lists, which would otherwise be parsed on every redraw.
    init(cachedInlineMarkdown source: String) {
        if let cached = Self.inlineMarkdownCache[source] {
            self.init(cached)
            return
        }
        let attributed = Self.inlineMarkdownString(source)
        if Self.inlineMarkdownCache.count > 2_000 {
            Self.inlineMarkdownCache.removeAll()
        }
        Self.inlineMarkdownCache[source] = attributed
        self.init(attributed)
    }

    private static var inlineMarkdownCache: [String: AttributedString] = [:]

    static func inlineMarkdownString(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var attributed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
        applyHighlights(to: &attributed)
        applyUnderlines(to: &attributed)
        applyTags(to: &attributed)
        return attributed
    }

    /// `==text==` isn't standard Markdown, so the parser leaves the `==` in the text. This finds those pairs
    /// (outside inline code), gives the text between them a highlight background, and removes the `==`.
    private static func applyHighlights(to attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        guard plain.contains("==") else { return }
        // Character offsets of each match, worked through from the end so earlier offsets stay valid.
        let matches = plain.matches(of: /==([^=\s](?:[^=]*[^=\s])?)==/).map { match in
            (start: plain.distance(from: plain.startIndex, to: match.range.lowerBound),
             length: plain.distance(from: match.range.lowerBound, to: match.range.upperBound))
        }
        for match in matches.reversed() {
            func index(_ offset: Int) -> AttributedString.Index {
                attributed.characters.index(attributed.startIndex, offsetBy: offset)
            }
            let whole = index(match.start)..<index(match.start + match.length)
            let isInCode = attributed[whole].runs.contains { $0.inlinePresentationIntent?.contains(.code) == true }
            guard !isInCode else { continue }
            attributed[index(match.start + 2)..<index(match.start + match.length - 2)].backgroundColor = highlightColor
            attributed.removeSubrange(index(match.start + match.length - 2)..<index(match.start + match.length))
            attributed.removeSubrange(index(match.start)..<index(match.start + 2))
        }
        // The parser turns bare addresses into links by itself, but in `==https://example.com==` it takes the
        // closing `==` as part of the address. Remove it from such links.
        for run in attributed.runs {
            guard let link = run.link, link.absoluteString.hasSuffix("==") else { continue }
            attributed[run.range].link = URL(string: String(link.absoluteString.dropLast(2)))
        }
    }

    private static let highlightColor = Color.yellow.opacity(0.4)

    /// `<u>text</u>` (Markdown has no underline of its own; Obsidian uses this HTML form): underlines the text
    /// and removes the tags. Left alone inside inline code.
    private static func applyUnderlines(to attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        guard plain.contains("<u>") else { return }
        let matches = plain.matches(of: /<u>(.+?)<\/u>/).map { match in
            (start: plain.distance(from: plain.startIndex, to: match.range.lowerBound),
             length: plain.distance(from: match.range.lowerBound, to: match.range.upperBound))
        }
        for match in matches.reversed() {
            func index(_ offset: Int) -> AttributedString.Index {
                attributed.characters.index(attributed.startIndex, offsetBy: offset)
            }
            let whole = index(match.start)..<index(match.start + match.length)
            guard !attributed[whole].runs.contains(where: { $0.inlinePresentationIntent?.contains(.code) == true }) else { continue }
            attributed[index(match.start + 3)..<index(match.start + match.length - 4)].underlineStyle = .single
            attributed.removeSubrange(index(match.start + match.length - 4)..<index(match.start + match.length))
            attributed.removeSubrange(index(match.start)..<index(match.start + 3))
        }
    }

    /// Shows tags (`#idea`) in the accent colour on a light background, as links to `diarytag:idea`.
    /// Clicking one searches for the tag (see `DiaryTagLink`). Tags inside code or existing links are left alone.
    private static func applyTags(to attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        let ranges = DiaryTags.tagRanges(in: plain).map { range in
            (start: plain.distance(from: plain.startIndex, to: range.lowerBound),
             length: plain.distance(from: range.lowerBound, to: range.upperBound),
             name: String(plain[range].dropFirst()))
        }
        for tag in ranges {
            let lower = attributed.characters.index(attributed.startIndex, offsetBy: tag.start)
            let upper = attributed.characters.index(lower, offsetBy: tag.length)
            let isCodeOrLink = attributed[lower..<upper].runs.contains {
                $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true
            }
            guard !isCodeOrLink, let url = DiaryTagLink.url(for: tag.name) else { continue }
            attributed[lower..<upper].link = url
            attributed[lower..<upper].backgroundColor = Color.accentColor.opacity(0.15)
        }
    }
}

/// Links for tags: `diarytag:<name>`. Clicking one searches the diary for the tag.
enum DiaryTagLink {
    static let scheme = "diarytag"

    static func url(for tag: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.path = tag
        return components.url
    }

    /// The tag a link stands for, or `nil` if it isn't a tag link.
    static func tag(from url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        let tag = url.path(percentEncoded: false)
        return tag.isEmpty ? nil : tag
    }
}

#Preview("Markdown preview") {
    MarkdownPreview(
        markdown: """
        # Heading
        Ordinary text, with a line long enough to wrap onto the next line in a narrow window, and **bold**.
        ## Lists
        - First item
        - Second item, also long enough to wrap so the wrapped line lines up with the text
          - Nested item
            - Nested deeper
        1. One
        2. Two
            1. Two point one
        - [ ] A task
            - [x] A subtask
        """,
        path: nil,
        imageBaseURL: nil,
        scrollTarget: .constant(nil),
        onToggleTask: { _ in }
    )
    .frame(width: 460, height: 560)
}

