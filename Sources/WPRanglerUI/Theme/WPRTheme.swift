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
    public let colorScheme: ColorScheme
    public let isHighContrast: Bool

    public init(colorScheme: ColorScheme, contrast: ColorSchemeContrast = .standard) {
        self.colorScheme = colorScheme
        self.isHighContrast = (contrast == .increased)
    }

    private var isDark: Bool { colorScheme == .dark }

    // MARK: - Surfaces

    public var canvas: Color {
        isDark ? Color(hex: 0x141318) : Color(hex: 0xF2EFEA)
    }

    public var washPrimary: Color {
        guard !isHighContrast else { return .clear }
        return Color(hex: 0xFF7A1A).opacity(isDark ? 0.28 : 0.20)
    }

    public var washSecondary: Color {
        guard !isHighContrast else { return .clear }
        return Color(hex: 0x8B6CF0).opacity(isDark ? 0.32 : 0.20)
    }

    public var bar: Color {
        if isHighContrast { return surfaceOpaque }
        return isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.45)
    }

    public var surface: Color {
        if isHighContrast { return surfaceOpaque }
        return isDark ? Color.white.opacity(0.07) : Color.white.opacity(0.65)
    }

    public var surfaceOpaque: Color {
        isDark ? Color(hex: 0x1E1F23) : Color(hex: 0xFBF8F5)
    }

    public var surfaceSunken: Color {
        isDark ? Color(hex: 0x26272C) : Color(hex: 0xF1EEEA)
    }

    public var field: Color {
        isDark ? Color(hex: 0x2C2D33) : Color(hex: 0xFFFFFF)
    }

    public var line: Color {
        let base = isDark ? Color.white : Color.black
        return base.opacity(isHighContrast ? 0.24 : 0.08)
    }

    public var lineStrong: Color {
        let base = isDark ? Color.white : Color.black
        return base.opacity(isHighContrast ? 0.36 : 0.15)
    }

    // MARK: - Text

    public var text: Color {
        isDark ? Color(hex: 0xECECEF) : Color(hex: 0x1D1D20)
    }

    public var textSecondary: Color {
        isDark ? Color(hex: 0xB7B9C0) : Color(hex: 0x4A4D55)
    }

    public var textDim: Color {
        isDark ? Color(hex: 0x8E929B) : Color(hex: 0x6B6F78)
    }

    public var textOnAccent: Color {
        Color(hex: 0x2B1405)
    }

    public var textOnSecondary: Color {
        .white
    }

    // MARK: - Ember Primary & Violet Secondary

    public var accent: Color {
        isDark ? Color(hex: 0xFF8A33) : Color(hex: 0xC44A08)
    }

    public var accentFill: Color { Color(hex: 0xFF7A1A) }
    public var accentFillHi: Color { Color(hex: 0xFFA51F) }
    public var accentFillLo: Color { Color(hex: 0xE8590C) }

    public var accentWash: Color {
        Color(hex: 0xFF7A1A).opacity(isDark ? 0.20 : 0.14)
    }

    public var accentRing: Color {
        Color(hex: 0xFF7A1A).opacity(isDark ? 0.45 : 0.38)
    }

    public var secondary: Color {
        isDark ? Color(hex: 0xA08BFF) : Color(hex: 0x5B3FC4)
    }

    public var secondaryFill: Color {
        isDark ? Color(hex: 0x8B6CF0) : Color(hex: 0x7353E0)
    }

    public var secondaryWash: Color {
        isDark ? Color(hex: 0xA08BFF).opacity(0.18) : Color(hex: 0x7353E0).opacity(0.12)
    }

    // MARK: - Four Accessible Status Tokens (WCAG AA >= 4.5:1)

    public var ok: Color {
        isDark ? Color(hex: 0x4CD18E) : Color(hex: 0x17794B)
    }

    public var warn: Color {
        isDark ? Color(hex: 0xFEBC2E) : Color(hex: 0x8A5A00)
    }

    public var bad: Color {
        isDark ? Color(hex: 0xFF6B5E) : Color(hex: 0xB03B30)
    }

    public var info: Color {
        isDark ? Color(hex: 0x5CC8EC) : Color(hex: 0x0B7389)
    }

    public var okWash: Color {
        isDark ? Color(hex: 0x4CD18E).opacity(0.15) : Color(hex: 0xE6F6EE)
    }

    public var warnWash: Color {
        isDark ? Color(hex: 0xFEBC2E).opacity(0.15) : Color(hex: 0xFFF4DD)
    }

    public var badWash: Color {
        isDark ? Color(hex: 0xFF6B5E).opacity(0.15) : Color(hex: 0xFBEAE8)
    }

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
    public static let gapInline: CGFloat = 4
    public static let gapTight: CGFloat = 6
    public static let gapControl: CGFloat = 8
    public static let gapStack: CGFloat = 10
    public static let gapGroup: CGFloat = 16
    public static let padControlH: CGFloat = 10
    public static let padCard: CGFloat = 12
    public static let padPane: CGFloat = 16

    // Corner radii
    public static let radiusChip: CGFloat = 5
    public static let radiusField: CGFloat = 6
    public static let radiusControl: CGFloat = 8
    public static let radiusCard: CGFloat = 12

    // Typography
    public static let titleFont: Font = .system(size: 19, weight: .bold)
    public static let headingFont: Font = .system(size: 15, weight: .semibold)
    public static let bodyFont: Font = .system(size: 13, weight: .regular)
    public static let bodySemiboldFont: Font = .system(size: 13, weight: .semibold)
    public static let secondaryFont: Font = .system(size: 12, weight: .regular)
    public static let captionFont: Font = .system(size: 11, weight: .regular)
    public static let sectionHeaderFont: Font = .system(size: 11, weight: .bold)
    public static let monoFont: Font = .system(size: 12, weight: .medium, design: .monospaced)
    public static let monoSmallFont: Font = .system(size: 11, weight: .medium, design: .monospaced)
}

/// Converts `AppearancePreference` into SwiftUI's optional `ColorScheme` override.
public extension AppearancePreference {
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

    public init() {}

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
