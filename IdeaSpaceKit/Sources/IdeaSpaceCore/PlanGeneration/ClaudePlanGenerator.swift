import Foundation

/// Cloud planner backed by the user's own Anthropic API key (contract v4). Only
/// explicit plan generation ever leaves the device; the deterministic
/// `PlanContextGate` still governs sparse-context clarification exactly as it
/// does on-device, so that founder-critical behavior is backend-independent.
///
/// Every draft is run through the SAME `DraftValidator` as the on-device path,
/// so an off-spec model response can never reach the store unvalidated.
///
/// Money-path invariant: a `.cloud` draft consumes the Basic AI cap on
/// acceptance, keyed on `origin` via `EntitlementService.planConsumesAICap` —
/// this generator never touches the ledger itself.
public struct ClaudePlanGenerator: PlanGenerating {
    /// The frozen model the tech lead pinned for v1 cloud planning.
    public static let modelID = "claude-sonnet-5"

    public let origin: PlanOrigin = .cloud
    public var backendID: ModelBackendID? { .claude }

    private let store: any CredentialStoring
    private let session: URLSession

    /// Claude is a capable model, so it gets the `.frontier` prompt register.
    /// Derived from `backendID` so future backends can't forget to pick a tier.
    private let tier = PromptTier(backendID: .claude)

    public init(store: any CredentialStoring = KeychainCredentialStore(), session: URLSession = .shared) {
        self.store = store
        self.session = session
    }

    /// Available iff the user has connected a key.
    public var isAvailable: Bool {
        guard let key = store.read(.anthropicAPIKey) else { return false }
        return !key.isEmpty
    }

    // MARK: - Phase 1: assessment

    public func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        let sufficient = PlanAssessment(isSufficient: true, questions: [])
        guard isAvailable else { return sufficient }

        // Ask Claude to judge sufficiency and, if needed, propose questions. A
        // failure degrades to "sufficient" so assessment can never block the
        // draft path (matching the on-device generator).
        let modelAssessment = try? await requestAssessment(for: idea)

        // Backend-independent gate: a bare-title idea forces questions
        // regardless of the model's verdict. When the gate fires we serve the
        // model's questions if it produced any, else the canned DIY fallback —
        // so the user is never left with an unplannable blank.
        if PlanContextGate.requiresClarification(idea) {
            let modelQuestions = (modelAssessment?.isSufficient == false)
                ? (modelAssessment?.questions ?? [])
                : []
            return PlanContextGate.sanitizingInventedNumbers(
                in: PlanAssessment(
                    isSufficient: false,
                    questions: PlanContextGate.resolvedQuestions(fromModel: modelQuestions)
                ),
                for: idea
            )
        }

        guard let assessment = modelAssessment else { return sufficient }
        if assessment.isSufficient || assessment.questions.isEmpty { return sufficient }
        return PlanContextGate.sanitizingInventedNumbers(in: assessment, for: idea)
    }

    private func requestAssessment(for idea: IdeaContext) async throws -> PlanAssessment {
        let system = PromptBuilder.instructions(for: idea.profile, tier: tier)
            + "\nJudge only. Report your verdict by calling the record_assessment tool — do not write the plan."
        let body = requestBody(
            system: system,
            userPrompt: PromptBuilder.assessmentPrompt(for: idea, tier: tier),
            tool: Self.assessmentTool
        )
        let data = try await send(body: body)
        let input: ClaudeAssessmentInput = try decodeToolInput(from: data)
        let questions = input.questions.map {
            ClarifyingQuestion(prompt: $0.prompt, placeholder: $0.placeholder)
        }
        return PlanAssessment(isSufficient: input.isSufficient, questions: questions)
    }

    // MARK: - Complexity

    /// Cheap local heuristic — no API call. Reuses the same multi-room /
    /// structural signal as the template engine so both backends size a project
    /// the same way.
    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        guard isAvailable else { throw PlanGenerationError.modelUnavailable }
        return TemplatePlanGenerator.heuristicComplexity(for: idea)
    }

    // MARK: - Phase 2: generation

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        try await generatePlan(for: idea, complexity: complexity, onProgress: nil)
    }

    /// Contract v3 entry point and the REAL generation path. Reports two stages
    /// across a single API call so the overlay can show determinate progress.
    public func generatePlan(
        for idea: IdeaContext,
        complexity: Complexity,
        onProgress: PlanGenerationProgressHandler?
    ) async throws -> PlanDraft {
        guard isAvailable else { throw PlanGenerationError.modelUnavailable }

        onProgress?(PlanGenerationProgress(
            stageIndex: 1, stageCount: 2, stageDescription: "Sending your idea to Claude"
        ))

        let system = PromptBuilder.instructions(for: idea.profile, tier: tier)
            + "\nReturn the plan ONLY by calling the record_plan tool with a complete, schema-conforming plan."
        let body = requestBody(
            system: system,
            userPrompt: PromptBuilder.planPrompt(for: idea, complexity: complexity, tier: tier),
            tool: Self.planTool
        )
        let data = try await send(body: body)

        onProgress?(PlanGenerationProgress(
            stageIndex: 2, stageCount: 2, stageDescription: "Shaping the plan"
        ))

        let input: ClaudePlanInput = try decodeToolInput(from: data)
        let validated = DraftValidator.validate(input.toDraft(requested: complexity))
        return PlanDraftPolicy.applySparsePolicy(validated, for: idea)
    }

    // MARK: - Networking

    /// Performs one Messages API call and returns the raw 200 body. Maps
    /// 401/403 → `.modelUnavailable`, cancellation → `.cancelled`, and every
    /// other failure (timeout, 5xx, transport) → `.generationFailed`. Never logs
    /// the API key or the idea content.
    private func send(body: [String: Any]) async throws -> Data {
        try Task.checkCancellation()
        guard let key = store.read(.anthropicAPIKey), !key.isEmpty else {
            throw PlanGenerationError.modelUnavailable
        }

        var request = URLRequest(url: ClaudeAPI.messagesURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(ClaudeAPI.version, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw PlanGenerationError.generationFailed("no HTTP response")
            }
            switch http.statusCode {
            case 200:
                return data
            case 401, 403:
                throw PlanGenerationError.modelUnavailable
            default:
                throw PlanGenerationError.generationFailed("HTTP \(http.statusCode)")
            }
        } catch let error as PlanGenerationError {
            throw error
        } catch {
            throw Self.planError(from: error)
        }
    }

    private static func planError(from error: Error) -> PlanGenerationError {
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError, urlError.code == .cancelled { return .cancelled }
        return .generationFailed(String(describing: error))
    }

    /// Pulls the first `tool_use` block's `input` out of a Messages response and
    /// decodes it into `T`. A missing tool_use block (e.g. a refusal or a bare
    /// text answer) or an off-shape input surfaces as `.generationFailed` — an
    /// invalid draft is never returned.
    private func decodeToolInput<T: Decodable>(from data: Data) throws -> T {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let content = root["content"] as? [[String: Any]]
        else {
            throw PlanGenerationError.generationFailed("unparseable response")
        }
        guard
            let toolUse = content.first(where: { ($0["type"] as? String) == "tool_use" }),
            let input = toolUse["input"] as? [String: Any],
            let inputData = try? JSONSerialization.data(withJSONObject: input)
        else {
            throw PlanGenerationError.generationFailed("no tool_use block in response")
        }
        do {
            return try JSONDecoder().decode(T.self, from: inputData)
        } catch {
            throw PlanGenerationError.generationFailed("malformed tool input")
        }
    }

    // MARK: - Request body

    private func requestBody(system: String, userPrompt: String, tool: [String: Any]) -> [String: Any] {
        let toolName = (tool["name"] as? String) ?? ""
        return [
            "model": Self.modelID,
            "max_tokens": 4096,
            // Forced tool use is incompatible with extended thinking; disabling
            // it keeps the JSON-extraction path deterministic and cheap.
            "thinking": ["type": "disabled"],
            "system": system,
            "messages": [["role": "user", "content": userPrompt]],
            "tools": [tool],
            "tool_choice": ["type": "tool", "name": toolName],
        ]
    }

    // MARK: - Tool schemas

    /// Mirrors `PlanAssessment`. Computed (not stored) so the JSON dictionary is
    /// never shared mutable state under Swift 6 strict concurrency.
    private static var assessmentTool: [String: Any] {
        [
        "name": "record_assessment",
        "description": "Record whether the project description is sufficient to write an executable plan, and any clarifying questions.",
        "input_schema": [
            "type": "object",
            "properties": [
                "isSufficient": [
                    "type": "boolean",
                    "description": "True when the idea already carries enough concrete facts to draft an executable plan.",
                ],
                "questions": [
                    "type": "array",
                    "description": "Empty when sufficient; otherwise up to three short questions, each requesting one specific missing fact.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "prompt": ["type": "string"],
                            "placeholder": ["type": "string"],
                        ],
                        "required": ["prompt"],
                    ],
                ],
            ],
            "required": ["isSufficient", "questions"],
        ],
        ]
    }

    /// Mirrors `PlanDraft` (title, complexity, milestones[{title, steps[{title,
    /// detail?, effortMinutes?}]}], materials, confidence). Computed for the same
    /// concurrency reason as `assessmentTool`.
    private static var planTool: [String: Any] {
        [
        "name": "record_plan",
        "description": "Record the actionable project plan.",
        "input_schema": [
            "type": "object",
            "properties": [
                "title": ["type": "string"],
                "complexity": ["type": "string", "enum": ["simple", "complex"]],
                "milestones": [
                    "type": "array",
                    "description": "One milestone (empty title) renders a flat checklist; two to five render a milestone plan.",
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
                                        "detail": ["type": "string"],
                                        "effortMinutes": ["type": "integer"],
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
        ],
        ]
    }
}

// MARK: - Tool input decoding

private struct ClaudeAssessmentInput: Decodable {
    var isSufficient: Bool
    var questions: [Question]

    struct Question: Decodable {
        var prompt: String
        var placeholder: String?
    }
}

private struct ClaudePlanInput: Decodable {
    var title: String
    var complexity: String?
    var milestones: [Milestone]
    var materials: [String]?
    var confidence: Double?

    struct Milestone: Decodable {
        var title: String?
        var steps: [Step]
    }

    struct Step: Decodable {
        var title: String
        var detail: String?
        var effortMinutes: Int?
    }

    /// The requested complexity is authoritative (the prompt was shaped for it);
    /// `DraftValidator` has the final word on structure regardless.
    func toDraft(requested: Complexity) -> PlanDraft {
        let mapped = milestones.map { milestone in
            DraftMilestone(
                title: milestone.title ?? "",
                steps: milestone.steps.map {
                    DraftStep(title: $0.title, detail: $0.detail, effortMinutes: $0.effortMinutes)
                }
            )
        }
        return PlanDraft(
            title: title,
            complexity: requested,
            milestones: mapped,
            materials: materials ?? [],
            origin: .cloud,
            confidence: confidence ?? 0.85
        )
    }
}
