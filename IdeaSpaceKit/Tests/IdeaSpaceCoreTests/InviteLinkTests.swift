import Foundation
import Testing
@testable import IdeaSpaceCore

// Serialized: BuddyConfig is UserDefaults-backed and InviteLink reads it, so
// these tests must not interleave with each other's overrides.
@Suite("InviteLink & BuddyConfig", .serialized)
struct InviteLinkTests {

    @Test("Universal link round-trips")
    func universalLinkRoundTrip() {
        let url = InviteLink.inviteURL(for: "AB12CD34")
        #expect(url.absoluteString == "https://idea-space.app/invite/AB12CD34")
        #expect(InviteLink.code(from: url) == "AB12CD34")
    }

    @Test("Custom scheme round-trips")
    func deepLinkRoundTrip() {
        let url = InviteLink.deepLinkURL(for: "AB12CD34")
        #expect(url.absoluteString == "ideaspace://invite/AB12CD34")
        #expect(InviteLink.code(from: url) == "AB12CD34")
    }

    @Test("Server-issued invite URLs parse regardless of host")
    func serverIssuedURL() {
        let url = URL(string: "https://staging.example.com/invite/ZZ99YY88")!
        #expect(InviteLink.code(from: url) == "ZZ99YY88")
    }

    @Test("Trailing slash is tolerated")
    func trailingSlash() {
        let url = URL(string: "https://idea-space.app/invite/AB12CD34/")!
        #expect(InviteLink.code(from: url) == "AB12CD34")
    }

    @Test("Non-invite and implausible URLs are rejected")
    func rejections() {
        let rejected = [
            "https://idea-space.app/",
            "https://idea-space.app/invite",
            "https://idea-space.app/invite/AB12CD34/extra",
            "https://idea-space.app/other/AB12CD34",
            "https://idea-space.app/invite/ab!",
            "https://idea-space.app/invite/abc",
            "ideaspace://other/AB12CD34",
            "mailto:someone@example.com",
        ]
        for raw in rejected {
            #expect(InviteLink.code(from: URL(string: raw)!) == nil, "\(raw) should not parse")
        }
    }

    @Test("BuddyConfig defaults: disabled, production base URL")
    func buddyConfigDefaults() {
        let defaults = UserDefaults.standard
        let savedEnabled = defaults.object(forKey: "buddy.enabled")
        let savedURL = defaults.object(forKey: "buddy.baseURL")
        defaults.removeObject(forKey: "buddy.enabled")
        defaults.removeObject(forKey: "buddy.baseURL")
        defer {
            defaults.set(savedEnabled, forKey: "buddy.enabled")
            defaults.set(savedURL, forKey: "buddy.baseURL")
        }

        #expect(!BuddyConfig.isEnabled)
        #expect(BuddyConfig.baseURL == URL(string: "https://api.idea-space.app"))
    }

    @Test("Base URL override changes the invite link domain (api. prefix stripped)")
    func baseURLOverride() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "buddy.baseURL")
        defer { defaults.set(saved, forKey: "buddy.baseURL") }

        BuddyConfig.baseURL = URL(string: "https://api.staging.idea-space.dev")!
        #expect(BuddyConfig.baseURL == URL(string: "https://api.staging.idea-space.dev"))
        #expect(InviteLink.inviteURL(for: "AB12CD34").absoluteString
            == "https://staging.idea-space.dev/invite/AB12CD34")

        BuddyConfig.baseURL = URL(string: "http://localhost:8080")!
        #expect(InviteLink.linkDomain == "localhost")
    }
}
