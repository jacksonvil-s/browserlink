import SwiftUI
import Sparkle

/// The steps of first-run onboarding, in display order.
/// Add cases here (and a matching case in `OnboardingView`'s step switch)
/// to extend the flow later — progress dots, back/continue wiring, and
/// completion persistence all adapt automatically.
enum OnboardingStep: Int, CaseIterable {
    case welcome
    case introduction
    case browser
    case customize
    case thanks
}

/// First-run onboarding flow: welcomes the user, briefly explains what the
/// app does, sets the default browser, then offers the guided setups
/// (wizards) before landing in the normal Home window experience.
///
/// Presented by AppDelegate (see `presentOnboarding()`) either at first
/// launch — when `AppSettings.shared.hasCompletedOnboarding` is false — or
/// on demand from the Help menu / Settings → "Restart onboarding".
///
/// Visual language deliberately matches ChooserPanelView (translucent glass
/// card, accent-tinted wash, rounded corners) rather than the flat
/// Preferences window, since this is meant to feel like a welcoming first
/// moment rather than a settings screen.
struct OnboardingView: View {
    /// Called when the user completes the flow. AppDelegate uses this to
    /// close the window and set `hasCompletedOnboarding = true`.
    let onFinish: () -> Void
    let promptSetDefaultBrowser: () -> Void
    /// Handed to the updates wizard, which saves the "check for updates
    /// automatically" choice.
    let updater: SPUUpdater

    @ObservedObject private var settings = AppSettings.shared
    @State private var step: OnboardingStep = .welcome
    @State private var hasAppeared = false
    @State private var activeWizard: WizardKind?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which edge the next/previous step should slide in from — set right
    /// before `step` changes so the transition direction always matches
    /// Continue (forward) vs Back (backward).
    @State private var transitionEdge: Edge = .trailing

    init(onFinish: @escaping () -> Void, promptSetDefaultBrowser: @escaping () -> Void, updater: SPUUpdater) {
        self.onFinish = onFinish
        self.promptSetDefaultBrowser = promptSetDefaultBrowser
        self.updater = updater
    }

    var body: some View {
        VStack(spacing: 0) {
            // Welcome is short and fixed, so it's centered directly rather
            // than scrolled. The other steps can grow (more features, more
            // wizards) so they're wrapped in a ScrollView as a permanent
            // safety net against content ever being cut off.
            Group {
                switch step {
                case .welcome:
                    welcomeStep
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(36)
                case .introduction:
                    ScrollView { introductionStep.padding(36) }
                case .browser:
                    ScrollView { browserStep.padding(36) }
                case .customize:
                    ScrollView { customizeStep.padding(36) }
                case .thanks:
                    ScrollView { thanksStep.padding(36) }
                }
            }
            .id(step)
            .transition(
                reduceMotion
                ? AnyTransition.opacity
                : AnyTransition.asymmetric(
                    insertion: .move(edge: transitionEdge).combined(with: .opacity),
                    removal: .move(edge: transitionEdge == .trailing ? .leading : .trailing).combined(with: .opacity)
                )
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Divider().opacity(0.15)
            footer
        }
        .frame(minWidth: 600, idealWidth: 640, minHeight: 560, idealHeight: 620)
        .liquidGlass(cornerRadius: 26, tint: settings.tintColor)
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .scaleEffect(hasAppeared || reduceMotion ? 1 : 0.94)
        .opacity(hasAppeared ? 1 : 0)
        .sheet(item: $activeWizard) { kind in
            WizardSheet(kind: kind, settings: settings, updater: updater) { activeWizard = nil }
        }
        .onAppear {
            withAnimation(reduceMotion ? Animation.easeOut(duration: 0.15) : Animation.spring(response: 0.4, dampingFraction: 0.75)) {
                hasAppeared = true
            }
        }
    }

    // MARK: - Shared pieces

    private func stepHeading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.blTitle)
            Text(subtitle)
                .font(.blBody)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Welcome

    private var welcomeStep: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .shadow(color: settings.tintColor.opacity(0.35), radius: 18, y: 8)
                .scaleEffect(hasAppeared || reduceMotion ? 1 : 0.8)
                .accessibilityHidden(true)
            Text("Welcome to BrowserLink")
                .font(.blLargeTitle)
            Text("Choose where every link opens: a quick, private preview or a real browser.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Text("This takes about a minute, and every step is optional.")
                .font(.blCaption)
                .foregroundStyle(.tertiary)
            Spacer()
        }
    }

    // MARK: - Introduction

    private var introductionStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("How BrowserLink works")
                .font(.blTitle)

            featureRow(
                icon: "hand.tap.fill",
                title: "You choose the browser",
                detail: "Click any link, anywhere, and BrowserLink asks which browser should open it."
            )
            featureRow(
                icon: "pin.fill",
                title: "Remember a site",
                detail: "Tick “Remember my choice” once and that site opens in your chosen browser from then on. Use “Change” on the notice to pick again."
            )
            featureRow(
                icon: "shield.fill",
                title: "Warnings always ask",
                detail: "If a link looks suspicious, the chooser always appears, even for a remembered site. Checks run on your Mac."
            )
            featureRow(
                icon: "eye.fill",
                title: "Quick Preview",
                detail: "Peek at a link in a sealed window first. Cookies and data are discarded when you close it."
            )
            featureRow(
                icon: "figure.walk.motion",
                title: "Auto detection",
                detail: "We auto detect your installed browsers. As simple as that."
            )
            featureRow(
                icon: "chevron.left.forwardslash.chevron.right",
                title: "Open source",
                detail: "Completely open source on Github. Check the About tab in settings for more info."
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func featureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(settings.tintColor.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(settings.tintColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.blHeadline)
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Browser

    private var browserStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepHeading(
                "Set as default browser",
                "Click the button below to set BrowserLink as the default browser. Or you can do this in Settings later."
            )
            Button("Set BrowserLink as default browser...") {
                promptSetDefaultBrowser()
            }
            .glassButton(prominent: true)

            DefaultBrowserStatusLabel()
        }
    }

    // MARK: - Customize

    private var customizeStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            stepHeading(
                "Make it yours",
                "Each guided setup takes under a minute, shows a live preview, and is optional. Skip any of them to keep the sensible defaults. You can reopen any of them from Settings → General."
            )

            VStack(spacing: 10) {
                ForEach(WizardKind.allCases) { kind in
                    WizardCard(kind: kind, isDone: settings.isWizardCompleted(kind)) {
                        activeWizard = kind
                    }
                }
            }

            GroupedCard(title: "Startup") {
                onboardingToggleRow(
                    title: "Launch at Login",
                    symbol: "power.circle.fill",
                    tint: .green,
                    isOn: $settings.launchAtLoginEnabled
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func onboardingToggleRow(
        title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        tint: Color = .gray,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let symbol {
                IconTile(symbol: symbol, tint: tint, size: 24)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13.5))
                if let subtitle {
                    Text(subtitle)
                        .font(.blCaption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Thanks

    private var thanksStep: some View {
        VStack(alignment: .leading, spacing: 22) {
            stepHeading(
                "Thank you for choosing this app",
                "If you don't have time, feel free to skip over this."
            )

            Text("I want to give a warm thanks for everyone who tries this app.")
            Text("Making, debugging, and maintaining this app was a pleasure. This app was an immense learning process for me.")
            Text("If you do like this app, consider starring the repo. It's a small thing to do, it's free, and it helps a lot to have someone recognise my work.")
            Text("I do want to put a personal thank you for even trying this out- even if it turns out at the end, it's not for you. I do hope you enjoy this app while using it, as much as I enjoy developing it for you.")
            Text("-Jacksonvil, 2026.")

            DefaultBrowserStatusLabel()

            Text("(Press the get started button below to start using the app)")
                .font(.blFootnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Footer / navigation

    private var footer: some View {
        HStack {
            progressDots

            Spacer()

            if step != .welcome {
                Button("Back") { goTo(step: previousStep) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 8)
            }

            Button(isLastStep ? "Get Started" : (step == .welcome ? "Begin" : "Continue")) {
                if isLastStep {
                    // If the updates wizard was skipped, apply the default
                    // (on) so Sparkle never needs to ask on its own.
                    if UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") == nil {
                        updater.automaticallyChecksForUpdates = true
                    }
                    onFinish()
                } else {
                    goTo(step: nextStep)
                }
            }
            .glassButton(prominent: true)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var progressDots: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases, id: \.self) { candidate in
                Capsule()
                    .fill(candidate == step ? settings.tintColor : Color.secondary.opacity(0.25))
                    .frame(width: candidate == step ? 18 : 6, height: 6)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.75), value: step)
        .accessibilityHidden(true)
    }

    private var isLastStep: Bool {
        step.rawValue == OnboardingStep.allCases.count - 1
    }

    private var nextStep: OnboardingStep {
        OnboardingStep(rawValue: step.rawValue + 1) ?? step
    }

    private var previousStep: OnboardingStep {
        OnboardingStep(rawValue: step.rawValue - 1) ?? step
    }

    private func goTo(step newStep: OnboardingStep) {
        transitionEdge = newStep.rawValue > step.rawValue ? .trailing : .leading
        withAnimation(.easeInOut(duration: 0.25)) {
            step = newStep
        }
    }
}
