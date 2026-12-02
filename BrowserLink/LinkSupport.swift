import Foundation

/// What BrowserLink can and can't do with a given kind of link. Kept in one
/// place so the chooser and AppDelegate always agree.
enum LinkSupport {

    private static let htmlExtensions: Set<String> = ["html", "htm", "xhtml"]

    /// A local .html file, e.g. opened from Finder. Harmless, so the chooser
    /// doesn't show the "dangerous file: link" warning for these.
    static func isLocalHTMLFile(_ url: URL) -> Bool {
        url.isFileURL && htmlExtensions.contains(url.pathExtension.lowercased())
    }

    /// True for addresses that only exist on this Mac or your own network:
    /// localhost, loopback and private IP addresses, ".local" names and
    /// single-word hosts like "nas". These can't have a public https version,
    /// so Quick Preview loads them as http (App Transport Security allows this
    /// through NSAllowsLocalNetworking).
    static func isLocalNetworkHost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }

        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return true }

        // IPv6: loopback, unique-local (fc00::/7) and link-local (fe80::/10).
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fc") || host.hasPrefix("fd")
                || ["fe8", "fe9", "fea", "feb"].contains { host.hasPrefix($0) }
        }

        // IPv4: 127/8, 10/8, 172.16/12, 192.168/16, 169.254/16.
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        if parts.count == 4, parts.count == host.split(separator: ".", omittingEmptySubsequences: false).count,
           parts.allSatisfy({ (0...255).contains($0) }) {
            switch parts[0] {
            case 127, 10: return true
            case 172: return (16...31).contains(parts[1])
            case 192: return parts[1] == 168
            case 169: return parts[1] == 254
            default: return false
            }
        }

        // A single word with no dots ("nas", "printer") is a local name.
        return !host.contains(".")
    }

    /// The https version of an http link, or nil if there is nothing to upgrade
    /// (not http, or a local-network address).
    /// Quick Preview tries this instead of the http address. A port of 80 is
    /// dropped (it means "default http"); any other port is left to
    /// `previewUnavailableReason`, since https on a custom port is a guess.
    static func httpsUpgrade(of url: URL) -> URL? {
        guard url.scheme?.lowercased() == "http",
              !isLocalNetworkHost(url),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if let port = components.port, port != 80 { return nil }
        components.scheme = "https"
        components.port = nil
        return components.url
    }

    /// Why Quick Preview can't open this link, or nil if it can.
    ///   - http:  upgraded to https, or loaded as-is for local-network
    ///            addresses; refused only on a custom port of a public site.
    ///   - file:  the sandbox can't read files outside the app.
    ///   - other: Quick Preview only shows web pages.
    static func previewUnavailableReason(for url: URL) -> String? {
        switch url.scheme?.lowercased() {
        case "https":
            return nil
        case "http":
            if isLocalNetworkHost(url) { return nil }
            return httpsUpgrade(of: url) == nil
                ? "Quick Preview can't open unencrypted links on a custom port."
                : nil
        case "file":
            return "Quick Preview can't open files on your Mac."
        default:
            return "Quick Preview only opens web links."
        }
    }

    /// Turns what someone typed in the address field into a web address, or nil
    /// if it isn't one. Only http and https are accepted (no "javascript:",
    /// "file:", "mailto:" and so on), and spaces are refused, since there is no
    /// search here. Without a scheme, https is assumed, except for local-network
    /// hosts like "localhost:3000", which get http.
    static func webAddress(from input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace }) else { return nil }

        let candidate: String
        if let range = text.range(of: "://") {
            let scheme = text[..<range.lowerBound].lowercased()
            guard scheme == "http" || scheme == "https" else { return nil }
            candidate = text
        } else {
            // "host:8080/path" has a colon but is still an address; "javascript:x" and "mailto:x" are not.
            if let colon = text.firstIndex(of: ":") {
                let afterColon = text[text.index(after: colon)...]
                let digits = afterColon.prefix(while: { $0.isNumber })
                let rest = afterColon.dropFirst(digits.count)
                guard !digits.isEmpty, rest.isEmpty || "/?#".contains(rest.first!) else { return nil }
            }
            // Called directly (not passed to map) so it stays on the main actor.
            if let https = URL(string: "https://" + text), isLocalNetworkHost(https) {
                candidate = "http://" + text
            } else {
                candidate = "https://" + text
            }
        }

        guard let url = URL(string: candidate), let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}
