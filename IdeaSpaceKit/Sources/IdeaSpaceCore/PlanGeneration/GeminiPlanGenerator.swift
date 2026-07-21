import Foundation

/// Wire transport for Google's Gemini `generateContent` API. Structured output
/// uses `generationConfig.responseMimeType = "application/json"` plus a
/// `responseSchema` in Gemini's OpenAPI-style dialect — note the differences
/// from OpenAI's strict schema: there is NO `additionalProperties` key, and
/// optional fields are expressed with `nullable: true` (and simply left out of
/// `required`) rather than nullable type unions. The model returns the JSON as
/// text in `candidates[0].content.parts[0].text`, which we parse. Auth is the
/// `x-goog-api-key` header.
struct GeminiTransport: CloudPlanTransport {
    let modelID: String
    let session: URLSession

    func fetchJSON(
        apiKey: String,
        system: String,
        userPrompt: String,
        kind: CloudSchemaKind
    ) async throws -> [String: Any] {
        var request = URLRequest(url: GeminiAPI.generateContentURL(model: modelID))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body(system: system, userPrompt: userPrompt, kind: kind))

        let data = try await CloudHTTP.performRaw(request, session: session)
        return try Self.unwrap(data)
    }

    private func body(system: String, userPrompt: String, kind: CloudSchemaKind) -> [String: Any] {
        [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": userPrompt]]]],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": Self.schema(for: kind),
            ],
        ]
    }

    /// `candidates[0].content.parts[0].text` is the schema-conforming JSON.
    static func unwrap(_ data: Data) throws -> [String: Any] {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let candidates = root["candidates"] as? [[String: Any]],
            let content = candidates.first?["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]],
            let text = parts.first?["text"] as? String,
            let textData = text.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: textData) as? [String: Any]
        else {
            throw PlanGenerationError.generationFailed("unparseable Gemini response")
        }
        return object
    }

    // MARK: - OpenAPI-style response schemas

    private static func schema(for kind: CloudSchemaKind) -> [String: Any] {
        switch kind {
        case .assessment: return assessmentSchema
        case .plan: return planSchema
        }
    }

    /// Mirrors `PlanAssessment`; `placeholder` is optional (nullable, absent from `required`).
    private static var assessmentSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "isSufficient": ["type": "boolean"],
                "questions": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "prompt": ["type": "string"],
                            "placeholder": ["type": "string", "nullable": true],
                        ],
                        "required": ["prompt"],
                    ],
                ],
            ],
            "required": ["isSufficient", "questions"],
        ]
    }

    /// Mirrors `PlanDraft`; `detail`/`effortMinutes` optional (nullable, absent from `required`).
    private static var planSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "title": ["type": "string"],
                "complexity": ["type": "string", "enum": ["simple", "complex"]],
                "milestones": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "title": ["type": "string"],
                            "steps": [
                                "type": "array",
                                "items": [
                                    "type": "object",
                                    "properties": [
                                        "title": ["type": "string"],
                                        "detail": ["type": "string", "nullable": true],
                                        "effortMinutes": ["type": "integer", "nullable": true],
                                    ],
                                    "required": ["title"],
                                ],
                            ],
                        ],
                        "required": ["title", "steps"],
                    ],
                ],
                "materials": ["type": "array", "items": ["type": "string"]],
                "confidence": ["type": "number"],
            ],
            "required": ["title", "milestones"],
        ]
    }
}

/// Cloud planner backed by the user's own Google Gemini API key. Same `.cloud`
/// origin, `PlanContextGate`, `DraftValidator`, and router contract as every
/// other backend — see `CloudPlanEngine`.
public struct GeminiPlanGenerator: PlanGenerating {
    /// The frozen model pinned for cloud planning — current stable flagship
    /// (review each provider release cycle — see `docs/model-routing.md`).
    public static let modelID = "gemini-3.5-flash"

    public let origin: PlanOrigin = .cloud
    public var backendID: ModelBackendID? { .gemini }

    private let engine: CloudPlanEngine

    public init(store: any CredentialStoring = KeychainCredentialStore(), session: URLSession = .shared) {
        engine = CloudPlanEngine(
            backendID: .gemini,
            credentialKey: .geminiAPIKey,
            progressProviderName: "Google Gemini",
            store: store,
            transport: GeminiTransport(modelID: Self.modelID, session: session)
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
