import SwiftUI
import AppKit

// MARK: - Design tokens
//
// One place for the spacing, corner radii and type sizes the whole app uses,
// plus the small building blocks (icon tile, card, rows) that used to be
// copied between the Home, Onboarding, Preferences and wizard files.
// Everything stays native: system materials, the system accent (or the
// user's interface colour) and the usual SF type.

enum Design {
    enum Radius {
        static let panel: CGFloat = 22
        static let card: CGFloat = 16
        static let row: CGFloat = 12
        static let small: CGFloat = 8
    }

    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }
}

extension Font {
    static let blLargeTitle = Font.system(size: 28, weight: .bold)
    static let blTitle = Font.system(size: 20, weight: .semibold)
    static let blHeadline = Font.system(size: 13.5, weight: .semibold)
    static let blBody = Font.system(size: 13)
    static let blCaption = Font.system(size: 11.5)
    static let blFootnote = Font.system(size: 10.5)
}

// MARK: - Surfaces

extension View {
    /// The standard rounded, softly filled surface with a hairline border.
    func cardSurface(
        radius: CGFloat = Design.Radius.card,
        fill: Color = Color.primary.opacity(0.05),
        stroke: Color = Color.primary.opacity(0.06)
    ) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(stroke))
    }

    /// Dims and disables a row when its master switch is off.
    func dimmed(unless enabled: Bool) -> some View {
        self.opacity(enabled ? 1 : 0.4)
            .disabled(!enabled)
    }
}

// MARK: - Icon tile

/// A white SF Symbol on a coloured rounded square, like System Settings.
struct IconTile: View {
    let symbol: String
    var tint: Color = .gray
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(tint.gradient))
            .accessibilityHidden(true)
    }
}

// MARK: - Cards

/// A titled rounded card with a small coloured icon.
struct SurfaceCard<Content: View>: View {
    var title: String? = nil
    var symbol: String? = nil
    var tint: Color = .blue
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.md) {
            if let title {
                HStack(spacing: 10) {
                    if let symbol {
                        IconTile(symbol: symbol, tint: tint, size: 22)
                    }
                    Text(title).font(.blHeadline)
                }
            }
            content
        }
        .padding(Design.Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

/// A grouped container with a small-caps header, for lists of rows.
struct GroupedCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: Design.Radius.row, style: .continuous)
                    .fill(.background.secondary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Design.Radius.row, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
    }
}

/// A small rounded status label such as "Done" or "Not set up".
struct StatusPill: View {
    let text: String
    var tint: Color = .secondary
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            }
            Text(text).font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
    }
}

// MARK: - Wizard building blocks

/// A switch on its own small card, with an optional icon and explanation.
struct ToggleCard: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    var tint: Color = .gray
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .top, spacing: 12) {
                if let symbol {
                    IconTile(symbol: symbol, tint: tint, size: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.blCaption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .toggleStyle(.switch)
        .padding(11)
        .cardSurface(radius: 11, fill: Color.primary.opacity(0.04), stroke: .clear)
    }
}

/// A radio-style choice card.
struct ChoiceRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: symbol, tint: tint, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(subtitle)
                        .font(.blCaption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The big title and grey explanation at the top of a wizard question.
struct WizardHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 18, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "What would happen" heading above a live preview.
struct WizardPreviewHeader: View {
    var title = "What would happen"

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Text("Live preview")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
