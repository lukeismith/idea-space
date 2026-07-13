import Foundation
import Testing
@testable import IdeaSpaceCore

/// Serialized: the suite mutates the shared UserDefaults.standard key.
@Suite("AIAssistPreference", .serialized)
struct AIAssistPreferenceTests {

    private func withCleanKey(_ body: () -> Void) {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: AIAssistPreference.key)
        defaults.removeObject(forKey: AIAssistPreference.key)
        defer {
            if let original {
                defaults.set(original, forKey: AIAssistPreference.key)
            } else {
                defaults.removeObject(forKey: AIAssistPreference.key)
            }
        }
        body()
    }

    @Test("Defaults to enabled when the key was never set")
    func defaultsToTrue() {
        withCleanKey {
            #expect(AIAssistPreference.isEnabled)
        }
    }

    @Test("Round-trips off and back on through UserDefaults")
    func roundTrip() {
        withCleanKey {
            AIAssistPreference.isEnabled = false
            #expect(!AIAssistPreference.isEnabled)
            #expect(UserDefaults.standard.object(forKey: AIAssistPreference.key) as? Bool == false)

            AIAssistPreference.isEnabled = true
            #expect(AIAssistPreference.isEnabled)
        }
    }
}
