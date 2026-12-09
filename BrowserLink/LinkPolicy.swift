import SwiftUI

/// How worrying a link looks, from the safety checker's findings. These match
/// the checker's own levels: serious (red), warning (yellow, must be
/// confirmed), advisory (blue, a gentle notice) and nothing found.
enum RiskLevel: String, CaseIterable, Identifiable, Codable {
    case serious
    case warning
    case advisory
    case clean

    var id: String { rawValue }

    /// Serious and warning findings always show the chooser.
    var isWarned: Bool { self == .serious || self == .warning }

    static func level(for result: URLSafetyResult) -> RiskLevel {
        if result.hasSeriousReason { return .serious }
        if result.requiresConfirmation { return .warning }
        if !result.advisoryReasons.isEmpty { return .advisory }
        return .clean
    }
}

/// Where a link can be opened.
enum LinkOption: String, CaseIterable, Identifiable, Codable {
    case preview   // Quick Preview: a sealed window
    case browsers  // a real browser

    var id: String { rawValue }

    var label: String {
        switch self {
        case .preview: return "Quick Preview"
        case .browsers: return "Your browsers"
        }
    }

    var symbol: String {
        switch self {
        case .preview: return "eye.fill"
        case .browsers: return "square.grid.2x2.fill"
        }
    }
}

/// How a link is handled, decided only by its risk level. Nothing is stored:
/// a serious or warning link always gets the chooser (Quick Preview
/// recommended; scripts off for serious ones only). Any other link gets the
/// chooser unless you have remembered its site. An advisory is only a notice.
struct LevelPolicy: Equatable {
    /// Quick Preview and real browsers are always offered.
    let preview = true
    let browsers = true
    /// Never skips the chooser by itself; only a remembered site does.
    let skipTo: LinkOption? = nil
    /// Saved "always open this site in…" rules may apply.
    let useRememberedSites: Bool
    /// Quick Preview starts with JavaScript off.
    let javaScriptOff: Bool

    /// A warned link: the chooser is always shown first.
    var isCareful: Bool { !useRememberedSites }

    func offers(_ option: LinkOption) -> Bool { true }

    static func `for`(_ level: RiskLevel) -> LevelPolicy {
        LevelPolicy(useRememberedSites: !level.isWarned, javaScriptOff: level == .serious)
    }
}
