import SwiftUI

/// Chooses which link warnings are on, with sample links that are checked
/// by the real `URLSafetyChecker` using the answers given so far.
struct SafetyWizard: View {
    @ObservedObject var settings: AppSettings
    let onFinish: () -> Void

    @State private var step = 0
    @State private var safety: SafetySettings
    @State private var delayConfirm: Bool

    init(settings: AppSettings, onFinish: @escaping () -> Void) {
        self.settings = settings
        self.onFinish = onFinish
        _safety = State(initialValue: settings.safetySettings)
        _delayConfirm = State(initialValue: settings.delaySevereConfirm)
    }

    private struct Sample: Identifiable {
        let address: String
        var id: String { address }
    }

    private static let samples: [Sample] = [
        Sample(address: "https://paypal-login.example.xyz/verify"),
        Sample(address: "https://paypal.com@evil-site.xyz/login"),
        Sample(address: "javascript:alert(1)"),
        Sample(address: "http://203.0.113.7/account"),
        Sample(address: "https://xn--pple-43d.com/id"),
        Sample(address: "http://example.com/Setup.dmg"),
        Sample(address: "https://a.b.c.d.example.com/page"),
        Sample(address: "https://bit.ly/3xYz"),
        Sample(address: "https://example.com/article"),
    ]

    var body: some View {
        WizardShell(
            title: "Link safety setup",
            symbol: "checkmark.shield.fill",
            subtitle: "Question \(step + 1) of 3",
            lastStep: 2,
            step: $step,
            onCancel: onFinish,
            onSave: save
        ) {
            WizardSplit {
                VStack(alignment: .leading, spacing: 12) {
                    switch step {
                    case 0: masterQuestion
                    case 1: seriousQuestion
                    default: smallerQuestion
                    }
                }
            } preview: {
                previewPane
            }
        }
    }

    // MARK: Questions

    private var masterQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Warn about suspicious links?",
                subtitle: "BrowserLink checks every link on your Mac, with no network calls. It catches common tricks, but it is not a replacement for staying alert."
            )
            ToggleCard(
                title: "Warn About Suspicious Links",
                subtitle: "Recommended. Turning this off hides every warning below.",
                symbol: "checkmark.shield.fill", tint: .green,
                isOn: $safety.warnAboutSuspiciousLinks
            )
            ToggleCard(
                title: "Pause Before Confirming",
                subtitle: "Waits 3 seconds before “I understand the risk” works on a serious warning, to give you time to reconsider.",
                symbol: "hourglass", tint: .orange,
                isOn: $delayConfirm
            )
            .dimmed(unless: safety.warnAboutSuspiciousLinks)
        }
    }

    private var seriousQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Serious checks",
                subtitle: "Almost certainly an attempt to trick or harm you. These lock the options until you confirm."
            )
            ToggleCard(
                title: "Dangerous Link Types",
                subtitle: "javascript:, data: and file: links, which can run code or read files on your Mac.",
                symbol: "exclamationmark.triangle.fill", tint: .red,
                isOn: $safety.flagDangerousSchemes
            )
            ToggleCard(
                title: "Fake Brand Look-alikes",
                subtitle: "Domains that imitate well-known brands, like paypal-login.com.",
                symbol: "theatermasks.fill", tint: .red,
                isOn: $safety.flagBrandLookalikes
            )
            ToggleCard(
                title: "Fake “@” Usernames",
                subtitle: "Links like paypal.com@evil-site.xyz, where the real destination hides after the @.",
                symbol: "at", tint: .red,
                isOn: $safety.flagAtSignTrick
            )
        }
        .dimmed(unless: safety.warnAboutSuspiciousLinks)
    }

    private var smallerQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Smaller warnings",
                subtitle: "Suspicious but sometimes innocent. The yellow ones ask you to confirm; the blue ones only show a notice."
            )
            ToggleCard(title: "Raw IP Address Links", symbol: "number", tint: .orange, isOn: $safety.flagRawIPLinks)
            ToggleCard(title: "Mixed-Script Domains", symbol: "character.book.closed.fill", tint: .orange, isOn: $safety.flagMixedScriptDomains)
            ToggleCard(title: "Punycode Domains", symbol: "textformat.abc", tint: .orange, isOn: $safety.flagPunycodeDomains)
            ToggleCard(title: "Program & Installer Downloads", symbol: "arrow.down.app.fill", tint: .orange, isOn: $safety.flagDownloadLinks)
            ToggleCard(title: "Unusually Deep Subdomains", symbol: "list.bullet.indent", tint: .blue, isOn: $safety.flagDeepSubdomains)
            ToggleCard(title: "Unencrypted (http) Links", symbol: "lock.open.fill", tint: .blue, isOn: $safety.flagInsecureHTTP)
            ToggleCard(title: "Shortened Links", symbol: "link.badge.plus", tint: .blue, isOn: $safety.flagURLShorteners)
        }
        .dimmed(unless: safety.warnAboutSuspiciousLinks)
    }

    // MARK: Live preview

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            WizardPreviewHeader(title: "What would be flagged")
            ForEach(Self.samples) { sample in
                sampleCard(sample)
            }
        }
    }

    private func sampleCard(_ sample: Sample) -> some View {
        let result: URLSafetyResult = URL(string: sample.address)
            .map { URLSafetyChecker.check($0, settings: safety) } ?? .safe
        let worst = result.reasons.map(\.level).min()

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: worst?.symbolName ?? "checkmark.shield.fill")
                    .foregroundStyle(worst?.color ?? Color.green)
                Text(sample.address)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(result.reasons.first?.message ?? "Nothing flagged. Opens like any other link.")
                .font(.blFootnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.background))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((worst?.color ?? Color.green).opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: Save

    private func save() {
        settings.warnAboutSuspiciousLinks = safety.warnAboutSuspiciousLinks
        settings.flagDangerousSchemes = safety.flagDangerousSchemes
        settings.flagRawIPLinks = safety.flagRawIPLinks
        settings.flagMixedScriptDomains = safety.flagMixedScriptDomains
        settings.flagPunycodeDomains = safety.flagPunycodeDomains
        settings.flagDeepSubdomains = safety.flagDeepSubdomains
        settings.flagInsecureHTTP = safety.flagInsecureHTTP
        settings.flagBrandLookalikes = safety.flagBrandLookalikes
        settings.flagAtSignTrick = safety.flagAtSignTrick
        settings.flagDownloadLinks = safety.flagDownloadLinks
        settings.flagURLShorteners = safety.flagURLShorteners
        settings.delaySevereConfirm = delayConfirm
        settings.markWizardCompleted(.safety)
        onFinish()
    }
}
