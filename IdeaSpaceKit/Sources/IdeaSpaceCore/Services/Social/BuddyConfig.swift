import Foundation

/// Feature flag + endpoint configuration for the buddy relay (v2 plan §W5).
/// Ships OFF: no server is deployed yet, so every social surface hides and
/// every BuddySession call no-ops until the flag flips. UserDefaults-backed
/// like AIAssistPreference — UserDefaults provides the thread-safety.
public enum BuddyConfig {
    static let enabledKey = "buddy.enabled"
    static let baseURLKey = "buddy.baseURL"

    /// Production relay endpoint (docs/backend-api.md "Conventions").
    public static let defaultBaseURL = URL(string: "https://api.idea-space.app")!

    public static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Override via the `buddy.baseURL` default (staging, local relay);
    /// unset or unparseable values fall back to production.
    public static var baseURL: URL {
        get {
            guard
                let raw = UserDefaults.standard.string(forKey: baseURLKey),
                let url = URL(string: raw),
                url.scheme != nil
            else { return defaultBaseURL }
            return url
        }
        set { UserDefaults.standard.set(newValue.absoluteString, forKey: baseURLKey) }
    }
}
