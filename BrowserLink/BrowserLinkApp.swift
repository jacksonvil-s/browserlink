import SwiftUI
import AppKit

@main
struct BrowserLinkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate: AppDelegate

    var body: some Scene {
        // This Settings scene is unused: AppDelegate builds the main menu and
        // manages its own Home, Preferences and preview windows directly. It
        // exists only because SwiftUI's App protocol requires a non-empty body.
        Settings {
            EmptyView()
        }
    }
}
