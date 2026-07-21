import Foundation
import Testing
@testable import IdeaSpaceCore

// Connection state for every external provider (replaces the retired
// `ClaudeAccountTests`, now `ProviderAccount(provider: .claude)`). Shared mock
// and helpers live in `MockProviderAPI.swift`.

@Suite("ProviderAccount")
struct ProviderAccountTests {
    private func uniqueKey(_ provider: ExternalProvider) -> String {
        ProviderTestKey.unique(prefix: "\(provider.rawValue)-test-")
    }

    // MARK: - connect

    @Test("connect validates at the provider's endpoint with its auth headers and stores only on success",
          arguments: ExternalProvider.allCases)
    func connectStoresOnSuccess(provider: ExternalProvider) async throws {
        let store = InMemoryCredentialStore()
        let key = uniqueKey(provider)
        let session = MockProviderAPI.session(apiKey: key) { request in
            // Per-provider endpoint + header verification.
            #expect(request.url == provider.validationURL)
            #expect(request.httpMethod == "GET")
            for (header, value) in provider.authHeaders(apiKey: key) {
                #expect(request.value(forHTTPHeaderField: header) == value)
            }
            return MockProviderAPI.json(["data": []], status: 200, for: request)
        }
        let account = ProviderAccount(provider: provider, store: store, session: session)

        #expect(!account.isConnected)
        try await account.connect(apiKey: key)

        #expect(account.isConnected)
        #expect(store.read(provider.credentialKey) == key)
    }

    @Test("connect throws invalidKey on 401 and stores nothing", arguments: ExternalProvider.allCases)
    func connectRejectsBadKey(provider: ExternalProvider) async {
        let store = InMemoryCredentialStore()
        let key = uniqueKey(provider)
        let session = MockProviderAPI.session(apiKey: key) { request in
            MockProviderAPI.json(["error": "unauthorized"], status: 401, for: request)
        }
        let account = ProviderAccount(provider: provider, store: store, session: session)

        await #expect(throws: ProviderConnectionError.invalidKey) {
            try await account.connect(apiKey: key)
        }
        #expect(!account.isConnected)
        #expect(store.read(provider.credentialKey) == nil)
    }

    @Test("connect rejects an empty key without a network call")
    func connectRejectsEmptyKey() async {
        let account = ProviderAccount(provider: .openAI, store: InMemoryCredentialStore(), session: .shared)
        await #expect(throws: ProviderConnectionError.emptyKey) {
            try await account.connect(apiKey: "   ")
        }
    }

    @Test("an unexpected status throws unexpectedStatus and stores nothing")
    func connectUnexpectedStatus() async {
        let store = InMemoryCredentialStore()
        let key = uniqueKey(.gemini)
        let session = MockProviderAPI.session(apiKey: key) { request in
            MockProviderAPI.json(["error": "boom"], status: 500, for: request)
        }
        let account = ProviderAccount(provider: .gemini, store: store, session: session)

        await #expect(throws: ProviderConnectionError.unexpectedStatus(500)) {
            try await account.connect(apiKey: key)
        }
        #expect(!account.isConnected)
    }

    @Test("a transport failure surfaces as a URLError, never a ProviderConnectionError")
    func transportFailurePropagatesURLError() async {
        let store = InMemoryCredentialStore()
        let key = uniqueKey(.openAI)
        let session = MockProviderAPI.session(apiKey: key) { _ in
            throw URLError(.notConnectedToInternet)
        }
        let account = ProviderAccount(provider: .openAI, store: store, session: session)

        do {
            try await account.connect(apiKey: key)
            Issue.record("expected a thrown error")
        } catch is ProviderConnectionError {
            Issue.record("a transport failure must not be a ProviderConnectionError")
        } catch {
            #expect(error is URLError)
        }
        #expect(!account.isConnected)
    }

    // MARK: - masking

    @Test("maskedKey shows the Claude prefix and the last four characters")
    func maskedKeyClaude() throws {
        let store = InMemoryCredentialStore()
        try store.write("sk-ant-api03-ABCDEFGH1234wxyz", for: .anthropicAPIKey)
        let account = ProviderAccount(provider: .claude, store: store, session: .shared)
        #expect(account.maskedKey == "sk-ant-\u{2026}wxyz")
    }

    @Test("maskedKey masks an OpenAI key by its sk- prefix")
    func maskedKeyOpenAI() throws {
        let store = InMemoryCredentialStore()
        try store.write("sk-proj-ABCDEFGH1234wxyz", for: .openAIAPIKey)
        let account = ProviderAccount(provider: .openAI, store: store, session: .shared)
        #expect(account.maskedKey == "sk-\u{2026}wxyz")
    }

    @Test("maskedKey masks a Gemini key by its AIza prefix")
    func maskedKeyGemini() throws {
        let store = InMemoryCredentialStore()
        try store.write("AIzaSyABCDEFGH1234wxyz", for: .geminiAPIKey)
        let account = ProviderAccount(provider: .gemini, store: store, session: .shared)
        #expect(account.maskedKey == "AIza\u{2026}wxyz")
    }

    @Test("maskedKey masks a Grok key by its xai- prefix")
    func maskedKeyGrok() throws {
        let store = InMemoryCredentialStore()
        try store.write("xai-ABCDEFGH1234wxyz", for: .grokAPIKey)
        let account = ProviderAccount(provider: .grok, store: store, session: .shared)
        #expect(account.maskedKey == "xai-\u{2026}wxyz")
    }

    @Test("maskedKey is nil and isConnected is false when disconnected", arguments: ExternalProvider.allCases)
    func maskedKeyNilWhenDisconnected(provider: ExternalProvider) {
        let account = ProviderAccount(provider: provider, store: InMemoryCredentialStore(), session: .shared)
        #expect(account.maskedKey == nil)
        #expect(!account.isConnected)
    }

    // MARK: - disconnect

    @Test("disconnect deletes only this provider's key")
    func disconnectDeletesKey() throws {
        let store = InMemoryCredentialStore()
        try store.write("gemini-key", for: .geminiAPIKey)
        try store.write("openai-key", for: .openAIAPIKey)
        let account = ProviderAccount(provider: .gemini, store: store, session: .shared)

        #expect(account.isConnected)
        try account.disconnect()

        #expect(!account.isConnected)
        #expect(store.read(.geminiAPIKey) == nil)
        #expect(store.read(.openAIAPIKey) == "openai-key")  // untouched
    }
}

// MARK: - ExternalProvider surface

@Suite("ExternalProvider")
struct ExternalProviderTests {
    @Test("each provider maps to the matching backend and credential key")
    func mappings() {
        #expect(ExternalProvider.claude.backendID == .claude)
        #expect(ExternalProvider.openAI.backendID == .openAI)
        #expect(ExternalProvider.gemini.backendID == .gemini)
        #expect(ExternalProvider.grok.backendID == .grok)

        #expect(ExternalProvider.claude.credentialKey == .anthropicAPIKey)
        #expect(ExternalProvider.openAI.credentialKey == .openAIAPIKey)
        #expect(ExternalProvider.gemini.credentialKey == .geminiAPIKey)
        #expect(ExternalProvider.grok.credentialKey == .grokAPIKey)
    }

    @Test("display names and placeholders match the frozen copy")
    func copy() {
        #expect(ExternalProvider.claude.displayName == "Claude (Anthropic)")
        #expect(ExternalProvider.openAI.displayName == "OpenAI")
        #expect(ExternalProvider.gemini.displayName == "Google Gemini")
        #expect(ExternalProvider.grok.displayName == "xAI Grok")

        #expect(ExternalProvider.claude.keyPlaceholder == "sk-ant-…")
        #expect(ExternalProvider.openAI.keyPlaceholder == "sk-…")
        #expect(ExternalProvider.gemini.keyPlaceholder == "AIza…")
        #expect(ExternalProvider.grok.keyPlaceholder == "xai-…")
    }

    @Test("id is the raw value and all four providers are present")
    func identifiable() {
        #expect(ExternalProvider.allCases.map(\.id) == ["claude", "openAI", "gemini", "grok"])
    }
}
