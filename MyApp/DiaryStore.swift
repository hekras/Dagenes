import Foundation
import UserNotifications
import Observation

/// Reads and writes diary entries as Markdown files named `yyyy-MM-dd.md` in a folder the user picks.
///
/// The app is sandboxed, so access to the folder is kept across launches with a security-scoped bookmark.
@Observable
final class DiaryStore {
    /// The folder containing the diary entries, or `nil` until the user has picked one.
    private(set) var folderURL: URL?

    /// File names (without `.md`) of all existing entries, e.g. `"2026-11-24"`.
    private(set) var entryKeys: Set<String> = []

    /// Checkbox items in each saved file, keyed by path relative to the diary folder.
    /// Covers day entries and all Markdown files in subfolders (see `isTaskSource`).
    private var tasksByPath: [String: [DiaryTask]] = [:] {
        didSet { updateTaskLists() }
    }

    /// All checkbox items with a reminder timestamp, soonest first.
    private(set) var reminders: [DiaryTask] = []

    /// All checkbox items without a reminder timestamp: day entries oldest first, then notes by path,
    /// each in the order they're written.
    private(set) var todos: [DiaryTask] = []

    /// Days (`yyyy-MM-dd`) on which an unchecked reminder is due.
    private(set) var reminderKeys: Set<String> = []

    /// Days (`yyyy-MM-dd`) on which reminders are due and all of them are checked.
    private(set) var checkedReminderKeys: Set<String> = []

    /// The reminders on each day (`yyyy-MM-dd`), for the calendar's tooltips: tidsrum first, then reminders,
    /// each earliest first. A tidsrum is on every day it covers.
    private(set) var remindersByDay: [String: [DiaryTask]] = [:]

    /// All projects with their task counts, by name.
    private(set) var projects: [ProjectSummary] = []

    /// The file to open after a reminder notification was clicked; the window opens it and sets this back
    /// to `nil`.
    var notificationOpenPath: String?
    /// Reschedules the reminder notifications a moment after the reminders last changed.
    @ObservationIgnored private var notificationTask: Task<Void, Never>?
    /// Downloads files that are only in iCloud (see `downloadMissingFiles`).
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    /// True while a newly opened diary folder is read for the first time; the window shows progress meanwhile.
    private(set) var isLoadingFolder = false
    /// How many of the folder's Markdown files have been read so far, and how many there are.
    private(set) var loadingProgress: (done: Int, total: Int) = (0, 0)
    /// Counts refreshes, so only the newest one's result is used.
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var spotlightTask: Task<Void, Never>?
    /// The checkbox items found in each file, with when the file was changed then, so only files changed since
    /// are read again (see `refreshEntries`).
    @ObservationIgnored private var taskCache: [String: (modified: Date, tasks: [DiaryTask])] = [:]
    /// Tells the store when files in the diary folder change elsewhere (see `FolderWatcher`).
    @ObservationIgnored private var folderWatcher: FolderWatcher?
    /// Waits for a burst of changes to settle before reading them (see `scheduleChangeRefresh`).
    @ObservationIgnored private var changeRefreshTask: Task<Void, Never>?

    /// All tasks (reminders and to-dos) of a project, by `ProjectSummary.id`.
    func tasks(inProject id: String) -> [DiaryTask] {
        (reminders + todos).filter { $0.projectID == id }
    }

    // MARK: Tags

    /// All tags in the diary with the number of files using each, most used first.
    private(set) var tags: [TagSummary] = []
    /// True while the tags are first being collected (in the background, after choosing the folder).
    private(set) var isIndexingTags = false
    /// The tags of each Markdown file, by path relative to the diary folder.
    @ObservationIgnored private var tagsByPath: [String: [String]] = [:]
    @ObservationIgnored private var tagIndexTask: Task<Void, Never>?

    /// Collects the tags of all Markdown files in the background.
    private func indexTags() {
        guard let folderURL else {
            tagsByPath = [:]
            tags = []
            return
        }
        tagIndexTask?.cancel()
        isIndexingTags = true
        tagIndexTask = Task {
            let index = await Task.detached(priority: .utility) {
                DiaryTags.index(of: folderURL)
            }.value
            guard !Task.isCancelled else { return }
            tagsByPath = index
            tags = DiaryTags.summaries(of: index)
            isIndexingTags = false
        }
    }

    /// Updates the tags of one file after it was saved, renamed or deleted (`text` is `nil` when it's gone).
    private func updateTags(forPath path: String, text: String?) {
        let fileTags = text.map(DiaryTags.tags(inMarkdown:)) ?? []
        let newValue: [String]? = fileTags.isEmpty ? nil : fileTags
        guard tagsByPath[path] != newValue else { return }
        tagsByPath[path] = newValue
        let summaries = DiaryTags.summaries(of: tagsByPath)
        if summaries != tags {
            tags = summaries
        }
    }

    /// Unchecked reminders due on the same day as `date`, earliest first.
    func remindersDue(on date: Date) -> [DiaryTask] {
        reminders.filter { task in
            !task.isChecked && task.isReminder(on: date)
        }
    }

    /// Recalculates the task lists and calendar marks from the saved files and the open file's text.
    /// Each list is only replaced if it actually changed, so views showing it don't redraw needlessly
    /// (typing ordinary text changes none of them).
    private func updateTaskLists() {
        var tasksByFile = tasksByPath
        // The open file's items come from its current text, so the lists follow what's in the editor.
        if let openPath, openLoadError == nil, Self.isTaskSource(openPath) {
            tasksByFile[openPath] = DiaryTask.tasks(in: openText, path: openPath, entryDate: Self.entryDate(forPath: openPath))
        }
        let all = Array(tasksByFile.values.joined())

        let newReminders = all
            .filter { $0.reminderDate != nil }
            .sorted { ($0.reminderDate ?? .distantPast, $0.id) < ($1.reminderDate ?? .distantPast, $1.id) }
        let newTodos = all
            .filter { $0.reminderDate == nil }
            .sorted {
                ($0.entryDate ?? .distantFuture, $0.path, $0.line) < ($1.entryDate ?? .distantFuture, $1.path, $1.line)
            }
        var openKeys: Set<String> = []
        var doneKeys: Set<String> = []
        var byDay: [String: [DiaryTask]] = [:]
        for task in newReminders {
            // A tidsrum marks every day it covers.
            for day in task.reminderDays {
                byDay[Self.key(for: day), default: []].append(task)
                if task.isChecked {
                    doneKeys.insert(Self.key(for: day))
                } else {
                    openKeys.insert(Self.key(for: day))
                }
            }
        }
        doneKeys.subtract(openKeys)

        let newProjects = ProjectSummary.summaries(of: all)

        if newReminders != reminders {
            reminders = newReminders
            scheduleNotifications()
        }
        if newTodos != todos { todos = newTodos }
        scheduleAgendaSnapshot()
        if newProjects != projects { projects = newProjects }
        if openKeys != reminderKeys { reminderKeys = openKeys }
        if doneKeys != checkedReminderKeys { checkedReminderKeys = doneKeys }
        // Reminders are already earliest first; put tidsrum before them (a stable partition).
        byDay = byDay.mapValues { $0.filter(\.isTimeSpan) + $0.filter { !$0.isTimeSpan } }
        if byDay != remindersByDay { remindersByDay = byDay }
    }

    /// The most recent error, shown to the user in an alert.
    var errorMessage: String?

    /// The Markdown file shown in the editor, relative to the diary folder:
    /// a day's entry like `"2026-11-24.md"`, or a note like `"Templates/TableSplitter.md"`.
    private(set) var openPath: String? {
        didSet { if openPath != oldValue { updateTaskLists() } }
    }
    /// The text for `openPath`. The preview and task lists read this; the editor writes it via a draft.
    var openText = "" {
        didSet { if openText != oldValue { updateTaskLists() } }
    }
    /// `openText` as it was last loaded or saved, used to detect unsaved changes.
    private var openSavedText = ""
    /// True while a newer version of the open file is being fetched from iCloud (it was changed on another
    /// device). The editor waits for it, so an older version isn't edited and saved over the newer one.
    private(set) var isUpdatingOpenFile = false
    /// Waits for the newer version of the open file (see `isUpdatingOpenFile`).
    @ObservationIgnored private var freshnessTask: Task<Void, Never>?
    /// Shown when a file was changed on two devices at once and both versions had to be kept in it.
    var syncNotice: String?
    /// Set when the open file couldn't be read; editing and saving are then disabled.
    private(set) var openLoadError: String? {
        didSet { if openLoadError != oldValue { updateTaskLists() } }
    }

    /// The editor's latest text, while it's typing. Not observed, so keystrokes don't redraw the rest of the
    /// window; the editor hands it over with `commitDraft()` shortly after typing stops. Everything that
    /// reads or changes the open file's text (saving, switching files, ticking checkboxes) commits it first.
    @ObservationIgnored private var draftText: String?

    /// Stores the editor's latest text without updating anything else yet.
    func setDraft(_ text: String) {
        draftText = text
    }

    /// Makes the editor's latest text the open file's text (updating the task lists and calendar marks).
    func commitDraft() {
        guard let draft = draftText else { return }
        draftText = nil
        if draft != openText {
            openText = draft
        }
    }

    /// Notes, images and PDFs in the diary folder (everything except day entries), as a folder tree.
    private(set) var fileTree: [FileNode] = [] {
        didSet { filePaths = Set(Self.paths(in: fileTree)) }
    }

    /// The paths of all files in `fileTree`.
    @ObservationIgnored private var filePaths: Set<String> = []

    private static func paths(in nodes: [FileNode]) -> [String] {
        nodes.flatMap { node in node.children.map { paths(in: $0) } ?? [node.path] }
    }

    var hasUnsavedChanges: Bool { (draftText ?? openText) != openSavedText }

    private static let bookmarkDefaultsKey = "diaryFolderBookmark"

    #if os(macOS)
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
    #else
    private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = [.minimalBookmark]
    private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = []
    #endif

    /// A store for previews and screenshots: it never schedules notifications (see `init(previewFolder:)`).
    @ObservationIgnored private var isPreview = false

    #if DEBUG
    /// For previews and screenshots: a store on the example diary in `url`. It doesn't open the real diary
    /// folder or touch its bookmark, and doesn't schedule reminder notifications, so the app's real reminders
    /// are left alone.
    init(previewFolder url: URL) {
        isPreview = true
        folderURL = url
        // Read straight away, so previews show the example diary at once.
        apply(Self.scanFolder(url, cache: [:]) { _, _ in })
    }
    #endif

    /// The app's store. Siri and Shortcuts use it too (see `DiaryIntents`), so they work on the same folder and
    /// open file as the window, also when the app was started in the background just to run a shortcut.
    static let shared: DiaryStore = {
        #if DEBUG
        // For the App Store screenshots: the example diary instead of the real folder (see `GuideScreenshots`).
        if ProcessInfo.processInfo.arguments.contains(appStoreScreenshotsArgument) {
            return appStoreScreenshotsStore()
        }
        #endif
        return DiaryStore()
    }()

    init() {
        ReminderNotifications.delegate.onOpen = { [weak self] path in
            self?.notificationOpenPath = path
        }
        UNUserNotificationCenter.current().delegate = ReminderNotifications.delegate
        restoreFolder()
    }

    /// Writes the coming days' reminders and to-dos for the widget and Siri (see `AgendaSnapshot`), once the
    /// lists have stopped changing for a moment, and only after the whole folder has been read.
    private func scheduleAgendaSnapshot() {
        guard !isPreview else { return }
        agendaTask?.cancel()
        agendaTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !isLoadingFolder else { return }
            AgendaSnapshot.save(AgendaSnapshot.make(reminders: reminders, todos: todos))
        }
    }
    @ObservationIgnored private var agendaTask: Task<Void, Never>?

    // MARK: - Shortcuts

    enum ShortcutError: LocalizedError {
        case noFolder

        var errorDescription: String? {
            String(localized: "Open Dagenes and choose your diary folder first.")
        }
    }

    /// Adds `line` at the end of the day entry for `date` (creating it if needed) and saves it. If that entry is
    /// open in the editor, it's added there, so nothing typed is lost.
    func appendToEntry(for date: Date, line: String) throws {
        guard let folderURL else { throw ShortcutError.noFolder }
        let path = Self.key(for: date) + ".md"
        if openPath == path, openLoadError == nil {
            commitDraft()
            openText = Self.appending(line, to: openText)
            saveOpenEntryIfNeeded()
            return
        }
        let url = folderURL.appending(path: path)
        var text = ""
        if CoordinatedFiles.exists(url) {
            let data = try CoordinatedFiles.data(at: url, waitingForDownload: true)
            text = String(decoding: data, as: UTF8.self)
        }
        text = Self.appending(line, to: text)
        try CoordinatedFiles.write(text, to: url)
        entryKeys.insert(Self.key(for: date))
        let found = DiaryTask.tasks(in: text, path: path, entryDate: Self.entryDate(forPath: path))
        tasksByPath[path] = found.isEmpty ? nil : found
    }

    /// `text` with `line` added on a line of its own at the end.
    private nonisolated static func appending(_ line: String, to text: String) -> String {
        if text.isEmpty { return line + "\n" }
        return text + (text.hasSuffix("\n") ? "" : "\n") + line + "\n"
    }

    /// Updates the reminder notifications, once the reminders have stopped changing for a moment
    /// (they change with every checkbox typed in the editor).
    private func scheduleNotifications() {
        guard !isPreview else { return }
        notificationTask?.cancel()
        let reminders = reminders
        notificationTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await ReminderNotifications.schedule(reminders)
        }
    }

    // MARK: - Spotlight

    /// Indexes the day pages and notes for Spotlight in the background (see `SpotlightIndexer`). Also called
    /// when the lock is turned on or off, as the text is only indexed while it's off.
    func updateSpotlight() {
        guard let folderURL, !isPreview else { return }
        spotlightTask?.cancel()
        let entryPaths = entryKeys.map { $0 + ".md" }
        let includesText = !AppLock.shared.isEnabled
        spotlightTask = Task.detached(priority: .background) {
            // Day pages and notes, at the top and in subfolders; not the templates.
            let topLevel = ((try? FileManager.default.contentsOfDirectory(atPath: folderURL.path(percentEncoded: false))) ?? [])
                .compactMap(CoordinatedFiles.visibleName)
                .filter { $0.lowercased().hasSuffix(".md") && DiaryStore.entryKey(forPath: $0) == nil }
            let paths = entryPaths + topLevel + DiaryStore.markdownPathsInSubfolders(of: folderURL)
                .filter { !DiaryTemplates.contains($0) }
            await SpotlightIndexer.update(folderURL: folderURL, paths: Array(Set(paths)).sorted(), includesText: includesText)
        }
    }

    // MARK: - Templates

    /// The names of the templates (see `DiaryTemplates`).
    var templateNames: [String] {
        folderURL.map(DiaryTemplates.names(in:)) ?? []
    }

    /// A template's text with its placeholders filled in for the open file, including the day's events,
    /// place and weather if it asks for them (which can take a few seconds).
    func filledTemplate(named name: String) async -> String? {
        guard let folderURL, let template = DiaryTemplates.text(named: name, in: folderURL) else { return nil }
        let path = openPath ?? ""
        let date = Self.entryDate(forPath: path) ?? .now
        let title = Self.entryDate(forPath: path) == nil
            ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            : date.formatted(date: .long, time: .omitted)
        let extra = await DayContext.values(for: template, date: date)
        return DiaryTemplates.fill(template, title: title, date: date, extra: extra)
    }

    /// Writes the built-in templates to the `Templates` folder (the ones that aren't there yet), so they can
    /// be changed. Returns the path of the daily template.
    func createTemplateFiles() -> String? {
        guard let folderURL else { return nil }
        let templatesURL = folderURL.appending(path: DiaryTemplates.folder)
        do {
            try CoordinatedFiles.createDirectory(templatesURL)
            for (name, text) in DiaryTemplates.builtIn {
                let url = templatesURL.appending(path: name + ".md")
                if !CoordinatedFiles.exists(url) {
                    try CoordinatedFiles.write(text, to: url, overwriting: false)
                }
            }
        } catch {
            errorMessage = "Could not create the templates: \(error.localizedDescription)"
            return nil
        }
        fileTree = FileNode.tree(in: folderURL)
        return DiaryTemplates.folder + "/" + DiaryTemplates.dailyName + ".md"
    }

    // MARK: - Looking back

    /// The text of a Markdown file, or `nil` if it can't be read. For the open file, the text in the editor.
    func text(forPath path: String) -> String? {
        if path == openPath, openLoadError == nil {
            return openText
        }
        return try? loadText(atPath: path)
    }

    /// The entries written on the same day as `date` in earlier years, newest first.
    func entriesOnThisDay(_ date: Date) -> [ReviewDay] {
        let key = Self.key(for: date)
        let monthAndDay = key.dropFirst(4)
        return entryKeys
            .filter { $0.dropFirst(4) == monthAndDay && $0 < key }
            .sorted(by: >)
            .compactMap(reviewDay(forKey:))
    }

    /// The day entries in a week or month, in order.
    func reviewDays(for review: DiaryReview) -> [ReviewDay] {
        review.dayKeys.filter(entryKeys.contains).compactMap(reviewDay(forKey:))
    }

    private func reviewDay(forKey key: String) -> ReviewDay? {
        guard let date = Self.date(forKey: key) else { return nil }
        let text = self.text(forPath: key + ".md") ?? ""
        return ReviewDay(
            key: key,
            date: date,
            wordCount: text.split { $0.isWhitespace }.count,
            firstLine: summaryLine(of: text)
        )
    }

    /// The tasks of a week or month: written in it, or due in it.
    func tasks(for review: DiaryReview) -> [DiaryTask] {
        (reminders + todos).filter(review.contains)
    }

    /// The tags used in the given files, most used first, with how many of the files use each.
    func tagCounts(inPaths paths: [String]) -> [TagSummary] {
        DiaryTags.summaries(of: tagsByPath.filter { paths.contains($0.key) })
    }

    /// The files that use a tag (without `#`): day entries oldest first, then notes by path.
    func paths(withTag tag: String) -> [String] {
        let tag = tag.lowercased()
        return tagsByPath
            .filter { $0.value.contains { $0.lowercased() == tag } }
            .map(\.key)
            .sorted { (Self.entryKey(forPath: $0) == nil ? 1 : 0, $0) < (Self.entryKey(forPath: $1) == nil ? 1 : 0, $1) }
    }

    /// Images whose name starts with a day of the week or month (as pasted images are named), in order.
    func imagePaths(for review: DiaryReview) -> [String] {
        let days = Set(review.dayKeys)
        return filePaths
            .filter { path in
                FileNode.kind(forFileName: path) == .image
                    && days.contains(String((path as NSString).lastPathComponent.prefix(10)))
            }
            .sorted()
    }

    /// Whether the review note of a week or month has been written.
    func hasReviewNote(for review: DiaryReview) -> Bool {
        review.notePath.map(filePaths.contains) ?? false
    }

    /// The review note of a week or month: creates it from its template if it doesn't exist yet.
    /// Returns its path, or `nil` if that failed (the reason is shown to the user).
    func reviewNote(for review: DiaryReview) -> String? {
        guard let folderURL, let path = review.notePath else { return nil }
        let url = folderURL.appending(path: path)
        if CoordinatedFiles.exists(url) {
            return path
        }
        let template = review.templateName.flatMap { DiaryTemplates.text(named: $0, in: folderURL) } ?? "# {{title}}\n\n"
        let text = DiaryTemplates.fill(template, title: review.title, date: review.interval?.start ?? .now)
        do {
            try CoordinatedFiles.createDirectory(url.deletingLastPathComponent())
            try CoordinatedFiles.write(text, to: url, overwriting: false)
        } catch {
            errorMessage = "Could not create the review: \(error.localizedDescription)"
            return nil
        }
        fileTree = FileNode.tree(in: folderURL)
        updateTags(forPath: path, text: text)
        return path
    }

    /// Flips the checkbox on `line` of any file (for continuous reading) and saves it.
    func toggleTask(atLine line: Int, inPath path: String) {
        if path == openPath {
            toggleOpenEntryTask(atLine: line)
            return
        }
        guard let text = try? loadText(atPath: path), let updated = DiaryTask.toggling(line: line, in: text) else { return }
        saveText(updated, atPath: path)
    }

    /// The folder new project notes are created in.
    static let projectsFolder = "Projects"

    /// Creates a note for a new project, `Projects/<name>.md`, from the `Project` template, tagged
    /// `#project/<name>`. Returns its path, or `nil` if that failed (the reason is shown to the user).
    func createProject(named rawName: String) -> String? {
        guard let folderURL else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else {
            errorMessage = "“\(rawName)” can't be used as a project name."
            return nil
        }
        let tagName = DiaryTemplates.tagName(forProject: name)
        let template = DiaryTemplates.text(named: DiaryTemplates.projectName, in: folderURL) ?? ""
        var text = DiaryTemplates.fill(template, title: name, date: .now, project: tagName)
        // A changed template might not have the tag, which is what makes the note a project.
        if !DiaryTags.tags(inMarkdown: text).contains(where: { DiaryTask.projectName(fromTag: $0)?.lowercased() == tagName.lowercased() }) {
            text = "#project/\(tagName)\n\n" + text
        }
        let projectsURL = folderURL.appending(path: Self.projectsFolder)
        let path = Self.projectsFolder + "/" + name + ".md"
        do {
            try CoordinatedFiles.createDirectory(projectsURL)
            guard !CoordinatedFiles.exists(folderURL.appending(path: path)) else {
                errorMessage = "There's already a project note named “\(name)”."
                return nil
            }
            try CoordinatedFiles.write(text, to: folderURL.appending(path: path), overwriting: false)
        } catch {
            errorMessage = "Could not create the project: \(error.localizedDescription)"
            return nil
        }
        fileTree = FileNode.tree(in: folderURL)
        let found = DiaryTask.tasks(in: text, path: path, entryDate: nil)
        tasksByPath[path] = found.isEmpty ? nil : found
        updateTags(forPath: path, text: text)
        return path
    }

    // MARK: - Folder access

    /// Starts using `url` as the diary folder and remembers it for future launches.
    func setFolder(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else {
            errorMessage = "Could not get access to the folder “\(url.lastPathComponent)”."
            return
        }
        do {
            let bookmark = try url.bookmarkData(
                options: Self.bookmarkCreationOptions,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkDefaultsKey)
        } catch {
            errorMessage = "Could not remember the folder: \(error.localizedDescription)"
        }
        // Before the folder is read, so the guide is in the file list straight away.
        UserGuide.install(in: url)
        useFolder(url)
    }

    private func restoreFolder() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkDefaultsKey) else { return }
        do {
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: Self.bookmarkResolutionOptions,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            guard url.startAccessingSecurityScopedResource() else { return }
            if isStale, let fresh = try? url.bookmarkData(
                options: Self.bookmarkCreationOptions,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                UserDefaults.standard.set(fresh, forKey: Self.bookmarkDefaultsKey)
            }
            useFolder(url)
        } catch {
            UserDefaults.standard.removeObject(forKey: Self.bookmarkDefaultsKey)
        }
    }


    /// Switches to a folder whose security scope has already been started.
    /// Access is kept for the app's lifetime and only released when switching to another folder.
    private func useFolder(_ url: URL) {
        saveOpenEntryIfNeeded()
        if let folderURL, folderURL != url {
            folderURL.stopAccessingSecurityScopedResource()
        }
        folderURL = url
        taskCache = [:]
        isLoadingFolder = true
        loadingProgress = (0, 0)
        refreshEntries()
        loadFavorites()
        if let openPath {
            loadOpenFile(atPath: openPath)
        }
        watchFolder(url)
    }

    /// Starts listening for changes to files in the diary folder made elsewhere: on another device (when iCloud
    /// brings a new version) or in another app. The lists, calendar, tags and reminders then follow by themselves.
    private func watchFolder(_ url: URL) {
        if let folderWatcher {
            NSFileCoordinator.removeFilePresenter(folderWatcher)
        }
        folderWatcher = nil
        guard !isPreview else { return }
        let watcher = FolderWatcher(url: url) { [weak self] in
            self?.scheduleChangeRefresh()
        }
        NSFileCoordinator.addFilePresenter(watcher)
        folderWatcher = watcher
    }

    /// Reads changed files a moment after the last change, as iCloud often delivers several files at once.
    private func scheduleChangeRefresh() {
        changeRefreshTask?.cancel()
        changeRefreshTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            refreshEntries()
            refreshOpenFileFromDisk()
            loadFavorites()
        }
    }

    /// When the app comes back to the front: takes in everything changed meanwhile (on another device), in all
    /// files, and fetches newer versions from iCloud.
    func refreshAfterReturning() {
        refreshEntries()
        refreshOpenFileFromDisk()
        loadFavorites()
    }

    // MARK: - Open file

    /// Shows the entry for `date` in the editor, saving any unsaved changes to the previous file first.
    func open(_ date: Date) {
        open(path: Self.key(for: date) + ".md")
    }

    /// Shows the Markdown file at `path` (relative to the diary folder) in the editor,
    /// saving any unsaved changes to the previous file first.
    func open(path: String) {
        saveOpenEntryIfNeeded()
        loadOpenFile(atPath: path)
    }

    private func loadOpenFile(atPath path: String) {
        draftText = nil
        freshnessTask?.cancel()
        isUpdatingOpenFile = false
        do {
            var text = try loadText(atPath: path)
            // Versions left by iCloud when the file was changed on two devices at once are merged in first.
            if let url = fileURL(forPath: path), CoordinatedFiles.exists(url),
               let resolved = try? CoordinatedFiles.resolveConflicts(at: url) {
                text = resolved.text
                noteConflicts(resolved.hasConflicts, inPath: path)
            }
            openText = text
            openSavedText = text
            openLoadError = nil
        } catch {
            openText = ""
            openSavedText = ""
            openLoadError = error.localizedDescription
        }
        openPath = path
        updateOpenFileFromICloud()
    }

    /// If iCloud has a newer version of the open file (changed on another device), fetches it and shows it.
    /// Meanwhile `isUpdatingOpenFile` is true. Gives up waiting after 15 seconds (e.g. without a network), so
    /// the file can still be edited; anything changed elsewhere is then merged in when saving.
    private func updateOpenFileFromICloud() {
        guard let openPath, openLoadError == nil, let url = fileURL(forPath: openPath),
              CoordinatedFiles.exists(url), !CoordinatedFiles.isLatest(url)
        else { return }
        CoordinatedFiles.startDownloading(url)
        isUpdatingOpenFile = true
        freshnessTask?.cancel()
        freshnessTask = Task { [self] in
            for _ in 0..<15 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, self.openPath == openPath else { return }
                if CoordinatedFiles.isLatest(url) { break }
            }
            guard !Task.isCancelled, self.openPath == openPath else { return }
            isUpdatingOpenFile = false
            refreshOpenFileFromDisk(fetchingLatest: false)
        }
    }

    /// Takes in changes made to the open file elsewhere (on another device, or in another app), e.g. when the
    /// app comes back to the front. Without unsaved typing the file is simply reloaded; with it, both are merged.
    func refreshOpenFileFromDisk(fetchingLatest: Bool = true) {
        guard let openPath, openLoadError == nil, let url = fileURL(forPath: openPath), CoordinatedFiles.exists(url) else { return }
        commitDraft()
        if let resolved = try? CoordinatedFiles.resolveConflicts(at: url) {
            noteConflicts(resolved.hasConflicts, inPath: openPath)
        }
        if let disk = try? CoordinatedFiles.string(at: url), disk != openSavedText {
            if hasUnsavedChanges {
                let merged = TextMerge.merge(base: openSavedText, local: openText, other: disk)
                openSavedText = disk
                openText = merged.text
                noteConflicts(merged.hasConflicts, inPath: openPath)
                saveOpenEntryIfNeeded()
            } else {
                openSavedText = disk
                openText = disk
            }
        }
        if fetchingLatest {
            updateOpenFileFromICloud()
        }
    }

    private func noteConflicts(_ hasConflicts: Bool, inPath path: String) {
        guard hasConflicts else { return }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        syncNotice = String(localized: "“\(name)” was changed on two devices at once. Both versions are kept in the file, marked with ⚠️ – keep the one you want and delete the rest.")
    }

    func saveOpenEntryIfNeeded() {
        commitDraft()
        // Never write if loading failed, so a broken read can't overwrite the file with an empty entry.
        guard let openPath, openLoadError == nil, hasUnsavedChanges else { return }
        var text = openText
        // Changed elsewhere since it was loaded (e.g. on another device)? Then merge instead of writing over it.
        if let url = fileURL(forPath: openPath), CoordinatedFiles.exists(url),
           let disk = try? CoordinatedFiles.string(at: url), disk != openSavedText {
            let merged = TextMerge.merge(base: openSavedText, local: text, other: disk)
            text = merged.text
            if openText != text {
                openText = text
            }
            noteConflicts(merged.hasConflicts, inPath: openPath)
        }
        if saveText(text, atPath: openPath) {
            openSavedText = text
        }
    }

    /// Flips the checkbox on `line` of the open entry and saves right away.
    func toggleOpenEntryTask(atLine line: Int) {
        changeOpenEntryTask(atLine: line) { DiaryTask.toggling(line: $0, in: $1) }
    }

    private func changeOpenEntryTask(atLine line: Int, using change: (Int, String) -> String?) {
        // Include what was typed in the last moment, so the line numbers match and nothing is lost.
        commitDraft()
        guard openLoadError == nil, let updated = change(line, openText) else { return }
        openText = updated
        saveOpenEntryIfNeeded()
    }

    /// Flips a checkbox from the task lists and saves its file.
    /// If the file is open in the editor, the editor's text is updated too.
    func toggle(_ task: DiaryTask) {
        change(task) { DiaryTask.toggling(line: $0, in: $1) }
    }

    /// Sets a task's status (open, in progress, done, cancelled) from the task lists and saves its file.
    func setStatus(_ status: DiaryTask.Status, of task: DiaryTask) {
        change(task) { DiaryTask.setting(status, line: $0, in: $1) }
    }

    /// Moves a task to a new time (from the timeline) and saves its file: a reminder to `start`, a tidsrum
    /// to `start`–`end`, a due date to `start`'s day. See `DiaryTask.rescheduling`.
    func reschedule(_ task: DiaryTask, start: Date, end: Date?) {
        change(task) { DiaryTask.rescheduling(line: $0, in: $1, start: start, end: end) }
    }

    /// Changes a task's line with `change` (given the line number and the file's text) and saves its file.
    private func change(_ task: DiaryTask, using change: (Int, String) -> String?) {
        if task.path == openPath {
            // The list may be a moment behind the editor (see `commitDraft`): if lines were added or removed
            // since, find the item by its text instead of its old line number.
            commitDraft()
            let current = DiaryTask.tasks(in: openText, path: task.path, entryDate: task.entryDate)
            if current.contains(where: { $0.line == task.line && $0.title == task.title }) {
                changeOpenEntryTask(atLine: task.line, using: change)
            } else if let moved = current.first(where: { $0.title == task.title && $0.status == task.status }) {
                changeOpenEntryTask(atLine: moved.line, using: change)
            }
            return
        }
        let path = task.path
        // A newer version of the file is on its way from iCloud (changed on another device): wait for it rather
        // than change the old one and save it over the newer one.
        if let url = fileURL(forPath: path), CoordinatedFiles.exists(url) {
            if let resolved = try? CoordinatedFiles.resolveConflicts(at: url) {
                noteConflicts(resolved.hasConflicts, inPath: path)
            }
            if !CoordinatedFiles.isLatest(url) {
                CoordinatedFiles.startDownloading(url)
                downloadMissingFiles()
                let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                errorMessage = String(localized: "“\(name)” is being updated from iCloud – it was changed on another device. Try again in a moment.")
                return
            }
        }
        do {
            let text = try loadText(atPath: path)
            // Make sure the file still has this item on that line, in case it was edited elsewhere.
            let current = DiaryTask.tasks(in: text, path: path, entryDate: task.entryDate)
            guard current.contains(where: { $0.line == task.line && $0.title == task.title }),
                  let updated = change(task.line, text)
            else {
                tasksByPath[path] = current
                errorMessage = "\(path) has changed since it was read. The lists have been refreshed; please try again."
                return
            }
            saveText(updated, atPath: path)
        } catch {
            errorMessage = "Could not read \(path): \(error.localizedDescription)"
        }
    }

    // MARK: - Entries

    /// Rescans the folder for `yyyy-MM-dd.md` files, collects the checkbox items in day entries and
    /// in Markdown files in subfolders, and rebuilds the file tree.
    func refreshEntries(downloadingMissingFiles downloadsMissingFiles: Bool = true) {
        guard let folderURL else {
            entryKeys = []
            tasksByPath = [:]
            fileTree = []
            isLoadingFolder = false
            return
        }
        // Reading thousands of files takes a while, so it's done in the background; the window stays responsive
        // (showing progress the first time, see `isLoadingFolder`). Only the newest refresh is applied.
        refreshGeneration += 1
        let generation = refreshGeneration
        let cache = taskCache
        Task {
            let scan = await Task.detached(priority: .userInitiated) {
                Self.scanFolder(folderURL, cache: cache) { done, total in
                    Task { @MainActor in
                        guard generation == self.refreshGeneration else { return }
                        self.loadingProgress = (done, total)
                    }
                }
            }.value
            guard generation == refreshGeneration, folderURL == self.folderURL else { return }
            apply(scan)
            isLoadingFolder = false
            indexTags()
            updateSpotlight()
            if downloadsMissingFiles {
                downloadMissingFiles()
            }
        }
    }

    /// What reading the diary folder found (see `scanFolder`).
    private struct FolderScan: Sendable {
        var entryKeys: Set<String>
        var fileTree: [FileNode]
        var tasksByPath: [String: [DiaryTask]]
        var taskCache: [String: (modified: Date, tasks: [DiaryTask])]
    }

    /// Lists the day entries and files in `folderURL` and finds the checkbox items in every Markdown file that
    /// has them. Files unchanged since `cache` was made aren't read again. Runs in the background and reports
    /// how many files it has gone through with `progress`.
    nonisolated private static func scanFolder(
        _ folderURL: URL,
        cache: [String: (modified: Date, tasks: [DiaryTask])],
        progress: @Sendable (_ done: Int, _ total: Int) -> Void
    ) -> FolderScan {
        // Files only in iCloud are listed under their real names, so their days show up before they're here.
        let names = Set(((try? FileManager.default.contentsOfDirectory(atPath: folderURL.path(percentEncoded: false))) ?? [])
            .compactMap(CoordinatedFiles.visibleName))
        let entryKeys = Set(names.compactMap(entryKey(forPath:)))
        let fileTree = FileNode.tree(in: folderURL)

        let paths = entryKeys.map { $0 + ".md" } + markdownPathsInSubfolders(of: folderURL).filter(isTaskSource)
        progress(0, paths.count)

        // The files are read several at a time, spread over the processor's cores; each result goes in its
        // own slot, so they can be put together in order afterwards.
        let results = ScanResults(count: paths.count)
        DispatchQueue.concurrentPerform(iterations: paths.count) { index in
            let path = paths[index]
            let url = folderURL.appending(path: path)
            let modified = CoordinatedFiles.modificationDate(url)
            let found: [DiaryTask]?
            // Unchanged since it was last read: reuse what was found then, so refreshing is quick.
            if let modified, let cached = cache[path], cached.modified == modified {
                found = cached.tasks
            } else if let text = CoordinatedFiles.stringForIndexing(at: url) {
                found = DiaryTask.tasks(in: text, path: path, entryDate: entryDate(forPath: path))
            } else {
                // Still in iCloud: picked up once it's been downloaded.
                found = nil
            }
            let done = results.store(index: index, modified: modified, tasks: found)
            if done % 50 == 0 {
                progress(done, paths.count)
            }
        }

        var tasks: [String: [DiaryTask]] = [:]
        var newCache: [String: (modified: Date, tasks: [DiaryTask])] = [:]
        for (index, result) in results.all.enumerated() {
            guard let found = result.tasks else { continue }
            if let modified = result.modified {
                newCache[paths[index]] = (modified, found)
            }
            if !found.isEmpty {
                tasks[paths[index]] = found
            }
        }
        progress(paths.count, paths.count)
        return FolderScan(entryKeys: entryKeys, fileTree: fileTree, tasksByPath: tasks, taskCache: newCache)
    }

    /// Takes in what `scanFolder` found, only changing what's different, so the lists, calendar and reminder
    /// notifications aren't redone for nothing.
    private func apply(_ scan: FolderScan) {
        if scan.entryKeys != entryKeys {
            entryKeys = scan.entryKeys
        }
        if scan.fileTree != fileTree {
            fileTree = scan.fileTree
        }
        taskCache = scan.taskCache
        // The open file's items are taken from the editor's text when the lists are made (`updateTaskLists`).
        if scan.tasksByPath != tasksByPath {
            tasksByPath = scan.tasksByPath
        }
    }

    /// Downloads the diary's Markdown files that are only in iCloud, in the background, then refreshes the lists
    /// (and the open file, if it was waiting for its download). Gives up after a few minutes, e.g. when offline.
    private func downloadMissingFiles() {
        guard let folderURL else { return }
        downloadTask?.cancel()
        downloadTask = Task { [self] in
            var isWaiting = false
            for _ in 0..<60 {
                let missing = await Task.detached(priority: .utility) {
                    CoordinatedFiles.downloadMissingTextFiles(in: folderURL)
                }.value
                guard !Task.isCancelled, folderURL == self.folderURL else { return }
                if missing == 0 {
                    if isWaiting {
                        refreshEntries(downloadingMissingFiles: false)
                        if let openPath, openLoadError != nil {
                            loadOpenFile(atPath: openPath)
                        } else {
                            refreshOpenFileFromDisk()
                        }
                    }
                    return
                }
                isWaiting = true
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
            }
        }
    }

    /// Paths (relative to the diary folder) of all `.md` files in subfolders, at any depth. Hidden folders are skipped.
    nonisolated static func markdownPathsInSubfolders(of folderURL: URL) -> [String] {
        let subfolders = ((try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

        var paths: [String] = []
        // A file and its iCloud placeholder can both be there while it's being downloaded: count it once.
        var seenPaths: Set<String> = []
        for subfolder in subfolders {
            // Hidden files aren't skipped by the enumerator, so iCloud placeholders (`.name.md.icloud`) are found.
            let enumerator = FileManager.default.enumerator(
                at: subfolder,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants]
            )
            while let found = enumerator?.nextObject() as? URL {
                guard let name = CoordinatedFiles.visibleName(found.lastPathComponent) else {
                    if (try? found.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        enumerator?.skipDescendants()
                    }
                    continue
                }
                let url = found.deletingLastPathComponent().appending(path: name)
                guard url.pathExtension.lowercased() == "md" else { continue }
                let relative = url.standardizedFileURL.path(percentEncoded: false)
                    .dropFirst(folderURL.standardizedFileURL.path(percentEncoded: false).count)
                let path = String(relative.drop { $0 == "/" })
                if seenPaths.insert(path).inserted {
                    paths.append(path)
                }
            }
        }
        return paths
    }

    /// Whether checkbox items in the file at `path` appear in the task lists:
    /// day entries in the diary folder, and any Markdown file in a subfolder except the templates.
    nonisolated static func isTaskSource(_ path: String) -> Bool {
        guard path.lowercased().hasSuffix(".md"), !DiaryTemplates.contains(path) else { return false }
        return entryKey(forPath: path) != nil || path.contains("/")
    }

    /// The day for a day entry's path (`"2026-11-24.md"`), or `nil` for other files.
    nonisolated static func entryDate(forPath path: String) -> Date? {
        entryKey(forPath: path).flatMap(date(forKey:))
    }

    func hasEntry(for date: Date) -> Bool {
        entryKeys.contains(Self.key(for: date))
    }

    /// Returns the text of the Markdown file at `path`, or an empty string if it doesn't exist yet.
    private func loadText(atPath path: String) throws -> String {
        guard let url = fileURL(forPath: path), CoordinatedFiles.exists(url) else { return "" }
        // A file still in iCloud throws, so the editor shows that it's downloading and won't save over it.
        return try CoordinatedFiles.string(at: url)
    }

    /// Writes the Markdown file at `path`. For day entries, an empty (or whitespace-only) entry removes
    /// the file; notes are always written, so clearing a note never deletes it.
    /// Returns `false` if saving failed (the error is shown to the user).
    @discardableResult
    private func saveText(_ text: String, atPath path: String) -> Bool {
        guard let url = fileURL(forPath: path) else { return false }
        let key = Self.entryKey(forPath: path)
        do {
            if let key, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                    try CoordinatedFiles.remove(url)
                }
                entryKeys.remove(key)
                tasksByPath[path] = nil
                updateTags(forPath: path, text: nil)
            } else {
                try CoordinatedFiles.write(text, to: url)
                if let key {
                    entryKeys.insert(key)
                }
                if Self.isTaskSource(path) {
                    let found = DiaryTask.tasks(in: text, path: path, entryDate: Self.entryDate(forPath: path))
                    tasksByPath[path] = found.isEmpty ? nil : found
                }
                updateTags(forPath: path, text: text)
            }
            return true
        } catch {
            errorMessage = "Could not save \(path): \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Favorites

    /// Where this device kept its favorites before they were kept in the diary folder; moved into the folder's
    /// list the first time (see `loadFavorites`).
    private static let favoritesDefaultsKey = "favoriteFiles"
    /// The favorites list in the diary folder: one path per line. In a hidden folder, so it isn't shown as a file
    /// (and Obsidian leaves it alone), but it syncs with iCloud like the rest, so every device using the same
    /// diary shows the same favorites.
    private static let favoritesPath = ".dagenes/Favorites.txt"

    /// Files pinned to the top of the files panel, as paths relative to the diary folder, in the order shown.
    private(set) var favorites: [String] = []

    /// Reads the favorites from the diary folder: when it's opened, and when it changed (e.g. on another device).
    private func loadFavorites() {
        guard !isPreview else { return }
        guard let folderURL else {
            favorites = []
            return
        }
        let url = folderURL.appending(path: Self.favoritesPath)
        guard CoordinatedFiles.exists(url) else {
            // No list in this folder yet: start it with the favorites this device had, if any.
            let earlier = UserDefaults.standard.stringArray(forKey: Self.favoritesDefaultsKey) ?? []
            UserDefaults.standard.removeObject(forKey: Self.favoritesDefaultsKey)
            favorites = earlier
            if !earlier.isEmpty {
                saveFavorites()
            }
            return
        }
        // Only in iCloud for now: it's read when it arrives (the folder watcher sees it).
        guard CoordinatedFiles.isDownloaded(url) else {
            CoordinatedFiles.startDownloading(url)
            return
        }
        // Changed on two devices at once: keep the favorites from both.
        _ = try? CoordinatedFiles.resolveConflicts(at: url)
        guard let text = try? CoordinatedFiles.string(at: url) else { return }
        let list = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // Each path once, in the order first listed (a merge may repeat one).
        var seen: Set<String> = []
        let unique = list.filter { seen.insert($0).inserted }
        if unique != favorites {
            favorites = unique
        }
    }

    /// Writes the favorites to the diary folder.
    private func saveFavorites() {
        guard !isPreview, let folderURL else { return }
        let url = folderURL.appending(path: Self.favoritesPath)
        do {
            try CoordinatedFiles.createDirectory(url.deletingLastPathComponent())
            try CoordinatedFiles.write(favorites.map { $0 + "\n" }.joined(), to: url)
        } catch {
            errorMessage = "Could not save the favorites: \(error.localizedDescription)"
        }
    }

    /// Favorites whose file still exists (a file may have been moved or deleted outside the app).
    /// Checked against the file tree rather than the disk, so it's cheap to ask for on every redraw.
    var existingFavorites: [String] {
        favorites.filter { filePaths.contains($0) }
    }

    func isFavorite(_ path: String) -> Bool {
        favorites.contains(path)
    }

    /// Pins a file to the favorites (at the end), or unpins it if it's already there.
    func toggleFavorite(_ path: String) {
        loadFavorites()
        if let index = favorites.firstIndex(of: path) {
            favorites.remove(at: index)
        } else {
            favorites.append(path)
        }
        saveFavorites()
    }

    // MARK: - New notes

    /// Creates an empty note named "Untitled.md" (or "Untitled 2.md", …) in `folder`, a path relative to the
    /// diary folder (`""` for the diary folder itself). Returns the new note's path, or `nil` if that failed.
    func createNote(inFolder folder: String) -> String? {
        guard let folderURL else { return nil }
        let targetFolderURL = folder.isEmpty ? folderURL : folderURL.appending(path: folder)
        let name = Self.unusedFileName(baseName: String(localized: "Untitled"), fileExtension: "md", in: targetFolderURL)
        let path = folder.isEmpty ? name : folder + "/" + name
        do {
            try CoordinatedFiles.write(Data(), to: targetFolderURL.appending(path: name), overwriting: false)
        } catch {
            errorMessage = "Could not create a new note: \(error.localizedDescription)"
            return nil
        }
        fileTree = FileNode.tree(in: folderURL)
        return path
    }

    // MARK: - Renaming notes

    /// Renames the Markdown note at `path` (relative to the diary folder) to `newName`, keeping it in the same folder.
    /// `newName` may include or leave out `.md`. Returns the note's new path, or `nil` if renaming failed
    /// (the reason is shown to the user). If the note is open in the editor, it stays open under its new name.
    func renameNote(at path: String, to newName: String) -> String? {
        guard let folderURL else { return nil }
        var name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasSuffix(".md") {
            name = String(name.dropLast(3)).trimmingCharacters(in: .whitespaces)
        }
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else {
            errorMessage = "“\(newName)” can't be used as a file name."
            return nil
        }

        let folder = (path as NSString).deletingLastPathComponent
        let newPath = folder.isEmpty ? name + ".md" : folder + "/" + name + ".md"
        guard newPath != path else { return path }

        let oldURL = folderURL.appending(path: path)
        let newURL = folderURL.appending(path: newPath)
        // On a case-insensitive disk, "todos.md" → "Todos.md" is the same file, so that's not a clash.
        let isOnlyCaseChange = newPath.lowercased() == path.lowercased()
        if !isOnlyCaseChange, CoordinatedFiles.exists(newURL) {
            errorMessage = "There's already a file named “\(name).md” in this folder."
            return nil
        }

        let isOpen = openPath == path
        if isOpen {
            saveOpenEntryIfNeeded()
        }
        do {
            try CoordinatedFiles.move(oldURL, to: newURL)
        } catch {
            errorMessage = "Could not rename “\((path as NSString).lastPathComponent)”: \(error.localizedDescription)"
            return nil
        }
        if isOpen {
            openPath = newPath
        }
        if let index = favorites.firstIndex(of: path) {
            favorites[index] = newPath
            saveFavorites()
        }

        // Keep the task lists, calendar marks and file tree in step with the new name.
        tasksByPath[path] = nil
        let renamedTags = tagsByPath[path]
        updateTags(forPath: path, text: nil)
        if let renamedTags {
            tagsByPath[newPath] = renamedTags
            tags = DiaryTags.summaries(of: tagsByPath)
        }
        if let key = Self.entryKey(forPath: path) {
            entryKeys.remove(key)
        }
        if let key = Self.entryKey(forPath: newPath) {
            entryKeys.insert(key)
        }
        if Self.isTaskSource(newPath), let text = try? CoordinatedFiles.string(at: newURL) {
            let found = DiaryTask.tasks(in: text, path: newPath, entryDate: Self.entryDate(forPath: newPath))
            tasksByPath[newPath] = found.isEmpty ? nil : found
        }
        fileTree = FileNode.tree(in: folderURL)
        return newPath
    }

    // MARK: - Images

    /// Saves image data in the diary folder under a name not yet in use, and returns that file name.
    func saveImage(_ data: Data, baseName: String, fileExtension: String) -> String? {
        guard let folderURL else { return nil }
        let name = Self.unusedFileName(baseName: baseName, fileExtension: fileExtension, in: folderURL)
        do {
            try CoordinatedFiles.write(data, to: folderURL.appending(path: name), overwriting: false)
            fileTree = FileNode.tree(in: folderURL)
            return name
        } catch {
            errorMessage = "Could not save the image \(name): \(error.localizedDescription)"
            return nil
        }
    }

    /// Copies an image file into the diary folder as `baseName` plus the file's own extension,
    /// and returns the new file name. Images that are already directly in the diary folder aren't copied again.
    func addImageFile(at url: URL, baseName: String) -> String? {
        guard let folderURL else { return nil }
        if url.deletingLastPathComponent().standardizedFileURL.path == folderURL.standardizedFileURL.path {
            return url.lastPathComponent
        }
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer { if isAccessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try CoordinatedFiles.data(at: url, waitingForDownload: true)
            return saveImage(data, baseName: baseName, fileExtension: url.pathExtension.lowercased())
        } catch {
            errorMessage = "Could not read the image \(url.lastPathComponent): \(error.localizedDescription)"
            return nil
        }
    }

    /// `baseName.ext`, or `baseName 2.ext`, `baseName 3.ext`, … if that name is taken.
    private static func unusedFileName(baseName: String, fileExtension: String, in folderURL: URL) -> String {
        let ext = fileExtension.isEmpty ? "" : "." + fileExtension
        var name = baseName + ext
        var number = 2
        while CoordinatedFiles.exists(folderURL.appending(path: name)) {
            name = "\(baseName) \(number)\(ext)"
            number += 1
        }
        return name
    }

    /// A Markdown image link for a file in the diary folder, in the same style as the existing links:
    /// `![2026-11-27 102530123](2026-11-27%20102530123.png)`.
    nonisolated static func imageMarkdown(forFileName name: String) -> String {
        let alt = (name as NSString).deletingPathExtension
        let target = name
            .replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
        return "![\(alt)](\(target))"
    }

    /// The URL of a file in the diary folder, given its path relative to the folder.
    func fileURL(forPath path: String) -> URL? {
        folderURL?.appending(path: path)
    }

    /// The entry key for a day entry's path, e.g. `"2026-11-24.md"` → `"2026-11-24"`.
    /// Returns `nil` for anything else, including day-named files in subfolders.
    nonisolated static func entryKey(forPath path: String) -> String? {
        guard path.hasSuffix(".md") else { return nil }
        let key = String(path.dropLast(3))
        return date(forKey: key) == nil ? nil : key
    }

    /// The file name (without extension) for a date, e.g. `"2026-11-24"`.
    /// Always uses the Gregorian calendar so file names don't depend on the user's calendar setting.
    nonisolated static func key(for date: Date) -> String {
        let components = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    /// The day for a file name like `"2026-11-24"`, or `nil` if the name isn't a `yyyy-MM-dd` date.
    nonisolated static func date(forKey key: String) -> Date? {
        guard key.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { return nil }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        return Calendar(identifier: .gregorian).date(from: components)
    }
}

/// Listens for changes to the files in a folder made outside the app: by iCloud bringing a new version from
/// another device, or by another app. Changes go through file coordination, which tells every presenter.
private nonisolated final class FolderWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    /// Called on the main actor.
    private let onChange: @MainActor @Sendable () -> Void

    init(url: URL, onChange: @escaping @MainActor @Sendable () -> Void) {
        presentedItemURL = url
        self.onChange = onChange
        super.init()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    func presentedSubitemDidChange(at url: URL) {
        notify()
    }

    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
        notify()
    }

    func presentedItemDidChange() {
        notify()
    }

    private func notify() {
        let onChange = onChange
        Task { @MainActor in onChange() }
    }
}

/// The results of reading the diary's files several at a time (see `DiaryStore.scanFolder`): one slot per file,
/// filled from different threads, guarded by a lock.
private nonisolated final class ScanResults: @unchecked Sendable {
    private var results: [(modified: Date?, tasks: [DiaryTask]?)]
    private var doneCount = 0
    private let lock = NSLock()

    init(count: Int) {
        results = Array(repeating: (nil, nil), count: count)
    }

    /// Stores one file's result and returns how many files are done.
    func store(index: Int, modified: Date?, tasks: [DiaryTask]?) -> Int {
        lock.lock()
        defer { lock.unlock() }
        results[index] = (modified, tasks)
        doneCount += 1
        return doneCount
    }

    var all: [(modified: Date?, tasks: [DiaryTask]?)] {
        lock.lock()
        defer { lock.unlock() }
        return results
    }
}
