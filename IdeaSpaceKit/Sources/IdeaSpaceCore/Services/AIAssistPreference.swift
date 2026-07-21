import Foundation

/// Master "AI assistance" switch (v2 plan §W2): when off, assist buttons and
/// suggestion chips disappear entirely. Defaults to on until the user decides.
/// UserDefaults provides the thread-safety; no actor isolation needed.
public enum AIAssistPreference {
    static let key = "ai.assist.enabled"

    public static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
