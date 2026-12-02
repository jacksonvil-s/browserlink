import SwiftUI

// MARK: - Groundwork for a regular (Dock) app
//
// BrowserLink is a menu bar app today, so the preview window carries its own
// toolbar and keyboard shortcuts. When the app becomes a regular app with a
// real menu bar, the same commands should appear there. This file is the
// preparation for that; nothing here is switched on yet.
//
// How it fits together:
//   • `PreviewActions` is the one list of things a preview window can do.
//     PreviewWindowView builds it and uses it for its own buttons.
//   • The window publishes it with `.focusedSceneValue(\.previewActions, …)`,
//     so whichever preview window is in front is the one a menu command acts on.
//   • `PreviewCommands` is the menu. It is NOT added to any scene yet.
//
// To turn it on later:
//   1. Add `.commands { PreviewCommands() }` to the scene in BrowserLinkApp.swift.
//   2. Move the `.keyboardShortcut(…)` modifiers out of PreviewWindowView and into
//      PreviewCommands, so each shortcut is declared once (two copies would clash).
//   3. Remove LSUIElement and the menu bar–only setup in AppDelegate (that is the
//      separate, upcoming change).
//   4. Check that the focused value reaches preview windows hosted by AppKit
//      (NSHostingController). If it doesn't, route the commands through the
//      window controller instead; PreviewActions stays the same either way.

/// Everything a preview window can do, as plain closures plus the state a
/// menu needs to enable or disable its items.
struct PreviewActions {
    var canGoBack: Bool
    var canGoForward: Bool
    var isLoading: Bool
    var javaScriptEnabled: Bool

    var goBack: () -> Void
    var goForward: () -> Void
    var reloadOrStop: () -> Void
    var find: () -> Void
    var findNext: () -> Void
    var findPrevious: () -> Void
    var zoomIn: () -> Void
    var zoomOut: () -> Void
    var actualSize: () -> Void
    var copyLink: () -> Void
    var setJavaScript: (Bool) -> Void
    /// Focuses the address field so a new address can be typed (⌘L).
    var editAddress: () -> Void
}

private struct PreviewActionsKey: FocusedValueKey {
    typealias Value = PreviewActions
}

extension FocusedValues {
    var previewActions: PreviewActions? {
        get { self[PreviewActionsKey.self] }
        set { self[PreviewActionsKey.self] = newValue }
    }
}

/// The menu bar items for the frontmost preview window. Not registered yet
/// (see the notes at the top of this file).
struct PreviewCommands: Commands {
    @FocusedValue(\.previewActions) private var actions

    var body: some Commands {
        CommandMenu("Page") {
            Button("Back") { actions?.goBack() }
                .disabled(!(actions?.canGoBack ?? false))
            Button("Forward") { actions?.goForward() }
                .disabled(!(actions?.canGoForward ?? false))
            Button((actions?.isLoading ?? false) ? "Stop Loading" : "Reload") { actions?.reloadOrStop() }
                .disabled(actions == nil)

            Button("Open Location…") { actions?.editAddress() }
                .disabled(actions == nil)

            Divider()

            Button("Find in Page…") { actions?.find() }
                .disabled(actions == nil)
            Button("Find Next") { actions?.findNext() }
                .disabled(actions == nil)
            Button("Find Previous") { actions?.findPrevious() }
                .disabled(actions == nil)

            Divider()

            Button("Zoom In") { actions?.zoomIn() }
                .disabled(actions == nil)
            Button("Zoom Out") { actions?.zoomOut() }
                .disabled(actions == nil)
            Button("Actual Size") { actions?.actualSize() }
                .disabled(actions == nil)

            Divider()

            Toggle("JavaScript", isOn: Binding(
                get: { actions?.javaScriptEnabled ?? true },
                set: { actions?.setJavaScript($0) }
            ))
            .disabled(actions == nil)

            Button("Copy Link") { actions?.copyLink() }
                .disabled(actions == nil)
        }
    }
}
