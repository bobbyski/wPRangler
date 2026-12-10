// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Semantic tone for Freebird status and metadata chips.
public enum WPRChipTone: Sendable {
    case ok
    case warn
    case bad
    case info
    case ember
    case violet
    case neutral
}

/// Ember primary pill button style (one per screen): 3-stop ember ramp, dark `#2B1405` ink, and halo.
public struct WPRPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(palette.textOnAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(configuration.isPressed ? palette.emberRampPressed : palette.emberRamp)
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.7)
                    .allowsHitTesting(false)
            )
            .contentShape(Capsule())
            .shadow(
                color: configuration.isPressed ? .clear : palette.accentRing,
                radius: configuration.isPressed ? 0 : 4,
                x: 0,
                y: 1
            )
            .opacity(isEnabled ? 1.0 : 0.4)
    }
}

/// Secondary translucent glass pill button style (used for all non-primary actions).
public struct WPRGlassButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    public var isDestructive: Bool
    public var compact: Bool

    public init(isDestructive: Bool = false, compact: Bool = false) {
        self.isDestructive = isDestructive
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        configuration.label
            .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
            .foregroundStyle(isDestructive ? palette.bad : palette.text)
            .padding(.horizontal, compact ? 8 : 11)
            .padding(.vertical, compact ? 4 : 5)
            .background(
                Capsule()
                    .fill(configuration.isPressed ? palette.surfaceSunken : palette.surface)
            )
            .overlay(
                Capsule()
                    .strokeBorder(palette.lineStrong, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .contentShape(Capsule())
            .opacity(isEnabled ? 1.0 : 0.4)
    }
}

/// Custom Freebird ember toggle style eliminating system blue on macOS/iOS.
public struct WPRToggleStyle: ToggleStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        HStack(spacing: WPRMetrics.gapControl) {
            configuration.label
            Spacer(minLength: 8)
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? palette.accentFill : palette.surfaceSunken)
                        .frame(width: 36, height: 20)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    configuration.isOn ? palette.accentFillLo : palette.lineStrong,
                                    lineWidth: 1
                                )
                        )
                    Circle()
                        .fill(Color.white)
                        .frame(width: 16, height: 16)
                        .shadow(color: Color.black.opacity(0.18), radius: 1, y: 0.5)
                        .padding(2)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
        }
    }
}

/// Translucent floating card container over the ambient wash.
public struct WPRCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private let opaque: Bool
    private let content: Content

    public init(opaque: Bool = false, @ViewBuilder content: () -> Content) {
        self.opaque = opaque
        self.content = content()
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        content
            .padding(WPRMetrics.padCard)
            .background(
                RoundedRectangle(cornerRadius: WPRMetrics.radiusCard, style: .continuous)
                    .fill(opaque ? palette.surfaceOpaque : palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: WPRMetrics.radiusCard, style: .continuous)
                    .strokeBorder(palette.lineStrong, lineWidth: 1)
                    .allowsHitTesting(false)
            )
    }
}

/// Freebird segmented control with ember active segment and dark ink label (zero system blue).
public struct WPRSegmentedControl<Option: Identifiable & Hashable>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public let options: [Option]
    @Binding public var selection: Option
    private let labelBuilder: (Option) -> AnyView

    public init(
        options: [Option],
        selection: Binding<Option>,
        @ViewBuilder label: @escaping (Option) -> some View
    ) {
        self.options = options
        self._selection = selection
        self.labelBuilder = { AnyView(label($0)) }
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = (option == selection)
                Button {
                    withAnimation(.easeOut(duration: 0.12)) {
                        selection = option
                    }
                } label: {
                    labelBuilder(option)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? palette.textOnAccent : palette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? AnyShapeStyle(palette.emberRamp) : AnyShapeStyle(Color.clear))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .fill(palette.surfaceSunken)
        )
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .strokeBorder(palette.line, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}

/// Status or metadata chip pairing an optional leading dot with text (never color alone).
public struct WPRChip: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public let text: String
    public let tone: WPRChipTone
    public let showDot: Bool
    public let monospaced: Bool

    public init(_ text: String, tone: WPRChipTone, showDot: Bool = false, monospaced: Bool = false) {
        self.text = text
        self.tone = tone
        self.showDot = showDot
        self.monospaced = monospaced
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let colors = resolveColors(palette)
        HStack(spacing: 4) {
            if showDot {
                Circle()
                    .fill(colors.fg)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(monospaced ? .system(size: 11, weight: .semibold, design: .monospaced) : .system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(colors.fg)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusChip, style: .continuous)
                .fill(colors.bg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusChip, style: .continuous)
                .strokeBorder(tone == .neutral ? palette.line : Color.clear, lineWidth: 0.75)
        )
    }

    private func resolveColors(_ p: WPRPalette) -> (fg: Color, bg: Color) {
        switch tone {
        case .ok: return (p.ok, p.okWash)
        case .warn: return (p.warn, p.warnWash)
        case .bad: return (p.bad, p.badWash)
        case .info: return (p.info, p.infoWash)
        case .ember: return (p.accent, p.accentWash)
        case .violet: return (p.secondary, p.secondaryWash)
        case .neutral: return (p.textSecondary, p.surfaceSunken)
        }
    }
}

/// Uppercase Freebird section header (11pt bold, wide tracking, dim ink).
public struct WPRSectionLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    public let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        Text(title.uppercased())
            .font(WPRMetrics.sectionHeaderFont)
            .tracking(0.8)
            .foregroundStyle(palette.textDim)
    }
}

/// Collapsible queue band header with an interactive disclosure triangle (`▾` open / `▸` collapsed).
public struct WPRQueueDisclosureHeader: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public let title: String
    public let subtitle: String
    public let badgeText: String
    public let badgeTone: WPRChipTone
    @Binding public var isExpanded: Bool

    public init(
        title: String,
        subtitle: String,
        badgeText: String,
        badgeTone: WPRChipTone,
        isExpanded: Binding<Bool>
    ) {
        self.title = title
        self.subtitle = subtitle
        self.badgeText = badgeText
        self.badgeTone = badgeTone
        self._isExpanded = isExpanded
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 12)

                Text(title.uppercased())
                    .font(WPRMetrics.sectionHeaderFont)
                    .tracking(0.75)
                    .foregroundStyle(palette.text)

                if !subtitle.isEmpty {
                    Text("· \(subtitle)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.textDim)
                        .lineLimit(1)
                }

                Spacer()

                WPRChip(badgeText, tone: badgeTone)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.surfaceSunken)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.lineStrong).frame(height: 1)
            }
            .overlay(alignment: .top) {
                Rectangle().fill(palette.line).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}
