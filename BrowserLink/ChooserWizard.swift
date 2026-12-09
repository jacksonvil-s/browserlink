import SwiftUI

/// Chooses how the link chooser looks and where it appears, with a small
/// mock-up that follows the answers.
struct ChooserWizard: View {
    @ObservedObject var settings: AppSettings
    let onFinish: () -> Void

    @State private var step = 0
    @State private var layout: ChooserLayout
    @State private var size: ChooserSize
    @State private var screen: ChooserScreen
    @State private var playSound: Bool
    @State private var showFavicons: Bool

    init(settings: AppSettings, onFinish: @escaping () -> Void) {
        self.settings = settings
        self.onFinish = onFinish
        _layout = State(initialValue: settings.chooserLayout)
        _size = State(initialValue: settings.chooserSize)
        _screen = State(initialValue: settings.chooserScreen)
        _playSound = State(initialValue: settings.playSoundOnChooserAppear)
        _showFavicons = State(initialValue: settings.showFaviconsInChooser)
    }

    var body: some View {
        WizardShell(
            title: "Chooser look setup",
            symbol: "rectangle.grid.1x2.fill",
            subtitle: "Question \(step + 1) of 3",
            lastStep: 2,
            step: $step,
            onCancel: onFinish,
            onSave: save
        ) {
            WizardSplit {
                VStack(alignment: .leading, spacing: 12) {
                    switch step {
                    case 0: layoutQuestion
                    case 1: placeQuestion
                    default: iconsQuestion
                    }
                }
            } preview: {
                previewPane
            }
        }
    }

    // MARK: Questions

    private var layoutQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Layout and size",
                subtitle: "How your browsers are listed, and how big the window is. The size changes the window, not the text."
            )
            ForEach(ChooserLayout.allCases) { option in
                ChoiceRow(
                    title: option.label,
                    subtitle: option.explanation,
                    symbol: option.icon,
                    tint: .indigo,
                    selected: layout == option
                ) { layout = option }
            }
            Picker(selection: $size) {
                ForEach(ChooserSize.allCases) { option in
                    Label(option.label, systemImage: option.icon).tag(option)
                }
            } label: {
                Text("Window size").font(.system(size: 13, weight: .semibold))
            }
            .pickerStyle(.menu)
            .padding(.top, 4)
        }
    }

    private var placeQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Where it appears",
                subtitle: "Useful with more than one display."
            )
            ForEach(ChooserScreen.allCases) { option in
                ChoiceRow(
                    title: option.label,
                    subtitle: option.explanation,
                    symbol: option.icon,
                    tint: .blue,
                    selected: screen == option
                ) { screen = option }
            }
            ToggleCard(
                title: "Play Sound When Chooser Appears",
                symbol: "speaker.wave.2.fill", tint: .pink,
                isOn: $playSound
            )
        }
    }

    private var iconsQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardHeading(
                title: "Site icons",
                subtitle: "A small icon of the site you are about to open, shown beside the address."
            )
            ToggleCard(
                title: "Show Site Icons",
                subtitle: "Off by default. Icons come from Google's favicon service, so Google sees which sites you open. Never used for links with warnings, IP addresses or local network names.",
                symbol: "globe.americas.fill", tint: .teal,
                isOn: $showFavicons
            )
            if showFavicons {
                Label("Google will be told the address of each normal site you open.", systemImage: "exclamationmark.triangle.fill")
                    .font(.blCaption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Live preview

    private let browserNames = ["Safari", "Chrome", "Firefox", "Arc"]

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardPreviewHeader(title: "What the chooser looks like")

            // The mock is drawn at a width that follows the chosen size.
            mockChooser
                .frame(width: 400 * size.width / ChooserSize.veryLarge.width)
                .animation(.easeInOut(duration: 0.15), value: size)

            Text("\(size.label) · \(Int(size.width)) pt wide")
                .font(.blFootnote)
                .foregroundStyle(.secondary)
            Label(screen.label, systemImage: screen.icon)
                .font(.blFootnote)
                .foregroundStyle(.secondary)
            if playSound {
                Label("Plays a short sound", systemImage: "speaker.wave.2.fill")
                    .font(.blFootnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var mockChooser: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(settings.tintColor.opacity(0.16))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: showFavicons ? "chevron.left.forwardslash.chevron.right" : "globe")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(showFavicons ? Color.primary : settings.tintColor)
                    }
                (Text("github.com").fontWeight(.semibold) + Text("/jacksonvil-s").foregroundStyle(.secondary))
                    .font(.system(size: 11.5))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(10)
            Divider().opacity(0.3)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    IconTile(symbol: "eye.fill", tint: settings.tintColor, size: 22)
                    Text("Quick Preview").font(.system(size: 11.5, weight: .medium))
                    Spacer()
                }
                if layout == .grid {
                    HStack(spacing: 6) {
                        ForEach(browserNames, id: \.self) { name in
                            VStack(spacing: 3) {
                                Image(systemName: "globe")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.indigo)
                                Text(name)
                                    .font(.system(size: 9.5))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                        }
                    }
                } else {
                    ForEach(browserNames, id: \.self) { name in
                        HStack(spacing: 8) {
                            Image(systemName: "globe")
                                .font(.system(size: 12))
                                .foregroundStyle(.indigo)
                                .frame(width: 22, height: 22)
                            Text(name).font(.system(size: 11.5, weight: .medium))
                            Spacer()
                        }
                    }
                }
            }
            .padding(10)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    // MARK: Save

    private func save() {
        settings.chooserLayout = layout
        settings.chooserSize = size
        settings.chooserScreen = screen
        settings.playSoundOnChooserAppear = playSound
        settings.showFaviconsInChooser = showFavicons
        settings.markWizardCompleted(.chooser)
        onFinish()
    }
}
