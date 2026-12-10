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
/// Security guarantee: Keychain API Personal Access Tokens are NEVER injected into
/// `WKWebView` headers, cookies, or DOM scripts. The web view uses Apple's standard
/// `WKWebsiteDataStore.default()` for normal GitHub / Enterprise SSO browser sessions.
public struct WPREmbeddedWebView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Pull request whose GitHub web page is displayed in the embedded browser.
    public let pullRequest: PullRequest
    /// Callback invoked when the user hands off the current URL to the system default browser.
    public var onOpenInBrowser: (URL) -> Void

    @State private var currentURL: URL
    @State private var canGoBack: Bool = false
    @State private var canGoForward: Bool = false
    @State private var isLoading: Bool = false
    @State private var navigationTrigger = WebNavigationCommand()

    /// Creates an embedded web inspector initialized at the pull request's HTML URL.
    ///
    /// - Parameters:
    ///   - pullRequest: The pull request to load initially and reload whenever its ID changes.
    ///   - onOpenInBrowser: Closure invoked with the active URL when opening in the external browser.
    public init(pullRequest: PullRequest, onOpenInBrowser: @escaping (URL) -> Void) {
        self.pullRequest = pullRequest
        self.onOpenInBrowser = onOpenInBrowser
        self._currentURL = State(initialValue: pullRequest.htmlURL)
    }

    /// Navigation toolbar, native `WKWebView` canvas, and token-isolation assurance footer.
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
                )

                Button("Files Diff") {
                    let filesURL = pullRequest.htmlURL.appendingPathComponent("files")
                    currentURL = filesURL
                    navigationTrigger = WebNavigationCommand(action: .load(filesURL))
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))

                Button("Copy URL") {
                    WPRPlatformBridge.copyToClipboard(currentURL.absoluteString)
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))

                Button("Open in Browser ↗") {
                    onOpenInBrowser(currentURL)
                }
                .buttonStyle(WPRPrimaryButtonStyle())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(palette.surfaceSunken)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.lineStrong).frame(height: 1)
            }

            // Native WKWebView surface
            WPRWebViewRepresentable(
                initialURL: pullRequest.htmlURL,
                command: navigationTrigger,
                currentURL: $currentURL,
                canGoBack: $canGoBack,
                canGoForward: $canGoForward,
                isLoading: $isLoading
            )
            .onChange(of: pullRequest.id) { _, _ in
                currentURL = pullRequest.htmlURL
                navigationTrigger = WebNavigationCommand(action: .load(pullRequest.htmlURL))
            }

            // Token isolation assurance footer
            HStack {
                Text("WKWebView · Standard SSO session · Keychain API tokens are never injected into web pages")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textDim)
                Spacer()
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
/// macOS `NSViewRepresentable` wrapper around `WKWebView` using the default website data store.
private struct WPRWebViewRepresentable: NSViewRepresentable {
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
        config.websiteDataStore = .default()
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
/// iOS/iPadOS `UIViewRepresentable` wrapper around `WKWebView` using the default website data store.
private struct WPRWebViewRepresentable: UIViewRepresentable {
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
        config.websiteDataStore = .default()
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

/// Minimal cross-platform Apple SDK helpers for clipboard copy and default browser handoff.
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

    /// Opens a URL in the user's system default web browser.
    ///
    /// - Parameter url: The destination URL to open externally.
    @MainActor
    public static func openInDefaultBrowser(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }
}
