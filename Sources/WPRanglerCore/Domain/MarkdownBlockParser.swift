// SPDX-License-Identifier: MIT

import Foundation

/// Structured block produced by ``MarkdownBlockParser`` for native SwiftUI rendering
/// without any third-party Markdown or HTML libraries.
public enum MarkdownBlock: Sendable, Equatable, Hashable {
    /// ATX heading (`#` through `######`) with heading level `1...6` and inline Markdown text.
    case heading(level: Int, text: String)
    /// Regular text paragraph preserving intentional line breaks for inline Markdown rendering.
    case paragraph(String)
    /// Fenced code block (`` ```lang ... ``` ``) with optional language hint and verbatim source text.
    case codeBlock(language: String?, code: String)
    /// Blockquote (`> ...`) containing inline Markdown text.
    case blockquote(String)
    /// Unordered bullet item (`- `, `* `, `+ `) with inline Markdown text.
    case bulletItem(text: String)
    /// Ordered list item (`1. `) with display index and inline Markdown text.
    case numberedItem(number: Int, text: String)
    /// GitHub task list checkbox (`- [x] ` or `- [ ] `) with completion state and inline Markdown text.
    case taskItem(checked: Bool, text: String)
    /// Thematic horizontal rule (`---`, `***`, `___`).
    case horizontalRule
}

/// Pure-Swift, zero-dependency block-level parser for GitHub-flavored Markdown PR descriptions and comments.
///
/// Strips HTML comments (`<!-- ... -->`) and splits raw Markdown into structured ``MarkdownBlock`` elements
/// so SwiftUI can render headings, fenced code blocks, task lists, lists, quotes, and rules cleanly alongside
/// Apple's native `AttributedString(markdown:)` inline styling.
public enum MarkdownBlockParser {
    /// Removes single-line and multi-line HTML comments (`<!-- ... -->`) from `source`.
    ///
    /// - Parameter source: Raw Markdown string possibly containing bot HTML comment tags.
    /// - Returns: Markdown string with HTML comment blocks stripped.
    public static func stripHTMLComments(_ source: String) -> String {
        var result = source
        while let start = result.range(of: "<!--") {
            if let end = result.range(of: "-->", range: start.upperBound..<result.endIndex) {
                result.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                result.removeSubrange(start.lowerBound..<result.endIndex)
                break
            }
        }
        return result
    }

    /// Parses raw GitHub Markdown into ordered ``MarkdownBlock`` values.
    ///
    /// - Parameter source: Raw Markdown string (PR description or comment body).
    /// - Returns: Sequence of parsed ``MarkdownBlock`` elements.
    public static func parse(_ source: String) -> [MarkdownBlock] {
        let cleaned = stripHTMLComments(source)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = cleaned.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var paragraphLines: [String] = []
        var index = 0

        func flushParagraph() {
            let joined = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                blocks.append(.paragraph(joined))
            }
            paragraphLines.removeAll(keepingCapacity: true)
        }

        while index < lines.count {
            let rawLine = lines[index]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            // Blank line separates paragraphs
            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            // Fenced code block (``` or ~~~)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph()
                let fencePrefix = trimmed.hasPrefix("```") ? "```" : "~~~"
                let langRaw = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                let language = langRaw.isEmpty ? nil : langRaw
                var codeLines: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix(fencePrefix) {
                        index += 1
                        break
                    }
                    codeLines.append(candidate)
                    index += 1
                }
                blocks.append(.codeBlock(language: language, code: codeLines.joined(separator: "\n")))
                continue
            }

            // Horizontal rule (---, ***, ___)
            if isHorizontalRule(trimmed) {
                flushParagraph()
                blocks.append(.horizontalRule)
                index += 1
                continue
            }

            // ATX Heading (# ... ######)
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(heading)
                index += 1
                continue
            }

            // Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while index < lines.count {
                    let qTrimmed = lines[index].trimmingCharacters(in: .whitespaces)
                    guard qTrimmed.hasPrefix(">") else { break }
                    var content = String(qTrimmed.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    index += 1
                }
                let joinedQuote = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joinedQuote.isEmpty {
                    blocks.append(.blockquote(joinedQuote))
                }
                continue
            }

            // GitHub task item (- [x] / - [ ] / * [x] / * [ ])
            if let task = parseTaskItem(trimmed) {
                flushParagraph()
                blocks.append(task)
                index += 1
                continue
            }

            // Bullet list item (- , * , + )
            if let bullet = parseBulletItem(trimmed) {
                flushParagraph()
                blocks.append(bullet)
                index += 1
                continue
            }

            // Ordered list item (1. , 2. )
            if let numbered = parseNumberedItem(trimmed) {
                flushParagraph()
                blocks.append(numbered)
                index += 1
                continue
            }

            // Regular paragraph line
            paragraphLines.append(rawLine)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    // MARK: - Private Line Matchers

    /// Returns `true` when `line` consists of 3+ matching `-`, `*`, or `_` characters (ignoring spaces).
    private static func isHorizontalRule(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3, let first = stripped.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return stripped.allSatisfy { $0 == first }
    }

    /// Parses an ATX heading (`# Title` through `###### Title`).
    private static func parseHeading(_ line: String) -> MarkdownBlock? {
        var hashes = 0
        for ch in line {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let remainder = line.dropFirst(hashes)
        guard remainder.first == " " else { return nil }
        let title = remainder.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return .heading(level: hashes, text: title)
    }

    /// Parses a GitHub task list line (`- [x] Done` or `- [ ] Todo`).
    private static func parseTaskItem(_ line: String) -> MarkdownBlock? {
        guard line.count >= 6 else { return nil }
        let prefixes: [(String, Bool)] = [
            ("- [x] ", true), ("- [X] ", true), ("- [ ] ", false),
            ("* [x] ", true), ("* [X] ", true), ("* [ ] ", false),
            ("+ [x] ", true), ("+ [X] ", true), ("+ [ ] ", false)
        ]
        for (prefix, checked) in prefixes where line.hasPrefix(prefix) {
            let text = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return .taskItem(checked: checked, text: text)
        }
        return nil
    }

    /// Parses an unordered bullet line (`- `, `* `, `+ `).
    private static func parseBulletItem(_ line: String) -> MarkdownBlock? {
        for prefix in ["- ", "* ", "+ "] where line.hasPrefix(prefix) {
            let text = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            return .bulletItem(text: text)
        }
        return nil
    }

    /// Parses a numbered list line (`1. Item`).
    private static func parseNumberedItem(_ line: String) -> MarkdownBlock? {
        guard let dotIndex = line.firstIndex(of: ".") else { return nil }
        let numStr = String(line[..<dotIndex])
        guard !numStr.isEmpty, let number = Int(numStr) else { return nil }
        let afterDot = line.index(after: dotIndex)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        let text = String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .numberedItem(number: number, text: text)
    }
}
