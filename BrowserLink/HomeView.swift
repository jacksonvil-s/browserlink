import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - Shared app state

/// Things the Home window (and the Dock badge) need to show that live in the
/// app delegate: the update reminder and the default-browser status.
final class AppState: ObservableObject {
    static let shared = AppState()

    /// An update was found and hasn't been installed or skipped yet.
    @Published var updateAvailable = false
    /// The update is already downloaded and installs when BrowserLink restarts.
    @Published var updateReadyToInstall = false
    @Published var isDefaultBrowser = DefaultBrowserHelper.isDefault

    func refreshDefaultBrowser() {
        let current = DefaultBrowserHelper.isDefault
        if current != isDefaultBrowser { isDefaultBrowser = current }
    }

    private init() {}
}

extension Notification.Name {
    /// Asks the Home window to put the cursor in its "Open a link" field.
    static let focusHomeLinkField = Notification.Name("BrowserLink.focusHomeLinkField")
}

// MARK: - Home window

/// Where a link typed or dropped on Home should go.
enum HomeLinkDestination {
    case automatic     // same rules as a link arriving from another app
    case quickPreview  // look at it first in a sealed window
}

/// The app's home page: just the basics. Type or drop a link, see whether
/// BrowserLink is your default browser, and reopen a recent link. Everything
/// else lives in the menu bar and Settings.
struct HomeView: View {
    let onOpenLink: (URL, HomeLinkDestination) -> Void
    let onSetDefault: () -> Void
    let onCheckForUpdates: () -> Void
    let onOpenPreferences: () -> Void

    @ObservedObject private var appState = AppState.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var recentLinks = RecentLinks.shared

    @State private var linkText = ""
    @State private var linkProblem: String?
    @State private var isDropTargeted = false
    @FocusState private var linkFieldFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header

                // Only shown when there is something to do.
                if appState.updateAvailable {
                    updateCard
                }
                if !appState.isDefaultBrowser {
                    defaultBrowserCard
                }

                openLinkCard

                if settings.keepRecentLinks, !recentLinks.urls.isEmpty {
                    recentLinksCard
                }

                Button(action: onOpenPreferences) {
                    Label("Settings…", systemImage: "gearshape")
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .glassButton()
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Design.Radius.panel, style: .continuous)
                    .strokeBorder(settings.tintColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .background(settings.tintColor.opacity(0.06))
                    .overlay {
                        Label("Drop a link to open it", systemImage: "arrow.down.doc.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(settings.tintColor)
                    }
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted, perform: handleDrop)
        .onReceive(NotificationCenter.default.publisher(for: .focusHomeLinkField)) { _ in
            linkFieldFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: DefaultBrowserHelper.didChangeNotification)) { _ in
            appState.refreshDefaultBrowser()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appState.refreshDefaultBrowser()   // the user may have changed it in System Settings
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("BrowserLink")
                    .font(.blLargeTitle)
                Text("Choose where each link opens.")
                    .font(.blCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.bottom, 2)
    }

    // MARK: Cards

    private var updateCard: some View {
        SurfaceCard(title: appState.updateReadyToInstall ? "Update Ready" : "Update Available", symbol: "arrow.down.circle.fill", tint: .green) {
            HStack(alignment: .center, spacing: 12) {
                Text(appState.updateReadyToInstall
                     ? "A new version has been downloaded. Restart BrowserLink to install it."
                     : "A newer version of BrowserLink is available.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(appState.updateReadyToInstall ? "Restart to Install…" : "Install…", action: onCheckForUpdates)
                    .glassButton(prominent: true)
            }
        }
    }

    private var defaultBrowserCard: some View {
        SurfaceCard(title: "Not your default browser", symbol: "exclamationmark.triangle.fill", tint: .orange) {
            HStack(alignment: .center, spacing: 12) {
                Text("Links from other apps won't reach BrowserLink until you make it your default.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Set as Default…", action: onSetDefault)
                    .glassButton(prominent: true)
            }
        }
    }

    private var openLinkCard: some View {
        SurfaceCard(title: "Open a Link", symbol: "link", tint: .blue) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Type or paste a web address", text: $linkText)
                    .textFieldStyle(.roundedBorder)
                    .focused($linkFieldFocused)
                    .onSubmit { openTypedLink(as: .automatic) }
                    .onChange(of: linkText) { linkProblem = nil }

                HStack(spacing: 8) {
                    Button { openTypedLink(as: .automatic) } label: {
                        Label("Open", systemImage: "arrow.right.circle.fill")
                    }
                    .glassButton(prominent: true)
                    .help("Opens the link using your link settings")

                    Button { openTypedLink(as: .quickPreview) } label: {
                        Label("Preview", systemImage: "eye.fill")
                    }
                    .glassButton()
                    .help("Look at it in a sealed Quick Preview window first")

                    Spacer()

                    if let linkProblem {
                        Text(linkProblem)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                }
                .disabled(linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var recentLinksCard: some View {
        SurfaceCard(title: "Recent Links", symbol: "clock.arrow.circlepath", tint: .teal) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(recentLinks.urls, id: \.self) { url in
                    RecentLinkRow(url: url) {
                        NotificationCenter.default.post(name: .openRecentLinkRequested, object: url)
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func openTypedLink(as destination: HomeLinkDestination) {
        guard let url = LinkSupport.webAddress(from: linkText) else {
            linkProblem = "That isn't a web address."
            return
        }
        linkText = ""
        linkProblem = nil
        onOpenLink(url, destination)
    }

    /// Accepts a link dragged from a browser, a document or text.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }

        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { open(dropped: url) }
            }
            return true
        }
        if provider.canLoadObject(ofClass: String.self) {
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                guard let text, let url = LinkSupport.webAddress(from: text) else { return }
                DispatchQueue.main.async { open(dropped: url) }
            }
            return true
        }
        return false
    }

    private func open(dropped url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            linkProblem = "Only web links can be opened."
            return
        }
        onOpenLink(url, .automatic)
    }
}

// MARK: - Pieces

private struct RecentLinkRow: View {
    let url: URL
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(RecentLinks.title(for: url))
                    .font(.system(size: 13))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .opacity(isHovering ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Show the chooser for this link")
    }
}
