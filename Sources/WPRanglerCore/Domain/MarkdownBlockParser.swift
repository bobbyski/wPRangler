// SPDX-License-Identifier: MIT

import Foundation

/// Structured block produced by ``MarkdownBlockParser`` for native SwiftUI rendering
/// without any third-party Markdown or HTML libraries.
public enum MarkdownBlock: Sendable, Equatable, Hashable {
    /// ATX or HTML heading (`#`–`######` / `<h1>`–`<h6>`) with level `1...6` and inline Markdown text.
    case heading(level: Int, text: String)
    /// Regular text paragraph preserving intentional line breaks for inline Markdown rendering.
    case paragraph(String)
    /// Fenced or HTML `<pre><code>` block with optional language hint and verbatim source text.
    case codeBlock(language: String?, code: String)
    /// Blockquote (`> ...` or `<blockquote>`) containing inline Markdown text.
    case blockquote(String)
    /// Unordered bullet item (`- `, `* `, `+ `, or `<ul><li>`) with inline Markdown text.
    case bulletItem(text: String)
    /// Ordered list item (`1. ` or `<ol><li>`) with display index and inline Markdown text.
    case numberedItem(number: Int, text: String)
    /// GitHub task list checkbox (`- [x] ` or `- [ ] `) with completion state and inline Markdown text.
    case taskItem(checked: Bool, text: String)
    /// Thematic horizontal rule (`---`, `***`, `___`, or `<hr>`).
    case horizontalRule
    /// Collapsible HTML `<details>` disclosure block with `<summary>` title and recursively parsed child blocks.
    case details(summary: String, isOpenByDefault: Bool, children: [MarkdownBlock])
    /// Structured table parsed from either an HTML `<table>` or a GitHub-flavored Markdown pipe table.
    case table(headers: [String], rows: [[String]])
    /// Standalone image (from HTML `<img>`/`<picture>` or Markdown `![alt](url)`), optionally clickable via `linkURL`.
    case image(url: URL, alt: String, linkURL: URL?)
}

/// Pure-Swift, zero-dependency block-level parser for GitHub-flavored Markdown **and** embedded HTML
/// commonly found in PR descriptions, bot reviews (Bugbot, Codecov, Dependabot), and review comments.
///
/// Strips HTML comments (`<!-- ... -->`) and splits raw content into structured ``MarkdownBlock`` elements
/// so SwiftUI renders headings, fenced/HTML code blocks, `<details><summary>` sections, HTML/Markdown tables,
/// images, task lists, lists, quotes, links, and inline formatting cleanly using Apple first-party SDKs only.
public enum MarkdownBlockParser {
    /// Removes single-line and multi-line HTML comments (`<!-- ... -->`) from `source`.
    ///
    /// - Parameter source: Raw Markdown/HTML string possibly containing bot HTML comment tags.
    /// - Returns: String with HTML comment blocks stripped.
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

    /// Parses raw GitHub Markdown and embedded HTML into ordered ``MarkdownBlock`` values.
    ///
    /// - Parameter source: Raw Markdown/HTML string (PR description or comment body).
    /// - Returns: Sequence of parsed ``MarkdownBlock`` elements.
    public static func parse(_ source: String) -> [MarkdownBlock] {
        parseInternal(source, depth: 0)
    }

    /// Recursive block parser bounded by `depth` to guard against deeply nested malformed HTML.
    private static func parseInternal(_ source: String, depth: Int) -> [MarkdownBlock] {
        guard depth < 6 else {
            let fallback = MarkdownHTMLPreprocessor.normalizeInlineHTML(source)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return fallback.isEmpty ? [] : [.paragraph(fallback)]
        }

        let cleaned = stripHTMLComments(source)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = cleaned.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var paragraphLines: [String] = []
        var index = 0

        func flushParagraph() {
            let raw = paragraphLines.joined(separator: "\n")
            paragraphLines.removeAll(keepingCapacity: true)
            let normalized = MarkdownHTMLPreprocessor.normalizeInlineHTML(raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !normalized.isEmpty {
                blocks.append(.paragraph(normalized))
            }
        }

        while index < lines.count {
            let rawLine = lines[index]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let lowered = trimmed.lowercased()

            // Blank line separates paragraphs
            if trimmed.isEmpty {
                flushParagraph()
                index += 1
                continue
            }

            let insideMultiLineInlineHTML = hasUnclosedMultiLineInlineTag(in: paragraphLines)

            // Skip bare container wrapper lines (<p>, </p>, <div>, </div>, <center>, etc.)
            if !insideMultiLineInlineHTML && isBareHTMLContainerTag(lowered) {
                flushParagraph()
                index += 1
                continue
            }

            // 1. Fenced code block (``` or ~~~)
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

            // 2. Collapsible HTML <details> ... </details>
            if lowered.hasPrefix("<details") {
                flushParagraph()
                let (htmlBlock, nextIndex) = collectHTMLBlock(
                    lines: lines,
                    startIndex: index,
                    tagName: "details"
                )
                index = nextIndex
                if let detailsBlock = parseDetailsBlock(htmlBlock, depth: depth) {
                    blocks.append(detailsBlock)
                }
                continue
            }

            // 3. HTML <table> ... </table>
            if lowered.hasPrefix("<table") {
                flushParagraph()
                let (htmlBlock, nextIndex) = collectHTMLBlock(
                    lines: lines,
                    startIndex: index,
                    tagName: "table"
                )
                index = nextIndex
                if let parsed = MarkdownHTMLPreprocessor.parseHTMLTable(htmlBlock) {
                    blocks.append(.table(headers: parsed.headers, rows: parsed.rows))
                }
                continue
            }

            // 4. HTML <pre> ... </pre>
            if lowered.hasPrefix("<pre") {
                flushParagraph()
                let (htmlBlock, nextIndex) = collectHTMLBlock(
                    lines: lines,
                    startIndex: index,
                    tagName: "pre"
                )
                index = nextIndex
                let code = parseHTMLPreBlock(htmlBlock)
                blocks.append(.codeBlock(language: nil, code: code))
                continue
            }

            // 5. HTML <ul> or <ol> list block
            if lowered.hasPrefix("<ul") || lowered.hasPrefix("<ol") {
                flushParagraph()
                let isOrdered = lowered.hasPrefix("<ol")
                let tagName = isOrdered ? "ol" : "ul"
                let (htmlBlock, nextIndex) = collectHTMLBlock(
                    lines: lines,
                    startIndex: index,
                    tagName: tagName
                )
                index = nextIndex
                let items = MarkdownHTMLPreprocessor.allCaptures(
                    in: htmlBlock,
                    pattern: "(?is)<li\\b[^>]*>(.*?)</li>",
                    group: 1
                )
                for (offset, itemHTML) in items.enumerated() {
                    let cleanItem = MarkdownHTMLPreprocessor.normalizeInlineHTML(itemHTML)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanItem.isEmpty else { continue }
                    if isOrdered {
                        blocks.append(.numberedItem(number: offset + 1, text: cleanItem))
                    } else {
                        blocks.append(.bulletItem(text: cleanItem))
                    }
                }
                continue
            }

            // 6. HTML <blockquote> ... </blockquote>
            if lowered.hasPrefix("<blockquote") {
                flushParagraph()
                let (htmlBlock, nextIndex) = collectHTMLBlock(
                    lines: lines,
                    startIndex: index,
                    tagName: "blockquote"
                )
                index = nextIndex
                let cleanQuote = MarkdownHTMLPreprocessor.normalizeInlineHTML(htmlBlock)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanQuote.isEmpty {
                    blocks.append(.blockquote(cleanQuote))
                }
                continue
            }

            // 7. HTML Heading (<h1>...</h1> through <h6>...</h6>, single-line or multi-line)
            if let level = htmlHeadingStartLevel(lowered) {
                flushParagraph()
                let (htmlBlock, nextIndex) = collectHTMLBlock(
                    lines: lines,
                    startIndex: index,
                    tagName: "h\(level)"
                )
                index = nextIndex
                if let htmlHeading = parseHTMLHeading(htmlBlock) {
                    blocks.append(htmlHeading)
                }
                continue
            }

            // 8. HTML or Markdown Horizontal Rule (<hr>, ---, ***, ___)
            if !insideMultiLineInlineHTML && (isHTMLHorizontalRule(lowered) || isHorizontalRule(trimmed)) {
                flushParagraph()
                blocks.append(.horizontalRule)
                index += 1
                continue
            }

            // 9. Standalone HTML or Markdown Image (e.g. <img>, <picture><img></picture>, ![alt](url))
            if !insideMultiLineInlineHTML,
               let htmlImage = MarkdownHTMLPreprocessor.parseStandaloneHTMLImage(trimmed) {
                flushParagraph()
                blocks.append(.image(url: htmlImage.url, alt: htmlImage.alt, linkURL: htmlImage.linkURL))
                index += 1
                continue
            }
            if !insideMultiLineInlineHTML,
               let mdImage = parseStandaloneMarkdownImage(trimmed) {
                flushParagraph()
                blocks.append(.image(url: mdImage.url, alt: mdImage.alt, linkURL: mdImage.linkURL))
                index += 1
                continue
            }

            // 10. GitHub-flavored Markdown Pipe Table (header row + |---|---| separator)
            if index + 1 < lines.count,
               isMarkdownTableSeparator(lines[index + 1]),
               trimmed.contains("|") {
                flushParagraph()
                let (tableBlock, nextIndex) = parseMarkdownPipeTable(lines: lines, startIndex: index)
                index = nextIndex
                if let tableBlock {
                    blocks.append(tableBlock)
                }
                continue
            }

            // 11. ATX Heading (# ... ######)
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(heading)
                index += 1
                continue
            }

            // 12. Markdown Blockquote (> ...)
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
                let joinedQuote = MarkdownHTMLPreprocessor.normalizeInlineHTML(quoteLines.joined(separator: "\n"))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !joinedQuote.isEmpty {
                    blocks.append(.blockquote(joinedQuote))
                }
                continue
            }

            // 13. GitHub Task Item (- [x] / - [ ])
            if let task = parseTaskItem(trimmed) {
                flushParagraph()
                blocks.append(task)
                index += 1
                continue
            }

            // 14. Bullet List Item (- , * , + )
            if let bullet = parseBulletItem(trimmed) {
                flushParagraph()
                blocks.append(bullet)
                index += 1
                continue
            }

            // 15. Ordered List Item (1. , 2. )
            if let numbered = parseNumberedItem(trimmed) {
                flushParagraph()
                blocks.append(numbered)
                index += 1
                continue
            }

            // Regular paragraph line (may contain inline HTML like <a>, <b>, <code>, <br>)
            paragraphLines.append(rawLine)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    // MARK: - Private HTML Block Helpers

    /// Collects lines from an opening `<tagName>` through its matching balanced `</tagName>`.
    private static func collectHTMLBlock(
        lines: [String],
        startIndex: Int,
        tagName: String
    ) -> (html: String, nextIndex: Int) {
        let openPattern = "(?i)<\(tagName)\\b[^>]*>"
        let closePattern = "(?i)</\(tagName)\\s*>"
        let openRegex = try? NSRegularExpression(pattern: openPattern)
        let closeRegex = try? NSRegularExpression(pattern: closePattern)

        var collected: [String] = []
        var depth = 0
        var i = startIndex

        while i < lines.count {
            let line = lines[i]
            collected.append(line)
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            let opens = openRegex?.numberOfMatches(in: line, range: range) ?? 0
            let closes = closeRegex?.numberOfMatches(in: line, range: range) ?? 0
            depth += opens - closes
            i += 1
            if depth <= 0 {
                break
            }
        }
        return (collected.joined(separator: "\n"), i)
    }

    /// Parses `<details [open]><summary>Title</summary>Body</details>` into a `.details` block.
    private static func parseDetailsBlock(_ html: String, depth: Int) -> MarkdownBlock? {
        let openTag = MarkdownHTMLPreprocessor.firstMatch(in: html, pattern: "(?is)<details\\b[^>]*>") ?? ""
        let isOpenByDefault = openTag.lowercased().contains("open")

        // Strip outer <details ...> and trailing </details>
        var inner = html
        if let openRange = inner.range(of: "(?is)<details\\b[^>]*>", options: .regularExpression) {
            inner.removeSubrange(openRange)
        }
        if let closeRange = inner.range(of: "(?is)</details\\s*>", options: [.regularExpression, .backwards]) {
            inner.removeSubrange(closeRange)
        }

        var summary = "Details"
        let nestedDetailsStart = inner.range(of: "(?is)<details\\b", options: .regularExpression)?.lowerBound ?? inner.endIndex
        let headerRegion = String(inner[..<nestedDetailsStart])
        if let summaryMatch = MarkdownHTMLPreprocessor.firstMatch(in: headerRegion, pattern: "(?is)<summary\\b[^>]*>.*?</summary>") {
            let rawSummary = MarkdownHTMLPreprocessor.normalizeInlineHTML(summaryMatch)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawSummary.isEmpty {
                summary = rawSummary
            }
            if let range = inner.range(of: summaryMatch) {
                inner.removeSubrange(range)
            }
        }

        let children = parseInternal(inner, depth: depth + 1)
        return .details(summary: summary, isOpenByDefault: isOpenByDefault, children: children)
    }

    /// Extracts verbatim decoded source text from an HTML `<pre>` / `<pre><code>` block.
    private static func parseHTMLPreBlock(_ html: String) -> String {
        var content = html
        content = MarkdownHTMLPreprocessor.replacingMatches(in: content, pattern: "(?is)^\\s*<pre\\b[^>]*>") { _ in "" }
        content = MarkdownHTMLPreprocessor.replacingMatches(in: content, pattern: "(?is)</pre\\s*>\\s*$") { _ in "" }
        content = MarkdownHTMLPreprocessor.replacingMatches(in: content, pattern: "(?is)^\\s*<code\\b[^>]*>") { _ in "" }
        content = MarkdownHTMLPreprocessor.replacingMatches(in: content, pattern: "(?is)</code\\s*>\\s*$") { _ in "" }
        return MarkdownHTMLPreprocessor.decodeHTMLEntities(content)
            .trimmingCharacters(in: .newlines)
    }

    /// Returns `true` when buffered paragraph lines contain an unclosed multi-line `<picture>` or `<a>` tag.
    private static func hasUnclosedMultiLineInlineTag(in lines: [String]) -> Bool {
        guard !lines.isEmpty else { return false }
        let joined = lines.joined(separator: "\n")
        for tag in ["picture", "a"] {
            let openRegex = try? NSRegularExpression(pattern: "(?i)<\(tag)\\b[^>]*>")
            let closeRegex = try? NSRegularExpression(pattern: "(?i)</\(tag)\\s*>")
            let range = NSRange(joined.startIndex..<joined.endIndex, in: joined)
            let opens = openRegex?.numberOfMatches(in: joined, range: range) ?? 0
            let closes = closeRegex?.numberOfMatches(in: joined, range: range) ?? 0
            if opens > closes {
                return true
            }
        }
        return false
    }

    /// Returns the heading level `1...6` if `lowered` begins an HTML heading tag (`<h1>`–`<h6>`).
    private static func htmlHeadingStartLevel(_ lowered: String) -> Int? {
        guard lowered.count >= 3,
              lowered.hasPrefix("<h"),
              let digitChar = lowered.dropFirst(2).first,
              let level = Int(String(digitChar)),
              (1...6).contains(level) else {
            return nil
        }
        let afterDigit = lowered.dropFirst(3)
        guard afterDigit.isEmpty || afterDigit.first == ">" || afterDigit.first == " " || afterDigit.first == "\t" else {
            return nil
        }
        return level
    }

    /// Parses an HTML heading (`<h1>Title</h1>` through `<h6>Title</h6>`).
    private static func parseHTMLHeading(_ html: String) -> MarkdownBlock? {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "(?is)^<h([1-6])\\b[^>]*>(.*?)</h\\1>\\s*$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: nsRange),
              let levelRange = Range(match.range(at: 1), in: trimmed),
              let bodyRange = Range(match.range(at: 2), in: trimmed),
              let level = Int(trimmed[levelRange]) else {
            return nil
        }
        let text = MarkdownHTMLPreprocessor.normalizeInlineHTML(String(trimmed[bodyRange]))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return .heading(level: level, text: text)
    }

    /// Returns `true` for standalone structural HTML wrapper tags that carry no visible prose.
    private static func isBareHTMLContainerTag(_ lowered: String) -> Bool {
        let pattern = "^</?(?:p|div|section|article|header|footer|center|span|figure|figcaption)\\b[^>]*>$"
        return lowered.range(of: pattern, options: .regularExpression) != nil
    }

    /// Returns `true` for HTML `<hr>` / `<hr/>` / `<hr />` lines.
    private static func isHTMLHorizontalRule(_ lowered: String) -> Bool {
        lowered.range(of: "^<hr\\b[^>]*/?>$", options: .regularExpression) != nil
    }

    // MARK: - Private Markdown Block Matchers

    /// Parses a standalone Markdown image (`![alt](url)`) or linked image (`[![alt](imgURL)](linkURL)`).
    private static func parseStandaloneMarkdownImage(_ line: String) -> (url: URL, alt: String, linkURL: URL?)? {
        // Linked image: [![alt](img)](link)
        let linkedPattern = "^\\[!\\[([^\\]]*)\\]\\(([^\\s)]+)\\)\\]\\(([^\\s)]+)\\)$"
        if let regex = try? NSRegularExpression(pattern: linkedPattern),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
           let altRange = Range(match.range(at: 1), in: line),
           let imgRange = Range(match.range(at: 2), in: line),
           let linkRange = Range(match.range(at: 3), in: line),
           let imgURL = URL(string: String(line[imgRange])),
           let linkURL = URL(string: String(line[linkRange])) {
            return (imgURL, String(line[altRange]), linkURL)
        }

        // Plain image: ![alt](img)
        let plainPattern = "^!\\[([^\\]]*)\\]\\(([^\\s)]+)\\)$"
        if let regex = try? NSRegularExpression(pattern: plainPattern),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
           let altRange = Range(match.range(at: 1), in: line),
           let imgRange = Range(match.range(at: 2), in: line),
           let imgURL = URL(string: String(line[imgRange])) {
            return (imgURL, String(line[altRange]), nil)
        }
        return nil
    }

    /// Returns `true` when `line` is a GFM pipe-table separator row (e.g., `| --- | :---: | ---: |`).
    private static func isMarkdownTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") && trimmed.contains("-") else { return false }
        let stripped = trimmed.replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
        return stripped.isEmpty
    }

    /// Parses a GFM pipe table starting at `startIndex`.
    private static func parseMarkdownPipeTable(
        lines: [String],
        startIndex: Int
    ) -> (block: MarkdownBlock?, nextIndex: Int) {
        let headers = splitPipeRow(lines[startIndex])
        var rows: [[String]] = []
        var i = startIndex + 2
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, line.contains("|") else { break }
            rows.append(splitPipeRow(line))
            i += 1
        }
        guard !headers.isEmpty else { return (nil, i) }
        return (.table(headers: headers, rows: rows), i)
    }

    /// Splits a Markdown pipe table row into trimmed, HTML-normalized cell strings.
    private static func splitPipeRow(_ row: String) -> [String] {
        var trimmed = row.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map {
            MarkdownHTMLPreprocessor.normalizeInlineHTML($0).trimmingCharacters(in: .whitespaces)
        }
    }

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
        let title = MarkdownHTMLPreprocessor.normalizeInlineHTML(remainder.trimmingCharacters(in: .whitespaces))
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
            let text = MarkdownHTMLPreprocessor.normalizeInlineHTML(
                String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            )
            return .taskItem(checked: checked, text: text)
        }
        return nil
    }

    /// Parses an unordered bullet line (`- `, `* `, `+ `).
    private static func parseBulletItem(_ line: String) -> MarkdownBlock? {
        for prefix in ["- ", "* ", "+ "] where line.hasPrefix(prefix) {
            let text = MarkdownHTMLPreprocessor.normalizeInlineHTML(
                String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            )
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
        let text = MarkdownHTMLPreprocessor.normalizeInlineHTML(
            String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
        )
        guard !text.isEmpty else { return nil }
        return .numberedItem(number: number, text: text)
    }
}
