// SPDX-License-Identifier: MIT

import Foundation

/// Display layout mode for the native pull request Files diff viewer.
public enum PRDiffLayoutMode: String, CaseIterable, Identifiable, Sendable {
    /// Unified single-column diff showing deletions and additions stacked inline.
    case inline
    /// Split two-column diff comparing base (left) and head (right) lines side by side.
    case sideBySide

    /// Stable identifier backed by the raw string value.
    public var id: String { rawValue }

    /// Short title displayed in the segmented layout picker.
    public var displayTitle: String {
        switch self {
        case .inline: return "Inline"
        case .sideBySide: return "Side-by-Side"
        }
    }
}

/// Number of unchanged context lines displayed before and after each diff change block.
public enum PRDiffContextLevel: String, CaseIterable, Identifiable, Sendable {
    /// Show 1 unchanged context line before and after changes.
    case c1 = "1"
    /// Show 2 unchanged context lines before and after changes.
    case c2 = "2"
    /// Show 3 unchanged context lines before and after changes (GitHub default).
    case c3 = "3"
    /// Show 5 unchanged context lines before and after changes.
    case c5 = "5"
    /// Show 10 unchanged context lines before and after changes.
    case c10 = "10"
    /// Show 25 unchanged context lines before and after changes.
    case c25 = "25"
    /// Show all lines in the file with changes highlighted inline.
    case all = "all"

    /// Stable identifier backed by the raw string value.
    public var id: String { rawValue }

    /// Numeric context line radius, or `nil` when displaying the entire file (`.all`).
    public var lineCount: Int? {
        switch self {
        case .c1: return 1
        case .c2: return 2
        case .c3: return 3
        case .c5: return 5
        case .c10: return 10
        case .c25: return 25
        case .all: return nil
        }
    }

    /// Whether this context setting requires fetching the full file content beyond GitHub's 3-line patch.
    public var requiresFullFile: Bool {
        switch self {
        case .c1, .c2, .c3: return false
        case .c5, .c10, .c25, .all: return true
        }
    }

    /// Compact badge label for the context selector button (e.g., `"3"`, `"25"`, `"All"`).
    public var shortLabel: String {
        switch self {
        case .all: return "All"
        default: return rawValue
        }
    }

    /// Descriptive menu item label (e.g., `"3 lines"`, `"All lines"`).
    public var menuTitle: String {
        switch self {
        case .c1: return "1 line"
        case .all: return "All lines"
        default: return "\(rawValue) lines"
        }
    }
}

/// Classification of a single line inside a parsed unified diff hunk.
public enum PRDiffLineKind: String, Sendable, Equatable, Hashable {
    /// Unchanged context line present in both base and head revisions.
    case context
    /// Line added in the pull request head revision (`+`).
    case addition
    /// Line removed from the pull request base revision (`-`).
    case deletion
}

/// Single line inside a parsed diff hunk with base/head line numbers and code text.
public struct PRDiffLine: Identifiable, Sendable, Equatable, Hashable {
    /// Stable identifier scoped to this line's kind and base/head coordinates.
    public let id: String
    /// Change classification (`.context`, `.addition`, or `.deletion`).
    public let kind: PRDiffLineKind
    /// 1-based line number in the base (old) file, or `nil` for added lines.
    public let oldLineNumber: Int?
    /// 1-based line number in the head (new) file, or `nil` for deleted lines.
    public let newLineNumber: Int?
    /// Line content with the leading unified diff marker (`+`, `-`, or space) stripped.
    public let text: String

    /// Primary line number used when attaching an inline GitHub review comment to this line.
    public var commentLineNumber: Int? {
        kind == .deletion ? oldLineNumber : (newLineNumber ?? oldLineNumber)
    }

    /// Diff side (`LEFT` for deletions, `RIGHT` for additions and context) used when posting comments.
    public var commentSide: PRDiffSide {
        kind == .deletion ? .left : .right
    }

    /// Creates a parsed diff line.
    ///
    /// - Parameters:
    ///   - kind: Change classification.
    ///   - oldLineNumber: Optional 1-based line number in the base file.
    ///   - newLineNumber: Optional 1-based line number in the head file.
    ///   - text: Source code line content without diff prefix marker.
    public init(
        kind: PRDiffLineKind,
        oldLineNumber: Int?,
        newLineNumber: Int?,
        text: String
    ) {
        self.id = "\(kind.rawValue)-\(oldLineNumber.map(String.init) ?? "x")-\(newLineNumber.map(String.init) ?? "x")"
        self.kind = kind
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.text = text
    }
}

/// Contiguous diff hunk starting at a base/head line offset with ordered ``PRDiffLine`` entries.
public struct PRDiffHunk: Identifiable, Sendable, Equatable, Hashable {
    /// Stable identifier derived from the hunk's base/head coordinates.
    public let id: String
    /// Starting 1-based line number in the base file.
    public let oldStart: Int
    /// Number of base lines represented in this hunk.
    public let oldCount: Int
    /// Starting 1-based line number in the head file.
    public let newStart: Int
    /// Number of head lines represented in this hunk.
    public let newCount: Int
    /// Human-readable unified hunk header (e.g., `"@@ -12,7 +12,9 @@ func rotate()"`).
    public let header: String
    /// Ordered lines belonging to this hunk.
    public let lines: [PRDiffLine]

    /// Creates a diff hunk.
    public init(
        oldStart: Int,
        oldCount: Int,
        newStart: Int,
        newCount: Int,
        header: String,
        lines: [PRDiffLine]
    ) {
        self.id = "hunk-\(oldStart)-\(oldCount)-\(newStart)-\(newCount)-\(lines.count)"
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.header = header
        self.lines = lines
    }
}

/// Paired base (left) and head (right) lines for Side-by-Side diff presentation.
public struct PRSideBySideRow: Identifiable, Sendable, Equatable, Hashable {
    /// Stable row identifier derived from its left and right line IDs.
    public let id: String
    /// Base (left) line, or `nil` for an unmatched addition on the right.
    public let left: PRDiffLine?
    /// Head (right) line, or `nil` for an unmatched deletion on the left.
    public let right: PRDiffLine?

    /// Creates a paired side-by-side diff row.
    public init(left: PRDiffLine?, right: PRDiffLine?) {
        self.id = "sbs-\(left?.id ?? "nil")|\(right?.id ?? "nil")"
        self.left = left
        self.right = right
    }
}

/// Pure-Swift, zero-dependency unified diff parser, context-window expander/slicer,
/// and side-by-side row aligner for native GitHub PR file diffs.
public enum UnifiedDiffParser {
    /// Parses a standard GitHub unified diff `patch` string into ordered ``PRDiffHunk`` values.
    ///
    /// - Parameter patch: Unified diff patch string returned by `GET /pulls/{n}/files`.
    /// - Returns: Parsed hunks with accurate base and head line numbers.
    public static func parse(patch: String) -> [PRDiffHunk] {
        guard !patch.isEmpty else { return [] }

        let normalized = patch
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var rawLines = normalized.components(separatedBy: "\n")
        if rawLines.last == "" {
            rawLines.removeLast()
        }

        var hunks: [PRDiffHunk] = []
        var currentHeader: (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, header: String)?
        var currentLines: [PRDiffLine] = []
        var oldLine = 0
        var newLine = 0

        func flushHunk() {
            guard let hdr = currentHeader else { return }
            hunks.append(
                PRDiffHunk(
                    oldStart: hdr.oldStart,
                    oldCount: hdr.oldCount,
                    newStart: hdr.newStart,
                    newCount: hdr.newCount,
                    header: hdr.header,
                    lines: currentLines
                )
            )
            currentHeader = nil
            currentLines.removeAll(keepingCapacity: true)
        }

        for rawLine in rawLines {
            if let parsed = parseHunkHeader(rawLine) {
                flushHunk()
                currentHeader = parsed
                oldLine = parsed.oldStart
                newLine = parsed.newStart
                continue
            }

            guard currentHeader != nil else { continue }

            if rawLine.hasPrefix("\\") {
                // Skip "\ No newline at end of file" markers
                continue
            }

            if rawLine.hasPrefix("+") {
                currentLines.append(
                    PRDiffLine(
                        kind: .addition,
                        oldLineNumber: nil,
                        newLineNumber: newLine,
                        text: String(rawLine.dropFirst())
                    )
                )
                newLine += 1
            } else if rawLine.hasPrefix("-") {
                currentLines.append(
                    PRDiffLine(
                        kind: .deletion,
                        oldLineNumber: oldLine,
                        newLineNumber: nil,
                        text: String(rawLine.dropFirst())
                    )
                )
                oldLine += 1
            } else if rawLine.hasPrefix(" ") {
                currentLines.append(
                    PRDiffLine(
                        kind: .context,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine,
                        text: String(rawLine.dropFirst())
                    )
                )
                oldLine += 1
                newLine += 1
            } else {
                // Empty context line when trailing space was stripped by transport/editor
                currentLines.append(
                    PRDiffLine(
                        kind: .context,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine,
                        text: rawLine
                    )
                )
                oldLine += 1
                newLine += 1
            }
        }

        flushHunk()
        return hunks
    }

    /// Produces diff hunks adjusted to the requested `context` radius (`1`, `2`, `3`, `5`, `10`, `25`, or `All`).
    ///
    /// - For `1`, `2`, or `3` context lines, trims directly from `patch` with zero extra network calls.
    /// - For `5`, `10`, `25`, or `All`, splices unchanged lines from `fullHeadContent` (when available)
    ///   around and between patch hunks so expanded context displays authentic source lines.
    ///
    /// - Parameters:
    ///   - patch: Unified diff patch string from GitHub.
    ///   - fullHeadContent: Optional complete file text at the PR's head commit SHA.
    ///   - context: Desired unchanged context radius before and after changes.
    /// - Returns: Ordered ``PRDiffHunk`` slices ready for inline or side-by-side rendering.
    public static func hunks(
        from patch: String?,
        fullHeadContent: String? = nil,
        context: PRDiffContextLevel
    ) -> [PRDiffHunk] {
        guard let patch, !patch.isEmpty else { return [] }
        let baseHunks = parse(patch: patch)
        guard !baseHunks.isEmpty else { return [] }

        if context.requiresFullFile, let fullHeadContent {
            let fullTimeline = spliceFullFileTimeline(hunks: baseHunks, fullHeadContent: fullHeadContent)
            if context == .all {
                return [makeHunk(from: fullTimeline, sectionSuffix: "")]
            }
            if let radius = context.lineCount {
                return sliceTimelineIntoHunks(lines: fullTimeline, contextRadius: radius)
            }
        }

        // Trim/slice each independent GitHub patch hunk down to the chosen radius (1, 2, 3, or fallback).
        guard let radius = context.lineCount else {
            return baseHunks
        }
        return baseHunks.flatMap { hunk in
            sliceTimelineIntoHunks(
                lines: hunk.lines,
                contextRadius: radius,
                sectionSuffix: extractSectionSuffix(from: hunk.header)
            )
        }
    }

    /// Converts a unified ``PRDiffHunk`` into paired base/head ``PRSideBySideRow`` entries.
    ///
    /// Consecutive deletion and addition runs are aligned side-by-side index-by-index so
    /// modified blocks line up cleanly across left and right columns.
    ///
    /// - Parameter hunk: Parsed diff hunk to align.
    /// - Returns: Ordered side-by-side rows.
    public static func sideBySideRows(for hunk: PRDiffHunk) -> [PRSideBySideRow] {
        var rows: [PRSideBySideRow] = []
        let lines = hunk.lines
        var index = 0

        while index < lines.count {
            let line = lines[index]
            switch line.kind {
            case .context:
                rows.append(PRSideBySideRow(left: line, right: line))
                index += 1

            case .deletion:
                var deletions: [PRDiffLine] = []
                while index < lines.count && lines[index].kind == .deletion {
                    deletions.append(lines[index])
                    index += 1
                }
                var additions: [PRDiffLine] = []
                while index < lines.count && lines[index].kind == .addition {
                    additions.append(lines[index])
                    index += 1
                }
                let pairCount = max(deletions.count, additions.count)
                for offset in 0..<pairCount {
                    let left = offset < deletions.count ? deletions[offset] : nil
                    let right = offset < additions.count ? additions[offset] : nil
                    rows.append(PRSideBySideRow(left: left, right: right))
                }

            case .addition:
                rows.append(PRSideBySideRow(left: nil, right: line))
                index += 1
            }
        }

        return rows
    }

    // MARK: - Private Splicing & Slicing Helpers

    /// Parses `@@ -oldStart,oldCount +newStart,newCount @@ section` hunk header strings.
    private static func parseHunkHeader(
        _ line: String
    ) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, header: String)? {
        guard line.hasPrefix("@@ ") else { return nil }
        let pattern = "^@@ -(\\d+)(?:,(\\d+))? \\+(\\d+)(?:,(\\d+))? @@(.*)$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, range: nsRange) else { return nil }

        func intGroup(_ idx: Int, defaultValue: Int = 1) -> Int {
            let range = match.range(at: idx)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: line) else {
                return defaultValue
            }
            return Int(line[swiftRange]) ?? defaultValue
        }

        let oldStart = intGroup(1, defaultValue: 1)
        let oldCount = intGroup(2, defaultValue: 1)
        let newStart = intGroup(3, defaultValue: 1)
        let newCount = intGroup(4, defaultValue: 1)
        return (oldStart, oldCount, newStart, newCount, line)
    }

    /// Reconstructs the complete line-by-line file diff by filling gaps between patch hunks with lines from `fullHeadContent`.
    private static func spliceFullFileTimeline(
        hunks: [PRDiffHunk],
        fullHeadContent: String
    ) -> [PRDiffLine] {
        let normalized = fullHeadContent
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var headLines = normalized.components(separatedBy: "\n")
        if headLines.last == "" && normalized.hasSuffix("\n") {
            headLines.removeLast()
        }

        var timeline: [PRDiffLine] = []
        var currentOld = 1
        var currentNew = 1

        for hunk in hunks {
            // Skip if this is a pure-deletion hunk at line 0 (removed file)
            if hunk.newStart == 0 && hunk.newCount == 0 {
                timeline.append(contentsOf: hunk.lines)
                continue
            }

            let targetNew = max(1, hunk.newStart)
            // Compute base line offset matching this hunk's start so oldLineNumber stays exact
            let gapLength = max(0, targetNew - currentNew)
            if gapLength > 0 {
                let expectedOldStart = max(1, hunk.oldStart)
                let startOld = max(currentOld, expectedOldStart - gapLength)
                var oldCursor = startOld
                while currentNew < targetNew && currentNew <= headLines.count {
                    timeline.append(
                        PRDiffLine(
                            kind: .context,
                            oldLineNumber: oldCursor,
                            newLineNumber: currentNew,
                            text: headLines[currentNew - 1]
                        )
                    )
                    oldCursor += 1
                    currentNew += 1
                }
                currentOld = oldCursor
            }

            // Append hunk lines while skipping any lines already emitted by overlapping coordinates
            for line in hunk.lines {
                if let newNo = line.newLineNumber, newNo < currentNew {
                    continue
                }
                timeline.append(line)
                if let oldNo = line.oldLineNumber {
                    currentOld = max(currentOld, oldNo + 1)
                }
                if let newNo = line.newLineNumber {
                    currentNew = max(currentNew, newNo + 1)
                }
            }
        }

        // Fill trailing unchanged lines after the final hunk
        while currentNew <= headLines.count {
            timeline.append(
                PRDiffLine(
                    kind: .context,
                    oldLineNumber: currentOld,
                    newLineNumber: currentNew,
                    text: headLines[currentNew - 1]
                )
            )
            currentOld += 1
            currentNew += 1
        }

        return timeline
    }

    /// Slices a contiguous diff line timeline into hunks keeping `contextRadius` unchanged lines around each change.
    private static func sliceTimelineIntoHunks(
        lines: [PRDiffLine],
        contextRadius: Int,
        sectionSuffix: String = ""
    ) -> [PRDiffHunk] {
        guard !lines.isEmpty else { return [] }
        let changeIndices = lines.indices.filter { lines[$0].kind != .context }
        guard !changeIndices.isEmpty else {
            return [makeHunk(from: lines, sectionSuffix: sectionSuffix)]
        }

        var ranges: [ClosedRange<Int>] = []
        for idx in changeIndices {
            let lower = max(0, idx - contextRadius)
            let upper = min(lines.count - 1, idx + contextRadius)
            if let last = ranges.last, lower <= last.upperBound + 1 {
                ranges[ranges.count - 1] = last.lowerBound...max(last.upperBound, upper)
            } else {
                ranges.append(lower...upper)
            }
        }

        return ranges.enumerated().map { offset, range in
            let slice = Array(lines[range])
            let suffix = offset == 0 ? sectionSuffix : ""
            return makeHunk(from: slice, sectionSuffix: suffix)
        }
    }

    /// Builds a ``PRDiffHunk`` with recalculated `@@ -oldStart,oldCount +newStart,newCount @@` header.
    private static func makeHunk(from lines: [PRDiffLine], sectionSuffix: String) -> PRDiffHunk {
        let oldNumbers = lines.compactMap(\.oldLineNumber)
        let newNumbers = lines.compactMap(\.newLineNumber)
        let oldStart = oldNumbers.first ?? 0
        let oldCount = oldNumbers.count
        let newStart = newNumbers.first ?? 0
        let newCount = newNumbers.count
        let header = "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@\(sectionSuffix)"
        return PRDiffHunk(
            oldStart: oldStart,
            oldCount: oldCount,
            newStart: newStart,
            newCount: newCount,
            header: header,
            lines: lines
        )
    }

    /// Extracts any trailing function/context suffix after the closing `@@` in a hunk header.
    private static func extractSectionSuffix(from header: String) -> String {
        guard let firstRange = header.range(of: "@@ "),
              let secondRange = header.range(of: " @@", range: firstRange.upperBound..<header.endIndex) else {
            return ""
        }
        return String(header[secondRange.upperBound...])
    }
}
