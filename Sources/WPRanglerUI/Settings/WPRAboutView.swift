// SPDX-License-Identifier: MIT

#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import WPRanglerCore

/// Custom **About wPRangler** panel displaying the lasso/PR artwork, version metadata,
/// zero-dependency guarantee, and MIT License notice in native Freebird SwiftUI styling.
public struct WPRAboutView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init() {}

    private var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ZStack {
            WPRWindowBackground()

            VStack(spacing: 14) {
                aboutHeroImage(palette: palette)

                VStack(spacing: 4) {
                    Text("Pull Request Triage, Zero Dependencies")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.text)

                    Text(appVersionString)
                        .font(WPRMetrics.monoFont)
                        .foregroundStyle(palette.secondary)
                }

                HStack(spacing: 6) {
                    WPRChip("Apple First-Party Only", tone: .ok, showDot: true)
                    WPRChip("MIT License", tone: .violet)
                }

                Text("Multi-account GitHub & GitHub Enterprise Server Pull Request client built strictly on SwiftUI, URLSession, Security (Keychain), WebKit, and UserNotifications.")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)

                Rectangle()
                    .fill(palette.line)
                    .frame(height: 1)
                    .padding(.horizontal, 16)

                Text("© 2026 wPRangler Contributors · Released under the MIT License")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.textDim)
            }
            .padding(22)
        }
        .frame(minWidth: 360, idealWidth: 380, maxWidth: 420)
    }

    @ViewBuilder
    private func aboutHeroImage(palette: WPRPalette) -> some View {
        Group {
            #if os(macOS)
            if let nsImage = NSImage(named: NSImage.Name("AboutArtwork")) {
                Image(nsImage: nsImage)
                    .resizable()
                    .scaledToFit()
            } else {
                fallbackEmblem(palette: palette)
            }
            #else
            if let uiImage = UIImage(named: "AboutArtwork") {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
            } else {
                fallbackEmblem(palette: palette)
            }
            #endif
        }
        .frame(width: 210, height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(palette.lineStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.24), radius: 14, y: 6)
        .accessibilityLabel("wPRangler artwork")
    }

    private func fallbackEmblem(palette: WPRPalette) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(palette.surfaceOpaque)
            Image(systemName: "arrow.triangle.pull")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(palette.accent)
        }
    }
}
