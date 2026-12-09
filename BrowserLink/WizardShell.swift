import SwiftUI

/// The frame every setup wizard shares: a header with progress dots, the
/// wizard's own content, and a Cancel / Back / Next (or Save) footer.
///
/// Steps are numbered from 0 to `lastStep`. Each wizard edits its own local
/// copy of the settings it covers and writes them back only from `onSave`,
/// so cancelling never changes anything.
struct WizardShell<Content: View>: View {
    let title: String
    let symbol: String
    let subtitle: String
    let lastStep: Int
    @Binding var step: Int
    var nextTitle: String = "Next"
    var canSave: Bool = true
    /// Most wizards use the default size; ones with a big preview ask for more.
    var width: CGFloat = 860
    var height: CGFloat = 600
    let onCancel: () -> Void
    let onSave: () -> Void
    @ViewBuilder var content: Content

    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .id(step)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(width: width, height: height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: step)
    }

    private var header: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tint: settings.tintColor, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(0...lastStep, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? settings.tintColor : Color.secondary.opacity(0.3))
                        .frame(width: index == step ? 18 : 7, height: 7)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var footer: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Spacer()
            if step > 0 {
                Button("Back") { step -= 1 }
            }
            if step < lastStep {
                Button(nextTitle) { step += 1 }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Save", action: onSave)
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

/// The usual wizard layout: a question on the left, a live preview on the right.
struct WizardSplit<Question: View, Preview: View>: View {
    var questionWidth: CGFloat = 410
    @ViewBuilder var question: Question
    @ViewBuilder var preview: Preview

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                question
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(width: questionWidth)
            Divider()
            ScrollView {
                preview
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.03))
        }
    }
}
