// SPDX-License-Identifier: MIT

import SwiftUI
import WebKit
import WPRanglerCore

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Embedded Apple `WKWebView` panel for inspecting full GitHub pull request diffs,
/// conversation threads, and merge controls inside wPRangler.
///
/// Security & multi-account isolation guarantees:
/// - Keychain API Personal Access Tokens are NEVER injected into `WKWebView` headers, cookies, or DOM scripts.
/// - Each ``GitHubAccount`` gets its own persistent, completely isolated `WKWebsiteDataStore(forIdentifier: accountID)`
///   cookie & session container so engineers stay signed into multiple GitHub / GHE accounts simultaneously without
///   ever logging out and back in.
public struct WPREmbeddedWebView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Pull request whose GitHub web page is displayed in the embedded browser.
    public let pullRequest: PullRequest
    /// Optional deep-link target URL (for example a specific review or comment anchor) to load instead of `pullRequest.htmlURL`.
    public let requestedURL: URL?
    /// Optional human-readable label for the account owning this isolated cookie container.
    public let accountLabel: String?
    /// Preferred external browser configured for the owning account (used to label the handoff button).
    public let preferredBrowser: AccountBrowserPreference
    /// Callback invoked when the user hands off the current URL to the account's external browser.
    public var onOpenInBrowser: (URL) -> Void

    @State private var currentURL: URL
    @State private var canGoBack: Bool = false
    @State private var canGoForward: Bool = false
    @State private var isLoading: Bool = false
    @State private var navigationTrigger = WebNavigationCommand()
    @State private var sessionEpoch: UUID = UUID()

    /// Creates an embedded web inspector initialized at `requestedURL` (or `pullRequest.htmlURL`).
    ///
    /// - Parameters:
    ///   - pullRequest: The pull request to load initially and reload whenever its ID changes.
    ///   - requestedURL: Optional anchor URL (such as a specific review or comment) to jump directly to.
    ///   - accountLabel: Optional display label of the account whose isolated cookie store is active.
    ///   - preferredBrowser: External browser preference for the owning account; defaults to `.system`.
    ///   - onOpenInBrowser: Closure invoked with the active URL when opening in the external browser.
    public init(
        pullRequest: PullRequest,
        requestedURL: URL? = nil,
        accountLabel: String? = nil,
        preferredBrowser: AccountBrowserPreference = .system,
        onOpenInBrowser: @escaping (URL) -> Void
    ) {
        self.pullRequest = pullRequest
        self.requestedURL = requestedURL
        self.accountLabel = accountLabel
        self.preferredBrowser = preferredBrowser
        self.onOpenInBrowser = onOpenInBrowser
        self._currentURL = State(initialValue: requestedURL ?? pullRequest.htmlURL)
    }

    private var openButtonTitle: String {
        preferredBrowser == .system ? "Open in Browser ↗" : "Open in \(preferredBrowser.displayTitle) ↗"
    }

    /// Navigation toolbar, isolated per-account `WKWebView` canvas, and session-isolation footer.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(spacing: 0) {
            // Slim browser navigation bar
            HStack(spacing: 6) {
                Button {
                    navigationTrigger = WebNavigationCommand(action: .back)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(!canGoBack)
                .accessibilityLabel("Back")

                Button {
                    navigationTrigger = WebNavigationCommand(action: .forward)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(!canGoForward)
                .accessibilityLabel("Forward")

                Button {
                    navigationTrigger = WebNavigationCommand(action: .reload)
                } label: {
                    Image(systemName: isLoading ? "xmark" : "arrow.clockwise")
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .accessibilityLabel("Reload")

                // Violet HTTPS URL pill
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.ok)
                    Text(currentURL.absoluteString)
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                        .fill(palette.field)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                        .strokeBorder(palette.lineStrong, lineWidth: 1)
                        .allowsHitTesting(false)
                )

                Button("Files Diff") {
                    let filesURL = pullRequest.htmlURL.appendingPathComponent("files")
                    currentURL = filesURL
                    navigationTrigger = WebNavigationCommand(action: .load(filesURL))
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .lineLimit(1)

                Button("Copy URL") {
                    WPRPlatformBridge.copyToClipboard(currentURL.absoluteString)
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .lineLimit(1)

                Button(openButtonTitle) {
                    onOpenInBrowser(currentURL)
                }
                .buttonStyle(WPRPrimaryButtonStyle())
                .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(palette.surfaceSunken)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.lineStrong).frame(height: 1)
            }

            // Native WKWebView surface isolated per accountID cookie container
            WPRWebViewRepresentable(
                accountID: pullRequest.accountID,
                initialURL: requestedURL ?? pullRequest.htmlURL,
                command: navigationTrigger,
                currentURL: $currentURL,
                canGoBack: $canGoBack,
                canGoForward: $canGoForward,
                isLoading: $isLoading
            )
            // Recreates the WKWebView with the target account's dedicated WKWebsiteDataStore whenever account changes.
            .id("\(pullRequest.accountID.uuidString)-\(sessionEpoch.uuidString)")
            .onChange(of: pullRequest.id) { _, _ in
                let destination = requestedURL ?? pullRequest.htmlURL
                currentURL = destination
                navigationTrigger = WebNavigationCommand(action: .load(destination))
            }
            .onChange(of: requestedURL) { _, newURL in
                guard let newURL else { return }
                currentURL = newURL
                navigationTrigger = WebNavigationCommand(action: .load(newURL))
            }

            // Per-account cookie isolation & token safety footer
            HStack(spacing: 8) {
                let sessionDesc = accountLabel.map { "Isolated cookie store for \($0)" } ?? "Isolated per-account cookie store"
                Text("WKWebView · \(sessionDesc) · Keychain API tokens are never injected")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Clear Cookies") {
                    Task {
                        await WPRPlatformBridge.clearIsolatedWebSession(for: pullRequest.accountID)
                        sessionEpoch = UUID()
                        currentURL = pullRequest.htmlURL
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.secondary)
                .help("Clear cookies and website data for this account's isolated embedded browser session")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(palette.surfaceSunken)
            .overlay(alignment: .top) {
                Rectangle().fill(palette.line).frame(height: 1)
            }
        }
    }
}

/// Command token driving imperative `WKWebView` navigation actions from SwiftUI state.
struct WebNavigationCommand: Equatable {
    /// Imperative navigation action dispatched to the underlying `WKWebView`.
    enum Action: Equatable {
        /// No navigation action.
        case none
        /// Navigates back in the web view's history stack.
        case back
        /// Navigates forward in the web view's history stack.
        case forward
        /// Reloads the current web page.
        case reload
        /// Loads the specified URL in the web view.
        case load(URL)
    }
    /// Unique identifier ensuring repeated identical actions still trigger an update.
    let id = UUID()
    /// The navigation action to perform.
    let action: Action

    /// Creates a new navigation command token.
    ///
    /// - Parameter action: The imperative action to dispatch; defaults to `.none`.
    init(action: Action = .none) {
        self.action = action
    }
}

#if os(macOS)
/// macOS `NSViewRepresentable` wrapper around `WKWebView` backed by a persistent per-account `WKWebsiteDataStore`.
private struct WPRWebViewRepresentable: NSViewRepresentable {
    let accountID: UUID
    let initialURL: URL
    let command: WebNavigationCommand
    @Binding var currentURL: URL
    @Binding var canGoBack: Bool
    @Binding var canGoForward: Bool
    @Binding var isLoading: Bool

    func makeCoordinator() -> WebCoordinator {
        WebCoordinator(parent: self)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: accountID)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.handle(command: command, in: webView)
    }

    /// `WKNavigationDelegate` coordinator synchronizing navigation state and deduplicating commands.
    final class WebCoordinator: NSObject, WKNavigationDelegate {
        let parent: WPRWebViewRepresentable
        private var lastCommandID: UUID?

        init(parent: WPRWebViewRepresentable) {
            self.parent = parent
        }

        /// Executes `command` against `webView` at most once per unique command identifier.
        @MainActor
        func handle(command: WebNavigationCommand, in webView: WKWebView) {
            guard lastCommandID != command.id else { return }
            lastCommandID = command.id
            switch command.action {
            case .none: break
            case .back: webView.goBack()
            case .forward: webView.goForward()
            case .reload: webView.reload()
            case .load(let url): webView.load(URLRequest(url: url))
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                parent.isLoading = true
                syncState(webView)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                parent.isLoading = false
                syncState(webView)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                parent.isLoading = false
                syncState(webView)
            }
        }

        /// Mirrors the web view's active URL and history capability back into SwiftUI bindings.
        @MainActor
        private func syncState(_ webView: WKWebView) {
            if let url = webView.url {
                parent.currentURL = url
            }
            parent.canGoBack = webView.canGoBack
            parent.canGoForward = webView.canGoForward
        }
    }
}
#else
/// iOS/iPadOS `UIViewRepresentable` wrapper around `WKWebView` backed by a persistent per-account `WKWebsiteDataStore`.
private struct WPRWebViewRepresentable: UIViewRepresentable {
    let accountID: UUID
    let initialURL: URL
    let command: WebNavigationCommand
    @Binding var currentURL: URL
    @Binding var canGoBack: Bool
    @Binding var canGoForward: Bool
    @Binding var isLoading: Bool

    func makeCoordinator() -> WebCoordinator {
        WebCoordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: accountID)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.handle(command: command, in: webView)
    }

    /// `WKNavigationDelegate` coordinator synchronizing navigation state and deduplicating commands.
    final class WebCoordinator: NSObject, WKNavigationDelegate {
        let parent: WPRWebViewRepresentable
        private var lastCommandID: UUID?

        init(parent: WPRWebViewRepresentable) {
            self.parent = parent
        }

        /// Executes `command` against `webView` at most once per unique command identifier.
        @MainActor
        func handle(command: WebNavigationCommand, in webView: WKWebView) {
            guard lastCommandID != command.id else { return }
            lastCommandID = command.id
            switch command.action {
            case .none: break
            case .back: webView.goBack()
            case .forward: webView.goForward()
            case .reload: webView.reload()
            case .load(let url): webView.load(URLRequest(url: url))
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                parent.isLoading = true
                syncState(webView)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                parent.isLoading = false
                syncState(webView)
            }
        }

        /// Mirrors the web view's active URL and history capability back into SwiftUI bindings.
        @MainActor
        private func syncState(_ webView: WKWebView) {
            if let url = webView.url {
                parent.currentURL = url
            }
            parent.canGoBack = webView.canGoBack
            parent.canGoForward = webView.canGoForward
        }
    }
}
#endif

/// Minimal cross-platform Apple SDK helpers for clipboard copy, per-account browser handoff,
/// and isolated `WKWebsiteDataStore` management.
public enum WPRPlatformBridge {
    /// Copies plain text to the system pasteboard (`NSPasteboard` on macOS, `UIPasteboard` on iOS/iPadOS).
    ///
    /// - Parameter text: The string to place on the clipboard.
    @MainActor
    public static func copyToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// Opens a URL in the specified account's preferred browser on macOS (falling back to the system default
    /// browser if the chosen app is not installed) or in the system browser on iOS/iPadOS.
    ///
    /// - Parameters:
    ///   - url: The destination URL to open externally.
    ///   - browser: Target ``AccountBrowserPreference`` (`system`, `safari`, `chrome`, `firefox`, or `edge`).
    @MainActor
    public static func openInDefaultBrowser(_ url: URL, browser: AccountBrowserPreference = .system) {
        #if os(macOS)
        if let bundleID = browser.macOSBundleIdentifier,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config) { _, _ in }
            return
        }
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    /// Clears cookies, local storage, and cached session data inside an account's isolated `WKWebsiteDataStore`.
    ///
    /// - Parameter accountID: Identifier of the ``GitHubAccount`` whose embedded browser session should be cleared.
    @MainActor
    public static func clearIsolatedWebSession(for accountID: UUID) async {
        let dataStore = WKWebsiteDataStore(forIdentifier: accountID)
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        await dataStore.removeData(ofTypes: allTypes, modifiedSince: .distantPast)
    }
}
