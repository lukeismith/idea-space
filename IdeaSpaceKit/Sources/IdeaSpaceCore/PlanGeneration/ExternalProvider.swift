import Foundation

/// The external AI providers a user can connect with their OWN API key. Every
/// case rides the same `.cloud` origin, `PlanGenerating` contract,
/// `DraftValidator`, `PlanContextGate`, and `ModelRouter` — they differ only in
/// wire format, endpoint, and which `CredentialKey` holds the key. This enum is
/// the single description the Settings UI drives off: it names each provider,
/// which backend it maps to, where its key lives, and how to get one.
///
/// Subscription sign-in is deliberately NOT modeled — external providers connect
/// by API key only (see `docs/model-routing.md`).
public enum ExternalProvider: String, CaseIterable, Sendable, Identifiable {
    case claude
    case openAI
    case gemini
    case grok

    public var id: String { rawValue }

    /// Full provider name for the connect sheet, including the vendor.
    public var displayName: String {
        switch self {
        case .claude: return "Claude (Anthropic)"
        case .openAI: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .grok: return "xAI Grok"
        }
    }

    /// The model backend this provider's generator runs on — the link between a
    /// connected account and `ModelRouter` / the "planning with…" labels.
    public var backendID: ModelBackendID {
        switch self {
        case .claude: return .claude
        case .openAI: return .openAI
        case .gemini: return .gemini
        case .grok: return .grok
        }
    }

    /// Where this provider's key is stored, behind the `CredentialStoring` seam.
    public var credentialKey: CredentialKey {
        switch self {
        case .claude: return .anthropicAPIKey
        case .openAI: return .openAIAPIKey
        case .gemini: return .geminiAPIKey
        case .grok: return .grokAPIKey
        }
    }

    /// Placeholder shown in the key field, matching the provider's key prefix.
    public var keyPlaceholder: String {
        switch self {
        case .claude: return "sk-ant-…"
        case .openAI: return "sk-…"
        case .gemini: return "AIza…"
        case .grok: return "xai-…"
        }
    }

    /// One-sentence guidance under the key field: where to mint a key and who
    /// bills it. API keys are pay-as-you-go and separate from any subscription.
    public var consoleHint: String {
        switch self {
        case .claude:
            return "Create a key at platform.claude.com; usage is billed pay-as-you-go by Anthropic."
        case .openAI:
            return "Create a key at platform.openai.com; usage is billed pay-as-you-go by OpenAI."
        case .gemini:
            return "Create a key at aistudio.google.com; usage is billed pay-as-you-go by Google."
        case .grok:
            return "Create a key at console.x.ai; usage is billed pay-as-you-go by xAI."
        }
    }

    // MARK: - Internal routing (validation + masking)

    /// The cheap, authenticated GET used to validate a key: it lists models and
    /// answers 200 for a good key, 401/403 for a rejected one.
    var validationURL: URL {
        switch self {
        case .claude: return ClaudeAPI.modelsURL
        case .openAI: return OpenAIAPI.modelsURL
        case .gemini: return GeminiAPI.modelsURL
        case .grok: return GrokAPI.modelsURL
        }
    }

    /// Auth (and version) headers for an authenticated request with `apiKey`.
    /// Each provider carries the key in its own header — Anthropic and Google in
    /// bespoke headers, OpenAI and xAI in a bearer token.
    func authHeaders(apiKey: String) -> [String: String] {
        switch self {
        case .claude:
            return ["x-api-key": apiKey, "anthropic-version": ClaudeAPI.version]
        case .gemini:
            return ["x-goog-api-key": apiKey]
        case .openAI, .grok:
            return ["Authorization": "Bearer \(apiKey)"]
        }
    }

    /// Prefix preserved verbatim when masking a stored key; anything after it is
    /// hidden except the last four characters.
    var maskPrefix: String {
        switch self {
        case .claude: return "sk-ant-"
        case .openAI: return "sk-"
        case .gemini: return "AIza"
        case .grok: return "xai-"
        }
    }
}
