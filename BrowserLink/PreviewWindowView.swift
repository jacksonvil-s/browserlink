import SwiftUI
import WebKit
import Combine

/// The quick-preview window. Uses an ephemeral (non-persistent) WKWebView data store,
/// meaning cookies/cache/localStorage/history are held only in memory and vanish
/// completely the moment this window closes — nothing touches disk.
///
/// Layout: a plain title bar carrying the page title, the page itself, and a
/// floating glass "dock" along the bottom with everything you need — back and
/// forward, an editable address field that doubles as the progress bar,
/// reload, find, open-elsewhere and a menu. Small chips in the dock show the
/// private session, JavaScript off and zoom.
///
/// Every command (back, reload, find, zoom, edit address…) is defined once in
/// `PreviewActions`, so the dock, the keyboard shortcuts and the menu bar all
/// use the same list. See PreviewCommands.swift.
/// Quick Preview's look: blue, with an eye, so it is easy to tell from a real browser.
enum PreviewStyle {
    case quickPreview

    var tint: Color { .blue }
    var icon: String { "eye.fill" }
    var label: String { "Quick Preview" }
    var help: String {
        "Quick Preview: a sealed window. Cookies, cache and history disappear when it closes."
    }
}

struct PreviewWindowView: View {
    let url: URL
    /// Owned by the app delegate, so the menu bar can see this window's state.
    @ObservedObject var viewModel: PreviewViewModel
    let onOpenInRealBrowser: (InstalledBrowser) -> Void
    let onClose: () -> Void
    /// Reports the page title so the window can carry it (Mission Control, VoiceOver).
    let onTitleChange: (String) -> Void
    var style: PreviewStyle = .quickPreview

    @State private var hostWindow: NSWindow?
    @ObservedObject private var settings = AppSettings.shared
    @State private var didCopyAddress = false
    @FocusState private var findFieldFocused: Bool

    // Address editing
    @State private var isEditingAddress = false
    @State private var addressDraft = ""
    @State private var addressProblem: String?
    @FocusState private var addressFocused: Bool

    // MARK: Derived state

    /// While an error screen is up, the address shows the page that failed, not
    /// the earlier page the web view is still holding.
    private var displayedURL: URL {
        if viewModel.loadError != nil, let failed = viewModel.failedURL { return failed }
        return viewModel.currentURL ?? url
    }

    /// True only when the page being shown is loaded over https.
    private var isSecureConnection: Bool {
        let shown: URL
        if viewModel.loadError != nil, let failed = viewModel.failedURL {
            shown = failed
        } else {
            shown = viewModel.currentURL ?? LinkSupport.httpsUpgrade(of: url) ?? url
        }
        return shown.scheme?.lowercased() == "https"
    }

    /// Plain http to a device on your own network is expected, so it isn't flagged red.
    private var lockTint: Color {
        if isSecureConnection || LinkSupport.isLocalNetworkHost(displayedURL) { return .secondary }
        return .red
    }

    private var downloadErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.downloadError != nil },
            set: { if !$0 { viewModel.downloadError = nil } }
        )
    }

    // MARK: Commands (single source of truth)

    private var actions: PreviewActions {
        PreviewActions(
            canGoBack: viewModel.canStepBack,
            canGoForward: viewModel.canGoForward,
            isLoading: viewModel.isLoading,
            javaScriptEnabled: viewModel.javaScriptEnabled,
            goBack: { viewModel.goBack() },
            goForward: { viewModel.goForward() },
            reloadOrStop: { viewModel.isLoading ? viewModel.stop() : viewModel.reload() },
            find: { showFindBar() },
            findNext: { viewModel.find(forward: true) },
            findPrevious: { viewModel.find(forward: false) },
            zoomIn: { viewModel.zoomIn() },
            zoomOut: { viewModel.zoomOut() },
            actualSize: { viewModel.resetZoom() },
            copyLink: { copyAddress() },
            setJavaScript: { viewModel.setJavaScriptEnabled($0) },
            editAddress: { beginEditingAddress() }
        )
    }

    /// Runs a command chosen from the menu bar.
    private func run(_ command: PreviewMenuCommand) {
        switch command {
        case .back: actions.goBack()
        case .forward: actions.goForward()
        case .reload: actions.reloadOrStop()
        case .openLocation: actions.editAddress()
        case .find: actions.find()
        case .findNext: actions.findNext()
        case .findPrevious: actions.findPrevious()
        case .zoomIn: actions.zoomIn()
        case .zoomOut: actions.zoomOut()
        case .actualSize: actions.actualSize()
        case .toggleJavaScript: actions.setJavaScript(!viewModel.javaScriptEnabled)
        case .copyAddress: actions.copyLink()
        }
    }

    // MARK: Body

    var body: some View {
        ZStack {
            WebView(url: url, viewModel: viewModel)

            if let error = viewModel.loadError {
                errorOverlay(error)
            }
        }
        .overlay(alignment: .topTrailing) {
            if viewModel.isFindBarVisible {
                findBar.padding(12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { dock }
        .animation(.easeOut(duration: 0.18), value: viewModel.isFindBarVisible)
        .background(WindowReader(window: $hostWindow))
        .onReceive(NotificationCenter.default.publisher(for: .previewMenuCommand)) { note in
            // Only the window the menu command was meant for reacts.
            guard let window = hostWindow,
                  let target = note.object as? NSWindow, target === window,
                  let raw = note.userInfo?["command"] as? String,
                  let command = PreviewMenuCommand(rawValue: raw) else { return }
            run(command)
        }
        .alert("Download Failed", isPresented: downloadErrorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.downloadError ?? "")
        }
        .onReceive(viewModel.$title) { onTitleChange($0) }
        .alert(item: $viewModel.pendingDownload) { pending in
            let sourceHost = pending.sourceURL?.host ?? "this site"
            return Alert(
                title: Text("Download \"\(pending.suggestedFilename)\"?"),
                message: Text("This file is from \(sourceHost). Only download files from sites you trust — downloaded files are saved to your Downloads folder and are NOT covered by this window's ephemeral/private browsing."),
                primaryButton: .destructive(Text("Download")) {
                    pending.decisionHandler(true)
                },
                secondaryButton: .cancel(Text("Cancel")) {
                    pending.decisionHandler(false)
                }
            )
        }
    }

    // MARK: Dock

    /// The floating control bar along the bottom of the window.
    private var dock: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: style.icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(style.label)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(style.tint)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Capsule().fill(style.tint.opacity(0.16)))
            .help(style.help)
            .accessibilityLabel(style.label)

            DockButton(icon: "chevron.left", help: "Back (⌘[)", enabled: viewModel.canStepBack, action: actions.goBack)
                .keyboardShortcut("[", modifiers: .command)
            DockButton(icon: "chevron.right", help: "Forward (⌘])", enabled: viewModel.canGoForward, action: actions.goForward)
                .keyboardShortcut("]", modifiers: .command)

            addressField

            if !viewModel.javaScriptEnabled {
                Button { actions.setJavaScript(true) } label: { chip("JS off", tint: .orange) }
                    .buttonStyle(.plain)
                    .help("JavaScript is off. Click to turn it on and reload.")
            }
            if abs(viewModel.zoom - 1) > 0.001 {
                let percent = Int((viewModel.zoom * 100).rounded())
                Button(action: actions.actualSize) { chip("\(percent)%", tint: .secondary) }
                    .buttonStyle(.plain)
                    .help("Zoom \(percent)%. Click to reset (⌘0).")
            }

            DockButton(
                icon: viewModel.isLoading ? "xmark" : "arrow.clockwise",
                help: viewModel.isLoading ? "Stop Loading" : "Reload (⌘R)",
                enabled: true,
                action: actions.reloadOrStop
            )
            .keyboardShortcut("r", modifiers: .command)

            DockButton(icon: "magnifyingglass", help: "Find in Page (⌘F)", enabled: true, action: actions.find)
                .keyboardShortcut("f", modifiers: .command)

            openMenu
            moreMenu
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 820)
        .liquidGlass(cornerRadius: 24, tint: style.tint)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.14)))
    }

    private var openMenu: some View {
        Menu {
            ForEach(BrowserDetector.installedBrowsers()) { browser in
                Button {
                    onOpenInRealBrowser(browser)
                } label: {
                    Label {
                        Text(browser.name)
                    } icon: {
                        Image(nsImage: browser.icon)
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.forward.app")
                .font(.system(size: 13, weight: .medium))
                .accessibilityLabel("Open in another browser")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 30, height: 30)
        .help("Open in another browser")
    }

    private var moreMenu: some View {
        Menu {
            Toggle(isOn: Binding(
                get: { viewModel.javaScriptEnabled },
                set: { actions.setJavaScript($0) }
            )) {
                Label("JavaScript", systemImage: "curlybraces")
            }

            Divider()

            Button(action: actions.zoomIn) { Label("Zoom In", systemImage: "plus.magnifyingglass") }
                .keyboardShortcut("=", modifiers: .command)
            Button(action: actions.zoomOut) { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command)
            Button(action: actions.actualSize) { Label("Actual Size", systemImage: "1.magnifyingglass") }
                .keyboardShortcut("0", modifiers: .command)

            Divider()

            Button(action: actions.copyLink) { Label("Copy Link", systemImage: "doc.on.doc") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityLabel("More")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 30, height: 30)
        .help("More")
    }

    // MARK: Address field

    /// The address with the host in bold and everything else dimmed, so a long
    /// path can't push the real host out of view. "https://" is left out (the
    /// lock icon shows it), but a "user@" part is kept visible on purpose.
    private var addressText: Text {
        var full = displayedURL.absoluteString
        if let scheme = full.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) {
            full.removeSubrange(scheme)
        }

        // Find the host inside the authority part only (before the first / ? #),
        // searching from the end so a "host@host" trick bolds the REAL host.
        let authorityEnd = full.firstIndex(where: { "/?#".contains($0) }) ?? full.endIndex
        guard let host = displayedURL.host,
              let range = full[..<authorityEnd].range(of: host, options: [.caseInsensitive, .backwards]) else {
            return Text(full).foregroundStyle(.secondary)
        }
        return Text(full[..<range.lowerBound]).foregroundStyle(.secondary)
            + Text(full[range]).fontWeight(.semibold)
            + Text(full[range.upperBound...]).foregroundStyle(.secondary)
    }

    /// Shows the address; click (or ⌘L) to type a new one. The field's
    /// background fills with the interface colour as the page loads.
    private var addressField: some View {
        HStack(spacing: 8) {
            Image(systemName: isSecureConnection ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(lockTint)
                .help(isSecureConnection ? "Secure connection (https)" : "Not encrypted (http)")

            if isEditingAddress {
                TextField("Type a web address", text: $addressDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($addressFocused)
                    .onSubmit { commitAddress() }
                    .onExitCommand { cancelEditingAddress() }
                    .onChange(of: addressFocused) { _, focused in
                        if !focused { cancelEditingAddress() }
                    }
                    .onChange(of: addressDraft) { addressProblem = nil }
                if let addressProblem {
                    Text(addressProblem)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
            } else {
                Button(action: actions.editAddress) {
                    HStack(spacing: 0) {
                        addressText
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                            .truncationMode(.tail)   // tail, so the host at the front is never the part that gets cut
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("l", modifiers: .command)
                .help("\(displayedURL.absoluteString)\nClick to edit (⌘L)")
                .accessibilityLabel("Address")
                .accessibilityValue(displayedURL.absoluteString)
                .accessibilityHint("Edit the address")

                Button(action: actions.copyLink) {
                    Image(systemName: didCopyAddress ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(didCopyAddress ? Color.green : Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Copy link")
                .accessibilityLabel(didCopyAddress ? "Link copied" : "Copy link")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(isEditingAddress ? 0.10 : 0.06))
                    if viewModel.isLoading {
                        Capsule()
                            .fill(style.tint.opacity(0.22))
                            .frame(width: geo.size.width * max(viewModel.progress, 0.06))
                            .animation(.easeOut(duration: 0.25), value: viewModel.progress)
                    }
                }
            }
        )
        .overlay(
            Capsule().strokeBorder(
                isEditingAddress ? style.tint.opacity(0.7) : Color.primary.opacity(0.06),
                lineWidth: isEditingAddress ? 1.5 : 1
            )
        )
    }

    // MARK: Address editing

    private func beginEditingAddress() {
        addressDraft = displayedURL.absoluteString
        addressProblem = nil
        isEditingAddress = true
        DispatchQueue.main.async {
            addressFocused = true
            // Select everything so typing replaces the old address.
            DispatchQueue.main.async {
                NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
            }
        }
    }

    private func cancelEditingAddress() {
        isEditingAddress = false
        addressProblem = nil
    }

    /// Opens what was typed, in this same private window. Only web addresses
    /// are accepted; http is upgraded to https like any other preview link.
    private func commitAddress() {
        guard let target = LinkSupport.webAddress(from: addressDraft) else {
            addressProblem = "Not a web address"
            return
        }
        if let reason = LinkSupport.previewUnavailableReason(for: target) {
            addressProblem = reason
            return
        }
        isEditingAddress = false
        addressProblem = nil
        viewModel.loadError = nil
        viewModel.load(original: target)
    }

    private func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(displayedURL.absoluteString, forType: .string)
        didCopyAddress = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            didCopyAddress = false
        }
    }

    // MARK: Find in page

    private func showFindBar() {
        viewModel.isFindBarVisible = true
        DispatchQueue.main.async { findFieldFocused = true }
    }

    /// A glass pill in the top corner, instead of a full-width bar that pushes the page down.
    private var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find in page", text: $viewModel.findText)
                .textFieldStyle(.plain)
                .focused($findFieldFocused)
                .frame(width: 170)
                .onSubmit { actions.findNext() }          // Return = next match
                .onExitCommand { viewModel.closeFind() }   // Esc = close
            if viewModel.findNotFound {
                Text("Not found")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }
            Button(action: actions.findPrevious) { Image(systemName: "chevron.up") }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(viewModel.findText.isEmpty)
                .help("Previous Match (⇧⌘G)")
            Button(action: actions.findNext) { Image(systemName: "chevron.down") }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(viewModel.findText.isEmpty)
                .help("Next Match (⌘G)")
            Button { viewModel.closeFind() } label: { Image(systemName: "xmark.circle.fill") }
                .help("Close (Esc)")
        }
        .buttonStyle(.plain)
        .font(.system(size: 12.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .liquidGlass(cornerRadius: 16)
    }

    // MARK: Error screen

    private func errorOverlay(_ error: PreviewLoadError) -> some View {
        VStack(spacing: 18) {
            Image(systemName: error.systemImage)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.orange)
                .frame(width: 68, height: 68)
                .background(Circle().fill(Color.orange.opacity(0.14)))

            VStack(spacing: 6) {
                Text(error.title)
                    .font(.system(size: 17, weight: .semibold))
                Text(error.message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380)
            }

            HStack(spacing: 10) {
                if error.canRetry {
                    Button {
                        viewModel.retryOriginalLoad(url)
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise")
                    }
                    .glassButton(prominent: true)
                }

                Menu {
                    ForEach(BrowserDetector.installedBrowsers()) { browser in
                        Button(browser.name) {
                            onOpenInRealBrowser(browser)
                        }
                    }
                } label: {
                    Label("Open in Browser Instead", systemImage: "arrow.up.forward.app")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .controlSize(.large)
        }
        .padding(32)
        .liquidGlass(cornerRadius: 24)
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// A round icon button for the dock, with a hover highlight.
private struct DockButton: View {
    let icon: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.primary.opacity(isHovering && enabled ? 0.10 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - View Model

final class PreviewViewModel: ObservableObject {
    @Published var isLoading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var currentURL: URL?
    @Published var title = ""
    /// 0…1 while a page loads.
    @Published var progress: Double = 0

    /// Starts from the preference; the toolbar's JS button flips it per preview.
    @Published var javaScriptEnabled = AppSettings.shared.previewJavaScriptEnabled

    /// Set when a download fails, triggering an error alert.
    @Published var downloadError: String?

    /// Set when a download is attempted, triggering a confirmation alert
    /// before anything is written to disk.
    @Published var pendingDownload: PendingDownload?

    /// Set whenever loading fails — either a transport-level failure (no
    /// internet, DNS failure, timeout) or an HTTP error status code (404,
    /// 503, etc). Previously these failed silently with a blank window;
    /// now they populate this and the view shows a real error screen.
    @Published var loadError: PreviewLoadError?

    // MARK: Find in page and zoom

    @Published var isFindBarVisible = false
    @Published var findText = ""
    @Published var findNotFound = false
    /// Page zoom for this preview (1.0 = 100%).
    @Published var zoom: CGFloat = 1.0

    private static let zoomSteps: [CGFloat] = [0.5, 0.67, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    func zoomIn() {
        if let next = Self.zoomSteps.first(where: { $0 > zoom + 0.001 }) { setZoom(next) }
    }
    func zoomOut() {
        if let previous = Self.zoomSteps.last(where: { $0 < zoom - 0.001 }) { setZoom(previous) }
    }
    func resetZoom() { setZoom(1.0) }

    private func setZoom(_ value: CGFloat) {
        zoom = value
        webView?.pageZoom = value
    }

    /// Finds the next (or previous) match, wrapping around at the ends.
    func find(forward: Bool = true) {
        guard let webView, !findText.isEmpty else { findNotFound = false; return }
        let configuration = WKFindConfiguration()
        configuration.backwards = !forward
        configuration.wraps = true
        configuration.caseSensitive = false
        webView.find(findText, configuration: configuration) { [weak self] result in
            DispatchQueue.main.async { self?.findNotFound = !result.matchFound }
        }
    }

    func closeFind() {
        isFindBarVisible = false
        findText = ""
        findNotFound = false
        webView?.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
        webView?.window?.makeFirstResponder(webView)   // give the keyboard back to the page
    }
    
    weak var webView: WKWebView?

    /// KVO (Key-Value Observing) lets WebKit tell us the moment one of its
    /// properties changes. WKWebView updates `url`, `title`, `canGoBack` and
    /// `canGoForward` itself, so we subscribe instead of copying them by hand
    /// at "page finished" time (which left the lock icon and Back button stale
    /// during redirects and in-page navigation).
    private var observers = Set<AnyCancellable>()

    func attach(_ webView: WKWebView) {
        self.webView = webView
        observers.removeAll()

        // receive(on:) defers delivery a tick, which keeps SwiftUI from
        // complaining about state changes while a view is being built.
        webView.publisher(for: \.url)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.currentURL = $0 }
            .store(in: &observers)
        webView.publisher(for: \.estimatedProgress)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.progress = $0 }
            .store(in: &observers)
        webView.publisher(for: \.title)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.title = $0 ?? "" }
            .store(in: &observers)
        webView.publisher(for: \.canGoBack)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canGoBack = $0 }
            .store(in: &observers)
        webView.publisher(for: \.canGoForward)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canGoForward = $0 }
            .store(in: &observers)
    }

    func stop() {
        webView?.stopLoading()
        isLoading = false
    }
    /// True while an error screen is covering the page the web view still holds.
    /// A failed or refused navigation never enters the history, so that page is
    /// the one before the error: Back should return to IT, not one step past it.
    private var isShowingErrorOverPreviousPage: Bool {
        guard loadError != nil, let current = webView?.url else { return false }
        return current != failedURL
    }

    /// Whether Back does anything: there is history to go back through, or an
    /// error screen to close.
    var canStepBack: Bool { canGoBack || isShowingErrorOverPreviousPage }

    func goBack() {
        if isShowingErrorOverPreviousPage {
            // Just close the error; the earlier page is still loaded underneath.
            stopUpgradeWatchdog()
            isLoading = false
            failedURL = nil
            loadError = nil
            return
        }
        webView?.goBack()
    }
    func goForward() { webView?.goForward() }
    func reload() {
        // After an error, the web view still holds the PREVIOUS page (a failed or
        // refused navigation never replaces it), so webView.reload() would
        // silently go back to that page. Retry the address that failed instead.
        if loadError != nil, let failed = failedURL {
            loadError = nil
            load(original: failed)
            return
        }
        loadError = nil
        webView?.reload()
    }

    /// The Coordinator applies this on the next navigation, so reloading is
    /// what makes the change take effect.
    func setJavaScriptEnabled(_ enabled: Bool) {
        javaScriptEnabled = enabled
        reload()
    }

    /// Retries the ORIGINAL url, not just webView.reload() — important
    /// because reload() on a page that never successfully loaded (e.g. a
    /// DNS failure) can sometimes no-op rather than actually retry.
    /// The address most recently asked for (the original link, or one typed
    /// into the address field). "Try Again" reloads this, not the first link.
    private(set) var requestedURL: URL?

    func retryOriginalLoad(_ url: URL) {
        loadError = nil
        // The page that failed, which may be a link clicked inside the page,
        // not the address the window started with.
        load(original: failedURL ?? requestedURL ?? url)
    }

    /// The address that failed while `loadError` is showing, or nil if it
    /// isn't known (or if the failure was the https upgrade, which retries the
    /// original http address).
    @Published private(set) var failedURL: URL?

    /// Shows an error screen for `failedURL`.
    func showError(_ error: PreviewLoadError, failedURL: URL?) {
        self.failedURL = failedURL
        loadError = error
    }

    /// Shows the error screen for a failed navigation, remembering which address failed.
    func showTransportError(_ error: Error) {
        let result = self.error(for: error)
        let failing = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL
        showError(result, failedURL: isUpgradeFailure(error) ? nil : failing)
    }

    /// How long the https version of an http link gets to start loading. Sites
    /// with no https often leave the connection hanging rather than refusing
    /// it, which would otherwise take a minute or more to time out.
    private static let upgradeTimeout: TimeInterval = 8
    private var upgradeWatchdog: DispatchWorkItem?

    /// Loads a link. http links are upgraded to https (see LinkSupport); there
    /// is no fallback to http, so if the https version doesn't start loading in
    /// time, the "No Secure Version Found" screen is shown.
    func load(original url: URL) {
        requestedURL = url
        upgradeWatchdog?.cancel()
        let target = LinkSupport.httpsUpgrade(of: url) ?? url
        upgradedFrom = target == url ? nil : url

        var request = URLRequest(url: target)
        guard upgradedFrom != nil else {
            webView?.load(request)
            return
        }

        request.timeoutInterval = Self.upgradeTimeout
        webView?.load(request)

        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, let original = self.upgradedFrom else { return }
            self.webView?.stopLoading()   // reports "cancelled", which is ignored
            self.isLoading = false
            self.showError(.upgradeFailed(original: original), failedURL: nil)
        }
        upgradeWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.upgradeTimeout, execute: watchdog)
    }

    /// The page started arriving (or failed on its own), so stop waiting.
    func stopUpgradeWatchdog() {
        upgradeWatchdog?.cancel()
        upgradeWatchdog = nil
    }

    /// Set when the link arrived as http and Quick Preview tried https instead.
    var upgradedFrom: URL?

    /// The error to show for a failed load. If it was the https upgrade of the
    /// original address that failed, say so, instead of a generic network error.
    func error(for error: Error) -> PreviewLoadError {
        if isUpgradeFailure(error), let original = upgradedFrom {
            return .upgradeFailed(original: original)
        }
        return .transport(error)
    }

    private func isUpgradeFailure(_ error: Error) -> Bool {
        guard let original = upgradedFrom,
              let failing = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL else { return false }
        return failing.scheme?.lowercased() == "https"
            && failing.host?.lowercased() == original.host?.lowercased()
    }
}

/// Describes why a page failed to load, in language a non-technical person
/// can act on — not a raw NSError dump.
struct PreviewLoadError: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let systemImage: String
    /// False when retrying can't possibly help (e.g. a blocked insecure site).
    var canRetry = true

    /// The link was http, and its https version couldn't be loaded.
    static func upgradeFailed(original: URL) -> PreviewLoadError {
        PreviewLoadError(
            title: "No Secure Version Found",
            message: "This link uses http, which isn't encrypted. BrowserLink tried the secure (https) version of \(original.host ?? "the site"), but it couldn't be loaded. Quick Preview never uses unencrypted connections, so you can open it in a browser instead.",
            systemImage: "lock.slash.fill"
        )
    }

    static func transport(_ error: Error) -> PreviewLoadError {
        let nsError = error as NSError

        // Common, human-meaningful transport failures.
        switch nsError.code {
        case NSURLErrorNotConnectedToInternet:
            return PreviewLoadError(
                title: "No Internet Connection",
                message: "Your Mac doesn't appear to be connected to the internet right now.",
                systemImage: "wifi.slash"
            )
        case NSURLErrorTimedOut:
            return PreviewLoadError(
                title: "Connection Timed Out",
                message: "The site took too long to respond. It may be down, or your connection may be slow right now.",
                systemImage: "clock.badge.exclamationmark"
            )
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return PreviewLoadError(
                title: "Site Can't Be Found",
                message: "This domain doesn't seem to exist, or there was a problem resolving it. (DNS error)",
                systemImage: "questionmark.circle"
            )
        case NSURLErrorAppTransportSecurityRequiresSecureConnection:
            return PreviewLoadError(
                title: "Insecure Site Blocked",
                message: "This link uses plain http://, which Quick Preview won't load because anything sent or received could be read by others on the network. You can open it in a regular browser instead.",
                systemImage: "lock.open.fill",
                canRetry: false
            )
        case NSURLErrorUserCancelledAuthentication:
            return PreviewLoadError(
                title: "Sign-in Cancelled",
                message: "This site needs a username and password to show the page. Try again to sign in, or open it in a regular browser.",
                systemImage: "lock.fill"
            )
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted:
            return PreviewLoadError(
                title: "Secure Connection Failed",
                message: "This site's security certificate couldn't be verified. Proceed with caution if you choose to open it in a real browser instead.",
                systemImage: "lock.trianglebadge.exclamationmark"
            )
        default:
            return PreviewLoadError(
                title: "Couldn't Load Page",
                message: nsError.localizedDescription,
                systemImage: "exclamationmark.triangle"
            )
        }
    }

    static func httpStatus(_ code: Int, url: URL?) -> PreviewLoadError {
        let host = url?.host ?? "This site"
        switch code {
        case 404:
            return PreviewLoadError(
                title: "Page Not Found (404)",
                message: "\(host) says this page doesn't exist. It may have been moved or removed.",
                systemImage: "questionmark.folder"
            )
        case 403:
            return PreviewLoadError(
                title: "Access Denied (403)",
                message: "\(host) is refusing to show this page — you lack permission.",
                systemImage: "lock.fill"
            )
        case 401:
            return PreviewLoadError(
                title: "Authentication needed (401)",
                message: "\(host) requires authentication from your end. You might need to sign in",
                systemImage: "lock.fill"
            )
        case 500, 502, 503, 504:
            return PreviewLoadError(
                title: "Server Error (\(code))",
                message: "\(host) is having server problems right now. This usually isn't something on your end — try again in a bit.",
                systemImage: "server.rack"
            )
        default:
            return PreviewLoadError(
                title: "Error \(code)",
                message: "\(host) returned an error loading this page.",
                systemImage: "exclamationmark.triangle"
            )
        }
    }
}

/// Represents a download the user hasn't yet confirmed or rejected.
struct PendingDownload: Identifiable {
    let id = UUID()
    let suggestedFilename: String
    let sourceURL: URL?
    let decisionHandler: (Bool) -> Void
}

// MARK: - WKWebView Bridge

struct WebView: NSViewRepresentable {
    let url: URL
    @ObservedObject var viewModel: PreviewViewModel

    func makeNSView(context: Context) -> WKWebView {
        // The critical line: .nonPersistent() means this session's cookies,
        // cache, and local storage live only in RAM. Closing the window and
        // deallocating this WKWebView erases it completely — nothing is
        // written to disk, ever, for this preview.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // The default WKWebView user agent lacks the Safari token, so some
        // sites serve a degraded page or an "unsupported browser" wall.
        config.applicationNameForUserAgent = "Version/17.0 Safari/605.1.15"

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        viewModel.attach(webView)

        viewModel.load(original: url)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKDownloadDelegate, WKUIDelegate {
        let viewModel: PreviewViewModel
        /// Where each in-flight download is being saved, so "reveal in Finder"
        /// points at the real (possibly renamed) file.
        private var downloadDestinations: [ObjectIdentifier: URL] = [:]

        /// Error statuses whose page body is still worth showing: login
        /// prompts, rate-limit pages and Cloudflare-style challenge pages
        /// (which arrive as 403/503) all need to render to be usable.
        private static let statusesThatStillRender: Set<Int> = [401, 403, 429, 503]

        init(viewModel: PreviewViewModel) {
            self.viewModel = viewModel
        }
        
        // MARK: Page dialogs and file pickers
        //
        // WKWebView ignores JavaScript alert()/confirm()/prompt() and
        // <input type="file"> unless we implement these. Dialogs are titled
        // with the page's host so a page can't pass one off as a system message,
        // and each has a "don't allow more dialogs" box so a page can't trap you
        // in a loop.

        /// Set when the user ticks "don't allow more dialogs"; cleared on the next page load.
        private var dialogsSuppressed = false

        private func makeAlert(message: String, frame: WKFrameInfo, buttons: [String]) -> NSAlert {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "\(frame.request.url?.host ?? "This page") says:"
            alert.informativeText = message
            for title in buttons { alert.addButton(withTitle: title) }
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don't allow this page to show more dialogs"
            return alert
        }

        /// Shows the alert as a sheet on the preview window (or modally if the
        /// window is gone) and always calls `completion` exactly once.
        private func show(_ alert: NSAlert, in webView: WKWebView, completion: @escaping (NSApplication.ModalResponse) -> Void) {
            if let window = webView.window {
                alert.beginSheetModal(for: window) { [weak self] response in
                    if alert.suppressionButton?.state == .on { self?.dialogsSuppressed = true }
                    completion(response)
                }
            } else {
                let response = alert.runModal()
                if alert.suppressionButton?.state == .on { dialogsSuppressed = true }
                completion(response)
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            guard !dialogsSuppressed else { completionHandler(); return }
            show(makeAlert(message: message, frame: frame, buttons: ["OK"]), in: webView) { _ in
                completionHandler()
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            guard !dialogsSuppressed else { completionHandler(false); return }
            show(makeAlert(message: message, frame: frame, buttons: ["OK", "Cancel"]), in: webView) { response in
                completionHandler(response == .alertFirstButtonReturn)
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            guard !dialogsSuppressed else { completionHandler(nil); return }
            let alert = makeAlert(message: prompt, frame: frame, buttons: ["OK", "Cancel"])
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.stringValue = defaultText ?? ""
            alert.accessoryView = field
            show(alert, in: webView) { response in
                completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
            }
        }

        /// File upload buttons. Needs the "User Selected File: Read Only"
        /// sandbox entitlement (com.apple.security.files.user-selected.read-only).
        func webView(
            _ webView: WKWebView,
            runOpenPanelWith parameters: WKOpenPanelParameters,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping ([URL]?) -> Void
        ) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.canChooseFiles = true
            panel.message = "\(frame.request.url?.host ?? "This page") is asking for a file. Only choose files you want to share with it."

            let finish: (NSApplication.ModalResponse) -> Void = { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
            if let window = webView.window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(panel.runModal())
            }
        }

        // MARK: HTTP sign-in

        /// Basic and digest authentication (routers, intranets, staging
        /// sites). Everything else (certificates, proxies, …) keeps the
        /// system's default handling.
        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let space = challenge.protectionSpace
            let method = space.authenticationMethod
            let isPasswordLogin = method == NSURLAuthenticationMethodHTTPBasic
                || method == NSURLAuthenticationMethodHTTPDigest
            guard isPasswordLogin, !space.isProxy() else {
                completionHandler(.performDefaultHandling, nil)
                return
            }

            let host = space.host
            var details = "\(host) is asking for a username and password"
            if let realm = space.realm, !realm.isEmpty {
                details += " (\"\(realm.prefix(60))\")"
            }
            details += "."
            if challenge.previousFailureCount > 0 {
                details += " The last attempt was not accepted."
            }
            details += "\n\nBrowserLink does not keep these credentials, but what you type is sent to the website. Only enter them if you trust it."

            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Sign in to \(host)"
            alert.informativeText = details

            let userField = NSTextField(frame: NSRect(x: 0, y: 30, width: 280, height: 24))
            userField.placeholderString = "Username"
            let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            passwordField.placeholderString = "Password"
            userField.nextKeyView = passwordField
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 54))
            container.addSubview(userField)
            container.addSubview(passwordField)
            alert.accessoryView = container
            alert.window.initialFirstResponder = userField
            alert.addButton(withTitle: "Sign In")
            alert.addButton(withTitle: "Cancel")

            show(alert, in: webView) { response in
                if response == .alertFirstButtonReturn {
                    // .none: used for this page load only, never stored.
                    let credential = URLCredential(
                        user: userField.stringValue,
                        password: passwordField.stringValue,
                        persistence: .none
                    )
                    completionHandler(.useCredential, credential)
                } else {
                    completionHandler(.cancelAuthenticationChallenge, nil)
                }
            }
        }

        /// Called when a page tries to open a link in a new tab/window
        /// (target="_blank" or window.open). Preview has no tabs, so we
        /// load it in the same window instead.
        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
        
        /// Errors that are expected when a page turns into a download.
        /// They aren't real failures, so we don't show an error screen.
        private func isIgnorableError(_ error: Error) -> Bool {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled { return true }
            // 102 = "Frame load interrupted", sent when a load becomes a download
            if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return true }
            return false
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            viewModel.isLoading = true
            viewModel.loadError = nil
            dialogsSuppressed = false   // a new page gets a fresh start
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            viewModel.stopUpgradeWatchdog()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            viewModel.isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            viewModel.isLoading = false
            if !isIgnorableError(error) {
                viewModel.stopUpgradeWatchdog()
                viewModel.showTransportError(error)
            }
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            // This is the one that was silently swallowing failures before —
            // didFailProvisionalNavigation fires for failures that happen
            // BEFORE any content starts loading (no internet, DNS failure,
            // connection refused), which is the most common real-world case.
            // The old code had no handler for this at all.
            //
            // NSURLErrorCancelled is filtered out because WebKit legitimately
            // cancels its own provisional navigation when a response turns
            // into a download (see decidePolicyFor below) — that's expected
            // behavior, not a real failure, and shouldn't show an error screen.
            viewModel.isLoading = false
            if !isIgnorableError(error) {
                viewModel.stopUpgradeWatchdog()
                viewModel.showTransportError(error)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            // Check for HTTP-level error status codes. These are NOT
            // transport failures from WebKit's point of view — the server
            // DID respond, just with an error — so didFail never fires for
            // these. Previously this meant a 404 or 503 just rendered
            // whatever (often blank) HTML the server sent, with zero
            // explanation to the user.
            // Only the page itself decides whether we show an error screen.
            // This is also called for iframes/ads, and a 404 on one of those
            // must not blank the whole window.
            guard navigationResponse.isForMainFrame else {
                decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
                return
            }

            if let httpResponse = navigationResponse.response as? HTTPURLResponse,
               httpResponse.statusCode >= 400,
               !Self.statusesThatStillRender.contains(httpResponse.statusCode) {
                DispatchQueue.main.async {
                    self.viewModel.isLoading = false
                    self.viewModel.showError(
                        .httpStatus(httpResponse.statusCode, url: httpResponse.url),
                        failedURL: httpResponse.url
                    )
                }
                decisionHandler(.cancel)
                return
            }

            if navigationResponse.canShowMIMEType {
                decisionHandler(.allow)
            } else {
                // WebKit can't render this inline, meaning it's very likely
                // a file WebKit would otherwise silently start downloading.
                decisionHandler(.download)
            }
        }

        func webView(
            _ webView: WKWebView,
            navigationResponse: WKNavigationResponse,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }
        
        /// Applies the JavaScript on/off choice to each navigation.
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            preferences: WKWebpagePreferences,
            decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
        ) {
            preferences.allowsContentJavaScript = viewModel.javaScriptEnabled

            decisionHandler(.allow, preferences)
        }

        /// Downloads that start from a link/navigation (e.g. <a download>)
        /// rather than from a response.
        func webView(
            _ webView: WKWebView,
            navigationAction: WKNavigationAction,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let destination = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
            guard AppSettings.shared.revealDownloadsInFinder else { return }
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
            // Declining the confirmation alert cancels the download; that's
            // the user's choice, not a failure.
            if (error as NSError).code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.viewModel.downloadError = error.localizedDescription
            }
        }

        /// WKDownload fails outright if a file already exists at the
        /// destination, so pick "name (1).ext", "name (2).ext", … instead.
        private static func uniqueDestination(for suggestedFilename: String, in directory: URL) -> URL {
            let fileManager = FileManager.default
            let cleanName = (suggestedFilename as NSString).lastPathComponent
            let name = cleanName.isEmpty ? "download" : cleanName

            var candidate = directory.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: candidate.path) else { return candidate }

            let stem = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            var counter = 1
            repeat {
                let numbered = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
                candidate = directory.appendingPathComponent(numbered)
                counter += 1
            } while fileManager.fileExists(atPath: candidate.path)
            return candidate
        }

        func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String,
            completionHandler: @escaping (URL?) -> Void
        ) {
            DispatchQueue.main.async {
                self.viewModel.pendingDownload = PendingDownload(
                    suggestedFilename: suggestedFilename,
                    sourceURL: response.url,
                    decisionHandler: { confirmed in
                        guard confirmed,
                              let downloadsDir = FileManager.default.urls(
                                for: .downloadsDirectory,
                                in: .userDomainMask
                              ).first else {
                            completionHandler(nil) // cancels the download entirely
                            return
                        }
                        // User confirmed — save to their actual Downloads folder,
                        // exactly like a normal browser would, never overwriting.
                        let destination = Self.uniqueDestination(for: suggestedFilename, in: downloadsDir)
                        self.downloadDestinations[ObjectIdentifier(download)] = destination
                        completionHandler(destination)
                    }
                )
            }
        }
    }
}
