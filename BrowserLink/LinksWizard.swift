import SwiftUI

/// Link cleanup, remembered sites and the recent-links list, with
/// before/after examples that use the real `LinkCleaner`.
struct LinksWizard: View {
    @ObservedObject var settings: AppSettings
    let onFinish: () -> Void

    @State private var step = 0
    @State private var stripTracking: Bool
    @State private var unwrapRedirects: Bool
    @State private var rememberSites: Bool
    @State private var keepRecent: Bool

    init(settings: AppSettings, onFinish: @escaping () -> Void) {
        self.settings = settings
        self.onFinish = onFinish
        _stripTracking = State(initialValue: settings.stripTrackingParameters)
        _unwrapRedirects = State(initialValue: settings.unwrapRedirectLinks)
        _rememberSites = State(initialValue: settings.rememberPerSiteChoices)
        _keepRecent = State(initialValue: settings.keepRecentLinks)
    }

    private static let samples = [
        "https://example.com/article?id=42&utm_source=newsletter&utm_medium=email&fbclid=IwAR0x",
        "https://www.google.com/url?q=https%3A%2F%2Fexample.com%2Fpost%3Futm_campaign%3Dspring&sa=D",
    ]

    private static let recentSamples = [
        "https://github.com/jacksonvil-s/browserlink",
        "https://example.com/article",
        "https://news.example.org/world",
    ]

    var body: some View {
        WizardShell(
            title: "Links and sites setup",
            symbol: "link",
            subtitle: "Question \(step + 1) of 3",
            lastStep: 2,
            step: $step,
            onCancel: onFinish,
            onSave: save
        ) {
            WizardSplit {
                VStack(alignment: .leading, spacing: 12) {
                    switch step {
                    case 0: cleanupQuestion
                    case 1: rememberQuestion
                    default: recentQuestion
                    }
                }
            } preview: {
                VStack(alignment: .leading, spacing: 12) {
                    WizardPreviewHeader()
                    switch step {
                    case 0: cleanupPreview
                    case 1: rememberPreview
                    default: recentPreview
                    }
                }
            }
        }
    }

    // MARK: Questions

    private var cleanupQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Tidy up links",
                subtitle: "Clean a link before it is checked and opened. The chooser always tells you when it changed something and lets you use the original."
            )
            ToggleCard(
                title: "Remove Tracking Parameters",
                subtitle: "Strips things like utm_source and fbclid.",
                symbol: "wand.and.stars", tint: .purple,
                isOn: $stripTracking
            )
            ToggleCard(
                title: "Skip Redirect Wrappers",
                subtitle: "Opens the real destination of links wrapped by Google, Facebook, Instagram, LinkedIn, YouTube, Slack and similar. Security scanners such as Outlook Safe Links are left alone.",
                symbol: "arrow.triangle.turn.up.right.diamond.fill", tint: .orange,
                isOn: $unwrapRedirects
            )
        }
    }

    private var rememberQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Remember my choice for a site",
                subtitle: "Tick “Remember my choice” in the chooser once, and that site skips the chooser next time. Links with safety warnings always show it."
            )
            ToggleCard(
                title: "Remember Per-Site Choices",
                subtitle: "Use “Change” on the notice, or forget the site in Settings, to choose again.",
                symbol: "pin.fill", tint: .blue,
                isOn: $rememberSites
            )
        }
    }

    private var recentQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Recent links",
                subtitle: "A short list for reopening a link you dismissed by accident."
            )
            ToggleCard(
                title: "Keep a Recent Links List",
                subtitle: "Shown on the Home window, the File menu and the Dock menu. Kept in memory only, never saved, and cleared when BrowserLink quits.",
                symbol: "clock.arrow.circlepath", tint: .teal,
                isOn: $keepRecent
            )
        }
    }

    // MARK: Previews

    private var cleanupPreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.samples, id: \.self) { sample in
                if let url = URL(string: sample) {
                    let cleaned = LinkCleaner.clean(url, stripTracking: stripTracking, unwrapRedirects: unwrapRedirects)
                    VStack(alignment: .leading, spacing: 6) {
                        labelled("Arrives as", sample, tint: .secondary)
                        labelled("Opens as", cleaned.url.absoluteString, tint: settings.tintColor)
                        Label(cleaned.note ?? "Unchanged.", systemImage: cleaned.note == nil ? "equal.circle" : "sparkles")
                            .font(.blFootnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                }
            }
        }
    }

    private func labelled(_ label: String, _ text: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var rememberPreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            if rememberSites {
                HStack(spacing: 10) {
                    Image(systemName: "globe").foregroundStyle(.indigo)
                    Text("Opened github.com in Firefox")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer(minLength: 8)
                    Text("Change")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(0.1)))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                Text("The second time you open a github.com link, it goes straight to your saved browser and a banner like this appears for a few seconds.")
                    .font(.blCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("The chooser appears for every link.", systemImage: "rectangle.grid.1x2.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("The “Remember my choice” box is not offered.")
                    .font(.blCaption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var recentPreview: some View {
        VStack(alignment: .leading, spacing: 4) {
            if keepRecent {
                ForEach(Self.recentSamples, id: \.self) { sample in
                    if let url = URL(string: sample) {
                        HStack(spacing: 10) {
                            Image(systemName: "globe").foregroundStyle(.secondary).frame(width: 18)
                            Text(RecentLinks.title(for: url)).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                    }
                }
                .padding(.vertical, 0)
            } else {
                Label("Nothing is kept.", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("The Recent Links menus are hidden.")
                    .font(.blCaption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(keepRecent ? 6 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(keepRecent ? AnyShapeStyle(.background) : AnyShapeStyle(Color.clear))
        )
    }

    // MARK: Save

    private func save() {
        settings.stripTrackingParameters = stripTracking
        settings.unwrapRedirectLinks = unwrapRedirects
        settings.rememberPerSiteChoices = rememberSites
        settings.keepRecentLinks = keepRecent
        settings.markWizardCompleted(.links)
        onFinish()
    }
}
