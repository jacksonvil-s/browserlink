import SwiftUI
import Sparkle

/// Quick Preview defaults (JavaScript, downloads) and how updates arrive.
/// This is also where onboarding asks the "check for updates automatically"
/// question, so Sparkle never needs to ask on its own.
struct PreviewUpdatesWizard: View {
    @ObservedObject var settings: AppSettings
    let updater: SPUUpdater?
    let onFinish: () -> Void

    @State private var step = 0
    @State private var javaScript: Bool
    @State private var revealDownloads: Bool
    @State private var autoCheck: Bool
    @State private var autoDownload: Bool
    @State private var channel: UpdateChannel

    init(settings: AppSettings, updater: SPUUpdater?, onFinish: @escaping () -> Void) {
        self.settings = settings
        self.updater = updater
        self.onFinish = onFinish
        _javaScript = State(initialValue: settings.previewJavaScriptEnabled)
        _revealDownloads = State(initialValue: settings.revealDownloadsInFinder)
        _channel = State(initialValue: settings.updateChannel)

        // Until a choice has been made, Sparkle reports "off", but the app's
        // default is on. Only believe the updater once the user has chosen.
        let hasChoice = UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") != nil
        _autoCheck = State(initialValue: hasChoice ? (updater?.automaticallyChecksForUpdates ?? true) : true)
        _autoDownload = State(initialValue: hasChoice ? (updater?.automaticallyDownloadsUpdates ?? false) : false)
    }

    var body: some View {
        WizardShell(
            title: "Quick Preview and updates",
            symbol: "eye.fill",
            subtitle: "Question \(step + 1) of 2",
            lastStep: 1,
            step: $step,
            onCancel: onFinish,
            onSave: save
        ) {
            WizardSplit {
                VStack(alignment: .leading, spacing: 12) {
                    if step == 0 { previewQuestion } else { updatesQuestion }
                }
            } preview: {
                VStack(alignment: .leading, spacing: 12) {
                    WizardPreviewHeader()
                    if step == 0 { previewMock } else { updatesMock }
                }
            }
        }
    }

    // MARK: Questions

    private var previewQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Quick Preview",
                subtitle: "A sealed window. Cookies, cache and history disappear when it closes."
            )
            ToggleCard(
                title: "Allow JavaScript",
                subtitle: "Turning this off is safer, but some pages won't work. You can still switch it per preview.",
                symbol: "curlybraces", tint: .yellow,
                isOn: $javaScript
            )
            ToggleCard(
                title: "Reveal Downloads in Finder",
                subtitle: "After a file you chose to download finishes saving.",
                symbol: "folder.fill", tint: .blue,
                isOn: $revealDownloads
            )
        }
    }

    private var updatesQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Updates",
                subtitle: "BrowserLink uses Sparkle. Updates are signed and checked before they are installed."
            )
            ToggleCard(
                title: "Check for Updates Automatically",
                subtitle: "Checks in the background and lets you know when one is ready.",
                symbol: "arrow.triangle.2.circlepath", tint: .orange,
                isOn: $autoCheck
            )
            ToggleCard(
                title: "Download Automatically",
                subtitle: "Installs when you quit BrowserLink.",
                symbol: "arrow.down.circle.fill", tint: .green,
                isOn: $autoDownload
            )
            .dimmed(unless: autoCheck)

            Text("Update channel")
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 4)
            ForEach(UpdateChannel.allCases) { option in
                ChoiceRow(
                    title: option.label,
                    subtitle: option.explanation,
                    symbol: option.icon,
                    tint: option == .stable ? .green : (option == .releaseCandidate ? .blue : .purple),
                    selected: channel == option
                ) { channel = option }
            }
        }
    }

    // MARK: Live previews

    private var previewMock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "eye.fill").font(.system(size: 11, weight: .semibold))
                    Text("Quick Preview").font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.blue)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule().fill(Color.blue.opacity(0.16)))

                Text("example.com")
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))

                if !javaScript {
                    StatusPill(text: "JS off", tint: .orange)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.background))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))

            Label(javaScript ? "Pages run their scripts, so sites work normally."
                             : "Scripts are off. Most tricks are blocked, but some pages won't work.",
                  systemImage: javaScript ? "curlybraces" : "curlybraces.square")
                .font(.blCaption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Label(revealDownloads ? "Finished downloads are shown in Finder."
                                  : "Finished downloads are saved quietly to Downloads.",
                  systemImage: "arrow.down.circle")
                .font(.blCaption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var updatesMock: some View {
        VStack(alignment: .leading, spacing: 12) {
            if autoCheck {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "bell.badge.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("A BrowserLink update is available").font(.system(size: 12.5, weight: .semibold))
                        Text(autoDownload
                             ? "The new version is downloaded. It installs when you quit BrowserLink."
                             : "The new version is ready. Click to review and install.")
                            .font(.blCaption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            } else {
                Label("No background checks.", systemImage: "hand.raised.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Use BrowserLink → Check for Updates… whenever you like.")
                    .font(.blCaption)
                    .foregroundStyle(.secondary)
            }

            Label("Channel: \(channel.label)", systemImage: channel.icon)
                .font(.blCaption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Save

    private func save() {
        settings.previewJavaScriptEnabled = javaScript
        settings.revealDownloadsInFinder = revealDownloads
        settings.updateChannel = channel

        // Automatic downloads only make sense with automatic checks.
        let download = autoCheck && autoDownload
        updater?.automaticallyChecksForUpdates = autoCheck
        updater?.automaticallyDownloadsUpdates = download

        settings.markWizardCompleted(.previewUpdates)
        onFinish()
    }
}
