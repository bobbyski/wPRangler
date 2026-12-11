// SPDX-License-Identifier: MIT

import Foundation
import SwiftUI
import WPRanglerCore

/// Pure-Apple SwiftUI Markdown and embedded-HTML renderer for pull request descriptions and comments.
///
/// Combines ``MarkdownBlockParser`` (headings, fenced/HTML code blocks, `<details><summary>` sections,
/// HTML and Markdown tables, images, task checkboxes, bullet/numbered lists, blockquotes, horizontal rules)
/// with ``MarkdownHTMLPreprocessor`` and Apple's native `AttributedString(markdown:)` for bold, italic,
/// strikethrough, inline code, and clickable links — with zero third-party libraries.
public struct WPRMarkdownView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Raw Markdown/HTML source string to render.
    public let markdown: String
    /// Placeholder message shown when `markdown` is empty or contains only whitespace/HTML comments.
    public var emptyPlaceholder: String?
    /// Optional URL handler allowing links inside rendered content to open in the account's preferred browser.
    public var onOpenURL: ((URL) -> Void)?

    /// Creates a native SwiftUI Markdown & embedded-HTML renderer.
    ///
    /// - Parameters:
    ///   - markdown: Raw GitHub-flavored Markdown/HTML string.
    ///   - emptyPlaceholder: Optional fallback text displayed when no renderable content exists.
    ///   - onOpenURL: Optional custom link handler (e.g., routing clicks to the owning account's external browser).
    public init(
        _ markdown: String,
        emptyPlaceholder: String? = nil,
        onOpenURL: ((URL) -> Void)? = nil
    ) {
        self.markdown = markdown
        self.emptyPlaceholder = emptyPlaceholder
        self.onOpenURL = onOpenURL
    }

    /// Renders parsed Markdown and HTML blocks with Freebird typography, code cards, tables,
    /// collapsible disclosure cards, and clickable violet links.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let blocks = MarkdownBlockParser.parse(markdown)

        Group {
            if blocks.isEmpty {
                if let emptyPlaceholder {
                    Text(emptyPlaceholder)
                        .font(WPRMetrics.bodyFont)
                        .foregroundStyle(palette.textDim)
                }
            } else {
                WPRMarkdownBlockListView(
                    blocks: blocks,
                    palette: palette,
                    onOpenURL: onOpenURL
                )
                .tint(palette.secondary)
                .textSelection(.enabled)
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if let onOpenURL {
                onOpenURL(url)
                return .handled
            }
            return .systemAction
        })
    }
}

/// Editing mode toggled inside ``WPRMarkdownEditor``.
public enum WPRMarkdownEditorMode: String, CaseIterable, Identifiable, Sendable {
    /// Raw Markdown source editor (`TextEditor`).
    case source
    /// Rendered live Markdown preview (`WPRMarkdownView`).
    case preview

    /// Stable identifier backed by the raw string value.
    public var id: String { rawValue }

    /// Segment label shown in the editor header.
    public var displayTitle: String {
        switch self {
        case .source: return "Source"
        case .preview: return "Preview"
        }
    }
}

/// Pure-Apple Markdown editor providing a **Source | Preview** toggle and quick syntax helper buttons
/// for editing PR descriptions, comments, thread replies, and Quick Review notes.
public struct WPRMarkdownEditor: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Binding to the raw Markdown source string being edited.
    @Binding public var text: String
    /// Placeholder shown in Preview mode when `text` is empty.
    public var placeholder: String
    /// Minimum editor height in points.
    public var minHeight: CGFloat
    /// Maximum editor height in points.
    public var maxHeight: CGFloat
    /// Optional URL handler for links clicked while in Preview mode.
    public var onOpenURL: ((URL) -> Void)?

    @State private var mode: WPRMarkdownEditorMode = .source

    /// Creates a Source/Preview Markdown editor.
    ///
    /// - Parameters:
    ///   - text: Binding to the raw Markdown source text.
    ///   - placeholder: Empty preview placeholder string.
    ///   - minHeight: Minimum height of the editor area; defaults to `74`.
    ///   - maxHeight: Maximum height of the editor area; defaults to `160`.
    ///   - onOpenURL: Optional custom link handler used in Preview mode.
    public init(
        text: Binding<String>,
        placeholder: String = "Nothing to preview yet.",
        minHeight: CGFloat = 74,
        maxHeight: CGFloat = 160,
        onOpenURL: ((URL) -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.onOpenURL = onOpenURL
    }

    /// Renders the Source/Preview segmented bar, syntax helper buttons, and active editor or preview pane.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                WPRSegmentedControl(
                    options: WPRMarkdownEditorMode.allCases,
                    selection: $mode
                ) { option in
                    Text(option.displayTitle)
                }

                if mode == .source {
                    HStack(spacing: 4) {
                        syntaxButton("B", help: "Append bold snippet", palette: palette) {
                            appendSnippet("**bold**")
                        }
                        syntaxButton("I", help: "Append italic snippet", palette: palette) {
                            appendSnippet("_italic_")
                        }
                        syntaxButton("<>", help: "Append inline code", palette: palette) {
                            appendSnippet("`code`")
                        }
                        syntaxButton("```", help: "Append fenced code block", palette: palette) {
                            appendSnippet("\n```\ncode\n```\n")
                        }
                        syntaxButton("•", help: "Append bullet item", palette: palette) {
                            appendSnippet("\n- ")
                        }
                        syntaxButton("☐", help: "Append task checkbox", palette: palette) {
                            appendSnippet("\n- [ ] ")
                        }
                    }
                }
                Spacer()
            }

            if mode == .source {
                TextEditor(text: $text)
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.text)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: minHeight, maxHeight: maxHeight)
                    .padding(7)
                    .background(
                        RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                            .fill(palette.field)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                            .strokeBorder(palette.lineStrong, lineWidth: 1)
                            .allowsHitTesting(false)
                    )
            } else {
                ScrollView {
                    WPRMarkdownView(text, emptyPlaceholder: placeholder, onOpenURL: onOpenURL)
                        .padding(9)
                }
                .frame(minHeight: minHeight, maxHeight: maxHeight)
                .background(
                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                        .fill(palette.surfaceOpaque)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                        .strokeBorder(palette.lineStrong, lineWidth: 1)
                        .allowsHitTesting(false)
                )
            }
        }
    }

    /// Compact monospaced button appending a common Markdown syntax snippet in Source mode.
    private func syntaxButton(
        _ label: String,
        help: String,
        palette: WPRPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(palette.surfaceSunken)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(palette.line, lineWidth: 0.75)
                        .allowsHitTesting(false)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// Appends a Markdown formatting snippet cleanly to `text`.
    private func appendSnippet(_ snippet: String) {
        if text.isEmpty {
            text = snippet.trimmingCharacters(in: .newlines)
        } else {
            text += snippet
        }
    }
}
