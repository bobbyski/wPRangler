// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore
import WPRanglerUI

/// Multiplatform SwiftUI entry point for **wPRangler** (macOS 15+, iPadOS 18+, iOS 18+).
///
/// Built strictly on Apple first-party frameworks with zero external dependencies.
@main
struct wPRanglerApp: App {
    @State private var store = PRStore()

    var body: some Scene {
        WindowGroup {
            WPRRootView(store: store)
                #if os(macOS)
                .frame(minWidth: 880, minHeight: 560)
                #endif
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Refresh All Repositories") {
                    Task { await store.syncAll() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Reset Filters to Default Queues") {
                    store.resetFiltersToDefault()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button("Toggle List / Grid View") {
                    store.preferences.displayFormat = store.preferences.displayFormat == .list ? .grid : .list
                    store.persistState()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Button("Open Selected PR in Browser") {
                    if let url = store.selectedPR?.pullRequest.htmlURL {
                        WPRPlatformBridge.openInDefaultBrowser(url)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(store.selectedPR == nil)
            }
        }
        #endif

        #if os(macOS)
        Settings {
            WPRSettingsView(store: store)
                .preferredColorScheme(store.preferences.appearance.swiftUIColorScheme)
        }

        MenuBarExtra(
            isInserted: Binding(
                get: { store.preferences.showMenuBarBadge },
                set: { store.preferences.showMenuBarBadge = $0; store.persistState() }
            )
        ) {
            VStack(alignment: .leading, spacing: 6) {
                Text("wPRangler · \(store.needsMyApprovalCount) awaiting approval")
                    .font(.headline)
                Divider()
                ForEach(store.baselineQueues.needsMyApproval.prefix(6)) { item in
                    Button("#\(item.pullRequest.number) \(item.pullRequest.title)") {
                        WPRPlatformBridge.openInDefaultBrowser(item.pullRequest.htmlURL)
                    }
                }
                if store.baselineQueues.needsMyApproval.isEmpty {
                    Text("No PRs awaiting your approval")
                        .foregroundStyle(.secondary)
                }
                Divider()
                Button("Sync Now") {
                    Task { await store.syncAll() }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.triangle.pull")
                if store.needsMyApprovalCount > 0 {
                    Text("\(store.needsMyApprovalCount)")
                }
            }
        }
        #endif
    }
}
