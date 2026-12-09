import SwiftUI
import Sparkle

/// Every guided setup the app offers. Onboarding lists them all, and
/// Settings → General can reopen any single one.
enum WizardKind: String, CaseIterable, Identifiable {
    case safety
    case chooser
    case links
    case previewUpdates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .safety: return "Link safety"
        case .chooser: return "Chooser look"
        case .links: return "Links and sites"
        case .previewUpdates: return "Quick Preview and updates"
        }
    }

    var summary: String {
        switch self {
        case .safety: return "Which warnings to show, with sample links."
        case .chooser: return "Layout, size, screen, sound and site icons."
        case .links: return "Tracking removal, redirects, remembered sites and recent links."
        case .previewUpdates: return "JavaScript and downloads in previews, and automatic updates."
        }
    }

    var symbol: String {
        switch self {
        case .safety: return "checkmark.shield.fill"
        case .chooser: return "rectangle.grid.1x2.fill"
        case .links: return "link"
        case .previewUpdates: return "eye.fill"
        }
    }

    var tint: Color {
        switch self {
        case .safety: return .green
        case .chooser: return .cyan
        case .links: return .teal
        case .previewUpdates: return .purple
        }
    }
}

/// Shows the wizard for a kind. Used as the content of a sheet.
struct WizardSheet: View {
    let kind: WizardKind
    @ObservedObject var settings: AppSettings
    /// Needed only by the updates wizard; without it that wizard still opens
    /// but its update choices are not saved to Sparkle.
    let updater: SPUUpdater?
    let onFinish: () -> Void

    var body: some View {
        switch kind {
        case .safety:
            SafetyWizard(settings: settings, onFinish: onFinish)
        case .chooser:
            ChooserWizard(settings: settings, onFinish: onFinish)
        case .links:
            LinksWizard(settings: settings, onFinish: onFinish)
        case .previewUpdates:
            PreviewUpdatesWizard(settings: settings, updater: updater, onFinish: onFinish)
        }
    }
}

/// One row in the list of wizards, with a "Done" or "Not set up" label.
struct WizardCard: View {
    let kind: WizardKind
    let isDone: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(symbol: kind.symbol, tint: kind.tint, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.blHeadline)
                    Text(kind.summary)
                        .font(.blCaption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                StatusPill(
                    text: isDone ? "Done" : "Not set up",
                    tint: isDone ? .green : .secondary,
                    symbol: isDone ? "checkmark" : nil
                )
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(
                radius: Design.Radius.row,
                fill: Color.primary.opacity(isHovering ? 0.08 : 0.05)
            )
            .contentShape(RoundedRectangle(cornerRadius: Design.Radius.row, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityValue(isDone ? "Done" : "Not set up")
    }
}
