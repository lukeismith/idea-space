import Foundation

/// Wire transport for the OpenAI Chat Completions format, shared verbatim by
/// OpenAI and xAI Grok (Grok's API is OpenAI-compatible). Differs only by base
/// URL, model id, and the max-tokens field name — passed in by each generator.
///
/// Structured output uses `response_format: {type: "json_schema", json_schema:
/// {name, strict: true, schema}}`. With STRICT schemas the API requires every
/// object to set `additionalProperties: false` and to list ALL of its
/// properties in `required`; genuinely optional fields (a step's `detail` /
/// `effortMinutes`, a question's `placeholder`) are therefore modeled as
/// nullable unions (`["string", "null"]`) that are still "required". The model
/// returns the JSON as a string in `choices[0].message.content`, which we parse.
struct OpenAICompatibleTransport: CloudPlanTransport {
    let modelID: String
    let endpoint: URL
    /// "max_completion_tokens" for modern OpenAI models; "max_tokens" for xAI.
    let maxTokensField: String
    let session: URLSession

    func fetchJSON(
        apiKey: String,
        system: String,
        userPrompt: String,
        kind: CloudSchemaKind
    ) async throws -> [String: Any] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body(system: system, userPrompt: userPrompt, kind: kind))

        let data = try await CloudHTTP.performRaw(request, session: session)
        return try Self.unwrap(data)
    }

    private func body(system: String, userPrompt: String, kind: CloudSchemaKind) -> [String: Any] {
        [
            "model": modelID,
            maxTokensField: 4096,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": userPrompt],
            ],
            "response_format": [
                "type": "json_schema",
                "json_schema": [
                    "name": kind.schemaName,
                    "strict": true,
                    "schema": Self.schema(for: kind),
                ],
            ],
        ]
    }

    /// `choices[0].message.content` is the schema-conforming JSON as a string.
    static func unwrap(_ data: Data) throws -> [String: Any] {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = root["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String,
            let contentData = content.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: contentData) as? [String: Any]
        else {
            throw PlanGenerationError.generationFailed("unparseable OpenAI-format response")
        }
        return object
    }

    // MARK: - Strict JSON schemas

    private static func schema(for kind: CloudSchemaKind) -> [String: Any] {
        switch kind {
        case .assessment: return assessmentSchema
        case .plan: return planSchema
        }
    }

    /// Mirrors `PlanAssessment`; `placeholder` nullable-but-required per strict rules.
    private static var assessmentSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "properties": [
                "isSufficient": ["type": "boolean"],
                "questions": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "properties": [
                            "prompt": ["type": "string"],
                            "placeholder": ["type": ["string", "null"]],
                        ],
                        "required": ["prompt", "placeholder"],
                    ],
                ],
            ],
            "required": ["isSufficient", "questions"],
        ]
    }

    /// Mirrors `PlanDraft`; `detail`/`effortMinutes` nullable-but-required.
    private static var planSchema: [String: Any] {
        [
            "type": "object",
            "additionalProperties": false,
            "properties": [
                "title": ["type": "string"],
                "complexity": ["type": "string", "enum": ["simple", "complex"]],
                "milestones": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "additionalProperties": false,
                        "properties": [
                            "title": ["type": "string"],
                            "steps": [
                                "type": "array",
                                "items": [
                                    "type": "object",
                                    "additionalProperties": false,
                                    "properties": [
                                        "title": ["type": "string"],
                                        "detail": ["type": ["string", "null"]],
                                        "effortMinutes": ["type": ["integer", "null"]],
                                    ],
                                    "required": ["title", "detail", "effortMinutes"],
                                ],
                            ],
                        ],
                        "required": ["title", "steps"],
                    ],
                ],
                "materials": ["type": "array", "items": ["type": "string"]],
                "confidence": ["type": "number"],
            ],
            "required": ["title", "complexity", "milestones", "materials", "confidence"],
        ]
    }
}

/// Cloud planner backed by the user's own OpenAI API key. Same `.cloud` origin,
/// `PlanContextGate`, `DraftValidator`, and router contract as every other
/// backend — see `CloudPlanEngine`.
public struct OpenAIPlanGenerator: PlanGenerating {
    /// The frozen model pinned for cloud planning (review each provider release
    /// cycle — see `docs/model-routing.md`).
    public static let modelID = "gpt-5.6-terra"

    public let origin: PlanOrigin = .cloud
    public var backendID: ModelBackendID? { .openAI }

    private let engine: CloudPlanEngine

    public init(store: any CredentialStoring = KeychainCredentialStore(), session: URLSession = .shared) {
        engine = CloudPlanEngine(
            backendID: .openAI,
            credentialKey: .openAIAPIKey,
            progressProviderName: "OpenAI",
            store: store,
            transport: OpenAICompatibleTransport(
                modelID: Self.modelID,
                endpoint: OpenAIAPI.chatCompletionsURL,
                maxTokensField: "max_completion_tokens",
                session: session
            )
        )
    }

    public var isAvailable: Bool { engine.isAvailable }

    public func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        try await engine.assessContext(for: idea)
    }

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        try await engine.estimateComplexity(for: idea)
    }

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        try await engine.generatePlan(for: idea, complexity: complexity, onProgress: nil)
    }

    public func generatePlan(
        for idea: IdeaContext,
        complexity: Complexity,
        onProgress: PlanGenerationProgressHandler?
    ) async throws -> PlanDraft {
        try await engine.generatePlan(for: idea, complexity: complexity, onProgress: onProgress)
    }
}

/// Cloud planner backed by the user's own xAI (Grok) API key. Shares the
/// OpenAI-compatible wire core; only the endpoint, model id, and max-tokens
/// field differ.
public struct GrokPlanGenerator: PlanGenerating {
    /// The frozen model pinned for cloud planning (review each provider release
    /// cycle — see `docs/model-routing.md`).
    public static let modelID = "grok-4.5"

    public let origin: PlanOrigin = .cloud
    public var backendID: ModelBackendID? { .grok }

    private let engine: CloudPlanEngine

    public init(store: any CredentialStoring = KeychainCredentialStore(), session: URLSession = .shared) {
        engine = CloudPlanEngine(
            backendID: .grok,
            credentialKey: .grokAPIKey,
            progressProviderName: "Grok",
            store: store,
            transport: OpenAICompatibleTransport(
                modelID: Self.modelID,
                endpoint: GrokAPI.chatCompletionsURL,
                maxTokensField: "max_tokens",
                session: session
            )
        )
    }

    public var isAvailable: Bool { engine.isAvailable }

    public func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        try await engine.assessContext(for: idea)
    }

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        try await engine.estimateComplexity(for: idea)
    }

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        try await engine.generatePlan(for: idea, complexity: complexity, onProgress: nil)
    }

    public func generatePlan(
        for idea: IdeaContext,
        complexity: Complexity,
        onProgress: PlanGenerationProgressHandler?
    ) async throws -> PlanDraft {
        try await engine.generatePlan(for: idea, complexity: complexity, onProgress: onProgress)
    }
}
