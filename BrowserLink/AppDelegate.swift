import AppKit
import SwiftUI
import Sparkle
import Combine
import UserNotifications
import os

/// The real brain of the app. BrowserLink is a regular Dock app: it has a Home
/// window, a main menu bar and a Dock menu. It keeps running with no windows
/// open, because it has to be around to catch links from other apps.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation, SPUUpdaterDelegate, SPUStandardUserDriverDelegate, UNUserNotificationCenterDelegate {
    
    /// The main menu bar, kept so it can be put back if anything replaces it.
    private var mainMenu: NSMenu?

    /// The "Check for Updates…" item in the app menu, retitled when an update is waiting.
    private var updateMenuItem: NSMenuItem?

    /// When a link from another app was last handled. Used so a link that
    /// launches or wakes the app doesn't also pop the Home window open.
    private var lastLinkHandledAt: Date?

    /// The floating chooser panel. Recreated each time a link comes in,
    /// released once the user makes a choice (or dismisses it).
    private var chooserPanel: NSPanel?
    
    /// Every currently-open preview window, keyed by a UUID so multiple
    /// previews can be open at once without stomping on each other.
    private var previewWindows: [UUID: NSWindow] = [:]

    /// Each preview window's state, so the menu bar can enable, disable and
    /// check its Page items for whichever preview is in front.
    private var previewModels: [UUID: PreviewViewModel] = [:]

    /// The Home window: default-browser status, open a link, recent links and
    /// updates. Built on first use; closing it releases it, and the next
    /// `showHome()` builds a fresh one (its frame is remembered).
    private var homeWindow: NSWindow?
    private var homeCloseObserver: NSObjectProtocol?
    
    /// One "window will close" observer per preview window. Closing a preview
    /// by ANY route (toolbar button, red close button) must drop the window
    /// from `previewWindows`; otherwise it, its web view and its in-memory
    /// cookies/cache would stay alive forever.
    private var previewCloseObservers: [UUID: NSObjectProtocol] = [:]
    
    /// Sparkle's standard updater controller — handles checking the appcast
    /// feed (see Info.plist SUFeedURL), downloading, verifying the EdDSA
    /// signature, and installing updates. `startingUpdater: true` means it
    /// begins its periodic background check automatically at launch.
    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: self,
        userDriverDelegate: self
    )
    
    /// Links whose address LinkCleaner changed, keyed by the cleaned URL that
    /// went into the queue, so the chooser can explain it and offer the original.
    private var cleanedLinks: [URL: LinkCleaner.Cleaned] = [:]
    
    /// The first menu item, whose title/state tracks whether we're the default browser.
    private var defaultBrowserMenuItem: NSMenuItem?
    private var recentLinksMenuItem: NSMenuItem?
    private let toast = ToastPresenter()
    
    /// The Preferences window. Built once, shown/hidden as needed rather
    /// than recreated each time (avoids losing toggle state / flicker).
    private var preferencesWindow: NSWindow?
    
    /// The first-run onboarding window. Only ever created once per launch —
    /// and only at all if `AppSettings.shared.hasCompletedOnboarding` is
    /// still false — then released for good once the user finishes it.
    private var onboardingWindow: NSWindow?
    
    /// Holds the Combine subscriptions for requests other windows post (open
    /// the clipboard link, reopen a recent link) — cancelled on dealloc.
    private var cancellables = Set<AnyCancellable>()
    
    /// True while Sparkle has found an update the user hasn't looked at yet.
    private var updateIsAvailable = false
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A regular app: Dock icon, main menu, Cmd-Tab. (Also set in the
        // project: untick "Application is agent (UIElement)".)
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        buildMainMenu()

        // Must be set before launch finishes so a click on an update
        // notification that launched/woke the app is delivered.
        UNUserNotificationCenter.current().delegate = self
        
        // Sparkle shows its own "check for updates automatically?" prompt when
        // the user has never made that choice. BrowserLink asks during onboarding
        // instead. People who finished onboarding before that question existed
        // get the default (on) here, BEFORE Sparkle starts, so they're not
        // prompted. (First-time users are asked in onboarding and never reach this.)
        if AppSettings.shared.hasCompletedOnboarding,
           UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") == nil {
            UserDefaults.standard.set(true, forKey: "SUEnableAutomaticChecks")
        }
        
        observeSettings()
        
        // Opened by hand (Dock, Finder, Spotlight)? Show Home. Started at login,
        // or started because a link was clicked? Stay out of the way.
        let userLaunched = (notification.userInfo?["NSApplicationLaunchIsDefaultLaunchKey"] as? Bool) ?? true
        let showHome = userLaunched && !launchedAsLoginItem

        if AppSettings.shared.hasCompletedOnboarding {
            completeLaunchSetup(showHome: showHome)
        } else {
            presentOnboarding()
        }
    }

    /// True when macOS started the app because "Launch at Login" is on.
    private var launchedAsLoginItem: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
    
    /// The normal launch path. Split out from `applicationDidFinishLaunching`
    /// so onboarding's completion handler can trigger it too, once the user
    /// finishes the first-run flow.
    private func completeLaunchSetup(showHome: Bool) {
        // Scan for installed browsers a few seconds from now, once launch
        // work has settled, so the first chooser appears instantly.
        BrowserDetector.prewarm()
        resumePendingUpdateReminder()

        if showHome {
            // A short delay: if this launch was caused by a link, that link
            // arrives right after launch finishes, and Home should stay closed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.lastLinkHandledAt == nil else { return }
                self.showHome()
            }
        }
    }

    /// Keep running with no windows open: BrowserLink must be around to catch links.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // SwiftUI can swap the menu bar for its own; put ours back if so.
        if let mainMenu, NSApp.mainMenu !== mainMenu {
            NSApp.mainMenu = mainMenu
        }
        AppState.shared.refreshDefaultBrowser()
    }
    
    /// Subscribes to the requests other windows send us (open the clipboard
    /// link, reopen a recent link).
    private func observeSettings() {
        // Preferences and the Home window ask for the clipboard / recent-link
        // actions through these.
        NotificationCenter.default.publisher(for: .openClipboardLinkRequested)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.openClipboardLink() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .openRecentLinkRequested)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let url = note.object as? URL else { return }
                self?.handleIncoming([url], skipRemembered: false)
            }
            .store(in: &cancellables)
    }
    
    // MARK: - Onboarding
    
    /// Builds and shows the onboarding window — called either once at
    /// first launch (from `applicationDidFinishLaunching`) or on demand
    /// (from `restartOnboarding()`, wired to Preferences → "Restart
    /// onboarding"). If a window is already open, just brings it forward
    /// instead of creating a duplicate.
    private func presentOnboarding() {
        if let existing = onboardingWindow {
            bringToFront(existing)
            return
        }
        
        let view = OnboardingView(
            onFinish: { [weak self] in
                self?.onboardingWindow?.close()
                self?.onboardingWindow = nil
                AppSettings.shared.hasCompletedOnboarding = true
                self?.completeLaunchSetup(showHome: true)
            }, promptSetDefaultBrowser: { [weak self] in
                self?.promptSetDefaultBrowser()
            },
            updater: updaterController.updater
        )
        let hosting = NSHostingController(rootView: view)
        
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let windowWidth = min(max(screenFrame.width * 0.4, 640), 760)
        let windowHeight = min(max(screenFrame.height * 0.62, 620), 760)
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight),
            styleMask: [.fullSizeContentView, .miniaturizable, .titled],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        
        // Same fix as ChooserPanelView/PreviewWindow: NSHostingController
        // sizes itself to its SwiftUI content's ideal size rather than
        // honoring contentRect, which is what made this window render at
        // OnboardingView's old hardcoded 520x460 regardless of what was
        // requested here. Forcing the hosting view's frame (and setting
        // content size explicitly) makes the window actually match.
        hosting.view.frame = NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight)
        window.setContentSize(NSSize(width: windowWidth, height: windowHeight))
        
        window.title = "Welcome to BrowserLink"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.center()
        onboardingWindow = window
        
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
    
    /// Brings an existing window forward: un-minimises it, activates the app
    /// and makes the window key. Used wherever a window is re-shown.
    private func bringToFront(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Re-opens onboarding on demand without relaunching the app. Resets
    /// `hasCompletedOnboarding` first, so if the user closes the window via
    /// the close button mid-flow (rather than finishing it), it'll
    /// correctly show again on next launch too.
    func restartOnboarding() {
        onboardingWindow?.close()
        onboardingWindow = nil
        AppSettings.shared.hasCompletedOnboarding = false
        presentOnboarding()
    }
    
    // MARK: - Main menu

    /// A menu item whose action is one of this class's methods.
    private func ownItem(
        _ title: String,
        _ action: Selector?,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        item.target = self
        return item
    }

    /// A menu item sent along the responder chain (the front window or text
    /// field handles it), or to an explicit target such as NSApp.
    private func systemItem(
        _ title: String,
        _ action: Selector?,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        item.target = target
        return item
    }

    /// An item for the frontmost preview window (Page and View menus).
    private func previewItem(
        _ title: String,
        _ command: PreviewMenuCommand,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = ownItem(title, #selector(previewMenuCommand(_:)), key: key, modifiers: modifiers)
        item.representedObject = command.rawValue
        return item
    }

    private func menuBarItem(_ title: String, _ items: [NSMenuItem]) -> (NSMenuItem, NSMenu) {
        let menu = NSMenu(title: title)
        items.forEach { menu.addItem($0) }
        let bar = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        bar.submenu = menu
        return (bar, menu)
    }

    /// Builds the menu bar: BrowserLink, File, Edit, Page, View, Window, Help.
    /// Everything the old menu bar icon offered is here or in the Dock menu.
    private func buildMainMenu() {
        let main = NSMenu()

        // ---- BrowserLink
        let update = ownItem(updateMenuTitle, #selector(checkForUpdatesFromMenu))
        updateMenuItem = update
        let defaultItem = ownItem("Set BrowserLink as Default Browser…", #selector(promptSetDefaultBrowser))
        defaultBrowserMenuItem = defaultItem

        let services = NSMenu(title: "Services")
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        NSApp.servicesMenu = services

        let (appBar, appMenu) = menuBarItem("BrowserLink", [
            systemItem("About BrowserLink", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp),
            .separator(),
            update,
            defaultItem,
            .separator(),
            ownItem("Settings…", #selector(openPreferences), key: ","),
            .separator(),
            servicesItem,
            .separator(),
            systemItem("Hide BrowserLink", #selector(NSApplication.hide(_:)), key: "h", target: NSApp),
            systemItem("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option], target: NSApp),
            systemItem("Show All", #selector(NSApplication.unhideAllApplications(_:)), target: NSApp),
            .separator(),
            systemItem("Quit BrowserLink", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp),
        ])
        appMenu.delegate = self
        main.addItem(appBar)

        // ---- File
        let recentItem = NSMenuItem(title: "Recent Links", action: nil, keyEquivalent: "")
        recentItem.submenu = NSMenu()
        recentLinksMenuItem = recentItem

        let (fileBar, fileMenu) = menuBarItem("File", [
            ownItem("Open Link…", #selector(openLinkPrompt), key: "o"),
            ownItem("Open Link from Clipboard", #selector(openClipboardLink), key: "v", modifiers: [.command, .shift]),
            recentItem,
            .separator(),
            ownItem("Show Home", #selector(showHomeWindow), key: "0", modifiers: [.command, .option]),
            .separator(),
            systemItem("Close Window", #selector(NSWindow.performClose(_:)), key: "w"),
        ])
        fileMenu.delegate = self
        main.addItem(fileBar)

        // ---- Edit (so text fields get the usual commands)
        let (editBar, _) = menuBarItem("Edit", [
            systemItem("Undo", Selector(("undo:")), key: "z"),
            systemItem("Redo", Selector(("redo:")), key: "z", modifiers: [.command, .shift]),
            .separator(),
            systemItem("Cut", #selector(NSText.cut(_:)), key: "x"),
            systemItem("Copy", #selector(NSText.copy(_:)), key: "c"),
            systemItem("Paste", #selector(NSText.paste(_:)), key: "v"),
            systemItem("Select All", #selector(NSText.selectAll(_:)), key: "a"),
        ])
        main.addItem(editBar)

        // ---- Page (the frontmost Quick Preview window)
        let (pageBar, _) = menuBarItem("Page", [
            previewItem("Back", .back, key: "["),
            previewItem("Forward", .forward, key: "]"),
            previewItem("Reload", .reload, key: "r"),
            .separator(),
            previewItem("Open Location…", .openLocation, key: "l"),
            previewItem("Copy Page Address", .copyAddress, key: "c", modifiers: [.command, .shift]),
            .separator(),
            previewItem("Find in Page…", .find, key: "f"),
            previewItem("Find Next", .findNext, key: "g"),
            previewItem("Find Previous", .findPrevious, key: "g", modifiers: [.command, .shift]),
            .separator(),
            previewItem("JavaScript", .toggleJavaScript),
        ])
        main.addItem(pageBar)

        // ---- View
        let (viewBar, _) = menuBarItem("View", [
            previewItem("Zoom In", .zoomIn, key: "+"),
            previewItem("Zoom Out", .zoomOut, key: "-"),
            previewItem("Actual Size", .actualSize, key: "0"),
            .separator(),
            systemItem("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), key: "f", modifiers: [.command, .control]),
        ])
        main.addItem(viewBar)

        // ---- Window
        let (windowBar, windowMenu) = menuBarItem("Window", [
            systemItem("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m"),
            systemItem("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            systemItem("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), target: NSApp),
        ])
        NSApp.windowsMenu = windowMenu
        main.addItem(windowBar)

        // ---- Help
        let (helpBar, helpMenu) = menuBarItem("Help", [
            ownItem("Welcome Tour…", #selector(showWelcomeTour)),
            ownItem("BrowserLink on GitHub", #selector(openProjectPage)),
        ])
        NSApp.helpMenu = helpMenu
        main.addItem(helpBar)

        mainMenu = main
        NSApp.mainMenu = main
        refreshDefaultBrowserMenuItem()
    }

    @objc private func showWelcomeTour() {
        restartOnboarding()
    }

    @objc private func openProjectPage() {
        if let url = URL(string: "https://github.com/jacksonvil-s/browserlink") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Preview commands from the menu bar

    /// The preview window that is in front right now, if any.
    private var keyPreviewID: UUID? {
        guard let key = NSApp.keyWindow else { return nil }
        return previewWindows.first(where: { $0.value === key })?.key
    }

    /// State of the preview window the Page/View menus act on.
    private var frontPageModel: PreviewViewModel? {
        guard let id = keyPreviewID else { return nil }
        return previewModels[id]
    }

    @objc private func previewMenuCommand(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }

        guard let window = NSApp.keyWindow, frontPageModel != nil else { return }
        NotificationCenter.default.post(
            name: .previewMenuCommand,
            object: window,
            userInfo: ["command": raw]
        )
    }

    // MARK: Update menu title

    /// Shared by the app menu and the Dock menu.
    private var updateMenuTitle: String {
        if updateReadyToInstall { return "Update Ready: Restart to Install…" }
        return updateIsAvailable ? "Update Available: Install…" : "Check for Updates…"
    }

    // MARK: Dock menu

    /// Right-click (or hold) the Dock icon: the quick actions the old menu
    /// bar icon had.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let settings = AppSettings.shared
        let menu = NSMenu()

        menu.addItem(ownItem("Open Link…", #selector(openLinkPrompt)))
        menu.addItem(ownItem("Open Link from Clipboard", #selector(openClipboardLink)))

        if settings.keepRecentLinks {
            let recent = NSMenuItem(title: "Recent Links", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            fillRecentLinksMenu(submenu)
            recent.submenu = submenu
            menu.addItem(recent)
        }

        menu.addItem(.separator())

        let login = ownItem("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = settings.launchAtLoginEnabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        menu.addItem(ownItem(updateMenuTitle, #selector(checkForUpdatesFromMenu)))
        if !DefaultBrowserHelper.isDefault {
            menu.addItem(ownItem("Set BrowserLink as Default Browser…", #selector(promptSetDefaultBrowser)))
        }
        menu.addItem(ownItem("Settings…", #selector(openPreferences)))
        return menu
    }

    // MARK: NSMenuDelegate

    /// Called just before the app or File menu opens, so the default-browser
    /// line and the recent links are always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshDefaultBrowserMenuItem()
        refreshRecentLinksMenu()
    }

    // MARK: - Home window

    @objc private func showHomeWindow() {
        showHome()
    }

    /// File → Open Link…: shows Home with the cursor in its link field.
    @objc private func openLinkPrompt() {
        showHome()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NotificationCenter.default.post(name: .focusHomeLinkField, object: nil)
        }
    }

    /// Brings Home to the front, creating it the first time.
    private func showHome() {
        if let existing = homeWindow {
            bringToFront(existing)
            return
        }

        let view = HomeView(
            onOpenLink: { [weak self] url, destination in
                self?.openFromHome(url, destination)
            },
            onSetDefault: { [weak self] in self?.promptSetDefaultBrowser() },
            onCheckForUpdates: { [weak self] in self?.checkForUpdatesFromMenu() },
            onOpenPreferences: { [weak self] in self?.openPreferences() }
        )
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        hosting.view.frame = NSRect(x: 0, y: 0, width: 560, height: 620)
        window.setContentSize(NSSize(width: 560, height: 620))
        window.title = "BrowserLink"
        window.minSize = NSSize(width: 460, height: 420)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        if !window.setFrameUsingName("BrowserLinkHome") { window.center() }
        window.setFrameAutosaveName("BrowserLinkHome")

        homeWindow = window
        homeCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.homeWindow = nil
            if let token = self.homeCloseObserver {
                NotificationCenter.default.removeObserver(token)
                self.homeCloseObserver = nil
            }
        }

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: Clipboard and recent links

    /// Reads the clipboard only when the user clicks the menu item.
    @objc private func openClipboardLink() {
        let raw = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard raw.count < 4096, !raw.contains(where: \.isWhitespace),
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil else {
            let alert = NSAlert()
            alert.messageText = "No Web Link on the Clipboard"
            alert.informativeText = "Copy a link that starts with http:// or https://, then try again."
            NSApp.activate()
            alert.runModal()
            return
        }
        application(NSApp, open: [url])   // same path as a real incoming link
    }

    /// Rebuilt every time the File menu opens, so it's always current.
    private func refreshRecentLinksMenu() {
        guard let item = recentLinksMenuItem, let submenu = item.submenu else { return }

        let enabled = AppSettings.shared.keepRecentLinks
        item.isHidden = !enabled
        guard enabled else { return }
        fillRecentLinksMenu(submenu)
    }

    /// Fills a submenu (File or Dock menu) with the recent links.
    private func fillRecentLinksMenu(_ submenu: NSMenu) {
        let links = RecentLinks.shared.urls
        submenu.removeAllItems()
        if links.isEmpty {
            submenu.addItem(NSMenuItem(title: "No Recent Links", action: nil, keyEquivalent: ""))
            return
        }
        for url in links {
            let entry = NSMenuItem(title: RecentLinks.title(for: url), action: #selector(openRecentLink(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = url
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Recent Links", action: #selector(clearRecentLinks), keyEquivalent: "")
        clear.target = self
        submenu.addItem(clear)
    }

    @objc private func openRecentLink(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        presentChooser(for: url)   // straight to the chooser; saved site rules are skipped
    }

    @objc private func clearRecentLinks() {
        RecentLinks.shared.clear()
    }

    private func refreshDefaultBrowserMenuItem() {
        guard let item = defaultBrowserMenuItem else { return }
        if DefaultBrowserHelper.isDefault {
            item.title = "BrowserLink Is Your Default Browser"
            item.state = .on
            item.action = nil // nothing to do, so it greys out
        } else {
            item.title = "Set BrowserLink as Default Browser…"
            item.state = .off
            item.action = #selector(promptSetDefaultBrowser)
        }
    }
    
    @objc private func toggleLaunchAtLogin() {
        // Just flip the shared setting. Every place that shows it (Preferences,
        // the Home window) reads it from AppSettings, so they all update.
        AppSettings.shared.launchAtLoginEnabled.toggle()
    }
    
    @objc private func promptSetDefaultBrowser() {
        DefaultBrowserHelper.promptUserToSetDefault()
    }
    
    /// True while a Preferences window creation is in progress — guards
    /// against re-entrant calls piling up (e.g. from rapid shortcut presses)
    /// stacking multiple window/hosting-controller creations on top of each
    /// other, which is what caused the app to hang.
    private var isCreatingPreferencesWindow = false
    
    @objc private func openPreferences() {
        // If the window already exists, just bring it forward — cheap, safe
        // to call as often as needed.
        if let existing = preferencesWindow {
            bringToFront(existing)
            return
        }
        
        // Prevent re-entrant creation if somehow called again before the
        // first creation finishes.
        guard !isCreatingPreferencesWindow else { return }
        isCreatingPreferencesWindow = true
        defer { isCreatingPreferencesWindow = false }
        
        let view = PreferencesView(
            updater: updaterController.updater,
            onSetDefaultBrowser: { [weak self] in
                self?.promptSetDefaultBrowser()
            },
            onRestartOnboarding: { [weak self] in
                self?.restartOnboarding()
            },
            onShowDebugChooser: { [weak self] in
                self?.promptForDebugURL()
            }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // The sidebar layout is resizable, so the window (not the SwiftUI
        // content) decides its size.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        
        hosting.view.frame = NSRect(x: 0, y: 0, width: 980, height: 720)
        window.setContentSize(NSSize(width: 980, height: 720))
        // The smallest the window can be dragged to. contentMinSize limits the
        // content area itself, so the sidebar and panes always have room.
        window.contentMinSize = NSSize(width: 860, height: 620)
        window.minSize = NSSize(width: 860, height: 620)
        window.toolbarStyle = .unified
        
        window.title = "BrowserLink Settings"
        window.isReleasedWhenClosed = false
        window.center()
        preferencesWindow = window
        
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
    
    // MARK: - URL Interception
    //
    // This is the method macOS calls when the app is registered as a URL handler
    // and a link is opened anywhere in the system (Mail, Slack, Messages, Safari's
    // "open in default browser," etc). This fires via the Info.plist CFBundleURLTypes
    // registration — see Info.plist for the http/https scheme declarations.
    
    /// Links waiting for their turn, with built-in protection against spam.
    private let linkQueue = LinkQueue()
    
    /// The link the chooser is showing right now (nil when none).
    private var currentChooserURL: URL?
    
    func application(_ application: NSApplication, open urls: [URL]) {
        handleIncoming(urls, skipRemembered: false)
    }

    static func safetyResult(for url: URL) -> URLSafetyResult {
        LinkSupport.isLocalHTMLFile(url) ? URLSafetyResult.safe : URLSafetyChecker.check(url)
    }

    /// A link typed or dropped on Home, sent where the person pressed.
    private func openFromHome(_ url: URL, _ destination: HomeLinkDestination) {
        switch destination {
        case .automatic:
            handleIncoming([url], skipRemembered: false)
        case .quickPreview:
            let result = Self.safetyResult(for: url)
            let level = RiskLevel.level(for: result)
            // Links that must be confirmed (or can't be previewed) get the chooser instead.
            guard !result.requiresConfirmation,
                  LinkSupport.previewUnavailableReason(for: url) == nil else {
                handleIncoming([url], skipRemembered: true)
                return
            }
            lastLinkHandledAt = Date()
            let cleaned = LinkCleaner.clean(
                url,
                stripTracking: AppSettings.shared.stripTrackingParameters,
                unwrapRedirects: AppSettings.shared.unwrapRedirectLinks
            )
            RecentLinks.shared.record(cleaned.url)
            open(cleaned.url, in: .preview, level: level)
        }
    }

    /// Opens a link in Quick Preview (applying the level's "start with
    /// JavaScript off" setting) or shows the chooser.
    private func open(_ url: URL, in option: LinkOption, level: RiskLevel) {
        switch option {
        case .preview:
            openPreviewWindow(for: url, javaScriptOff: AppSettings.shared.policy(for: level).javaScriptOff)
        case .browsers:
            presentChooser(for: url)
        }
    }

    private func handleIncoming(_ urls: [URL], skipRemembered: Bool) {
        lastLinkHandledAt = Date()

        for original in urls {
            let cleaned = LinkCleaner.clean(
                original,
                stripTracking: AppSettings.shared.stripTrackingParameters,
                unwrapRedirects: AppSettings.shared.unwrapRedirectLinks
            )
            RecentLinks.shared.record(cleaned.url)

            // The rule: show the chooser, unless you have remembered this
            // site. A warning always overrides a remembered site.
            let result = Self.safetyResult(for: cleaned.url)
            let level = RiskLevel.level(for: result)
            let hasWarning = level.isWarned

            if !skipRemembered, !hasWarning,
               openWithRememberedBrowser(cleaned.url, level: level) {
                continue
            }
            if cleaned.note != nil {
                cleanedLinks[cleaned.url] = cleaned
            }
            linkQueue.add(cleaned.url, currentlyShowing: currentChooserURL)
        }

        // Only start right away if no chooser is already on screen.
        if chooserPanel == nil {
            showNextQueuedURL()
        }
    }

    /// If a saved rule covers this link, opens it straight away and shows a
    /// toast. Returns false (so the chooser appears) whenever a rule shouldn't apply.
    private func openWithRememberedBrowser(_ url: URL, level: RiskLevel) -> Bool {
        let settings = AppSettings.shared
        guard settings.rememberPerSiteChoices,
              let site = SiteKey.key(for: url),
              let browserID = settings.siteRules[site] else { return false }

        // An app spamming links to a remembered site would otherwise open
        // unlimited tabs (the queue's spam protection only covers the
        // chooser). Past the limit, links fall through to the chooser path.
        guard allowRememberedOpen() else { return false }
        
        // "Always use Quick Preview" rule.
        if browserID == SiteKey.previewRule {
            // This link can't be previewed (e.g. plain http), so ask instead.
            guard LinkSupport.previewUnavailableReason(for: url) == nil else { return false }
            open(url, in: .preview, level: level)
            toast.show(
                message: "Opened \(site) in Quick Preview",
                icon: NSImage(systemSymbolName: "eye.fill", accessibilityDescription: nil),
                actionTitle: "Change",
                screen: targetScreen()
            ) { [weak self] in
                self?.presentChooser(for: url)
            }
            return true
        }

        guard let browser = BrowserDetector.installedBrowsers().first(where: { $0.id == browserID }) else {
            settings.siteRules.removeValue(forKey: site)   // that browser was uninstalled
            return false
        }

        BrowserDetector.open(url: url, in: browser)
        toast.show(
            message: "Opened \(site) in \(browser.name)",
            icon: browser.icon,
            actionTitle: "Change",
            screen: targetScreen()
        ) { [weak self] in
            self?.presentChooser(for: url)
        }
        return true
    }
    
    /// When remembered-site links were last opened without the chooser.
    private var rememberedOpenTimes: [Date] = []

    /// At most 5 automatic opens per 5 seconds.
    private func allowRememberedOpen() -> Bool {
        let now = Date()
        rememberedOpenTimes.removeAll { now.timeIntervalSince($0) > 5 }
        guard rememberedOpenTimes.count < 5 else { return false }
        rememberedOpenTimes.append(now)
        return true
    }

    private func showNextQueuedURL() {
        guard let next = linkQueue.next() else { return }
        presentChooser(for: next)
    }
    
    /// Closes the chooser, then shows the next waiting link (if any).
    private func closeChooser() {
        chooserPanel?.close()
        chooserPanel = nil
        currentChooserURL = nil
        
        guard !linkQueue.waiting.isEmpty else {
            linkQueue.finishBatch()
            cleanedLinks.removeAll()
            return
        }
        
        // Wait a moment so the old window finishes closing first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self, self.chooserPanel == nil else { return }
            self.showNextQueuedURL()
        }
    }
    
    /// "Dismiss all": closes the chooser and throws away every waiting link.
    private func dismissAllLinks() {
        linkQueue.clear()
        cleanedLinks.removeAll()
        closeChooser()
    }
    
    
    
    
    /// Called when the Dock icon is clicked (or the app is opened again from
    /// Spotlight or Finder) and no window is showing: bring Home back. Not when
    /// a link was just handled, since that can wake the app in the same way.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            let linkJustArrived = lastLinkHandledAt.map { Date().timeIntervalSince($0) < 2 } ?? false
            if !linkJustArrived {
                if AppSettings.shared.hasCompletedOnboarding {
                    showHome()
                } else {
                    presentOnboarding()
                }
            }
        }
        return true
    }
    
    // MARK: - Chooser Panel
    
    /// The display the chooser should appear on, per the "Show chooser on" setting.
    private func targetScreen() -> NSScreen? {
        switch AppSettings.shared.chooserScreen {
        case .underMouse:
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        case .mainScreen:
            return NSScreen.main
        }
    }
    
    private func presentChooser(for url: URL) {
        // If a chooser is already open (rapid double-click, etc.), close it first
        // rather than stacking panels.
        chooserPanel?.close()
        currentChooserURL = url
        
        let installedBrowsers = BrowserDetector.visibleBrowsers()
        
        // If LinkCleaner changed this link, tell the user and let them undo it.
        // A local .html file is harmless; skip the "dangerous file: link" warning.
        let safetyResult = Self.safetyResult(for: url)
        let cleaning = cleanedLinks.removeValue(forKey: url)
        var useOriginal: (() -> Void)? = nil
        if let cleaning {
            useOriginal = { [weak self] in
                // The original isn't in `cleanedLinks`, so it shows as-is.
                self?.presentChooser(for: cleaning.original)
            }
        }
        
        // Per-site memory: which site this is, and the browser already saved for it.
        let site = AppSettings.shared.rememberPerSiteChoices ? SiteKey.key(for: url) : nil
        let rememberedName: String? = site
            .flatMap { AppSettings.shared.siteRules[$0] }
            .flatMap { id in
                id == SiteKey.previewRule
                    ? "Quick Preview"
                    : BrowserDetector.installedBrowsers().first { $0.id == id }?.name
            }
        
        let contentView = ChooserPanelView(
            url: url,
            browsers: installedBrowsers,
            onPreview: { [weak self] in
                self?.closeChooser()
                self?.open(url, in: .preview, level: RiskLevel.level(for: safetyResult))
            },
            onOpenIn: { [weak self] browser in
                self?.closeChooser()
                BrowserDetector.open(url: url, in: browser)
            },
            onOpenPreferences: { [weak self] in
                self?.closeChooser()
                self?.openPreferences()
            },
            onDismiss: { [weak self] in
                self?.closeChooser()
            },
            linkQueue: linkQueue,
            onDismissAll: { [weak self] in
                self?.dismissAllLinks()
            },
            cleaningNote: cleaning?.note,
            onUseOriginal: useOriginal,
            safetyResult: safetyResult,
            siteKey: site,
            rememberedName: rememberedName,
            onRememberSite: { ruleID in
                if let site { AppSettings.shared.siteRules[site] = ruleID }
            },
            onForgetSite: {
                if let site { AppSettings.shared.siteRules.removeValue(forKey: site) }
            },
            onPreferredHeight: { [weak self] height in
                self?.resizeChooser(toContentHeight: height)
            }
        )
        
        let hosting = NSHostingController(rootView: contentView)
        hosting.sizingOptions = []
        
        // Scale panel size relative to the screen it'll appear on, rather than
        // a fixed pixel value — this keeps it proportionally sized whether
        // you're on a 13" laptop or a 32" external display.
        let screen = targetScreen()
        let screenFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // The width is fixed; the height is only a starting guess. The view
        // reports the height it really needs and resizeChooser(…) applies it.
        // Width comes from the chosen size (Small…Very Large), never wider
        // than the screen. Text and icons keep their normal size.
        let panelWidth = min(AppSettings.shared.chooserSize.width, screenFrame.width * 0.95)
        let panelHeight: CGFloat = max(380, screenFrame.height * AppSettings.shared.chooserSize.minHeightFraction)
        
        // ChooserPanel (see ChooserPanelView.swift) is a non-activating panel
        // that can still take keyboard focus.
        let panel = ChooserPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = hosting
        
        // CRITICAL FIX: NSHostingController can size itself to its SwiftUI
        // content's ideal/fitting size rather than honoring the panel's frame,
        // which is why the panel was rendering as a tiny box regardless of the
        // contentRect above. Explicitly forcing the hosting view's frame (and
        // disabling its autoresizing translation) makes it actually fill the
        // panel we just sized.
        hosting.view.frame = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        panel.setContentSize(NSSize(width: panelWidth, height: panelHeight))
        
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true   // a transient panel, not a document window
        panel.level = .floating
        // .fullScreenAuxiliary is what lets the chooser appear on top of a
        // full-screen app instead of on some other Space; .canJoinAllSpaces
        // keeps it on whichever Space is current.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        
        // Spotlight-style placement: horizontally centred, with the TOP edge
        // fixed near the top of the screen so the panel grows downward as its
        // content changes.
        if let screen = screen {
            let visible = screen.visibleFrame
            chooserTopY = visible.maxY - visible.height * 0.20
            let x = visible.midX - panel.frame.width / 2
            panel.setFrameOrigin(NSPoint(x: x, y: chooserTopY - panel.frame.height))
        } else {
            chooserTopY = panel.frame.maxY
        }
        
        chooserPanel = panel
        chooserPreferredHeight = nil
        chooserAnimatingIn = true
        
        // Fade in while rising slightly. With Reduce Motion on, skip the rise
        // and just fade in quickly.
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        
        // The first panel has to build its SwiftUI view and window surface,
        // which can swallow an animation started in the same run-loop pass.
        // So lay out now, show the (still transparent) panel, and start the
        // animation on the next pass.
        hosting.view.layoutSubtreeIfNeeded()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.displayIfNeeded()
        // Rescan in the background of the open animation, so a browser
        // installed since the last scan appears on the next link.
        BrowserDetector.refreshSoon()
        
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // The view usually reported its real height during layout above;
            // animate to THAT size so the panel never opens at a wrong one.
            let height = self.chooserPreferredHeight ?? panel.frame.height
            let finalFrame = NSRect(
                x: panel.frame.minX,
                y: self.chooserTopY - height,
                width: panel.frame.width,
                height: height
            )
            var startFrame = finalFrame
            if !reduceMotion { startFrame.origin.y -= 28 }
            panel.setFrame(startFrame, display: false)
            
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = reduceMotion ? 0.15 : 0.35
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                panel.animator().alphaValue = 1
                panel.animator().setFrame(finalFrame, display: true)
            }, completionHandler: { [weak self] in
                guard let self, self.chooserPanel === panel else { return }
                self.chooserAnimatingIn = false
                // Catch up with any size change that arrived mid-animation.
                self.applyChooserHeight(animated: false)
            })
        }
    }
    
    // MARK: - Chooser sizing
    
    /// The Y of the chooser's top edge; the panel grows and shrinks downward from it.
    private var chooserTopY: CGFloat = 0
    /// The latest height the chooser's content asked for (already clamped).
    private var chooserPreferredHeight: CGFloat?
    /// True while the open animation runs; size changes wait until it ends.
    private var chooserAnimatingIn = false
    
    /// Called by the chooser view whenever its content height changes
    /// (e.g. when a warning is confirmed and its banner disappears).
    private func resizeChooser(toContentHeight height: CGFloat) {
        guard let panel = chooserPanel else { return }
        let visible = (panel.screen ?? targetScreen())?.visibleFrame
        let size = AppSettings.shared.chooserSize
        let screenHeight = visible?.height ?? 900
        let maxHeight = screenHeight * size.maxHeightFraction
        let minHeight = max(200, screenHeight * size.minHeightFraction)
        chooserPreferredHeight = min(max(height, minHeight), maxHeight)
        if !chooserAnimatingIn {
            applyChooserHeight(animated: true)
        }
    }
    
    private func applyChooserHeight(animated: Bool) {
        guard let panel = chooserPanel, let height = chooserPreferredHeight else { return }
        let frame = NSRect(
            x: panel.frame.minX,
            y: chooserTopY - height,
            width: panel.frame.width,
            height: height
        )
        guard abs(panel.frame.height - height) > 1 || abs(panel.frame.minY - frame.minY) > 1 else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(frame, display: true, animate: animated && !reduceMotion)
    }
    
    
    /// Debug helper: asks for any URL and sends it through the real chooser.
    private func promptForDebugURL() {
        let alert = NSAlert()
        alert.messageText = "Open a Test Link"
        alert.informativeText = "Enter any URL. It goes through the normal chooser, cleaning and safety checks."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "https://example.com"
        field.stringValue = UserDefaults.standard.string(forKey: "debugLastURL") ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        
        // A sheet on the Settings window instead of runModal(): runModal blocks
        // the main thread in a nested loop while AppKit waits on lower-priority
        // text-input services (a priority inversion). The prompt is only
        // reachable from Settings, so that window is always there.
        guard let window = preferencesWindow else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.openDebugURL(from: field.stringValue)
        }
    }
    
    /// Sends the text typed into the debug prompt through the real link path.
    private func openDebugURL(from input: String) {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // Bare "example.com" gets https://; anything with a scheme is used as
        // typed, so javascript: / file: links can be tested too.
        if !text.contains(":") { text = "https://" + text }
        guard let url = URL(string: text) else { NSSound.beep(); return }
        
        UserDefaults.standard.set(input, forKey: "debugLastURL")
        application(NSApp, open: [url])   // same path as a real incoming link
    }

    // MARK: - Preview Window

    private func openPreviewWindow(for url: URL, javaScriptOff: Bool = false) {
        // Defence in depth: the chooser already hides Quick Preview for links
        // it can't open.
        guard LinkSupport.previewUnavailableReason(for: url) == nil else {
            NSSound.beep()
            return
        }
        let id = UUID()

        // Owned here (not by the view) so the menu bar can read its state.
        let model = PreviewViewModel()
        if javaScriptOff { model.javaScriptEnabled = false }
        previewModels[id] = model

        let contentView = PreviewWindowView(
            url: url,
            viewModel: model,
            onOpenInRealBrowser: { [weak self] browser in
                BrowserDetector.open(url: url, in: browser)
                self?.closePreviewWindow(id: id)
            },
            onClose: { [weak self] in
                self?.closePreviewWindow(id: id)
            },
            onTitleChange: { [weak self] title in
                self?.previewWindows[id]?.title = "Quick Preview — " + (title.isEmpty ? (url.host ?? "Preview") : title)
            }
        )

        let hosting = NSHostingController(rootView: contentView)

        let screenFrame = targetScreen()?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let windowWidth = min(max(screenFrame.width * 0.55, 800), 1400)
        let windowHeight = min(max(screenFrame.height * 0.68, 560), 950)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hosting
        hosting.view.frame = NSRect(x: 0, y: 0, width: windowWidth, height: windowHeight)
        window.setContentSize(NSSize(width: windowWidth, height: windowHeight))
        // A standard window: the title bar shows the page title, and the
        // controls live in the dock along the bottom of the page.
        window.titleVisibility = .visible
        window.minSize = NSSize(width: 640, height: 480)
        // Preview windows are private, so they must never be saved and
        // reopened by macOS. They behave like normal windows (full screen
        // allowed, one window per page).
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        // Centre on the screen chosen in "Show chooser on", not always the main
        // one, and step each extra preview down and right so they don't hide each other.
        let cascade = CGFloat(previewWindows.count % 8) * 26
        window.setFrameOrigin(NSPoint(
            x: screenFrame.midX - windowWidth / 2 + cascade,
            y: screenFrame.midY - windowHeight / 2 - cascade
        ))
        window.isReleasedWhenClosed = false

        previewWindows[id] = window
        previewCloseObservers[id] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.forgetPreviewWindow(id: id)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func closePreviewWindow(id: UUID) {
        previewWindows[id]?.close()
        forgetPreviewWindow(id: id)
    }

    /// Releases everything we hold for a preview window. Safe to call twice.
    private func forgetPreviewWindow(id: UUID) {
        previewWindows.removeValue(forKey: id)
        previewModels.removeValue(forKey: id)
        if let token = previewCloseObservers.removeValue(forKey: id) {
            NotificationCenter.default.removeObserver(token)
        }
    }
    
    // MARK: - SPUUpdaterDelegate

        /// Sparkle calls this before every check to decide which
        /// sparkle:channel-tagged items are eligible. Returning an empty set
        /// (stable) means only untagged items qualify — RC and beta releases
        /// are invisible to stable users.
        func allowedChannels(for updater: SPUUpdater) -> Set<String> {
            switch AppSettings.shared.updateChannel {
            case .stable:
                return []
            case .releaseCandidate:
                return ["rc"]
            case .beta:
                // Beta users also see RC builds — betas are rarer, so this
                // keeps them from missing intermediate stabilizing releases.
                return ["rc", "beta"]
            }
        }
    
    // MARK: - Updates: gentle reminders
    //
    // Sparkle's pop-up for a SCHEDULED check would appear out of nowhere while
    // someone is working in another app. Instead, when a scheduled check finds
    // an update we (1) badge the Dock icon and show a card on the Home window,
    // and (2) post a system notification. Clicking any of them brings up
    // Sparkle's normal update window.

    private static let pendingUpdateKey = "pendingUpdateBuild"
    private static let notifiedUpdateKey = "lastNotifiedUpdateBuild"
    private static let updateNotificationID = "BrowserLink.updateAvailable"

    /// Visible in Console.app: filter by subsystem = BrowserLink's bundle ID, category "updates".
    private let updateLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BrowserLink", category: "updates")

    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Set by the ⌥ "Check for Updates…" test so that check always takes the
    /// gentle path (arrow + notification), whatever the app's focus state.
    private var forceGentleReminder = false

    /// True once an update was downloaded automatically and is waiting to be
    /// installed when BrowserLink quits ("Download Automatically" is on).
    private var updateReadyToInstall = false

    /// True only while the user is working in one of BrowserLink's own windows.
    private var userIsInOurWindows: Bool {
        guard let key = NSApp.keyWindow else { return false }
        return key === preferencesWindow || key === onboardingWindow
            || key === homeWindow
    }

    /// Sparkle asks: "should I pop up the update alert myself?"
    /// Only if the user is already looking at one of BrowserLink's windows;
    /// otherwise it would appear out of nowhere.
    ///
    /// Sparkle's own `immediateFocus` is NOT enough on its own: it is true
    /// whenever the app is active, even with no BrowserLink window in front.
    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        let handle = !forceGentleReminder && immediateFocus && userIsInOurWindows
        updateLog.info("Scheduled check found \(update.displayVersionString, privacy: .public); sparkleImmediateFocus=\(immediateFocus, privacy: .public) inOurWindow=\(self.userIsInOurWindows, privacy: .public) -> Sparkle shows its own window: \(handle, privacy: .public)")
        return handle
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        forceGentleReminder = false
        updateLog.info("Will handle showing update: sparkleShows=\(handleShowingUpdate, privacy: .public) userInitiated=\(state.userInitiated, privacy: .public)")
        // The arrow shows whenever an update is found, whether Sparkle opens
        // its own window or not. It then stays until the update is installed,
        // skipped, or no longer offered, so "Remind Me Later" keeps it.
        setUpdateAvailable(true)
        UserDefaults.standard.set(update.versionString, forKey: Self.pendingUpdateKey)

        if handleShowingUpdate {
            // Sparkle is showing its own alert: bring it to the front.
            NSApp.activate()
        } else {
            // Gentle path: no window, so also post a notification.
            notifyAboutUpdate(update)
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        // The user has seen it, so the notification can go. The arrow stays.
        removeUpdateNotification()
    }

    func standardUserDriverWillFinishUpdateSession() {
        // Deliberately NOT clearing the arrow here: this also runs for
        // "Remind Me Later" and right after an automatic download, when the
        // update is still waiting. See clearUpdateReminder().
    }

    /// The update is no longer waiting: skipped, or Sparkle no longer offers it.
    private func clearUpdateReminder() {
        updateReadyToInstall = false
        UserDefaults.standard.removeObject(forKey: Self.pendingUpdateKey)
        removeUpdateNotification()
        if updateIsAvailable { setUpdateAvailable(false) }
    }

    /// Shows or clears the update reminder everywhere: a "1" badge on the Dock
    /// icon, the card on the Home window, and the menu titles. It stays until
    /// the update is installed, skipped, or no longer offered.
    private func setUpdateAvailable(_ available: Bool) {
        updateIsAvailable = available

        NSApp.dockTile.badgeLabel = available ? "1" : nil

        let state = AppState.shared
        state.updateReadyToInstall = available && updateReadyToInstall
        state.updateAvailable = available

        updateMenuItem?.title = updateMenuTitle
    }

    // MARK: Notification

    /// One notification per version, so a daily check doesn't nag.
    private func notifyAboutUpdate(_ update: SUAppcastItem, readyToInstall: Bool = false) {
        let defaults = UserDefaults.standard
        let build = update.versionString
        guard defaults.string(forKey: Self.notifiedUpdateKey) != build else { return }

        let version = update.displayVersionString
        let body = readyToInstall
            ? "Version \(version) is downloaded. It installs when you quit BrowserLink, or click to restart and install now."
            : "Version \(version) is ready. Click to review and install."
        let center = UNUserNotificationCenter.current()
        let log = updateLog
        center.requestAuthorization(options: [.alert]) { granted, error in
            guard granted else {
                log.info("Notification permission not granted; relying on the Dock badge")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "A BrowserLink update is available"
            content.body = body
            let request = UNNotificationRequest(
                identifier: AppDelegate.updateNotificationID,
                content: content,
                trigger: nil
            )
            center.add(request) { error in
                if error == nil { defaults.set(build, forKey: AppDelegate.notifiedUpdateKey) }
            }
        }
    }

    private func removeUpdateNotification() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.updateNotificationID])
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Show the banner even while BrowserLink is the active app.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    /// Clicking the notification opens Sparkle's update window.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.identifier == Self.updateNotificationID {
            DispatchQueue.main.async { [weak self] in
                NSApp.activate()
                self?.updaterController.checkForUpdates(nil)
            }
        }
        completionHandler()
    }

    // MARK: Surviving a relaunch

    /// The reminder only lives in memory, and Sparkle's next scheduled check
    /// can be a day away. So if a reminder was pending when the app last ran
    /// and we're still on an older build, quietly check again shortly after
    /// launch; that brings the arrow back through the same gentle path.
    private func resumePendingUpdateReminder() {
        let defaults = UserDefaults.standard
        guard let pending = defaults.string(forKey: Self.pendingUpdateKey) else { return }

        let current = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        guard SUStandardVersionComparator.default.compareVersion(current, toVersion: pending) == .orderedAscending else {
            defaults.removeObject(forKey: Self.pendingUpdateKey)   // already updated
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self else { return }
            let updater = self.updaterController.updater
            // Respect "Check for Updates Automatically" being switched off.
            guard updater.automaticallyChecksForUpdates, updater.canCheckForUpdates else { return }
            self.updateLog.info("Re-checking for the update that was pending at last quit")
            updater.checkForUpdatesInBackground()
        }
    }

    // MARK: Menu item

    /// "Check for Updates…" / "Update Available: Install…". Holding ⌥ runs a
    /// background-style check instead, which is exactly what a scheduled
    /// check does, so the gentle reminder path can be tested on demand.
    @objc private func checkForUpdatesFromMenu() {
        let updater = updaterController.updater
        guard updater.canCheckForUpdates else { return }
        if NSEvent.modifierFlags.contains(.option) {
            updateLog.info("⌥ check: running a background-style check")
            forceGentleReminder = true
            updater.checkForUpdatesInBackground()
        } else {
            NSApp.activate()
            updaterController.checkForUpdates(nil)
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdatesFromMenu) {
            return updaterController.updater.canCheckForUpdates
        }

        // Page and View items act on the preview window that is in front.
        if menuItem.action == #selector(previewMenuCommand(_:)) {
            guard let raw = menuItem.representedObject as? String,
                  let command = PreviewMenuCommand(rawValue: raw) else { return false }
            guard let model = frontPageModel else { return false }
            switch command {
            case .back: return model.canStepBack
            case .forward: return model.canGoForward
            case .toggleJavaScript:
                menuItem.state = model.javaScriptEnabled ? .on : .off
                return true
            default: return true
            }
        }
        return true
    }

    // MARK: SPUUpdaterDelegate diagnostics

    /// What the user chose in Sparkle's window. "Skip This Version" ends the
    /// reminder; "Install" and "Remind Me Later" keep the arrow.
    func updater(
        _ updater: SPUUpdater,
        userDidMake choice: SPUUserUpdateChoice,
        forUpdate updateItem: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        updateLog.info("User chose \(String(describing: choice), privacy: .public) for \(updateItem.displayVersionString, privacy: .public)")
        if choice == .skip { clearUpdateReminder() }
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        updateLog.info("Downloaded \(item.displayVersionString, privacy: .public)")
    }

    /// "Download Automatically" is on: Sparkle downloads silently and installs
    /// on quit, and never asks to "show" the update, so the gentle callbacks
    /// above don't run. This is the hook for that case. Returning false leaves
    /// the install-on-quit to Sparkle; we only show the arrow and notification.
    /// Clicking either runs a normal check, and Sparkle then offers its
    /// "Install and Relaunch" window for the already-downloaded update.
    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        updateLog.info("Update \(item.displayVersionString, privacy: .public) is downloaded and will install on quit")
        forceGentleReminder = false
        updateReadyToInstall = true
        UserDefaults.standard.set(item.versionString, forKey: Self.pendingUpdateKey)
        setUpdateAvailable(true)
        notifyAboutUpdate(item, readyToInstall: true)
        return false
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        updateLog.info("Appcast has a newer version: \(item.displayVersionString, privacy: .public) (build \(item.versionString, privacy: .public))")
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        // Nothing newer (or the user skipped it): there is no reminder to keep.
        forceGentleReminder = false
        clearUpdateReminder()
        updateLog.info("No update to offer: \(error.localizedDescription, privacy: .public)")
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        forceGentleReminder = false
        updateLog.error("Update check failed: \(error.localizedDescription, privacy: .public)")
    }
}

/// Links waiting for their turn, with protection against apps that spam links.
final class LinkQueue: ObservableObject {
    static let maxWaiting = 5
    static let repeatWindow: TimeInterval = 2
    static let muteAfterDismissAll: TimeInterval = 5

    @Published private(set) var waiting: [URL] = []
    @Published private(set) var blockedCount = 0

    private var lastSeen: [URL: Date] = [:]
    private var mutedUntil = Date.distantPast
    
    /// Called when the line has fully drained and the last chooser closed.
    func finishBatch() {
        blockedCount = 0
    }

    func add(_ url: URL, currentlyShowing: URL?) {
        let now = Date()
        let previous = lastSeen[url]
        lastSeen[url] = now   // sliding window: stays muted while it keeps coming
        lastSeen = lastSeen.filter { now.timeIntervalSince($0.value) < 60 }

        if now < mutedUntil { return }
        if url == currentlyShowing || waiting.contains(url) { return }
        if let previous, now.timeIntervalSince(previous) < Self.repeatWindow { return }

        if waiting.count >= Self.maxWaiting {
            blockedCount += 1
            return
        }
        waiting.append(url)
    }

    func next() -> URL? {
        if waiting.isEmpty {
            blockedCount = 0
            return nil
        }
        return waiting.removeFirst()
    }

    /// "Dismiss all": empties the line and ignores new links for a few seconds.
    func clear() {
        waiting.removeAll()
        blockedCount = 0
        mutedUntil = Date().addingTimeInterval(Self.muteAfterDismissAll)
    }
}
