import Foundation

/// Builds and parses buddy invite links. Two shapes route into the app:
/// - Universal link: `https://<domain>/invite/<code>` (the server's inviteURL)
/// - Custom scheme:  `ideaspace://invite/<code>` (fallback, QR, debugging)
public enum InviteLink {
    public static let scheme = "ideaspace"
    public static let pathComponent = "invite"

    /// Web domain for invite links: the relay host minus its `api.` prefix
    /// (base `https://api.idea-space.app` → links on `idea-space.app`), so a
    /// staging override in BuddyConfig carries through.
    public static var linkDomain: String {
        let host = BuddyConfig.baseURL.host() ?? "idea-space.app"
        return host.hasPrefix("api.") ? String(host.dropFirst(4)) : host
    }

    /// `https://<domain>/invite/<code>` — client-side fallback; prefer the
    /// server-issued `inviteURL` when one is in hand.
    public static func inviteURL(for code: String) -> URL {
        URL(string: "https://\(linkDomain)/\(pathComponent)/\(code)")!
    }

    /// `ideaspace://invite/<code>`
    public static func deepLinkURL(for code: String) -> URL {
        URL(string: "\(scheme)://\(pathComponent)/\(code)")!
    }

    /// Extracts the invite code from either link shape; nil when the URL is
    /// not an invite or the code isn't plausible (alphanumeric, 4–32 chars).
    public static func code(from url: URL) -> String? {
        let candidate: String?
        if url.scheme == scheme {
            // ideaspace://invite/<code> — "invite" lands in the host slot.
            guard url.host()?.lowercased() == pathComponent else { return nil }
            candidate = url.pathComponents.first { $0 != "/" }
        } else {
            let components = url.pathComponents.filter { $0 != "/" }
            guard components.count == 2, components[0].lowercased() == pathComponent else {
                return nil
            }
            candidate = components[1]
        }
        guard
            let code = candidate,
            (4...32).contains(code.count),
            code.allSatisfy({ $0.isLetter || $0.isNumber })
        else { return nil }
        return code
    }
}
