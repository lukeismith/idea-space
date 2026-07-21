import Foundation

/// Pure link classification for shared ideas (v2 plan §W3). No side effects,
/// no network — every rule here is unit-tested on macOS.
///
/// Rules:
/// - A *shared-note link* is an http(s) URL on icloud.com (apex or any
///   subdomain: www.icloud.com, share.icloud.com, …) whose path has a "notes"
///   component. Host and path compare case-insensitively; "notestuff" or a
///   query/fragment mention of notes does NOT match.
/// - `extractURL(fromBody:)` scans lines bottom-up and returns the first whole
///   line that parses as an http(s) URL — capture stores the URL as the body's
///   trailing line, so the last URL line is the idea's link.
/// - A *bare link* is a body that is one http(s) URL and nothing else
///   (surrounding whitespace ignored).
public enum IdeaLinkClassifier: Sendable {

    /// True for iCloud shared-note links (Notes' Collaborate share).
    public static func isSharedNoteLink(_ url: URL) -> Bool {
        guard isHTTPScheme(url), let host = url.host()?.lowercased() else { return false }
        let isICloudHost = host == "icloud.com" || host.hasSuffix(".icloud.com")
        guard isICloudHost else { return false }
        return url.pathComponents.contains { $0.lowercased() == "notes" }
    }

    /// The idea's link: the last line of `body` that is entirely an http(s)
    /// URL. Lines are trimmed; a URL embedded mid-sentence does not count.
    public static func extractURL(fromBody body: String) -> URL? {
        for line in body.components(separatedBy: .newlines).reversed() {
            if let url = wholeLineHTTPURL(line) {
                return url
            }
        }
        return nil
    }

    /// True when `body` is a URL and nothing else.
    public static func isBareLink(body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isNewline) else { return false }
        return wholeLineHTTPURL(trimmed) != nil
    }

    /// Parses a single line as an http(s) URL, or nil. The whole trimmed line
    /// must be the URL: internal whitespace disqualifies it (the lenient
    /// Foundation parser would otherwise percent-encode prose into a "URL").
    static func wholeLineHTTPURL(_ line: String) -> URL? {
        let candidate = line.trimmingCharacters(in: .whitespaces)
        guard !candidate.isEmpty,
              !candidate.contains(where: \.isWhitespace),
              let url = URL(string: candidate),
              isHTTPScheme(url),
              url.host()?.isEmpty == false else {
            return nil
        }
        return url
    }

    private static func isHTTPScheme(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
