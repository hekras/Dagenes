import SwiftUI

/// A look back at a week or a month, or at everything with a tag.
///
/// - **Overview** (weeks and months): the days written, the tasks done and still open, the most used tags,
///   the images added, and the review note with reflection questions.
/// - **Read**: all the entries one after another in a single page, like reading a paper diary.
///   Tags only have this.
struct ReviewView: View {
    let store: DiaryStore
    let review: DiaryReview
    /// Shows another review (the week or month before or after), or closes the review (`nil`).
    let onChangeReview: (DiaryReview?) -> Void
    /// Opens a day entry or note, with a heading anchor to scroll to.
    let onOpenLink: (_ path: String, _ anchor: String?) -> Void
    let onOpenTag: (_ tag: String) -> Void

    /// Overview or Read, remembered across launches. Tags always read.
    @AppStorage("reviewShowsReading") private var showsReading = false

    @State private var days: [ReviewDay] = []
    @State private var readingItems: [ReadingItem] = []
    /// Bumped after a checkbox was ticked in the reading page, to reload the texts.
    @State private var reloadToken = 0

    /// An entry or note in the reading page.
    struct ReadingItem: Identifiable, Hashable {
        let path: String
        let title: String
        let text: String

        var id: String { path }
    }

    private var isTag: Bool {
        if case .tag = review { return true }
        return false
    }

    private var isReading: Bool { isTag || showsReading }

    private struct LoadKey: Hashable {
        let review: DiaryReview
        let isReading: Bool
        let reloadToken: Int
        let entryCount: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding()
            Divider()
            if isReading {
                reading
            } else {
                overview
            }
        }
        .task(id: LoadKey(review: review, isReading: isReading, reloadToken: reloadToken, entryCount: store.entryKeys.count)) {
            load()
        }
    }

    private func load() {
        days = store.reviewDays(for: review)
        guard isReading else { return }
        let paths: [String]
        if case .tag(let tag) = review {
            paths = store.paths(withTag: tag)
        } else {
            paths = days.map { $0.key + ".md" }
        }
        readingItems = paths.compactMap { path in
            guard let text = store.text(forPath: path) else { return nil }
            return ReadingItem(path: path, title: Self.title(forPath: path), text: text)
        }
    }

    /// A day written out ("Thursday 3 December 2026"), or a note's name.
    private static func title(forPath path: String) -> String {
        if let date = DiaryStore.entryDate(forPath: path) {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        }
        return ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            if isTag {
                Image(systemName: "book")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    onChangeReview(review.moved(by: -1))
                } label: {
                    Label("Previous", systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .help("The one before")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(review.title)
                    .font(.title2.bold())
                if let subtitle = review.subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if !isTag {
                Button {
                    onChangeReview(review.moved(by: 1))
                } label: {
                    Label("Next", systemImage: "chevron.right")
                        .labelStyle(.iconOnly)
                }
                .help("The one after")
            }

            Spacer()

            if !isTag {
                Button(store.hasReviewNote(for: review) ? "Open Review" : "Write Review", systemImage: "square.and.pencil") {
                    if let path = store.reviewNote(for: review) {
                        onOpenLink(path, nil)
                    }
                }
                .help("Reflect on the period in a note in the Reviews folder")

                Picker("Mode", selection: $showsReading) {
                    Text("Overview").tag(false)
                    Text("Read").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            Button {
                onChangeReview(nil)
            } label: {
                Label("Close", systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .help("Close and go back to the diary")
            .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.borderless)
    }

    // MARK: Overview

    private var overview: some View {
        let tasks = store.tasks(for: review)
        let done = tasks.filter { $0.status == .done }
        let open = tasks.filter { !$0.isChecked }
        let tags = store.tagCounts(inPaths: days.map { $0.key + ".md" })
        let images = store.imagePaths(for: review)
        let dayCount = review.dayKeys.count
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // At a glance
                HStack(spacing: 12) {
                    statTile(value: "\(days.count)/\(dayCount)", label: "days written")
                    statTile(value: days.reduce(0) { $0 + $1.wordCount }.formatted(), label: "words")
                    statTile(value: done.count.formatted(), label: "tasks done")
                    statTile(value: open.count.formatted(), label: "still open")
                }

                section("Days Written", count: days.count) {
                    if days.isEmpty {
                        emptyText("Nothing written in this period.")
                    }
                    ForEach(days) { day in
                        Button {
                            onOpenLink(day.key + ".md", nil)
                        } label: {
                            dayRow(day)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !done.isEmpty {
                    section("Done", count: done.count) {
                        ForEach(done) { task in
                            taskRow(task)
                        }
                    }
                }

                if !open.isEmpty {
                    section("Still Open", count: open.count) {
                        ForEach(TaskDueGroup.grouped(open).flatMap(\.tasks)) { task in
                            taskRow(task)
                        }
                    }
                }

                if !tags.isEmpty {
                    section("Tags", count: tags.count) {
                        FlowTags(tags: Array(tags.prefix(20)), onSelect: onOpenTag)
                    }
                }

                if !images.isEmpty {
                    section("Images", count: images.count) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(images, id: \.self) { path in
                                MarkdownImageView(alt: (path as NSString).lastPathComponent, target: path, baseURL: store.folderURL)
                                    .frame(width: 140, height: 140)
                                    .clipped()
                                    .clipShape(.rect(cornerRadius: 6))
                                    .onTapGesture { onOpenLink(path, nil) }
                                    .help(path)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func statTile(value: String, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.bold().monospacedDigit())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func section(_ title: LocalizedStringKey, count: Int, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                Text(count, format: .number)
                    .font(.headline)
                    .foregroundStyle(.tertiary)
            }
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func dayRow(_ day: ReviewDay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(day.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                .font(.callout.weight(.semibold))
                .frame(width: 110, alignment: .leading)
            Text(cachedInlineMarkdown: day.firstLine.isEmpty ? " " : day.firstLine)
                .lineLimit(2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(day.wordCount) words")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func taskRow(_ task: DiaryTask) -> some View {
        TaskRow(
            task: task,
            onOpen: { onOpenLink($0.path, nil) },
            onToggle: { store.toggle($0) },
            onSetStatus: { task, status in store.setStatus(status, of: task) }
        )
        .id("\(task.status)-\(task.id)")
    }

    private func emptyText(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    // MARK: Reading

    @ViewBuilder
    private var reading: some View {
        if readingItems.isEmpty {
            ContentUnavailableView(
                "Nothing to Read",
                systemImage: "book",
                description: Text(review.interval == nil ? "No entries or notes use this tag." : "Nothing was written in this period.")
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(readingItems) { item in
                        readingSection(item)
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func readingSection(_ item: ReadingItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                onOpenLink(item.path, nil)
            } label: {
                Label(item.title, systemImage: DiaryStore.entryDate(forPath: item.path) == nil ? "doc.text" : "calendar")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Open to edit")
            .padding(.horizontal)
            .padding(.top, 20)

            MarkdownPreview(
                markdown: item.text,
                path: item.path,
                imageBaseURL: store.folderURL,
                scrollTarget: .constant(nil),
                onToggleTask: { line in
                    store.toggleTask(atLine: line, inPath: item.path)
                    reloadToken += 1
                },
                scrolls: false
            )
            .environment(\.openURL, OpenURLAction { url in openLink(url, from: item.path) })

            Divider()
                .padding(.horizontal)
        }
    }

    /// Links in the reading page: tags search, web links open in the browser, links to files open them.
    private func openLink(_ url: URL, from path: String) -> OpenURLAction.Result {
        if let tag = DiaryTagLink.tag(from: url) {
            onOpenTag(tag)
            return .handled
        }
        if url.scheme != nil {
            return .systemAction
        }
        let linkPath = url.path(percentEncoded: false)
        let anchor = url.fragment(percentEncoded: false).flatMap { $0.isEmpty ? nil : $0 }
        if linkPath.isEmpty {
            onOpenLink(path, anchor)
        } else if let target = store.resolveLink(linkPath, from: path) {
            onOpenLink(target, anchor)
        } else {
            store.errorMessage = "The linked file “\(linkPath)” wasn't found in the diary folder."
        }
        return .handled
    }
}

/// Tags as small buttons that wrap onto several lines.
private struct FlowTags: View {
    let tags: [TagSummary]
    let onSelect: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(tags) { tag in
                Button {
                    onSelect(tag.name)
                } label: {
                    HStack(spacing: 4) {
                        Text("#\(tag.name)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(tag.fileCount, format: .number)
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12), in: .capsule)
                }
                .buttonStyle(.plain)
                .help(Text("Show everywhere #\(tag.name) is used"))
            }
        }
    }
}

/// Shown under the calendar for the selected day: the tidsrum going on that day (at most five, unless
/// expanded), its reminders, and the entries written on the same date in earlier years.
struct OnThisDayView: View {
    let store: DiaryStore
    let date: Date
    let onOpenDay: (Date) -> Void
    /// Opens the day entry or note a tidsrum or reminder is written in.
    var onOpenTask: (DiaryTask) -> Void = { _ in }

    /// How many of the day's items are shown before "More".
    private static let collapsedItemCount = 5

    @State private var entries: [ReviewDay] = []
    @State private var showsAllItems = false

    var body: some View {
        // The day's tidsrum and reminders, earliest first.
        let onDay = store.reminders.filter { $0.isReminder(on: date) }
        let timeSpans = onDay.filter(\.isTimeSpan)
        let reminders = onDay.filter { !$0.isTimeSpan }
        // To-dos due that day (a date without a time: `(@2026-12-22)`, `📅 2026-12-22` or `due:2026-12-22`).
        let due = store.todos.filter { task in
            task.dueDate.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        }
        let earlierYears = earlierYearKeys
        // One list without headings: tidsrum, then reminders (earliest first), then to-dos due that day. The rows
        // tell them apart (⏳, ⏰, 📅).
        let items = timeSpans + reminders + due
        let isEmpty = earlierYears.isEmpty && items.isEmpty
        // Always a real view (not an empty `Group`), so the task that loads the entries runs even while
        // there's nothing to show yet.
        VStack(alignment: .leading, spacing: 12) {
            if !isEmpty {
                Text("On This Day")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            if !items.isEmpty {
                dayItems(items)
            }
            if !earlierYears.isEmpty {
                subsection("Earlier Years", count: earlierYears.count) {
                    ForEach(earlierYears, id: \.self) { key in
                        earlierYear(key)
                    }
                }
            }
        }
        .padding(isEmpty ? 0 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(DiaryStore.key(for: date))|\(store.entryKeys.count)") {
            entries = store.entriesOnThisDay(date)
        }
        // Another day starts collapsed again.
        .onChange(of: DiaryStore.key(for: date)) {
            showsAllItems = false
        }
    }

    /// The day's tidsrum, reminders and due to-dos in one list: the first five, and the rest after "More".
    private func dayItems(_ items: [DiaryTask]) -> some View {
        let hasMore = items.count > Self.collapsedItemCount
        let shown = showsAllItems ? items : Array(items.prefix(Self.collapsedItemCount))
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(shown) { task in
                taskRow(task)
            }
            if hasMore {
                Button {
                    withAnimation { showsAllItems.toggle() }
                } label: {
                    Label(
                        showsAllItems ? "Less" : "\(items.count - Self.collapsedItemCount) More",
                        systemImage: showsAllItems ? "chevron.up" : "chevron.down"
                    )
                    .font(.callout)
                }
                .buttonStyle(.borderless)
                .help(showsAllItems ? "Show only the first five" : "Show everything on this day")
            }
        }
    }

    private func subsection(_ title: LocalizedStringKey, count: Int, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(title)
                Text(count, format: .number)
                    .foregroundStyle(.tertiary)
            }
            .font(.caption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func taskRow(_ task: DiaryTask) -> some View {
        TaskRow(
            task: task,
            onOpen: onOpenTask,
            onToggle: { store.toggle($0) },
            onSetStatus: { task, status in store.setStatus(status, of: task) }
        )
        .id("\(task.status)-\(task.id)")
    }

    /// The same date in earlier years (`yyyy-MM-dd`) with an entry, a reminder or a tidsrum, newest first.
    private var earlierYearKeys: [String] {
        let key = DiaryStore.key(for: date)
        let monthAndDay = key.dropFirst(4)
        let reminderKeys = store.remindersByDay.keys.filter { $0.dropFirst(4) == monthAndDay && $0 < key }
        return Set(entries.map(\.key) + reminderKeys).sorted(by: >)
    }

    /// One earlier year: the year (click to open that day), the entry's first line, and that day's tidsrum
    /// and reminders (click to open where they're written).
    private func earlierYear(_ key: String) -> some View {
        let day = DiaryStore.date(forKey: key) ?? date
        let entry = entries.first { $0.key == key }
        let tasks = store.remindersByDay[key] ?? []
        let years = Calendar.current.dateComponents([.year], from: day, to: date).year ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            Button {
                onOpenDay(day)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(day.formatted(.dateTime.year()))
                            .font(.callout.weight(.semibold))
                        Text(years == 1 ? "1 year ago" : "\(years) years ago")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let entry, !entry.firstLine.isEmpty {
                        Text(cachedInlineMarkdown: entry.firstLine)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(entry == nil ? "Open the day" : "Open the entry")

            ForEach(tasks) { task in
                Button {
                    onOpenTask(task)
                } label: {
                    earlierTaskLine(task, on: day)
                }
                .buttonStyle(.plain)
                .help("Open where it's written")
            }
        }
    }

    /// A past tidsrum (⏳) or reminder (⏰) on one line: its time that day and its text, crossed out if done.
    private func earlierTaskLine(_ task: DiaryTask, on day: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(task.isTimeSpan ? "⏳" : "⏰")
            let time = task.timeText(on: day)
            if !time.isEmpty {
                Text(time)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text(cachedInlineMarkdown: task.title)
                .strikethrough(task.isChecked)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
