import Foundation

/// Templates for new day entries and notes: Markdown files in the diary's `Templates` folder.
///
/// Placeholders are filled in when a template is used (the same as in Obsidian):
/// `{{date}}` (`2026-12-03`), `{{time}}` (`14:30`), `{{title}}` (the note's name or the day),
/// `{{weekday}}` (`Thursday`, in the system language), `{{week}}` (the ISO week number) and
/// `{{project}}` (a new project's name, as used in its `#project/…` tag).
/// When adding a template to a page, `{{calendar}}`, `{{location}}` and `{{weather}}` are also filled in
/// (see `DayContext`).
///
/// Until the files exist, built-in `Daily` and `Project` templates are used.
enum DiaryTemplates {
    /// The folder with the templates, relative to the diary folder. Its tasks don't appear in the lists.
    nonisolated static let folder = "Templates"
    static let dailyName = "Daily"
    static let projectName = "Project"
    nonisolated static let weeklyReviewName = "Weekly Review"
    nonisolated static let monthlyReviewName = "Monthly Review"

    /// The built-in templates, used when there's no file with that name in the `Templates` folder.
    nonisolated static let builtIn: [String: String] = [
        dailyName: """
        # {{weekday}} {{date}}

        ## Today's focus
        - [ ]

        ## Notes


        """,
        projectName: """
        # {{title}}

        #project/{{project}}

        ## Goal


        ## Tasks
        - [ ]

        ## Notes


        ## Log
        - {{date}}: Project started

        """,
        weeklyReviewName: """
        # {{title}}

        ## What went well?


        ## What was hard?


        ## What did I learn?


        ## What do I want to focus on next week?


        """,
        monthlyReviewName: """
        # {{title}}

        ## Highlights of the month


        ## What was hard?


        ## What did I learn?


        ## What do I want to focus on next month?


        """,
    ]

    /// Whether `path` (relative to the diary folder) is in the templates folder.
    nonisolated static func contains(_ path: String) -> Bool {
        path.lowercased().hasPrefix(folder.lowercased() + "/")
    }

    /// The names (without `.md`) of the templates: the files in the `Templates` folder, plus the built-in
    /// ones that haven't got a file, sorted by name.
    nonisolated static func names(in diaryFolderURL: URL) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: diaryFolderURL.appending(path: folder).path(percentEncoded: false))) ?? []
        var names = Set(files.compactMap(CoordinatedFiles.visibleName).filter { $0.lowercased().hasSuffix(".md") }.map { String($0.dropLast(3)) })
        for name in builtIn.keys where !names.contains(where: { $0.lowercased() == name.lowercased() }) {
            names.insert(name)
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The text of a template: its file, or the built-in template of that name.
    static func text(named name: String, in diaryFolderURL: URL) -> String? {
        let url = diaryFolderURL.appending(path: folder).appending(path: name + ".md")
        if let text = try? CoordinatedFiles.string(at: url) {
            return text
        }
        return builtIn[name]
    }

    /// `template` with its placeholders filled in.
    /// `extra` holds more placeholders' values (see `DayContext`).
    static func fill(_ template: String, title: String, date: Date, project: String? = nil, now: Date = .now,
                     extra: [String: String] = [:]) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        var values: [String: String] = [
            "date": DiaryStore.key(for: date),
            "time": now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)),
            "title": title,
            "weekday": date.formatted(.dateTime.weekday(.wide)).localizedCapitalized,
            "week": String(calendar.component(.weekOfYear, from: date)),
            "project": project ?? title,
        ]
        values.merge(extra) { $1 }
        return template.replacing(placeholder) { match in
            values[match.output.name.lowercased()] ?? String(match.output.0)
        }
    }

    /// The names (lowercased) of the placeholders in `template`.
    static func placeholders(in template: String) -> Set<String> {
        Set(template.matches(of: placeholder).map { $0.output.name.lowercased() })
    }

    private static var placeholder: Regex<(Substring, name: Substring)> {
        /\{\{\s*(?<name>[a-zA-Z]+)\s*\}\}/
    }

    /// A project name as it can be written in a tag (tags can't contain spaces or `#`): `My site` → `My-site`.
    static func tagName(forProject name: String) -> String {
        name.split { $0.isWhitespace || $0 == "#" }.joined(separator: "-")
    }
}
