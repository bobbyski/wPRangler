// SPDX-License-Identifier: MIT

import Foundation

/// Pure-Swift, zero-dependency helpers that decode HTML entities and normalize common GitHub-allowed
/// inline and block HTML tags (`<a>`, `<b>`, `<strong>`, `<i>`, `<em>`, `<code>`, `<kbd>`, `<del>`,
/// `<br>`, `<picture>`, `<img>`, `<h1-h6>`, `<ul>`/`<ol>`/`<li>`, `<pre>`, `<table>`, `<details>`)
/// for native SwiftUI rendering while leaving the original source string untouched for editing.
public enum MarkdownHTMLPreprocessor {
    /// Decodes standard named and numeric HTML character references (`&amp;`, `&lt;`, `&#39;`, `&#x2705;`, etc.).
    ///
    /// - Parameter text: Raw string possibly containing HTML entities.
    /// - Returns: Decoded UTF-8 Swift string.
    public static func decodeHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        var result = ""
        result.reserveCapacity(text.count)
        var index = text.startIndex

        while index < text.endIndex {
            if text[index] == "&",
               let semicolon = text[index...].firstIndex(of: ";"),
               text.distance(from: index, to: semicolon) <= 12 {
                let entity = String(text[text.index(after: index)..<semicolon])
                if let decoded = decodeSingleEntity(entity) {
                    result.append(decoded)
                    index = text.index(after: semicolon)
                    continue
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        return result
    }

    /// Converts inline HTML tags inside a text span into clean Markdown equivalents suitable for
    /// Apple's `AttributedString(markdown:)` while stripping unsupported wrapper tags cleanly.
    ///
    /// - Parameter raw: Inline Markdown/HTML fragment.
    /// - Returns: Normalized inline Markdown string with HTML entities decoded.
    public static func normalizeInlineHTML(_ raw: String) -> String {
        var text = raw

        // Preserve inline backtick code spans untouched while transforming HTML outside them.
        var codeSpans: [String] = []
        text = replacingMatches(in: text, pattern: "`[^`\n]+`") { match in
            let token = "WPRCODETOKEN\(codeSpans.count)X"
            codeSpans.append(match)
            return token
        }

        // Convert <a href="..."><picture>...<img alt="..." ...></picture></a> and <a href="..."><img alt="..."></a>
        // into clean Markdown links using the image's alt text when present.
        text = replacingAnchoredImages(in: text)

        // Convert standalone <picture>...<img ...></picture> or <img ...> into readable inline text/link.
        text = replacingMatches(in: text, pattern: "(?is)<picture[^>]*>(.*?)</picture>") { full in
            extractImgAltOrLabel(from: full)
        }
        text = replacingMatches(in: text, pattern: "(?is)<img\\b[^>]*>") { full in
            extractImgAltOrLabel(from: full)
        }

        // Convert <br>, <br/>, <br /> -> newline
        text = replacingMatches(in: text, pattern: "(?i)<br\\s*/?>") { _ in "\n" }

        // Inline formatting tags (converted before <a> so formatted link labels like <a><b>text</b></a> keep styling)
        text = wrapTag(in: text, names: ["strong", "b"], wrapper: "**")
        text = wrapTag(in: text, names: ["em", "i"], wrapper: "*")
        text = wrapTag(in: text, names: ["code", "kbd", "tt"], wrapper: "`")
        text = wrapTag(in: text, names: ["del", "s", "strike"], wrapper: "~~")

        // Convert <a href="URL">Label</a> -> [Label](URL)
        text = replacingMatches(in: text, pattern: "(?is)<a\\b([^>]*)>(.*?)</a>") { full in
            guard let href = extractAttribute("href", fromTag: full),
                  let inner = extractInnerHTML(from: full, tagName: "a") else {
                return stripAllHTMLTags(full)
            }
            let cleanLabel = stripAllHTMLTags(inner)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let label = cleanLabel.isEmpty ? href : cleanLabel
            return "[\(label)](\(href))"
        }

        // Unwrap remaining harmless inline/container tags (<span>, <sub>, <sup>, <p>, <div>, <font>, etc.)
        text = stripAllHTMLTags(text)
        text = decodeHTMLEntities(text)

        // Restore protected inline backtick code spans
        for (idx, span) in codeSpans.enumerated() {
            text = text.replacingOccurrences(of: "WPRCODETOKEN\(idx)X", with: span)
        }

        return text
    }

    /// Extracts an HTML attribute value (double-quoted, single-quoted, or unquoted) from a tag string.
    ///
    /// - Parameters:
    ///   - name: Attribute name (case-insensitive, e.g. `"href"`, `"src"`, `"alt"`).
    ///   - tag: Opening HTML tag snippet.
    /// - Returns: Decoded attribute value, or `nil` if absent.
    public static func extractAttribute(_ name: String, fromTag tag: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        let pattern = "(?is)\\b\(escaped)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(tag.startIndex..<tag.endIndex, in: tag)
        guard let match = regex.firstMatch(in: tag, range: nsRange) else { return nil }
        for group in 1...3 {
            let range = match.range(at: group)
            if range.location != NSNotFound, let swiftRange = Range(range, in: tag) {
                return decodeHTMLEntities(String(tag[swiftRange]))
            }
        }
        return nil
    }

    /// Parses an HTML `<table>...</table>` block into headers and body rows.
    ///
    /// - Parameter html: Complete HTML table snippet.
    /// - Returns: A tuple `(headers, rows)`, or `nil` if no cells could be extracted.
    public static func parseHTMLTable(_ html: String) -> (headers: [String], rows: [[String]])? {
        let rowMatches = allCaptures(in: html, pattern: "(?is)<tr\\b[^>]*>(.*?)</tr>", group: 1)
        guard !rowMatches.isEmpty else { return nil }

        var headers: [String] = []
        var rows: [[String]] = []

        for rowHTML in rowMatches {
            let thCells = allCaptures(in: rowHTML, pattern: "(?is)<th\\b[^>]*>(.*?)</th>", group: 1)
                .map { normalizeInlineHTML($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let tdCells = allCaptures(in: rowHTML, pattern: "(?is)<td\\b[^>]*>(.*?)</td>", group: 1)
                .map { normalizeInlineHTML($0).trimmingCharacters(in: .whitespacesAndNewlines) }

            if !thCells.isEmpty && headers.isEmpty {
                headers = thCells
            } else if !tdCells.isEmpty {
                rows.append(tdCells)
            } else if !thCells.isEmpty {
                rows.append(thCells)
            }
        }

        if headers.isEmpty, let first = rows.first {
            headers = first
            rows.removeFirst()
        }

        guard !headers.isEmpty || !rows.isEmpty else { return nil }
        return (headers, rows)
    }

    /// Parses a standalone HTML image (optionally wrapped in `<a href="...">` and/or `<picture>`).
    ///
    /// - Parameter line: Trimmed HTML line or block snippet.
    /// - Returns: `(imageURL, alt, linkURL)` if the snippet represents a standalone image, else `nil`.
    public static func parseStandaloneHTMLImage(_ line: String) -> (url: URL, alt: String, linkURL: URL?)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().contains("<img") else { return nil }

        // Ensure there isn't significant prose outside the image/anchor/picture/p wrapper tags.
        let textWithoutTags = stripAllHTMLTags(trimmed).trimmingCharacters(in: .whitespacesAndNewlines)
        guard textWithoutTags.isEmpty else { return nil }

        guard let imgTag = firstMatch(in: trimmed, pattern: "(?is)<img\\b[^>]*>"),
              let src = extractAttribute("src", fromTag: imgTag),
              let url = URL(string: src) else {
            return nil
        }
        let alt = extractAttribute("alt", fromTag: imgTag) ?? ""
        let linkURL: URL?
        if let anchorTag = firstMatch(in: trimmed, pattern: "(?is)<a\\b[^>]*>"),
           let href = extractAttribute("href", fromTag: anchorTag) {
            linkURL = URL(string: href)
        } else {
            linkURL = nil
        }
        return (url, alt, linkURL)
    }

    /// Removes all HTML tags (`<...>`) from `text`.
    ///
    /// - Parameter text: Input string containing HTML tags.
    /// - Returns: Plain text with tags removed.
    public static func stripAllHTMLTags(_ text: String) -> String {
        replacingMatches(in: text, pattern: "(?s)</?[a-zA-Z][^>]*>") { _ in "" }
    }

    // MARK: - Private Helpers

    /// Replaces `<a href="..."><img alt="..." ...></a>` (and `<picture>` variants) with `[alt](href)` links.
    private static func replacingAnchoredImages(in text: String) -> String {
        replacingMatches(in: text, pattern: "(?is)<a\\b[^>]*>\\s*(?:<picture[^>]*>.*?</picture>|<img\\b[^>]*>)\\s*</a>") { full in
            let href = extractAttribute("href", fromTag: full)
            let alt = extractImgAltOrLabel(from: full)
            if let href, !href.isEmpty {
                let label = alt.isEmpty ? href : alt
                return "[\(label)](\(href))"
            }
            return alt
        }
    }

    /// Extracts an image's `alt` attribute (falling back to a concise filename/badge label).
    private static func extractImgAltOrLabel(from snippet: String) -> String {
        if let imgTag = firstMatch(in: snippet, pattern: "(?is)<img\\b[^>]*>") {
            if let alt = extractAttribute("alt", fromTag: imgTag)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !alt.isEmpty {
                return alt
            }
            if let src = extractAttribute("src", fromTag: imgTag),
               let url = URL(string: src), !url.lastPathComponent.isEmpty {
                return "[\(url.lastPathComponent)]"
            }
        }
        return ""
    }

    /// Converts paired inline HTML tags like `<b>foo</b>` into `**foo**`.
    private static func wrapTag(in text: String, names: [String], wrapper: String) -> String {
        var output = text
        for name in names {
            let pattern = "(?is)<\(name)\\b[^>]*>(.*?)</\(name)>"
            output = replacingMatches(in: output, pattern: pattern) { full in
                guard let inner = extractInnerHTML(from: full, tagName: name) else { return full }
                let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return "" }
                return "\(wrapper)\(trimmed)\(wrapper)"
            }
        }
        return output
    }

    /// Extracts the inner substring between `<tagName ...>` and `</tagName>`.
    private static func extractInnerHTML(from snippet: String, tagName: String) -> String? {
        let pattern = "(?is)<\(tagName)\\b[^>]*>(.*)</\(tagName)>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(snippet.startIndex..<snippet.endIndex, in: snippet)
        guard let match = regex.firstMatch(in: snippet, range: nsRange),
              let range = Range(match.range(at: 1), in: snippet) else {
            return nil
        }
        return String(snippet[range])
    }

    /// Returns the first substring matching `pattern` in `text`.
    internal static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange),
              let range = Range(match.range, in: text) else {
            return nil
        }
        return String(text[range])
    }

    /// Returns all capture group strings matching `pattern` in `text`.
    internal static func allCaptures(in text: String, pattern: String, group: Int) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: nsRange).compactMap { match in
            guard group < match.numberOfRanges,
                  let range = Range(match.range(at: group), in: text) else {
                return nil
            }
            return String(text[range])
        }
    }

    /// Replaces all regex matches in `text` using a closure applied in reverse index order.
    internal static func replacingMatches(
        in text: String,
        pattern: String,
        transform: (String) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)
        guard !matches.isEmpty else { return text }

        var mutable = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: mutable) else { continue }
            let replacement = transform(String(mutable[range]))
            mutable.replaceSubrange(range, with: replacement)
        }
        return mutable
    }

    /// Decodes a single HTML entity body (without `&` and `;`).
    private static func decodeSingleEntity(_ entity: String) -> String? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        case "mdash": return "—"
        case "ndash": return "–"
        case "hellip": return "…"
        case "rarr": return "→"
        case "larr": return "←"
        case "copy": return "©"
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                if let codePoint = UInt32(entity.dropFirst(2), radix: 16),
                   let scalar = UnicodeScalar(codePoint) {
                    return String(scalar)
                }
            } else if entity.hasPrefix("#") {
                if let codePoint = UInt32(entity.dropFirst(1), radix: 10),
                   let scalar = UnicodeScalar(codePoint) {
                    return String(scalar)
                }
            }
            return nil
        }
    }
}
