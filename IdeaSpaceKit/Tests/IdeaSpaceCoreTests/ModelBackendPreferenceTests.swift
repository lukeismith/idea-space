import Foundation
import Testing
@testable import IdeaSpaceCore

/// Serialized: the suite mutates the shared `UserDefaults.standard` key, the same
/// idiom as `AIAssistPreferenceTests`.
@Suite("ModelBackendPreference", .serialized)
struct ModelBackendPreferenceTests {

    private func withCleanKey(_ body: () -> Void) {
        let defaults = UserDefaults.standard
        let key = ModelBackendPreference.defaultsKey
        let original = defaults.object(forKey: key)
        defaults.removeObject(forKey: key)
        defer {
            if let original {
                defaults.set(original, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        body()
    }

    @Test("Defaults to .automatic when the key was never set")
    func defaultsToAutomatic() {
        withCleanKey {
            #expect(ModelBackendPreference.current == .automatic)
        }
    }

    @Test("Round-trips a pinned preference through UserDefaults")
    func roundTrip() {
        withCleanKey {
            ModelBackendPreference.current = .claude
            #expect(ModelBackendPreference.current == .claude)
            #expect(UserDefaults.standard.string(forKey: ModelBackendPreference.defaultsKey) == "claude")

            ModelBackendPreference.current = .onDevice
            #expect(ModelBackendPreference.current == .onDevice)

            ModelBackendPreference.current = .automatic
            #expect(ModelBackendPreference.current == .automatic)
        }
    }

    @Test("An unknown stored value falls back to .automatic")
    func unknownRawValueFallsBack() {
        withCleanKey {
            UserDefaults.standard.set("privateCloudCompute", forKey: ModelBackendPreference.defaultsKey)
            #expect(ModelBackendPreference.current == .automatic)
        }
    }

    @Test("privateCloudCompute is intentionally absent; every connectable backend is pinnable")
    func pccNotPinnable() {
        #expect(ModelBackendPreference.allCases == [.automatic, .onDevice, .claude, .openAI, .gemini, .grok])
    }

    @Test("Round-trips each new cloud preference through UserDefaults")
    func roundTripNewClouds() {
        withCleanKey {
            for preference: ModelBackendPreference in [.openAI, .gemini, .grok] {
                ModelBackendPreference.current = preference
                #expect(ModelBackendPreference.current == preference)
            }
        }
    }
}

@Suite("ModelBackendID labels")
struct ModelBackendIDTests {
    @Test("Display names match the frozen copy")
    func displayNames() {
        #expect(ModelBackendID.onDevice.displayName == "Apple Intelligence (on-device)")
        #expect(ModelBackendID.privateCloudCompute.displayName == "Apple Private Cloud Compute")
        #expect(ModelBackendID.claude.displayName == "Claude")
        #expect(ModelBackendID.openAI.displayName == "OpenAI GPT")
        #expect(ModelBackendID.gemini.displayName == "Google Gemini")
        #expect(ModelBackendID.grok.displayName == "xAI Grok")
    }

    @Test("Planning labels match the frozen copy")
    func planningLabels() {
        #expect(ModelBackendID.onDevice.planningLabel == "Planning with Apple Intelligence on this device")
        #expect(ModelBackendID.privateCloudCompute.planningLabel == "Planning with Apple Private Cloud Compute")
        #expect(ModelBackendID.claude.planningLabel == "Planning with Claude")
        #expect(ModelBackendID.openAI.planningLabel == "Planning with OpenAI GPT")
        #expect(ModelBackendID.gemini.planningLabel == "Planning with Google Gemini")
        #expect(ModelBackendID.grok.planningLabel == "Planning with Grok")
    }

    @Test("Round-trips through its Codable raw value")
    func codableRoundTrip() throws {
        for id in ModelBackendID.allCases {
            let data = try JSONEncoder().encode(id)
            #expect(try JSONDecoder().decode(ModelBackendID.self, from: data) == id)
        }
    }
}
