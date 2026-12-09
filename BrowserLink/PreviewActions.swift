import SwiftUI

// MARK: - Preview window commands
//
// Everything a preview window can do is defined once in `PreviewActions`.
// PreviewWindowView builds it for its own buttons and shortcuts.
//
// The menu bar (see AppDelegate.buildMainMenu) reaches the frontmost preview
// window through `PreviewMenuCommand`: a menu item posts a notification naming
// the command and the window, and that window's view runs it. Menu items read
// state (can go back, JavaScript on…) from the window's `PreviewViewModel`,
// which the app delegate owns for exactly this reason.

/// Everything a preview window can do, as plain closures plus the state a
/// button needs to enable or disable itself.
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

/// The commands the menu bar can send to the frontmost preview window.
enum PreviewMenuCommand: String {
    case back, forward, reload
    case openLocation
    case find, findNext, findPrevious
    case zoomIn, zoomOut, actualSize
    case toggleJavaScript
    case copyAddress
}

extension Notification.Name {
    /// `object` is the preview NSWindow; `userInfo["command"]` is a `PreviewMenuCommand` raw value.
    static let previewMenuCommand = Notification.Name("BrowserLink.previewMenuCommand")
}

/// Hands a view the NSWindow it is shown in (nil until it is on screen).
struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { window = view.window }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            if window !== view.window { window = view.window }
        }
    }
}
