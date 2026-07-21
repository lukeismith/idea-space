import Foundation

/// A descriptive, user-surfaceable failure from connecting an external provider
/// account. Carries no secret material. This is deliberately NOT a `URLError`:
/// the Settings UI treats a thrown `URLError` as a transport problem ("couldn't
/// reach the provider") and a `ProviderConnectionError` as a key/account problem
/// ("that key was rejected"). Keep that split — `connect` lets transport errors
/// propagate as `URLError` and only maps HTTP verdicts to these cases.
public enum ProviderConnectionError: Error, Sendable, Equatable, LocalizedError {
    /// The supplied key was empty or whitespace.
    case emptyKey
    /// The provider rejected the key (HTTP 401/403).
    case invalidKey
    /// The provider answered with an unexpected non-200 status.
    case unexpectedStatus(Int)

    public var errorDescription: String? {
        switch self {
        case .emptyKey:
            return "Enter your API key to connect."
        case .invalidKey:
            return "That API key was rejected. Check it and try again."
        case .unexpectedStatus(let code):
            return "The provider returned an unexpected response (\(code)). Try again."
        }
    }
}

/// Connection state for a single external provider's API key. Validation makes a
/// cheap authenticated `GET /models` call and only persists the key when it
/// authenticates, so a bad key never lands in the store. One value type serves
/// every provider — the wire quirks live in `ExternalProvider`.
///
/// Replaces the retired `ClaudeAccount`: `ProviderAccount(provider: .claude)` is
/// the direct equivalent.
public struct ProviderAccount: Sendable {
    public let provider: ExternalProvider
    private let store: any CredentialStoring
    private let session: URLSession

    public init(
        provider: ExternalProvider,
        store: any CredentialStoring = KeychainCredentialStore(),
        session: URLSession = .shared
    ) {
        self.provider = provider
        self.store = store
        self.session = session
    }

    public var isConnected: Bool {
        guard let key = store.read(provider.credentialKey) else { return false }
        return !key.isEmpty
    }

    /// A prefix-plus-last-four preview (e.g. `sk-ant-…wxyz`); `nil` when
    /// disconnected. Never returns the full key.
    public var maskedKey: String? {
        guard let key = store.read(provider.credentialKey), !key.isEmpty else { return nil }
        let last4 = String(key.suffix(4))
        let head = key.hasPrefix(provider.maskPrefix)
            ? provider.maskPrefix
            : String(key.prefix(min(7, key.count)))
        return "\(head)…\(last4)"
    }

    /// Validates the key against the provider's models endpoint, then stores it.
    /// A rejected key (401/403) throws `ProviderConnectionError.invalidKey`; a
    /// transport failure propagates as a `URLError`; either way NOTHING is
    /// written. The key is never logged.
    public func connect(apiKey: String) async throws {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ProviderConnectionError.emptyKey }

        var request = URLRequest(url: provider.validationURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        for (header, value) in provider.authHeaders(apiKey: trimmed) {
            request.setValue(value, forHTTPHeaderField: header)
        }

        // Transport errors (offline, timeout, DNS) surface as `URLError` — the UI
        // distinguishes those from a rejection by type, so never wrap them.
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        switch http.statusCode {
        case 200:
            try store.write(trimmed, for: provider.credentialKey)
        case 401, 403:
            throw ProviderConnectionError.invalidKey
        default:
            throw ProviderConnectionError.unexpectedStatus(http.statusCode)
        }
    }

    public func disconnect() throws {
        try store.delete(provider.credentialKey)
    }
}
