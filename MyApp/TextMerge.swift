import Foundation

/// Merges two versions of a text that were changed separately (for example on the iPhone and the Mac at the
/// same time), line by line, like Git does. Changes to different lines are both kept. Where both versions
/// changed the same lines differently, both are kept, marked so the user can choose: nothing is lost.
nonisolated enum TextMerge {
    /// The marks around lines changed differently in the two versions.
    static let conflictStart = "⚠️ Changed on two devices – keep the version you want and delete the rest:"
    static let localHeading = "▼ This device"
    static let otherHeading = "▼ Other device"
    static let conflictEnd = "▲"

    /// Merges `local` (changed here) and `other` (changed elsewhere), which both started from `base`.
    /// `hasConflicts` is true when some lines had to be kept in both versions.
    static func merge(base: String, local: String, other: String) -> (text: String, hasConflicts: Bool) {
        if local == other || other == base { return (local, false) }
        if local == base { return (other, false) }
        let baseLines = lines(base), localLines = lines(local), otherLines = lines(other)
        let localHunks = hunks(from: baseLines, to: localLines)
        let otherHunks = hunks(from: baseLines, to: otherLines)

        var result: [String] = []
        var hasConflicts = false
        var position = 0
        var localIndex = 0, otherIndex = 0
        while localIndex < localHunks.count || otherIndex < otherHunks.count {
            // The next change, and every change from either side that touches the same lines.
            let start = min(
                localIndex < localHunks.count ? localHunks[localIndex].baseStart : Int.max,
                otherIndex < otherHunks.count ? otherHunks[otherIndex].baseStart : Int.max
            )
            var end = start
            var localGroup: [Hunk] = [], otherGroup: [Hunk] = []
            var grew = true
            while grew {
                grew = false
                if localIndex < localHunks.count, overlaps(localHunks[localIndex], start: start, end: end) {
                    localGroup.append(localHunks[localIndex])
                    end = max(end, localHunks[localIndex].baseEnd)
                    localIndex += 1
                    grew = true
                }
                if otherIndex < otherHunks.count, overlaps(otherHunks[otherIndex], start: start, end: end) {
                    otherGroup.append(otherHunks[otherIndex])
                    end = max(end, otherHunks[otherIndex].baseEnd)
                    otherIndex += 1
                    grew = true
                }
            }
            result += baseLines[position..<start]
            let localVersion = version(of: baseLines, from: start, to: end, with: localGroup)
            let otherVersion = version(of: baseLines, from: start, to: end, with: otherGroup)
            if otherGroup.isEmpty || localVersion == otherVersion {
                result += localVersion
            } else if localGroup.isEmpty {
                result += otherVersion
            } else {
                hasConflicts = true
                result += [conflictStart, localHeading] + localVersion + [otherHeading] + otherVersion + [conflictEnd]
            }
            position = end
        }
        result += baseLines[position...]
        return (result.joined(separator: lineEnding(of: local)), hasConflicts)
    }

    /// Merges two versions without knowing what they started from (as for iCloud's conflict versions):
    /// lines found in both are taken as the starting point, so lines added on either side are all kept.
    static func merge(_ first: String, _ second: String) -> (text: String, hasConflicts: Bool) {
        let firstLines = lines(first), secondLines = lines(second)
        var onlyInFirst = Set<Int>()
        for change in secondLines.difference(from: firstLines) {
            if case .remove(let offset, _, _) = change {
                onlyInFirst.insert(offset)
            }
        }
        let common = firstLines.indices.filter { !onlyInFirst.contains($0) }.map { firstLines[$0] }
        return merge(base: common.joined(separator: lineEnding(of: first)), local: first, other: second)
    }

    // MARK: Changes

    /// A change: the base lines `baseStart..<baseEnd` replaced by `lines` (an insertion when the range is empty).
    private struct Hunk {
        var baseStart: Int
        var baseEnd: Int
        var lines: [String]
    }

    /// The text's lines. `"\r\n"` (Windows) is a single `Character` in Swift, so both kinds of line break
    /// are split on; `lineEnding(of:)` puts the right one back.
    private static func lines(_ text: String) -> [String] {
        text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }.map(String.init)
    }

    /// The text's line break: Windows (`\r\n`) if it has any, else `\n`.
    private static func lineEnding(of text: String) -> String {
        text.contains("\r\n") ? "\r\n" : "\n"
    }

    /// The changes that turn `base` into `other`, as hunks in order.
    private static func hunks(from base: [String], to other: [String]) -> [Hunk] {
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in other.difference(from: base) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var hunks: [Hunk] = []
        var current: Hunk?
        var baseIndex = 0, otherIndex = 0
        while baseIndex < base.count || otherIndex < other.count {
            if baseIndex < base.count, removed.contains(baseIndex) {
                var hunk = current ?? Hunk(baseStart: baseIndex, baseEnd: baseIndex, lines: [])
                baseIndex += 1
                hunk.baseEnd = baseIndex
                current = hunk
            } else if otherIndex < other.count, inserted.contains(otherIndex) {
                var hunk = current ?? Hunk(baseStart: baseIndex, baseEnd: baseIndex, lines: [])
                hunk.lines.append(other[otherIndex])
                otherIndex += 1
                current = hunk
            } else {
                if let hunk = current {
                    hunks.append(hunk)
                    current = nil
                }
                baseIndex += 1
                otherIndex += 1
            }
        }
        if let hunk = current {
            hunks.append(hunk)
        }
        return hunks
    }

    /// Whether a change touches the lines `start..<end`, or adds lines at the same place.
    private static func overlaps(_ hunk: Hunk, start: Int, end: Int) -> Bool {
        hunk.baseStart < end || hunk.baseStart == start
    }

    /// The base lines `start..<end` with `hunks` (all inside that range, in order) applied.
    private static func version(of base: [String], from start: Int, to end: Int, with hunks: [Hunk]) -> [String] {
        var lines: [String] = []
        var position = start
        for hunk in hunks {
            lines += base[position..<hunk.baseStart]
            lines += hunk.lines
            position = hunk.baseEnd
        }
        lines += base[position..<end]
        return lines
    }
}
