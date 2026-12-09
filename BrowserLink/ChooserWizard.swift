import SwiftUI
import AppKit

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
            width: 1080,
            height: 680,
            onCancel: onFinish,
            onSave: save
        ) {
            WizardSplit(questionWidth: 360) {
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

    /// The preview is drawn at the chooser's real size and then shrunk by one
    /// fixed amount, so Small → Very Large grow exactly as the real window does
    /// (text and icons keep their size; the window gets bigger).
    private let previewScale: CGFloat = 0.7

    /// The real window's height: at least a share of the screen's height.
    private var mockHeight: CGFloat {
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 900
        return max(380, screenHeight * size.minHeightFraction)
    }

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            WizardPreviewHeader(title: "What the chooser looks like")

            mockChooser
                .frame(width: size.width, height: mockHeight, alignment: .top)
                .scaleEffect(previewScale, anchor: .topLeading)
                .frame(width: size.width * previewScale, height: mockHeight * previewScale, alignment: .topLeading)
                .animation(.easeInOut(duration: 0.15), value: size)

            Text("\(size.label) · \(Int(size.width)) pt wide, drawn to scale")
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

    /// A stand-in for the real chooser, using its real sizes (see ChooserPanelView).
    private var mockChooser: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(settings.tintColor.opacity(0.16))
                    .frame(width: 36, height: 36)
                    .overlay {
                        Image(systemName: showFavicons ? "chevron.left.forwardslash.chevron.right" : "globe")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(showFavicons ? Color.primary : settings.tintColor)
                    }
                (Text("github.com").fontWeight(.semibold) + Text("/jacksonvil-s").foregroundStyle(.secondary))
                    .font(.system(size: 14))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            Divider().opacity(0.3)

            VStack(alignment: .leading, spacing: 3) {
                mockRow(symbol: "eye.fill", tint: settings.tintColor, name: "Quick Preview")
                if layout == .grid {
                    HStack(spacing: 8) {
                        ForEach(browserNames, id: \.self) { name in
                            VStack(spacing: 8) {
                                Image(systemName: "globe")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.indigo)
                                    .frame(width: 42, height: 42)
                                Text(name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
                        }
                    }
                    .padding(.top, 6)
                } else {
                    ForEach(browserNames, id: \.self) { name in
                        mockRow(symbol: "globe", tint: .indigo, name: name)
                    }
                }
            }
            .padding(10)

            Spacer(minLength: 0)
            Text("↩ open · esc close")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .padding(.vertical, 10)
        }
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.background))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func mockRow(symbol: String, tint: Color, name: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
            Text(name).font(.system(size: 14, weight: .medium))
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
