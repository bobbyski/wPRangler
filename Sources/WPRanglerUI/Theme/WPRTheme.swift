// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Native SwiftUI design token system implementing the Freebird visual identity
/// across Apple's Light, Dark, and Increase Contrast appearances with zero CSS or third-party dependencies.
///
/// Design contract:
/// - **Ember** is primary and means *here* (selection spine, focus halo, single primary action).
/// - **Violet** is secondary and means *elsewhere* (monospaced PR keys `#1482`, repo refs, team chips).
/// - **Ambient wash** lives behind chrome, sidebars, and cards; dense PR tables & grids sit on flat `surfaceOpaque`.
public struct WPRPalette: Sendable {
    /// Active light or dark appearance driving token resolution.
    public let colorScheme: ColorScheme
    /// Indicates whether the user has enabled Apple's Increase Contrast accessibility setting.
    public let isHighContrast: Bool

    /// Creates a palette resolved for the given color scheme and contrast level.
    ///
    /// - Parameters:
    ///   - colorScheme: The current SwiftUI light or dark color scheme.
    ///   - contrast: The active contrast preference; defaults to `.standard`.
    public init(colorScheme: ColorScheme, contrast: ColorSchemeContrast = .standard) {
        self.colorScheme = colorScheme
        self.isHighContrast = (contrast == .increased)
    }

    private var isDark: Bool { colorScheme == .dark }

    // MARK: - Surfaces

    /// Base window canvas color beneath the ambient washes.
    public var canvas: Color {
        isDark ? Color(hex: 0x141318) : Color(hex: 0xF2EFEA)
    }

    /// Top-right ambient ember wash color, disabled in high-contrast mode.
    public var washPrimary: Color {
        guard !isHighContrast else { return .clear }
        return Color(hex: 0xFF7A1A).opacity(isDark ? 0.28 : 0.20)
    }

    /// Bottom-left ambient violet wash color, disabled in high-contrast mode.
    public var washSecondary: Color {
        guard !isHighContrast else { return .clear }
        return Color(hex: 0x8B6CF0).opacity(isDark ? 0.32 : 0.20)
    }

    /// Translucent background for top toolbars and bottom status bars (opaque in high contrast).
    public var bar: Color {
        if isHighContrast { return surfaceOpaque }
        return isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.45)
    }

    /// Translucent floating surface for cards, glass buttons, and sidebars (opaque in high contrast).
    public var surface: Color {
        if isHighContrast { return surfaceOpaque }
        return isDark ? Color.white.opacity(0.07) : Color.white.opacity(0.65)
    }

    /// Flat opaque surface for dense pull request tables, grids, and high-contrast containers.
    public var surfaceOpaque: Color {
        isDark ? Color(hex: 0x1E1F23) : Color(hex: 0xFBF8F5)
    }

    /// Recessed surface for segmented control tracks, disclosure bands, and pressed states.
    public var surfaceSunken: Color {
        isDark ? Color(hex: 0x26272C) : Color(hex: 0xF1EEEA)
    }

    /// Elevated input field and grid card background color.
    public var field: Color {
        isDark ? Color(hex: 0x2C2D33) : Color(hex: 0xFFFFFF)
    }

    /// Subtle hairline divider and border stroke color.
    public var line: Color {
        let base = isDark ? Color.white : Color.black
        return base.opacity(isHighContrast ? 0.24 : 0.08)
    }

    /// Stronger divider and control outline color for interactive boundaries.
    public var lineStrong: Color {
        let base = isDark ? Color.white : Color.black
        return base.opacity(isHighContrast ? 0.36 : 0.15)
    }

    // MARK: - Text

    /// Primary high-contrast body and title ink color.
    public var text: Color {
        isDark ? Color(hex: 0xECECEF) : Color(hex: 0x1D1D20)
    }

    /// Secondary ink color for supporting labels and unselected navigation items.
    public var textSecondary: Color {
        isDark ? Color(hex: 0xB7B9C0) : Color(hex: 0x4A4D55)
    }

    /// Muted ink color for metadata, timestamps, and section headings.
    public var textDim: Color {
        isDark ? Color(hex: 0x8E929B) : Color(hex: 0x6B6F78)
    }

    /// Dark espresso ink used on top of ember-filled controls for legible contrast.
    public var textOnAccent: Color {
        Color(hex: 0x2B1405)
    }

    /// Light ink used on top of solid violet secondary fills.
    public var textOnSecondary: Color {
        .white
    }

    // MARK: - Ember Primary & Violet Secondary

    /// Primary ember foreground accent for selection spines, active icons, and emphasis text.
    public var accent: Color {
        isDark ? Color(hex: 0xFF8A33) : Color(hex: 0xC44A08)
    }

    /// Mid-tone ember fill used in primary buttons, toggles, and active badges.
    public var accentFill: Color { Color(hex: 0xFF7A1A) }
    /// Bright top highlight stop for the ember button gradient.
    public var accentFillHi: Color { Color(hex: 0xFFA51F) }
    /// Deep bottom stop for the ember button gradient and active toggle borders.
    public var accentFillLo: Color { Color(hex: 0xE8590C) }

    /// Soft ember tint used behind selected rows, cards, and ember chips.
    public var accentWash: Color {
        Color(hex: 0xFF7A1A).opacity(isDark ? 0.20 : 0.14)
    }

    /// Translucent ember glow used for primary button shadows and focus rings.
    public var accentRing: Color {
        Color(hex: 0xFF7A1A).opacity(isDark ? 0.45 : 0.38)
    }

    /// Secondary violet ink for pull request numbers (`#1482`), team chips, and external links.
    public var secondary: Color {
        isDark ? Color(hex: 0xA08BFF) : Color(hex: 0x5B3FC4)
    }

    /// Solid violet fill for secondary emphasis indicators.
    public var secondaryFill: Color {
        isDark ? Color(hex: 0x8B6CF0) : Color(hex: 0x7353E0)
    }

    /// Soft violet background wash for team, label, and dotfile chips.
    public var secondaryWash: Color {
        isDark ? Color(hex: 0xA08BFF).opacity(0.18) : Color(hex: 0x7353E0).opacity(0.12)
    }

    // MARK: - Four Accessible Status Tokens (WCAG AA >= 4.5:1)

    /// Success foreground token for passing checks and approved reviews.
    public var ok: Color {
        isDark ? Color(hex: 0x4CD18E) : Color(hex: 0x17794B)
    }

    /// Warning foreground token for pending checks, changes requested, and sync activity.
    public var warn: Color {
        isDark ? Color(hex: 0xFEBC2E) : Color(hex: 0x8A5A00)
    }

    /// Error foreground token for failing checks, critical labels, and destructive actions.
    public var bad: Color {
        isDark ? Color(hex: 0xFF6B5E) : Color(hex: 0xB03B30)
    }

    /// Informational foreground token for mentions, awaiting-review badges, and queue counts.
    public var info: Color {
        isDark ? Color(hex: 0x5CC8EC) : Color(hex: 0x0B7389)
    }

    /// Tinted background wash paired with ``ok``.
    public var okWash: Color {
        isDark ? Color(hex: 0x4CD18E).opacity(0.15) : Color(hex: 0xE6F6EE)
    }

    /// Tinted background wash paired with ``warn``.
    public var warnWash: Color {
        isDark ? Color(hex: 0xFEBC2E).opacity(0.15) : Color(hex: 0xFFF4DD)
    }

    /// Tinted background wash paired with ``bad``.
    public var badWash: Color {
        isDark ? Color(hex: 0xFF6B5E).opacity(0.15) : Color(hex: 0xFBEAE8)
    }

    /// Tinted background wash paired with ``info``.
    public var infoWash: Color {
        isDark ? Color(hex: 0x5CC8EC).opacity(0.15) : Color(hex: 0xE6F7FB)
    }

    /// Standard ember vertical button ramp (`#FFA51F -> #FF7A1A -> #E8590C`).
    public var emberRamp: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: accentFillHi, location: 0.0),
                .init(color: accentFill, location: 0.52),
                .init(color: accentFillLo, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Inverted ember ramp for pressed button states.
    public var emberRampPressed: LinearGradient {
        LinearGradient(
            colors: [accentFillLo, accentFill],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Shared spacing, corner radius, and typography scale matching the Freebird Style Guide.
public enum WPRMetrics {
    // Spacing scale
    /// Inline spacing between tightly paired icons and text (4pt).
    public static let gapInline: CGFloat = 4
    /// Tight spacing between adjacent chips or compact controls (6pt).
    public static let gapTight: CGFloat = 6
    /// Standard spacing between toolbar or form controls (8pt).
    public static let gapControl: CGFloat = 8
    /// Vertical spacing within stacked card or list content (10pt).
    public static let gapStack: CGFloat = 10
    /// Generous spacing separating distinct content groups (16pt).
    public static let gapGroup: CGFloat = 16
    /// Horizontal inner padding for compact controls (10pt).
    public static let padControlH: CGFloat = 10
    /// Standard inner padding for floating cards (12pt).
    public static let padCard: CGFloat = 12
    /// Standard outer padding for panes and sheets (16pt).
    public static let padPane: CGFloat = 16

    // Corner radii
    /// Corner radius for status and metadata chips (5pt).
    public static let radiusChip: CGFloat = 5
    /// Corner radius for text fields and compact inputs (6pt).
    public static let radiusField: CGFloat = 6
    /// Corner radius for controls, grid cards, and segmented tracks (8pt).
    public static let radiusControl: CGFloat = 8
    /// Corner radius for floating card containers (12pt).
    public static let radiusCard: CGFloat = 12

    // Typography
    /// Large bold title font (19pt bold).
    public static let titleFont: Font = .system(size: 19, weight: .bold)
    /// Section and sheet heading font (15pt semibold).
    public static let headingFont: Font = .system(size: 15, weight: .semibold)
    /// Primary body copy font (13pt regular).
    public static let bodyFont: Font = .system(size: 13, weight: .regular)
    /// Emphasized body font for titles and selected summaries (13pt semibold).
    public static let bodySemiboldFont: Font = .system(size: 13, weight: .semibold)
    /// Secondary body font for subtitles and search inputs (12pt regular).
    public static let secondaryFont: Font = .system(size: 12, weight: .regular)
    /// Compact caption font for status bars and helper text (11pt regular).
    public static let captionFont: Font = .system(size: 11, weight: .regular)
    /// Uppercase section header font (11pt bold).
    public static let sectionHeaderFont: Font = .system(size: 11, weight: .bold)
    /// Monospaced font for pull request numbers and code identifiers (12pt medium).
    public static let monoFont: Font = .system(size: 12, weight: .medium, design: .monospaced)
    /// Compact monospaced font for counts, branches, and relative timestamps (11pt medium).
    public static let monoSmallFont: Font = .system(size: 11, weight: .medium, design: .monospaced)
}

/// Converts `AppearancePreference` into SwiftUI's optional `ColorScheme` override.
public extension AppearancePreference {
    /// Returns the corresponding SwiftUI `ColorScheme`, or `nil` when following the system setting.
    var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Convenience hex initializer for exact Freebird token values.
public extension Color {
    /// Creates an sRGB color from a 24-bit hexadecimal RGB value and opacity.
    ///
    /// - Parameters:
    ///   - hex: A 24-bit RGB integer literal such as `0xFF7A1A`.
    ///   - opacity: The alpha channel in `0...1`; defaults to `1.0`.
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

/// Ambient Freebird window background: base canvas + top-right ember wash + bottom-left violet wash.
public struct WPRWindowBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Creates an ambient Freebird window background view.
    public init() {}

    /// Renders the base canvas and non-interactive radial ambient washes.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        ZStack {
            palette.canvas
            if !palette.isHighContrast {
                RadialGradient(
                    colors: [palette.washPrimary, .clear],
                    center: UnitPoint(x: 0.88, y: 0.04),
                    startRadius: 10,
                    endRadius: 560
                )
                RadialGradient(
                    colors: [palette.washSecondary, .clear],
                    center: UnitPoint(x: 0.04, y: 0.96),
                    startRadius: 10,
                    endRadius: 560
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
