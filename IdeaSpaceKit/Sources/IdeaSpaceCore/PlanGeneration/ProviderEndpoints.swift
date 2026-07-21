import Foundation

// Endpoint constants for every external AI provider the app can plan with.
// Centralized here (rather than scattered across the generators) so the wire
// targets and the auth-header quirks live in one auditable place. All are kept
// internal — nothing outside the module needs them. `ClaudeAPI` moved here
// verbatim when `ClaudeAccount` was retired; `ClaudePlanGenerator` still
// references it unchanged.

/// Anthropic Messages API (Claude). Auth: `x-api-key` + `anthropic-version`.
enum ClaudeAPI {
    static let version = "2023-06-01"
    static let modelsURL = URL(string: "https://api.anthropic.com/v1/models")!
    static let messagesURL = URL(string: "https://api.anthropic.com/v1/messages")!
}

/// OpenAI Chat Completions API. Auth: `Authorization: Bearer <key>`.
enum OpenAIAPI {
    static let modelsURL = URL(string: "https://api.openai.com/v1/models")!
    static let chatCompletionsURL = URL(string: "https://api.openai.com/v1/chat/completions")!
}

/// xAI Grok API — OpenAI-compatible wire format. Auth: `Authorization: Bearer <key>`.
enum GrokAPI {
    static let modelsURL = URL(string: "https://api.x.ai/v1/models")!
    static let chatCompletionsURL = URL(string: "https://api.x.ai/v1/chat/completions")!
}

/// Google Gemini (Generative Language) API. Auth: `x-goog-api-key: <key>`.
/// Generation targets a model-scoped `:generateContent` path.
enum GeminiAPI {
    static let modelsURL = URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!

    static func generateContentURL(model: String) -> URL {
        URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
    }
}
