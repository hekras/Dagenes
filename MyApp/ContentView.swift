import SwiftUI
import CoreSpotlight
import UniformTypeIdentifiers

struct ContentView: View {
  let store: DiaryStore
  @Environment(\.scenePhase) private var scenePhase
  @State private var selectedDate: Date
  /// A note, image or PDF picked in the files panel. When set, it's shown instead of the selected day.
  @State private var selectedFilePath: String?
  /// Which side panels are expanded. Remembered across launches.
  /// The side panel next to the icon strip: one at a time, or none. Remembered across launches.
  @AppStorage("sidePanel") private var sidePanel: SidePanel = .calendar
  @State private var isChoosingFolder = false
  /// A heading the preview should scroll to after following a link like `Note.md#section`.
  @State private var previewScrollTarget: PreviewScrollTarget?
  /// A week, month or tag being looked back on. When set, it's shown instead of the day or file.
  @State private var review: DiaryReview?
  /// Whether the timeline (Gantt chart) is shown instead of the day, file or review.
  @State private var isShowingTimeline = false

  /// The text in the search field, and the search that was last run.
  @State private var searchText = ""
  @State private var searchedText = ""
  @State private var searchResults: [SearchFileResult] = []
  @State private var isSearching = false
  @State private var isShowingSearchResults = false
  @State private var searchTask: Task<Void, Never>?

  /// The day and file shown when the app was last used, so it opens at the same place.
  private static let lastDayKey = "lastSelectedDay"
  private static let lastFileKey = "lastOpenFilePath"

  /// Opens at the day and file shown last time, unless `day` (and `filePath`) are given, as in previews.
  /// `showsPanels` opens the panels' drawer on a narrow screen straight away (for the guide's pictures).
  init(store: DiaryStore, day: Date? = nil, filePath: String? = nil, showsPanels: Bool = false) {
    self.store = store
    _isShowingDrawer = State(initialValue: showsPanels)
    let defaults = UserDefaults.standard
    let lastDay = DiaryStore.date(forKey: defaults.string(forKey: Self.lastDayKey) ?? "") ?? .now
    _selectedDate = State(initialValue: day ?? lastDay)
    let lastFile = day == nil ? defaults.string(forKey: Self.lastFileKey) ?? "" : ""
    let file = filePath ?? lastFile
    _selectedFilePath = State(initialValue: file.isEmpty ? nil : file)
    #if DEBUG
    // For the App Store screenshots (see `GuideScreenshots`): open the panels' drawer or the timeline at launch.
    let arguments = ProcessInfo.processInfo.arguments
    if arguments.contains("-showsPanels") { _isShowingDrawer = State(initialValue: true) }
    if arguments.contains("-showsTimeline") { _isShowingTimeline = State(initialValue: true) }
    #endif
  }

  /// Picking a day (in the calendar or the task lists) switches back from a file to that day's entry.
  private var daySelection: Binding<Date> {
    Binding(
      get: { selectedDate },
      set: {
        selectedDate = $0
        selectedFilePath = nil
        review = nil
        isShowingTimeline = false
      }
    )
  }

  /// The day the open document is about: the selected day, or for a note named like a day (`2026-11-20.md`,
  /// also in a subfolder) that day. `nil` for other notes, images and PDFs.
  private var activeDocumentDate: Date? {
    guard let selectedFilePath else { return selectedDate }
    guard selectedFilePath.lowercased().hasSuffix(".md") else { return nil }
    let name = ((selectedFilePath as NSString).lastPathComponent as NSString).deletingPathExtension
    return DiaryStore.date(forKey: name)
  }

  /// The files panel only exists once a diary folder has been chosen.
  private var canShowFiles: Bool { store.folderURL != nil }

  var body: some View {
    layout
    // While the diary folder is read for the first time: a splash with how far it has come.
    .overlay {
      if store.isLoadingFolder {
        LoadingSplash(done: store.loadingProgress.done, total: store.loadingProgress.total)
          .transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.3), value: store.isLoadingFolder)
    // Save when the window closes or the app goes to the background (e.g. switching to another app),
    // without waiting for the usual auto-save a second after typing.
    .onChange(of: scenePhase) {
      if scenePhase != .active {
        store.saveOpenEntryIfNeeded()
      } else {
        // Back in front: take in what was changed on another device meanwhile, in the open file and the lists.
        store.refreshAfterReturning()
      }
    }
    // Remember the open day and file for next launch.
    .onChange(of: selectedDate) {
      UserDefaults.standard.set(DiaryStore.key(for: selectedDate), forKey: Self.lastDayKey)
    }
    .onChange(of: selectedFilePath) {
      UserDefaults.standard.set(selectedFilePath ?? "", forKey: Self.lastFileKey)
      if selectedFilePath != nil {
        review = nil
        isShowingTimeline = false
      }
    }
    .onChange(of: review) {
      if review != nil {
        isShowingTimeline = false
      }
    }
    // A page or note was chosen in Spotlight (its path is the item's identifier, see `SpotlightIndexer`).
    .onContinueUserActivity(CSSearchableItemActionType) { activity in
      if let path = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
        store.notificationOpenPath = path
      }
    }
    // A reminder notification was clicked: open the entry or note it's written in.
    .onChange(of: store.notificationOpenPath, initial: true) {
      guard let path = store.notificationOpenPath else { return }
      store.notificationOpenPath = nil
      if let date = DiaryStore.entryDate(forPath: path) {
        daySelection.wrappedValue = date
      } else {
        selectedFilePath = path
      }
    }
    .onAppear {
      // A remembered file that has since been moved or deleted falls back to the remembered day.
      if let path = selectedFilePath,
         store.fileURL(forPath: path).map({ CoordinatedFiles.exists($0) }) != true {
        selectedFilePath = nil
      }
    }
    // Tags clicked in the to-do lists search for the tag; other links open as usual.
    .environment(\.openURL, OpenURLAction { url in
      if let tag = DiaryTagLink.tag(from: url) {
        searchTag(tag)
        return .handled
      }
      return .systemAction
    })
    // Search all files when the user presses Return in the search field (on the right of the toolbar).
    #if os(macOS)
    .searchable(text: $searchText, placement: .toolbar, prompt: Text("Search all files"))
    .onSubmit(of: .search, runSearch)
    #else
    // On an iPhone turned sideways the search field is left out: it would take much of the low screen.
    // It's carried by a background view, so adding and removing it on rotation doesn't rebuild the open
    // day or file (and lose the cursor).
    .background {
      if showsSearchField {
        Color.clear
          .searchable(text: $searchText, placement: .toolbar, prompt: Text("Search all files"))
          .onSubmit(of: .search, runSearch)
      }
    }
    #endif
    .inspector(isPresented: $isShowingSearchResults) {
      SearchResultsPanel(
        query: searchedText,
        results: searchResults,
        isSearching: isSearching,
        onOpen: openSearchResult,
        onClose: { isShowingSearchResults = false }
      )
      .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
    }
    // On a narrow screen, opening something (from a panel, a link or the lists) closes the panels.
    .onChange(of: currentLocation) {
      closeDrawer()
    }
    .onChange(of: review) {
      if review != nil { closeDrawer() }
    }
    .onChange(of: isShowingTimeline) {
      if isShowingTimeline { closeDrawer() }
    }
    // Rotating or resizing to full width shows the panels side by side again.
    .onChange(of: isCompact) {
      if !isCompact { isShowingDrawer = false }
    }
    .toolbar {
      if isCompact {
        compactToolbar
      } else {
        regularToolbar
      }
    }
    .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
      switch result {
      case .success(let url):
        selectedFilePath = nil
        store.setFolder(url)
      case .failure(let error):
        store.errorMessage = error.localizedDescription
      }
    }
    .alert(
      "Something Went Wrong",
      isPresented: Binding(
        get: { store.errorMessage != nil },
        set: { if !$0 { store.errorMessage = nil } }
      )
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.errorMessage ?? "")
    }
    .alert(
      "Changed on Two Devices",
      isPresented: Binding(
        get: { store.syncNotice != nil },
        set: { if !$0 { store.syncNotice = nil } }
      )
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.syncNotice ?? "")
    }
  }

  /// The toolbar on the Mac and a full-width iPad.
  @ToolbarContentBuilder
  private var regularToolbar: some ToolbarContent {
      ToolbarItemGroup(placement: .navigation) {
        Button {
          goHome()
        } label: {
          Label("Today", systemImage: "house")
        }
        .keyboardShortcut("t", modifiers: [.command, .shift])
        .help("Go to today's entry")
      }

      // Today's reminders, in the middle of the title bar.
      ToolbarItem(placement: .principal) {
        todaysRemindersButton
      }

      ToolbarItem {
        Button {
          isChoosingFolder = true
        } label: {
          Label("Choose Diary Folder", systemImage: "folder")
        }
      }

      // On a full-width iPad (on the Mac it's in the app menu).
      #if os(iOS)
      ToolbarItem {
        Menu {
          AppLockToggle()
          AppLockNowButton()
        } label: {
          Label("Lock", systemImage: "lock")
        }
      }
      #endif

      ToolbarItem {
        Button {
          isShowingSearchResults.toggle()
        } label: {
          Label(isShowingSearchResults ? "Hide Search Results" : "Show Search Results", systemImage: "sidebar.right")
        }
        .help(isShowingSearchResults ? "Hide the search results" : "Show the search results")
      }
  }

  /// The toolbar on a narrow screen: ☰ and Today on the left, today's reminders in the middle, the rest in a menu.
  @ToolbarContentBuilder
  private var compactToolbar: some ToolbarContent {
    ToolbarItemGroup(placement: .navigation) {
      Button(action: toggleDrawer) {
        Label(isShowingDrawer ? "Hide Panels" : "Show Panels", systemImage: "line.3.horizontal")
      }
      .accessibilityHint(Text("Calendar, files, projects and tags"))

      Button(action: goHome) {
        Label("Today", systemImage: "house")
      }
    }

    ToolbarItem(placement: .principal) {
      todaysRemindersButton
    }

    ToolbarItem(placement: .primaryAction) {
      Menu {
        Button {
          isShowingSearchResults.toggle()
        } label: {
          Label(isShowingSearchResults ? "Hide Search Results" : "Show Search Results", systemImage: "magnifyingglass")
        }
        Button {
          isChoosingFolder = true
        } label: {
          Label("Choose Diary Folder", systemImage: "folder")
        }
        Divider()
        AppLockToggle()
        AppLockNowButton()
      } label: {
        Label("More", systemImage: "ellipsis.circle")
      }
    }
  }

  // MARK: - Layout

  #if os(iOS)
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  /// Compact on an iPhone turned sideways.
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  #endif
  /// On a narrow screen: whether the drawer with the icon strip and side panel is open.
  @State private var isShowingDrawer = false
  /// The width of the window, for sizing the drawer.
  @State private var layoutWidth: CGFloat = 400

  /// Whether the search field is shown: not on an iPhone turned sideways, where the screen is low.
  private var showsSearchField: Bool {
    #if os(iOS)
    verticalSizeClass != .compact
    #else
    true
    #endif
  }

  /// A narrow screen, like an iPhone's: the icon strip and side panels are then in a drawer, opened with ☰,
  /// and the open day or file gets the whole width. On the Mac and on a full-width iPad, everything is side by side.
  private var isCompact: Bool {
    #if os(iOS)
    horizontalSizeClass == .compact
    #else
    false
    #endif
  }

  @ViewBuilder
  private var layout: some View {
    if isCompact {
      ZStack(alignment: .topLeading) {
        detailArea
        drawer
      }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { layoutWidth = $0 }
    } else {
      HStack(alignment: .top, spacing: 0) {
        // The icon strip is always there, with a button for each side panel.
        panelRail
        Divider()
        sidePanelView
        detailArea
      }
    }
  }

  /// The icon strip and the side panel, sliding in from the left over the dimmed day or file.
  /// Tapping the dimmed part closes it; so does opening a day, file, review or the timeline.
  @ViewBuilder
  private var drawer: some View {
    if isShowingDrawer {
      Color.black.opacity(0.3)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(perform: closeDrawer)
        .accessibilityLabel(Text("Close Panels"))
        .accessibilityAddTraits(.isButton)
        .transition(.opacity)
      // Pinned to the left edge, with the dimmed day or file showing to its right.
      HStack(spacing: 0) {
        HStack(alignment: .top, spacing: 0) {
          panelRail
          Divider()
          sidePanelView
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.background)
        .compositingGroup()
        .shadow(radius: 10)
        Spacer(minLength: 0)
      }
      .transition(.move(edge: .leading))
    }
  }

  /// A side panel's width: its usual width, or in the drawer as wide as the screen allows (leaving a strip of
  /// the dimmed day or file to tap, to close it).
  private func panelWidth(_ width: CGFloat) -> CGFloat {
    guard isCompact else { return width }
    return max(220, layoutWidth - 44 - 1 - 36)
  }

  private func toggleDrawer() {
    withAnimation(.snappy) {
      if !isShowingDrawer, sidePanel == .none {
        sidePanel = .calendar
      }
      isShowingDrawer.toggle()
    }
  }

  private func closeDrawer() {
    guard isShowingDrawer else { return }
    withAnimation(.snappy) { isShowingDrawer = false }
  }

  /// A panel's hide button: hides the panel, or on a narrow screen closes the drawer.
  private func collapsePanel() {
    if isCompact {
      closeDrawer()
    } else {
      withAnimation { sidePanel = .none }
    }
  }

  /// The side panel picked in the icon strip, if any.
  @ViewBuilder
  private var sidePanelView: some View {
    if sidePanel == .calendar {
      calendarPanel
      Divider()
    } else if sidePanel == .projects, canShowFiles {
      ProjectsPanel(
        projects: store.projects,
        tasksInProject: { store.tasks(inProject: $0) },
        onOpen: openTask,
        onToggle: { store.toggle($0) },
        onSetStatus: { task, status in store.setStatus(status, of: task) },
        onCreateProject: { name in
          if let path = store.createProject(named: name) {
            selectedFilePath = path
          }
        },
        onCollapse: collapsePanel
      )
      .frame(width: panelWidth(300))

      Divider()
    } else if sidePanel == .tags, canShowFiles {
      TagsPanel(
        tags: store.tags,
        isIndexing: store.isIndexingTags,
        onSelect: searchTag,
        onRead: { tag in review = .tag(tag) },
        onCollapse: collapsePanel
      )
      .frame(width: panelWidth(260))

      Divider()
    } else if sidePanel == .files, canShowFiles {
      FilesPanel(
        nodes: store.fileTree,
        selectedPath: $selectedFilePath,
        onRefresh: { store.refreshEntries() },
        onCollapse: collapsePanel,
        onRename: { path, newName in renameNote(at: path, to: newName) },
        onCreateNote: { folder in store.createNote(inFolder: folder) },
        favorites: store.existingFavorites,
        onToggleFavorite: { path in store.toggleFavorite(path) }
      )
      .frame(width: panelWidth(260))

      Divider()
    }

  }

  /// The open day, file, review or timeline.
  private var detailArea: some View {
    Group {
      if store.folderURL != nil {
        detail
          // While the search results are shown, the search is highlighted in the open file.
          .environment(\.searchHighlight, isShowingSearchResults ? searchedText : "")
      } else {
        ContentUnavailableView {
          Label("No Diary Folder", systemImage: "folder")
        } description: {
          Text("Choose the folder where your diary entries are stored.")
        } actions: {
          Button("Choose Folder…") { isChoosingFolder = true }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  /// A narrow strip, always visible, with a button for each side panel. Clicking a button shows that panel
  /// (instead of the other one); clicking the button of the panel that's showing hides it.
  private var panelRail: some View {
    VStack(spacing: 10) {
      railButton(
        "Calendar",
        systemImage: "calendar",
        help: "Calendar, reminders and to-dos",
        panel: .calendar
      )
      railButton(
        "Files",
        systemImage: "folder",
        help: "Notes, images and PDFs",
        panel: .files
      )
      .disabled(!canShowFiles)
      railButton(
        "Projects",
        systemImage: "briefcase",
        help: "Projects and their tasks",
        panel: .projects
      )
      .disabled(!canShowFiles)
      railButton(
        "Tags",
        systemImage: "number",
        help: "Tags used in the diary",
        panel: .tags
      )
      .disabled(!canShowFiles)
      Divider()
        .frame(width: 24)
      // Not a side panel: the timeline takes the place of the editor.
      railToggle(
        "Timeline",
        systemImage: "chart.bar.xaxis",
        help: "Timeline of projects, reminders and tidsrum",
        isSelected: isShowingTimeline
      ) {
        isShowingTimeline.toggle()
      }
      .disabled(!canShowFiles)
      Spacer()
    }
    .padding(.top, 12)
    .frame(width: 44)
    .frame(maxHeight: .infinity)
  }

  private func railButton(
    _ title: LocalizedStringKey,
    systemImage: String,
    help: LocalizedStringKey,
    panel: SidePanel
  ) -> some View {
    let isSelected = sidePanel == panel
    return railToggle(title, systemImage: systemImage, help: help, isSelected: isSelected) {
      withAnimation { sidePanel = isSelected ? .none : panel }
    }
  }

  /// A button in the icon strip, highlighted while what it shows is showing.
  private func railToggle(
    _ title: LocalizedStringKey,
    systemImage: String,
    help: LocalizedStringKey,
    isSelected: Bool,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .labelStyle(.iconOnly)
        .font(.title3)
        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        .frame(width: 34, height: 34)
        .background(isSelected ? Color.accentColor.opacity(0.18) : Color.clear, in: .rect(cornerRadius: 8))
        .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .help(isSelected ? Text("Hide: \(Text(help))") : Text("Show: \(Text(help))"))
    .accessibilityLabel(Text(title))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  /// The calendar with the reminders and to-dos below it, scrolling together.
  private var calendarPanel: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Calendar")
          .font(.headline)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Button(action: collapsePanel) {
          Label("Hide Calendar", systemImage: "sidebar.left")
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help("Hide the calendar, reminders and to-dos")
      }
      .padding(.horizontal)
      .padding(.vertical, 10)

      Divider()

      ScrollView {
        VStack(spacing: 0) {
          CalendarView(
            selectedDate: daySelection,
            entryKeys: store.entryKeys,
            reminderKeys: store.reminderKeys,
            checkedReminderKeys: store.checkedReminderKeys,
            remindersByDay: store.remindersByDay,
            onOpenReview: { review = $0 },
            focusDate: activeDocumentDate,
            todos: store.todos
          )
          // Its tooltips can reach over what's below it.
          .zIndex(1)

          Divider()

          OnThisDayView(
            store: store,
            date: selectedDate,
            onOpenDay: { date in daySelection.wrappedValue = date },
            onOpenTask: openTask
          )

          TasksPanel(
            reminders: store.reminders,
            todos: store.todos,
            projects: store.projects,
            onOpen: openTask,
            onToggle: { store.toggle($0) },
            onSetStatus: { task, status in store.setStatus(status, of: task) }
          )
        }
      }
    }
    .frame(width: panelWidth(300))
  }

  /// The selected file if there is one, otherwise the selected day's entry.
  @ViewBuilder
  private var detail: some View {
    if isShowingTimeline {
      GanttView(
        tasks: store.reminders + store.todos,
        onOpen: { task in
          isShowingTimeline = false
          openTask(task)
        },
        onSetStatus: { task, status in store.setStatus(status, of: task) },
        onReschedule: { task, start, end in store.reschedule(task, start: start, end: end) },
        onClose: { isShowingTimeline = false }
      )
    } else if let review {
      ReviewView(
        store: store,
        review: review,
        onChangeReview: { self.review = $0 },
        onOpenLink: openLink,
        onOpenTag: searchTag
      )
    } else if let path = selectedFilePath, let kind = FileNode.kind(forFileName: path) {
      let name = (path as NSString).lastPathComponent
      if kind == .note {
        EntryEditorView(
          store: store,
          path: path,
          title: (name as NSString).deletingPathExtension,
          scrollTarget: $previewScrollTarget,
          onOpenLink: openLink,
          onRename: { newTitle in
            // Renaming the file renames the note; keep it selected under its new path.
            if let newPath = renameNote(at: path, to: newTitle) {
              selectedFilePath = newPath
            }
          },
          onOpenTag: searchTag
        )
        .modifier(PreviewSwipe(isEnabled: showsPreview, onSwipe: swipeToNeighbour))
      } else {
        FileViewer(
          node: FileNode(path: path, name: name, kind: kind, children: nil),
          fileURL: store.fileURL(forPath: path),
          baseURL: store.folderURL
        )
      }
    } else {
      EntryEditorView(
        store: store,
        path: DiaryStore.key(for: selectedDate) + ".md",
        title: selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide).year()),
        scrollTarget: $previewScrollTarget,
        onOpenLink: openLink,
        onOpenTag: searchTag
      )
      .modifier(PreviewSwipe(isEnabled: showsPreview, onSwipe: swipeToNeighbour))
    }
  }

  // MARK: - Swiping in the preview

  /// The editor's Edit / Preview choice (see `EntryEditorView`): swiping only turns pages in the preview, so it
  /// never gets in the way of selecting text.
  @AppStorage("editorShowsPreview") private var showsPreview = false

  /// Swiping in the preview: a day back or forward, or for a note the previous or next note in its folder, in the
  /// order of the files panel. Nothing happens at the first or last note.
  private func swipeToNeighbour(_ step: Int) {
    if let path = selectedFilePath {
      let notes = Self.siblings(of: path, in: store.fileTree).filter { $0.kind == .note }
      guard let index = notes.firstIndex(where: { $0.path == path }), notes.indices.contains(index + step) else { return }
      selectedFilePath = notes[index + step].path
    } else if let day = Calendar.current.date(byAdding: .day, value: step, to: selectedDate) {
      daySelection.wrappedValue = day
    }
  }

  /// The files in the same folder as `path`, in the files panel's order.
  private static func siblings(of path: String, in nodes: [FileNode]) -> [FileNode] {
    if nodes.contains(where: { $0.path == path }) {
      return nodes
    }
    for node in nodes {
      if let children = node.children {
        let found = siblings(of: path, in: children)
        if !found.isEmpty { return found }
      }
    }
    return []
  }

  // MARK: - Today's reminders

  /// A bell with today's first unchecked reminder. Clicking it opens where the reminder is written;
  /// with several reminders due today, it shows a menu of them. Hidden when nothing is due today.
  @ViewBuilder
  private var todaysRemindersButton: some View {
    let due = store.remindersDue(on: AppClock.now)
    if let first = due.first {
      if due.count == 1 {
        Button {
          openTask(first)
        } label: {
          Label(reminderText(first), systemImage: "bell.fill")
            .labelStyle(.titleAndIcon)
        }
        .tint(.orange)
        .help("Reminder due today. Click to open where it's written.")
      } else {
        Menu {
          ForEach(due) { task in
            Button(reminderText(task)) { openTask(task) }
          }
        } label: {
          Label("\(reminderText(first))  +\(due.count - 1)", systemImage: "bell.fill")
            .labelStyle(.titleAndIcon)
        }
        .tint(.orange)
        .help("\(due.count) reminders due today")
      }
    }
  }

  /// "08:15 Læge": the reminder's time and text. For a tidsrum, its times today: "09:00–11:30 Kursus",
  /// or nothing for whole days.
  private func reminderText(_ task: DiaryTask) -> String {
    // For a tidsrum, only the part of it that's today.
    let time = task.timeText(on: AppClock.now)
    // Plain text without Markdown marks like ** or ==, which a toolbar button can't show.
    let title = String(Text.inlineMarkdownString(task.title).characters)
    return "\(time) \(title)"
  }

  /// Opens the day entry or note a reminder or to-do is written in.
  private func openTask(_ task: DiaryTask) {
    if let entryDate = task.entryDate {
      daySelection.wrappedValue = entryDate
    } else {
      selectedFilePath = task.path
    }
  }

  // MARK: - Search

  /// Searches all files for the text in the search field and shows the results panel.
  private func runSearch() {
    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, let folderURL = store.folderURL else { return }
    // Save the open file first, so the search sees what's in the editor.
    store.saveOpenEntryIfNeeded()
    searchTask?.cancel()
    searchedText = query
    isSearching = true
    isShowingSearchResults = true
    searchTask = Task {
      let results = await Task.detached(priority: .userInitiated) {
        await DiarySearch.search(query, in: folderURL)
      }.value
      guard !Task.isCancelled else { return }
      searchResults = results
      isSearching = false
    }
  }

  /// Shows everywhere a tag (without `#`) is used, in the search results panel.
  private func searchTag(_ tag: String) {
    searchText = "#" + tag
    runSearch()
  }

  /// Opens a file from the search results: day entries via the calendar, other files like in the files panel.
  private func openSearchResult(_ path: String) {
    if let entryDate = DiaryStore.entryDate(forPath: path) {
      daySelection.wrappedValue = entryDate
    } else {
      selectedFilePath = path
    }
  }

  // MARK: - Location

  /// What's shown right now: the selected file, or else the selected day.
  private var currentLocation: DiaryLocation {
    if let selectedFilePath {
      return .file(selectedFilePath)
    }
    return .day(DiaryStore.key(for: selectedDate))
  }

  /// Opens today's entry.
  private func goHome() {
    daySelection.wrappedValue = .now
  }

  private func renameNote(at path: String, to newName: String) -> String? {
    store.renameNote(at: path, to: newName)
  }

  /// Opens a file linked from the preview: day entries via the calendar, other files like in the files panel.
  /// With an anchor, the preview scrolls to that heading once the file is shown.
  private func openLink(path: String, anchor: String?) {
    // Also from a review, where the linked day or file may already be the selected one.
    review = nil
    previewScrollTarget = anchor.map { PreviewScrollTarget(path: path, anchor: $0) }
    if let entryDate = DiaryStore.entryDate(forPath: path) {
      daySelection.wrappedValue = entryDate
    } else {
      selectedFilePath = path
    }
  }
}

/// A place the user can be: a day's entry, or a note, image or PDF in the diary folder.
enum DiaryLocation: Hashable {
  /// A day, by its entry key, e.g. `"2026-11-28"`.
  case day(String)
  /// A file, by its path relative to the diary folder.
  case file(String)
}

/// Which panel is shown next to the icon strip.
enum SidePanel: String {
  case calendar, files, projects, tags, none
}

/// On iPhone and iPad: a sideways swipe in the preview turns the page. Swiping to the left goes forward (the next
/// day or note), to the right back. Mostly-vertical drags scroll as usual. Does nothing on the Mac.
private struct PreviewSwipe: ViewModifier {
  let isEnabled: Bool
  /// +1 for forward, -1 for back.
  let onSwipe: (Int) -> Void

  func body(content: Content) -> some View {
    #if os(iOS)
    content.simultaneousGesture(
      DragGesture(minimumDistance: 30)
        .onEnded { value in
          let dx = value.translation.width
          let dy = value.translation.height
          guard abs(dx) > 80, abs(dx) > abs(dy) * 2 else { return }
          onSwipe(dx < 0 ? 1 : -1)
        },
      isEnabled: isEnabled
    )
    #else
    content
    #endif
  }
}
