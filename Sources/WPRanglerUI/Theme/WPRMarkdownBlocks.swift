// SPDX-License-Identifier: MIT

import Foundation
import SwiftUI
import WPRanglerCore

/// Shared inline Markdown text formatter backed by Apple's `Foundation.AttributedString(markdown:)`.
enum WPRMarkdownInlineText {
    /// Parses inline Markdown spans with subtle Freebird monospaced styling for inline code runs.
    static func text(_ raw: String, palette: WPRPalette) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if var attributed = try? AttributedString(markdown: raw, options: options) {
            for run in attributed.runs {
                if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                    attributed[run.range].font = WPRMetrics.monoSmallFont
                    attributed[run.range].foregroundColor = palette.secondary
                }
            }
            return Text(attributed)
        }
        return Text(verbatim: raw)
    }

    /// Maps Markdown/HTML heading levels `1...6` to clean Freebird San Francisco display fonts.
    static func headingFont(for level: Int) -> Font {
        switch level {
        case 1: return .system(size: 16.5, weight: .bold)
        case 2: return .system(size: 15, weight: .bold)
        case 3: return .system(size: 13.5, weight: .semibold)
        default: return .system(size: 12.5, weight: .semibold)
        }
    }
}

/// Renders an ordered list of ``MarkdownBlock`` elements using Freebird styling.
struct WPRMarkdownBlockListView: View {
    let blocks: [MarkdownBlock]
    let palette: WPRPalette
    let onOpenURL: ((URL) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                renderBlock(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            WPRMarkdownInlineText.text(text, palette: palette)
                .font(WPRMarkdownInlineText.headingFont(for: level))
                .foregroundStyle(palette.text)
                .padding(.top, level <= 2 ? 4 : 2)
                .fixedSize(horizontal: false, vertical: true)

        case .paragraph(let text):
            WPRMarkdownInlineText.text(text, palette: palette)
                .font(WPRMetrics.bodyFont)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

        case .codeBlock(let language, let code):
            VStack(alignment: .leading, spacing: 0) {
                if let language, !language.isEmpty {
                    HStack {
                        Text(language.lowercased())
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.textDim)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(palette.bar)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(palette.line).frame(height: 1)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(verbatim: code)
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.text)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                    .fill(palette.surfaceSunken)
            )
            .overlay(
                RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                    .strokeBorder(palette.lineStrong, lineWidth: 1)
                    .allowsHitTesting(false)
            )

        case .blockquote(let text):
            WPRMarkdownInlineText.text(text, palette: palette)
                .font(WPRMetrics.secondaryFont)
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceSunken.opacity(0.65))
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(palette.secondary)
                        .frame(width: 2.5)
                        .allowsHitTesting(false)
                }
                .fixedSize(horizontal: false, vertical: true)

        case .bulletItem(let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.accent)
                WPRMarkdownInlineText.text(text, palette: palette)
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 4)

        case .numberedItem(let number, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "\(number).")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.textDim)
                WPRMarkdownInlineText.text(text, palette: palette)
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 4)

        case .taskItem(let checked, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(checked ? palette.ok : palette.textDim)
                WPRMarkdownInlineText.text(text, palette: palette)
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(checked ? palette.textDim : palette.textSecondary)
                    .strikethrough(checked)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 4)

        case .horizontalRule:
            Rectangle()
                .fill(palette.lineStrong)
                .frame(height: 1)
                .padding(.vertical, 3)

        case .details(let summary, let isOpenByDefault, let children):
            WPRMarkdownDetailsView(
                summary: summary,
                isOpenByDefault: isOpenByDefault,
                children: children,
                palette: palette,
                onOpenURL: onOpenURL
            )

        case .table(let headers, let rows):
            WPRMarkdownTableView(
                headers: headers,
                rows: rows,
                palette: palette
            )

        case .image(let url, let alt, let linkURL):
            WPRMarkdownImageView(
                url: url,
                alt: alt,
                linkURL: linkURL,
                palette: palette,
                onOpenURL: onOpenURL
            )
        }
    }
}

/// Interactive collapsible Freebird disclosure card for HTML `<details><summary>` blocks.
struct WPRMarkdownDetailsView: View {
    let summary: String
    let children: [MarkdownBlock]
    let palette: WPRPalette
    let onOpenURL: ((URL) -> Void)?

    @State private var isExpanded: Bool

    init(
        summary: String,
        isOpenByDefault: Bool,
        children: [MarkdownBlock],
        palette: WPRPalette,
        onOpenURL: ((URL) -> Void)?
    ) {
        self.summary = summary
        self.children = children
        self.palette = palette
        self.onOpenURL = onOpenURL
        self._isExpanded = State(initialValue: isOpenByDefault)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textDim)
                        .frame(width: 12)
                    WPRMarkdownInlineText.text(summary, palette: palette)
                        .font(WPRMetrics.secondaryFont.weight(.semibold))
                        .foregroundStyle(palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(palette.surfaceSunken.opacity(0.75))

            if isExpanded && !children.isEmpty {
                Rectangle()
                    .fill(palette.line)
                    .frame(height: 1)
                AnyView(
                    WPRMarkdownBlockListView(
                        blocks: children,
                        palette: palette,
                        onOpenURL: onOpenURL
                    )
                )
                .padding(10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                .fill(palette.surfaceOpaque)
        )
        .clipShape(RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                .strokeBorder(palette.lineStrong, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}

/// Horizontally scrollable Freebird table view for HTML `<table>` and GFM pipe tables.
struct WPRMarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]
    let palette: WPRPalette

    private var columnCount: Int {
        max(headers.count, rows.map(\.count).max() ?? 0)
    }

    var body: some View {
        let cols = columnCount
        if cols > 0 {
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    if !headers.isEmpty {
                        GridRow {
                            ForEach(0..<cols, id: \.self) { col in
                                let value = col < headers.count ? headers[col] : ""
                                WPRMarkdownInlineText.text(value, palette: palette)
                                    .font(WPRMetrics.secondaryFont.weight(.semibold))
                                    .foregroundStyle(palette.text)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(palette.surfaceSunken)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(palette.lineStrong).frame(height: 1)
                                    }
                                    .overlay(alignment: .trailing) {
                                        if col < cols - 1 {
                                            Rectangle().fill(palette.line).frame(width: 1)
                                        }
                                    }
                            }
                        }
                    }

                    ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                        GridRow {
                            ForEach(0..<cols, id: \.self) { col in
                                let value = col < row.count ? row[col] : ""
                                WPRMarkdownInlineText.text(value, palette: palette)
                                    .font(WPRMetrics.secondaryFont)
                                    .foregroundStyle(palette.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(rowIndex.isMultiple(of: 2) ? palette.surfaceOpaque : palette.surfaceSunken.opacity(0.35))
                                    .overlay(alignment: .bottom) {
                                        if rowIndex < rows.count - 1 {
                                            Rectangle().fill(palette.line).frame(height: 1)
                                        }
                                    }
                                    .overlay(alignment: .trailing) {
                                        if col < cols - 1 {
                                            Rectangle().fill(palette.line).frame(width: 1)
                                        }
                                    }
                            }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                    .strokeBorder(palette.lineStrong, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
    }
}

/// Native SwiftUI image renderer supporting standalone HTML `<img>`/`<picture>` and Markdown images,
/// with graceful SVG badge pills and clickable fallback chips for enterprise-gated assets.
struct WPRMarkdownImageView: View {
    @Environment(\.openURL) private var openURL

    let url: URL
    let alt: String
    let linkURL: URL?
    let palette: WPRPalette
    let onOpenURL: ((URL) -> Void)?

    private var targetURL: URL { linkURL ?? url }

    private var isLikelySVG: Bool {
        url.pathExtension.lowercased() == "svg"
            || url.absoluteString.lowercased().contains(".svg")
    }

    private var displayLabel: String {
        let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let filename = url.lastPathComponent
        return filename.isEmpty ? url.absoluteString : filename
    }

    var body: some View {
        Button {
            if let onOpenURL {
                onOpenURL(targetURL)
            } else {
                openURL(targetURL)
            }
        } label: {
            if isLikelySVG {
                fallbackBadge(isLoading: false)
            } else {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        VStack(alignment: .leading, spacing: 4) {
                            image
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 480, maxHeight: 240, alignment: .leading)
                                .clipShape(RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                                        .strokeBorder(palette.line, lineWidth: 1)
                                        .allowsHitTesting(false)
                                )
                            if !alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(alt)
                                    .font(WPRMetrics.captionFont)
                                    .foregroundStyle(palette.textDim)
                            }
                        }
                    case .empty:
                        fallbackBadge(isLoading: true)
                    case .failure:
                        fallbackBadge(isLoading: false)
                    @unknown default:
                        fallbackBadge(isLoading: false)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .help(targetURL.absoluteString)
    }

    private func fallbackBadge(isLoading: Bool) -> some View {
        HStack(spacing: 6) {
            if isLoading {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: linkURL != nil ? "arrow.up.right.square" : "photo")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondary)
            }
            Text(displayLabel)
                .font(WPRMetrics.secondaryFont.weight(.medium))
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                .fill(palette.surfaceSunken)
        )
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                .strokeBorder(palette.lineStrong, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}
