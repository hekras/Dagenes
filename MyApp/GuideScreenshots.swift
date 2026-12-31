#if DEBUG
import SwiftUI

// Previews with made-up example content, used for the screenshots in the user guide (Assets/README.md,
// images in Assets/images). Render them in Xcode's canvas to update the pictures.

/// The day the examples are written for.
private let exampleDay = DiaryStore.date(forKey: "2026-12-03") ?? .now

/// Pins the app's clock (see `AppClock`) to the example day at 08:30, or with `nil` back to the real time.
/// Every preview sets it, because the previews share one process. Use as `let _ = pinClock()`.
private func pinClock(_ date: Date? = exampleDay.addingTimeInterval(8.5 * 3600)) -> Bool {
    AppClock.fixedNow = date
    return true
}

private func key(_ offset: Int) -> String {
    DiaryStore.key(for: Calendar.current.date(byAdding: .day, value: offset, to: exampleDay) ?? exampleDay)
}

/// Example tasks for the to-do lists and the projects panel.
private let exampleTasks: [DiaryTask] = {
    let entry = """
    - [ ] Tandlæge (@2026-12-08 09:30)
    - [ ] Ring til banken (@2026-12-01 10:00)
    - [x] Hent pakken (@2026-12-02 16:00)
    - [ ] Køb fødselsdagsgave til Anna 📅 2026-12-03 ⏫
    - [ ] Bestil togbilletter due:2026-12-05
    - [ ] Vand blomsterne 🔁 every week (@2026-12-06)
    - [ ] Ryd op i garagen
    """
    let website = """
    #project/Hjemmeside
    - [x] Registrer domænet
    - [/] Design forsiden (@2026-12-04) !high
        - [x] Vælg farver
        - [ ] Tegn menuen
    - [ ] Skriv siden Om os (@2026-11-28)
    - [ ] Udgiv 📅 2026-12-18
    - [-] Webshop
    """
    let holiday = """
    - [ ] Book hytten #project/Ferie (@2026-12-10) ⏫
    - [ ] Pak bilen #project/Ferie !low
    """
    return DiaryTask.tasks(in: entry, path: "2026-12-03.md", entryDate: exampleDay)
        + DiaryTask.tasks(in: website, path: "Projects/Hjemmeside.md", entryDate: nil)
        + DiaryTask.tasks(in: holiday, path: "2026-11-30.md", entryDate: DiaryStore.date(forKey: "2026-11-30"))
}()

/// A preview of Markdown, as in the editor's Preview mode.
private func guidePreview(_ markdown: String, width: CGFloat = 520, height: CGFloat) -> some View {
    MarkdownPreview(markdown: markdown, path: nil, imageBaseURL: nil, scrollTarget: .constant(nil), onToggleTask: { _ in })
        .frame(width: width, height: height)
}

#Preview("Guide: Calendar") {
    @Previewable @State var selectedDate = exampleDay
    let _ = pinClock()
    CalendarView(
        selectedDate: $selectedDate,
        entryKeys: [key(-9), key(-6), key(-5), key(-3), key(-2), key(-1), key(0)],
        reminderKeys: [key(5), key(7), key(12)],
        checkedReminderKeys: [key(-1)]
    )
    .frame(width: 300)
}

#Preview("Guide: Reminders and to-dos") {
    let _ = pinClock()
    TasksPanel(
        reminders: exampleTasks.filter { $0.reminderDate != nil }.sorted { ($0.reminderDate ?? .now) < ($1.reminderDate ?? .now) },
        todos: exampleTasks.filter { $0.reminderDate == nil },
        projects: ProjectSummary.summaries(of: exampleTasks),
        onOpen: { _ in },
        onToggle: { _ in }
    )
    .frame(width: 300)
    .defaultAppStorage(UserDefaults(suiteName: "guide.tasks") ?? .standard)
}

#Preview("Guide: Projects") {
    let _ = pinClock()
    ProjectsPanel(
        projects: ProjectSummary.summaries(of: exampleTasks),
        tasksInProject: { id in exampleTasks.filter { $0.projectID == id } },
        onOpen: { _ in },
        onToggle: { _ in },
        onSetStatus: { _, _ in },
        onCollapse: {}
    )
    .frame(width: 300, height: 260)
    .defaultAppStorage(UserDefaults(suiteName: "guide.projects") ?? .standard)
}

#Preview("Guide: Project tasks") {
    let _ = pinClock()
    let defaults = UserDefaults(suiteName: "guide.project") ?? .standard
    defaults.set("hjemmeside", forKey: "selectedProject")
    defaults.set(false, forKey: "hideDoneProjectTasks")
    return ProjectsPanel(
        projects: ProjectSummary.summaries(of: exampleTasks),
        tasksInProject: { id in exampleTasks.filter { $0.projectID == id } },
        onOpen: { _ in },
        onToggle: { _ in },
        onSetStatus: { _, _ in },
        onCollapse: {}
    )
    .frame(width: 300, height: 600)
    .defaultAppStorage(defaults)
}

#Preview("Guide: Tags") {
    let _ = pinClock()
    TagsPanel(
        tags: [
            TagSummary(name: "idé", fileCount: 12),
            TagSummary(name: "project/Hjemmeside", fileCount: 6),
            TagSummary(name: "bøger", fileCount: 5),
            TagSummary(name: "løb", fileCount: 3),
            TagSummary(name: "ferie🌴", fileCount: 1),
        ],
        isIndexing: false,
        onSelect: { _ in },
        onCollapse: {}
    )
    .frame(width: 260, height: 300)
}

#Preview("Guide: Files") {
    @Previewable @State var selectedPath: String? = "Projects/Hjemmeside.md"
    let _ = pinClock()
    FilesPanel(
        nodes: [
            FileNode(path: "Projects", name: "Projects", kind: .folder, children: [
                FileNode(path: "Projects/Ferie.md", name: "Ferie.md", kind: .note, children: nil),
                FileNode(path: "Projects/Hjemmeside.md", name: "Hjemmeside.md", kind: .note, children: nil),
            ]),
            FileNode(path: "Templates", name: "Templates", kind: .folder, children: [
                FileNode(path: "Templates/Daily.md", name: "Daily.md", kind: .note, children: nil),
                FileNode(path: "Templates/Project.md", name: "Project.md", kind: .note, children: nil),
            ]),
            FileNode(path: "Opskrifter.md", name: "Opskrifter.md", kind: .note, children: nil),
            FileNode(path: "Brugsanvisning.pdf", name: "Brugsanvisning.pdf", kind: .pdf, children: nil),
            FileNode(path: "2026-12-03 103250153.png", name: "2026-12-03 103250153.png", kind: .image, children: nil),
        ],
        selectedPath: $selectedPath,
        onRefresh: {},
        onCollapse: {},
        onRename: { _, name in name },
        onCreateNote: { folder in folder + "/Uden navn.md" },
        favorites: ["Projects/Hjemmeside.md", "Opskrifter.md"],
        onToggleFavorite: { _ in }
    )
    .frame(width: 260, height: 380)
}

#Preview("Guide: Search results") {
    let _ = pinClock()
    SearchResultsPanel(
        query: "løb",
        results: [
            SearchFileResult(path: "2026-11-23.md", nameMatches: false, matches: [
                SearchMatch(line: 4, snippet: "Var ude at løbe ved søen før morgenmaden.", matchOffset: 11, matchLength: 3),
            ], moreMatchCount: 0),
            SearchFileResult(path: "Projects/Træningsplan.md", nameMatches: false, matches: [
                SearchMatch(line: 2, snippet: "Mål: løbe 10 km inden sommeren", matchOffset: 5, matchLength: 3),
                SearchMatch(line: 9, snippet: "- [ ] Køb nye løbesko", matchOffset: 14, matchLength: 3),
            ], moreMatchCount: 2),
        ],
        isSearching: false,
        onOpen: { _ in },
        onClose: {}
    )
    .frame(width: 320, height: 300)
}

#if os(macOS)
#Preview("Guide: Formatting toolbar") {
    let _ = pinClock()
    FormatToolbar { _ in }
        .padding()
}
#endif

#Preview("Guide: Text formatting") {
    let _ = pinClock()
    guidePreview("""
    # Overskrift 1
    ## Overskrift 2
    ### Overskrift 3
    Tekst med **fed**, _kursiv_, <u>understregning</u>, ~~gennemstregning~~, ==fremhævning== og `kode`.
    Et [link](https://www.apple.com), et link skrevet direkte https://www.dr.dk og et #tag.
    > Et citat vises i kursiv med en streg til venstre.

    ---
    Tekst efter en skillelinje.
    """, height: 400)
}

#Preview("Guide: Lists") {
    let _ = pinClock()
    guidePreview("""
    - Punktliste
    - Et langt punkt, der fortsætter på næste linje, hvor det flugter med teksten
        - Indrykket punkt (fire mellemrum)
            - Endnu dybere
    1. Nummereret liste
    2. Andet punkt
        1. Indrykket nummereret punkt
    """, height: 300)
}

#Preview("Guide: Tasks") {
    let _ = pinClock()
    guidePreview("""
    - [ ] Åben opgave
    - [/] I gang
    - [x] Udført
    - [-] Annulleret
    - [ ] Påmindelse (@2026-12-08 09:30)
    - [ ] Høj prioritet, forfaldsdato (@2026-12-05) ⏫
    - [ ] Lav prioritet, forfaldsdato skrevet som tekst due:2026-12-05 !low
    - [ ] Vand blomsterne 🔁 every week (@2026-12-06)
    - [ ] Opgave med delopgaver #project/Hjemmeside
        - [x] Første delopgave
        - [ ] Anden delopgave
    """, height: 470)
}

#Preview("Guide: Table") {
    let _ = pinClock()
    guidePreview("""
    | Navn | Antal | Note |
    |:-----|------:|:----:|
    | Kaffe | 3 | **god** |
    | Te | 12 | fin |
    | Vand | 20 | <br>altid |
    """, height: 200)
}

#Preview("Guide: Code block") {
    let _ = pinClock()
    guidePreview("""
    ```swift
    // Kode beholder sine mellemrum og formateres ikke
    let hilsen = "Hej"
    print(hilsen)
    - [ ] ikke et afkrydsningsfelt inde i kode
    ```
    """, height: 190)
}

/// The same Markdown as text in the editor (left) and in the preview (right).
#Preview("Guide: Edit and Preview") {
    let _ = pinClock()
    let markdown = """
    # Torsdag 2026-12-03

    ## Dagens fokus
    - [ ] Køb en fødselsdagsgave 📅 2026-12-03 ⏫
    - [x] Ring til Anna (@2026-12-03 10:00)

    ## Noter
    En **god** dag. ==Husk== min #idé om haven.
    """
    HStack(alignment: .top, spacing: 0) {
        Text(verbatim: markdown)
            .font(.body.monospaced())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding()
        Divider()
        guidePreview(markdown, width: 420, height: 330)
    }
    .frame(width: 840, height: 330)
}
/// The editor's header with the Export menu's choices next to it (an open menu can't be shown in a preview).
#Preview("Guide: Export") {
    let _ = pinClock()
    HStack(alignment: .top, spacing: 16) {
        HStack {
            Text(exampleDay, format: .dateTime.weekday(.wide).day().month(.wide).year())
                .font(.title2.bold())
            Spacer()
            Image(systemName: "doc.badge.plus")
            Picker("Mode", selection: .constant(true)) {
                Text("Edit").tag(false)
                Text("Preview").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Image(systemName: "arrow.down.document")
                .padding(4)
                .background(.quaternary, in: .rect(cornerRadius: 5))
        }
        .padding()
        .frame(width: 520)

        VStack(alignment: .leading, spacing: 6) {
            Text("PDF…")
            Text("Web Page (HTML + CSS)…")
        }
        .fixedSize()
        .padding(10)
        .background(.background, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        .shadow(radius: 4, y: 2)
        .padding(.top, 44)
    }
    .padding(.trailing)
    .frame(height: 130, alignment: .top)
}
/// Settings for previews, kept apart from the app's own: previews set the panel, the zoom and so on here,
/// so they never change what the real app remembers.
private func previewSettings(_ values: [String: Any]) -> UserDefaults {
    guard let defaults = UserDefaults(suiteName: "DagenesPreviews") else { return .standard }
    for (key, value) in values {
        let object: Any? = value
        defaults.set(object, forKey: key)
    }
    return defaults
}

/// The timeline with the example tasks, a few weeks around the example day.
#Preview("Guide: Timeline") {
    let _ = pinClock()
    // Days wide enough for their weekday, from a few days before the example day.
    let settings = previewSettings([
        "ganttPointsPerDay": 30.0,
        "ganttStart": exampleDay.addingTimeInterval(-5 * 86400).timeIntervalSinceReferenceDate,
        "ganttHidesClosed": false,
    ])
    GanttView(
        tasks: exampleTasks + DiaryTask.tasks(in: """
        - [ ] Kursus (@2026-12-10 09:00 - 2026-12-11 16:00)
        - [ ] Juleferie (@2026-12-22 - 2027-01-02)
        - [x] Konference #project/Hjemmeside (@2026-11-30 - 2026-12-02)
        """, path: "2026-12-01.md", entryDate: DiaryStore.date(forKey: "2026-12-01")),
        onOpen: { _ in },
        onSetStatus: { _, _ in },
        onReschedule: { _, _, _ in },
        onClose: {}
    )
    .defaultAppStorage(settings)
    .frame(width: 1100, height: 520)
}

/// A made-up diary in a temporary folder, for previews and screenshots of the whole window: three weeks of
/// entries around `day`, three projects, reminders, tidsrum and tags. For pictures of the app, use today, so
/// nothing shows up as overdue.
private func exampleDiaryStore(day: Date = exampleDay) -> DiaryStore {
    func k(_ offset: Int) -> String {
        DiaryStore.key(for: Calendar.current.date(byAdding: .day, value: offset, to: day) ?? day)
    }
    let folder = URL.temporaryDirectory.appending(path: "DagenesPreview")
    try? FileManager.default.removeItem(at: folder)
    try? FileManager.default.createDirectory(at: folder.appending(path: "Projects"), withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: folder.appending(path: ".dagenes"), withIntermediateDirectories: true)
    var files: [String: String] = [
        k(0) + ".md": """
        En **stille** morgen ved søen. ==Husk== min #idé om en krydderurtespiral ved køkkendøren.

        ## Dagens fokus
        - [ ] Køb fødselsdagsgave til Anna 📅 \(k(0)) ⏫
        - [x] Ring til banken (@\(k(0)) 10:00)
        - [/] Gør haveplanen færdig #project/Have
            - [x] Mål bedene op
            - [ ] Vælg frøsorterne 📅 \(k(2))
        - [ ] Tandlæge (@\(k(2)) 09:30)

        > Det bedste tidspunkt at plante et træ var for tyve år siden. Det næstbedste er nu.

        | Bed | Planter | Sol |
        |:----|:-------|:---:|
        | Nord | Bregner, hosta | 🌥 |
        | Syd | Tomater, basilikum | ☀️ |
        | Terrasse | Krydderurter | ☀️ |

        Se [haveplanen](Projects/Have.md) for detaljerne. #have
        """,
        k(-1) + ".md": """
        Gik langs stranden med Anna. Koldt, klart og blæsende. #gåtur #familie
        - [x] Hent pakken (@\(k(-1)) 16:00)
        """,
        k(-2) + ".md": "Læste to kapitler af *Træernes hemmelige liv*. #læsning\n- [ ] Aflever biblioteksbøgerne 📅 \(k(3))\n",
        k(-4) + ".md": "Gode foredrag om tilgængelighed på konferencen. #idé\n- [x] Konference #project/Hjemmeside (@\(k(-4)) 09:00 - \(k(-3)) 16:00)\n",
        k(-6) + ".md": "Planlagde juleferien. #familie\n- [ ] Book hytten #project/Ferie (@\(k(4))) ⏫\n",
        k(-8) + ".md": "Lang løbetur i skoven, 12 km. #træning\n",
        k(-10) + ".md": "Skitserede den nye forside. #idé\n",
        "Opskrifter.md": "# Opskrifter\n## Æblekage\n",
        ".dagenes/Favorites.txt": "Projects/Have.md\nOpskrifter.md\n",
        "Projects/Hjemmeside.md": """
        #project/Hjemmeside
        # Hjemmeside
        - [x] Registrer domænet
        - [x] Vælg et tema
        - [/] Design forsiden (@\(k(1))) !high
        - [ ] Skriv siden Om os 📅 \(k(5))
        - [ ] Udgiv 📅 \(k(12))
        """,
        "Projects/Have.md": """
        #project/Have
        # Haveplan
        ## Mål
        En have, der giver krydderurter og grøntsager fra maj til oktober.
        ## Opgaver
        - [x] Mål bedene op
        - [ ] Bestil frø 📅 \(k(4))
        - [ ] Byg krydderurtespiralen (@\(k(8)) - \(k(9)))
        - [ ] Sæt kartofler 📅 \(k(16))
        """,
        "Projects/Ferie.md": """
        #project/Ferie
        # Juleferie
        - [ ] Ferie i hytten (@\(k(10)) - \(k(14)))
        - [ ] Pak bilen (@\(k(9)) 18:00) !low
        - [ ] Køb gaver 📅 \(k(6))
        - [ ] Kursus: SwiftUI for begyndere (@\(k(3)) 09:00 - \(k(4)) 16:00)
        """,
    ]
    for offset in [-15, -14, -12, -11, -9, -7, -5, -3] {
        files[k(offset) + ".md"] = "En god dag udenfor. #gåtur\n"
    }
    for (path, text) in files {
        try? text.write(to: folder.appending(path: path), atomically: true, encoding: .utf8)
    }
    return DiaryStore(previewFolder: folder)
}

/// Today, for pictures of the app.
private var today: Date { Calendar.current.startOfDay(for: .now) }

/// The whole window on an iPhone: the day fills the screen; ☰ opens the panels.
#Preview("Guide: iPhone") {
    let _ = pinClock()
    NavigationStack {
        ContentView(store: exampleDiaryStore(), day: exampleDay)
            .defaultAppStorage(previewSettings(["sidePanel": "calendar", "editorShowsPreview": false]))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }
}

// MARK: - Pictures with speech bubbles

/// A speech bubble in a guide picture: `text` centred at `at`, with a tail pointing at `target` (positions as
/// fractions of the picture's width and height).
private struct GuideBubble {
    let text: String
    let at: UnitPoint
    var target: UnitPoint? = nil
    var width: CGFloat = 170
}

private let guideBubbleColor = Color(red: 1, green: 0.86, blue: 0.35)

/// The tail of a speech bubble: a wedge from the bubble's centre to the point it points at.
private struct GuideBubbleTail: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        let dx = to.x - from.x, dy = to.y - from.y
        let length = max(hypot(dx, dy), 1)
        // Half the base's width, across the direction of the tail.
        let nx = -dy / length * 11, ny = dx / length * 11
        var path = Path()
        path.move(to: CGPoint(x: from.x + nx, y: from.y + ny))
        path.addLine(to: to)
        path.addLine(to: CGPoint(x: from.x - nx, y: from.y - ny))
        path.closeSubpath()
        return path
    }
}

private extension View {
    /// Speech bubbles over the picture, explaining what's on the screen.
    func guideBubbles(_ bubbles: [GuideBubble]) -> some View {
        overlay {
            GeometryReader { geometry in
                let size = geometry.size
                let point = { (unit: UnitPoint) in CGPoint(x: unit.x * size.width, y: unit.y * size.height) }
                ZStack {
                    // All tails first, so no tail covers another bubble's text.
                    ForEach(bubbles.indices, id: \.self) { index in
                        if let target = bubbles[index].target {
                            GuideBubbleTail(from: point(bubbles[index].at), to: point(target))
                                .fill(guideBubbleColor)
                            Circle()
                                .fill(guideBubbleColor)
                                .stroke(.black.opacity(0.6), lineWidth: 1.5)
                                .frame(width: 9, height: 9)
                                .position(point(target))
                        }
                    }
                    ForEach(bubbles.indices, id: \.self) { index in
                        Text(bubbles[index].text)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.black)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: bubbles[index].width)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(guideBubbleColor, in: .rect(cornerRadius: 14))
                            .position(point(bubbles[index].at))
                    }
                }
                .compositingGroup()
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            }
            // Positions are in the whole picture, status bar included.
            .ignoresSafeArea()
        }
    }
}

/// iPhone: a day in Preview mode, with the buttons and gestures that differ from the Mac.
#Preview("Guide bubbles: iPhone day") {
    let _ = pinClock()
    NavigationStack {
        ContentView(store: exampleDiaryStore(), day: exampleDay)
            .defaultAppStorage(previewSettings(["sidePanel": "calendar", "editorShowsPreview": true]))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }
    .guideBubbles([
        GuideBubble(text: "☰ Paneler: kalender, filer, projekter …", at: UnitPoint(x: 0.2, y: 0.035), target: UnitPoint(x: 0.1, y: 0.097), width: 125),
        GuideBubble(text: "⋯ Søgning, mappe og lås", at: UnitPoint(x: 0.8, y: 0.035), target: UnitPoint(x: 0.905, y: 0.097), width: 125),
        GuideBubble(text: "Skabelon", at: UnitPoint(x: 0.3, y: 0.29), target: UnitPoint(x: 0.5, y: 0.208), width: 75),
        GuideBubble(text: "Foto fra Fotos eller kameraet", at: UnitPoint(x: 0.7, y: 0.29), target: UnitPoint(x: 0.58, y: 0.208), width: 130),
        GuideBubble(text: "Tryk på feltet for at krydse af", at: UnitPoint(x: 0.8, y: 0.535), target: UnitPoint(x: 0.17, y: 0.502), width: 115),
        GuideBubble(text: "← Stryg til venstre: næste dag\nStryg til højre: dagen før →", at: UnitPoint(x: 0.5, y: 0.655), width: 250),
    ])
}

/// iPhone: the panels' drawer with the calendar.
#Preview("Guide bubbles: iPhone panels") {
    let _ = pinClock()
    NavigationStack {
        ContentView(store: exampleDiaryStore(), day: exampleDay, showsPanels: true)
            .defaultAppStorage(previewSettings(["sidePanel": "calendar", "editorShowsPreview": true]))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }
    .guideBubbles([
        GuideBubble(text: "Vælg panel", at: UnitPoint(x: 0.3, y: 0.455), target: UnitPoint(x: 0.055, y: 0.317), width: 90),
        GuideBubble(text: "Tryk på en dag for at åbne den", at: UnitPoint(x: 0.68, y: 0.46), target: UnitPoint(x: 0.54, y: 0.31), width: 130),
        GuideBubble(text: "Tryk her for at lukke", at: UnitPoint(x: 0.82, y: 0.75), target: UnitPoint(x: 0.95, y: 0.6), width: 90),
    ])
}

/// iPhone: the files panel in the drawer.
#Preview("Guide bubbles: iPhone files") {
    let _ = pinClock()
    NavigationStack {
        ContentView(store: exampleDiaryStore(), day: exampleDay, showsPanels: true)
            .defaultAppStorage(previewSettings(["sidePanel": "files", "editorShowsPreview": true]))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }
    .guideBubbles([
        GuideBubble(text: "Kort tryk: åbn noten", at: UnitPoint(x: 0.35, y: 0.43), target: UnitPoint(x: 0.4, y: 0.31), width: 110),
        GuideBubble(text: "Hold fingeren på en note: Favorit, Omdøb, Ny note", at: UnitPoint(x: 0.68, y: 0.53), target: UnitPoint(x: 0.62, y: 0.31), width: 150),
        GuideBubble(text: "Ny note", at: UnitPoint(x: 0.5, y: 0.205), target: UnitPoint(x: 0.705, y: 0.157), width: 65),
    ])
}

/// The window that opens after typing `(@` in the editor.
#Preview("Guide bubbles: Reminder picker") {
    let _ = pinClock()
    ReminderPicker(day: exampleDay) { _ in }
        .frame(width: 380)
        .padding(.top, 70)
        .padding(.bottom, 70)
        .background(.background)
        .guideBubbles([
            GuideBubble(text: "Påmindelse, tidsrum eller forfaldsdato", at: UnitPoint(x: 0.5, y: 0.1), target: UnitPoint(x: 0.5, y: 0.3), width: 260),
            GuideBubble(text: "Det, der bliver skrevet i teksten", at: UnitPoint(x: 0.3, y: 0.92), target: UnitPoint(x: 0.3, y: 0.555), width: 150),
        ])
}

/// The lock screen, when the diary is locked with Face ID.
#Preview("Guide bubbles: Lock screen") {
    let _ = pinClock()
    LockScreen(lock: AppLock.shared)
        .frame(width: 380, height: 420)
        .guideBubbles([
            GuideBubble(text: "Face ID spørges med det samme. Tryk her, hvis du annullerede", at: UnitPoint(x: 0.5, y: 0.88), target: UnitPoint(x: 0.29, y: 0.75), width: 220),
        ])
}

/// A day page made from a template with the calendar, place and weather fields.
#Preview("Guide bubbles: Template fields") {
    let _ = pinClock()
    guidePreview("""
    # Onsdag 2026-12-23

    ## Sted
    Aarhus C, Danmark

    ## Vejr
    3 °C, Overskyet (1 °C – 5 °C) · [Apple Weather](https://weatherkit.apple.com/legal-attribution.html)

    ## Kalender
    - Hele dagen: Juleaften
    - 14.00–15.00 Kaffe med Anna (Café Rosa)
    """, width: 640, height: 330)
    .guideBubbles([
        GuideBubble(text: "{{location}}", at: UnitPoint(x: 0.7, y: 0.43), target: UnitPoint(x: 0.26, y: 0.43), width: 110),
        GuideBubble(text: "{{weather}}", at: UnitPoint(x: 0.83, y: 0.64), target: UnitPoint(x: 0.52, y: 0.64), width: 100),
        GuideBubble(text: "{{calendar}}", at: UnitPoint(x: 0.8, y: 0.88), target: UnitPoint(x: 0.58, y: 0.88), width: 110),
    ])
}

#if os(macOS)
/// The timeline on the Mac.
#Preview("Guide bubbles: Timeline") {
    let _ = pinClock()
    let settings = previewSettings([
        "ganttPointsPerDay": 30.0,
        "ganttStart": exampleDay.addingTimeInterval(-5 * 86400).timeIntervalSinceReferenceDate,
        "ganttHidesClosed": false,
    ])
    GanttView(
        tasks: exampleTasks + DiaryTask.tasks(in: """
        - [ ] Kursus (@2026-12-10 09:00 - 2026-12-11 16:00)
        - [ ] Juleferie (@2026-12-22 - 2027-01-02)
        - [x] Konference #project/Hjemmeside (@2026-11-30 - 2026-12-02)
        """, path: "2026-12-01.md", entryDate: DiaryStore.date(forKey: "2026-12-01")),
        onOpen: { _ in },
        onSetStatus: { _, _ in },
        onReschedule: { _, _, _ in },
        onClose: {}
    )
    .defaultAppStorage(settings)
    .frame(width: 1100, height: 520)
    .guideBubbles([
        GuideBubble(text: "Zoom: knapperne, ⌘ + rul eller knib på pegefladen", at: UnitPoint(x: 0.66, y: 0.27), target: UnitPoint(x: 0.795, y: 0.108), width: 200),
        GuideBubble(text: "Træk i en bjælke for at flytte den, i en ende for at ændre start eller slut", at: UnitPoint(x: 0.8, y: 0.8), target: UnitPoint(x: 0.6, y: 0.925), width: 220),
        GuideBubble(text: "Klik for at åbne, højreklik for status", at: UnitPoint(x: 0.4, y: 0.72), target: UnitPoint(x: 0.58, y: 0.548), width: 180),
    ])
}
#endif

// MARK: - Pictures for presenting the app (social media)

/// The Mac window: the calendar with reminders and to-dos, and the example day in Preview mode.
#Preview("Dagenes") {
    let _ = pinClock(nil)
    ContentView(store: exampleDiaryStore(day: today), day: today)
        .defaultAppStorage(previewSettings(["sidePanel": "calendar", "editorShowsPreview": true]))
        .frame(width: 1280, height: 820)
}

/// The Mac window with the projects panel and a project note.
#Preview("Dagenes") {
    let _ = pinClock(nil)
    ContentView(store: exampleDiaryStore(day: today), day: today, filePath: "Projects/Have.md")
        .defaultAppStorage(previewSettings(["sidePanel": "projects", "editorShowsPreview": true]))
        .frame(width: 1280, height: 820)
}

/// The timeline with the example diary's projects, reminders and tidsrum.
#Preview("Dagenes") {
    let _ = pinClock(nil)
    let store = exampleDiaryStore(day: today)
    GanttView(
        tasks: store.reminders + store.todos,
        onOpen: { _ in },
        onSetStatus: { _, _ in },
        onReschedule: { _, _, _ in },
        onClose: {}
    )
    .defaultAppStorage(previewSettings([
        "ganttPointsPerDay": 26.0,
        "ganttStart": today.addingTimeInterval(-8 * 86400).timeIntervalSinceReferenceDate,
        "ganttHidesClosed": false,
    ]))
    .frame(width: 1280, height: 720)
}

/// The weekly review of the example week.
#Preview("Dagenes") {
    let _ = pinClock(nil)
    ReviewView(
        store: exampleDiaryStore(day: today),
        review: .week(containing: today),
        onChangeReview: { _ in },
        onOpenLink: { _, _ in },
        onOpenTag: { _ in }
    )
    .defaultAppStorage(previewSettings([:]))
    .frame(width: 1100, height: 760)
}

// MARK: - App Store screenshots

#if os(macOS)
/// Size of the Mac pictures for the App Store (`Trin-10/macos-*.png`): rendered in light mode (in the Mac's own
/// accent colour, which `Color.accentColor` follows), then scaled to 1440 × 900 pixels.
private let appStoreMacSize = CGSize(width: 1280, height: 750)

#Preview("Dagenes") {
    let _ = pinClock(nil)
    ContentView(store: exampleDiaryStore(day: today), day: today)
        .defaultAppStorage(previewSettings(["sidePanel": "calendar", "editorShowsPreview": true]))
        .preferredColorScheme(.light)
        .frame(width: appStoreMacSize.width, height: appStoreMacSize.height)
}

#Preview("Dagenes") {
    let _ = pinClock(nil)
    ContentView(store: exampleDiaryStore(day: today), day: today, filePath: "Projects/Have.md")
        .defaultAppStorage(previewSettings(["sidePanel": "projects", "editorShowsPreview": true]))
        .preferredColorScheme(.light)
        .frame(width: appStoreMacSize.width, height: appStoreMacSize.height)
}

#Preview("Dagenes") {
    let _ = pinClock(nil)
    ContentView(store: exampleDiaryStore(day: today), day: today)
        .defaultAppStorage(previewSettings(["sidePanel": "tags", "editorShowsPreview": false]))
        .preferredColorScheme(.light)
        .frame(width: appStoreMacSize.width, height: appStoreMacSize.height)
}

#Preview("Dagenes") {
    let _ = pinClock(nil)
    let store = exampleDiaryStore(day: today)
    GanttView(
        tasks: store.reminders + store.todos,
        onOpen: { _ in },
        onSetStatus: { _, _ in },
        onReschedule: { _, _, _ in },
        onClose: {}
    )
    .defaultAppStorage(previewSettings([
        "ganttPointsPerDay": 30.0,
        "ganttStart": today.addingTimeInterval(-6 * 86400).timeIntervalSinceReferenceDate,
        "ganttHidesClosed": false,
    ]))
    .preferredColorScheme(.light)
    .frame(width: appStoreMacSize.width, height: appStoreMacSize.width / 1.6)
}

#Preview("Dagenes") {
    let _ = pinClock(nil)
    ReviewView(
        store: exampleDiaryStore(day: today),
        review: .week(containing: today),
        onChangeReview: { _ in },
        onOpenLink: { _, _ in },
        onOpenTag: { _ in }
    )
    .defaultAppStorage(previewSettings([:]))
    .preferredColorScheme(.light)
    .frame(width: appStoreMacSize.width, height: appStoreMacSize.width / 1.6)
}
#endif

/// Launch argument that opens the whole app on the example diary (around today) instead of the real diary
/// folder, for the App Store screenshots in `Trin-10`. Previews are rendered too small for the App Store, so the
/// pictures are taken of the running app in the Simulator and on the Mac. Settings can be given as launch
/// arguments too, e.g. `-sidePanel projects -editorShowsPreview YES -lastOpenFilePath Projects/Have.md`.
let appStoreScreenshotsArgument = "-AppStoreScreenshots"

/// The store for the App Store screenshots. On the Mac the window is also sized to 1440 × 900 points, so a
/// picture of it on a Retina screen is 2880 × 1800 pixels, one of the App Store's Mac sizes.
@MainActor func appStoreScreenshotsStore() -> DiaryStore {
    let _ = pinClock(nil)
    #if os(macOS)
    Task { @MainActor in
        try? await Task.sleep(for: .seconds(1))
        for window in NSApp.windows where window.isVisible {
            window.setFrame(NSRect(x: 60, y: 60, width: 1440, height: 900), display: true)
        }
    }
    #endif
    return exampleDiaryStore(day: today)
}
#endif
