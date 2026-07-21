import Foundation

/// Which structured payload a cloud request must produce. Each provider transport
/// renders the matching schema in its own dialect (OpenAI strict JSON Schema,
/// Gemini OpenAPI-style responseSchema).
enum CloudSchemaKind: Sendable {
    case assessment
    case plan

    /// Stable schema/tool name — mirrors the Claude tool names so all backends
    /// speak the same vocabulary.
    var schemaName: String {
        switch self {
        case .assessment: return "record_assessment"
        case .plan: return "record_plan"
        }
    }
}

/// The per-provider wire seam. A transport builds the request body (with the
/// right schema for `kind`), performs ONE authenticated call, and unwraps its
/// provider envelope down to the inner model JSON object. It owns nothing about
/// the two-phase flow — `CloudPlanEngine` does.
protocol CloudPlanTransport: Sendable {
    func fetchJSON(
        apiKey: String,
        system: String,
        userPrompt: String,
        kind: CloudSchemaKind
    ) async throws -> [String: Any]
}

/// Shared 200-or-throw HTTP hop for every API-key cloud transport. Maps HTTP and
/// transport failures to `PlanGenerationError` exactly as the Claude path does:
/// 401/403 → `.modelUnavailable`, cancellation → `.cancelled`, everything else
/// (timeout, 5xx, transport) → `.generationFailed`. Never logs the key or body.
enum CloudHTTP {
    static func performRaw(_ request: URLRequest, session: URLSession) async throws -> Data {
        try Task.checkCancellation()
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
            throw mapError(error)
        }
    }

    static func mapError(_ error: Error) -> PlanGenerationError {
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError, urlError.code == .cancelled { return .cancelled }
        return .generationFailed(String(describing: error))
    }
}

/// The engine every API-key cloud generator (OpenAI, Grok, Gemini) shares. It
/// owns the two-phase orchestration that MUST stay identical to the Claude path
/// so backend choice can never change founder-critical behavior:
///
/// - `assessContext` runs the deterministic `PlanContextGate` on top of the
///   model's verdict — a bare-title idea forces clarifying questions regardless
///   of what the model says (the model's own questions when it produced any,
///   else the canned DIY fallback). A model failure degrades to "sufficient" so
///   assessment can never block the draft path.
/// - `estimateComplexity` is a cheap on-device heuristic — no API call — so the
///   cloud and template backends size a project the same way.
/// - `generatePlan` reports two staged progress updates, and every draft is run
///   through the SAME `DraftValidator` as on-device, so an off-spec response can
///   never reach the store unvalidated.
///
/// Money-path invariant: `origin` is `.cloud`, so accepting a draft consumes the
/// Basic AI cap via `EntitlementService.planConsumesAICap` — this engine never
/// touches the ledger itself.
struct CloudPlanEngine: Sendable {
    let backendID: ModelBackendID
    let credentialKey: CredentialKey
    /// Woven into stage-1 progress copy: "Sending your idea to <name>".
    let progressProviderName: String
    let store: any CredentialStoring
    let transport: any CloudPlanTransport

    /// The prompt register for this backend, derived from `backendID` so a new
    /// cloud backend can never forget to pick one. Every cloud backend is a
    /// capable model, so this resolves to `.frontier`.
    private var tier: PromptTier { PromptTier(backendID: backendID) }

    /// The stored key, or nil when disconnected/empty. Every network path guards
    /// on this so a missing key is a clean `.modelUnavailable`, never a request.
    private var apiKey: String? {
        guard let key = store.read(credentialKey), !key.isEmpty else { return nil }
        return key
    }

    var isAvailable: Bool { apiKey != nil }

    // MARK: - Phase 1: assessment

    func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        let sufficient = PlanAssessment(isSufficient: true, questions: [])
        guard let key = apiKey else { return sufficient }

        // A model failure degrades to "sufficient" — assessment never blocks the
        // draft path (matching the on-device and Claude generators).
        let modelAssessment = try? await requestAssessment(apiKey: key, for: idea)

        // Backend-independent gate: a bare-title idea forces questions regardless
        // of the model's verdict. Serve the model's questions if it produced any,
        // else the canned DIY fallback.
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

    private func requestAssessment(apiKey: String, for idea: IdeaContext) async throws -> PlanAssessment {
        let system = PromptBuilder.instructions(for: idea.profile, tier: tier)
            + "\nJudge only. Report your verdict in the required JSON structure — do not write the plan."
        let object = try await transport.fetchJSON(
            apiKey: apiKey,
            system: system,
            userPrompt: PromptBuilder.assessmentPrompt(for: idea, tier: tier),
            kind: .assessment
        )
        let payload = try Self.decode(object, as: CloudAssessmentPayload.self)
        let questions = payload.questions.map {
            ClarifyingQuestion(prompt: $0.prompt, placeholder: $0.placeholder)
        }
        return PlanAssessment(isSufficient: payload.isSufficient, questions: questions)
    }

    // MARK: - Complexity

    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        guard isAvailable else { throw PlanGenerationError.modelUnavailable }
        return TemplatePlanGenerator.heuristicComplexity(for: idea)
    }

    // MARK: - Phase 2: generation

    func generatePlan(
        for idea: IdeaContext,
        complexity: Complexity,
        onProgress: PlanGenerationProgressHandler?
    ) async throws -> PlanDraft {
        guard let key = apiKey else { throw PlanGenerationError.modelUnavailable }

        onProgress?(PlanGenerationProgress(
            stageIndex: 1, stageCount: 2,
            stageDescription: "Sending your idea to \(progressProviderName)"
        ))

        let system = PromptBuilder.instructions(for: idea.profile, tier: tier)
            + "\nReturn the plan ONLY as JSON conforming to the required structure — a complete, schema-conforming plan."
        let object = try await transport.fetchJSON(
            apiKey: key,
            system: system,
            userPrompt: PromptBuilder.planPrompt(for: idea, complexity: complexity, tier: tier),
            kind: .plan
        )

        onProgress?(PlanGenerationProgress(
            stageIndex: 2, stageCount: 2, stageDescription: "Shaping the plan"
        ))

        let payload = try Self.decode(object, as: CloudPlanPayload.self)
        let validated = DraftValidator.validate(payload.toDraft(requested: complexity))
        return PlanDraftPolicy.applySparsePolicy(validated, for: idea)
    }

    // MARK: - Decoding

    /// Re-serializes the inner JSON object and decodes it into `T`. An off-shape
    /// payload surfaces as `.generationFailed` — an invalid draft is never
    /// returned.
    private static func decode<T: Decodable>(_ object: [String: Any], as type: T.Type) throws -> T {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else {
            throw PlanGenerationError.generationFailed("unserializable model JSON")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw PlanGenerationError.generationFailed("malformed model JSON")
        }
    }
}

// MARK: - Shared payload decoding

/// Mirrors `PlanAssessment`. Shared by every cloud backend because the schemas
/// they declare all produce this shape.
struct CloudAssessmentPayload: Decodable {
    var isSufficient: Bool
    var questions: [Question]

    struct Question: Decodable {
        var prompt: String
        var placeholder: String?
    }
}

/// Mirrors `PlanDraft` (title, complexity, milestones[{title, steps[{title,
/// detail?, effortMinutes?}]}], materials, confidence). Shared decode target for
/// every cloud backend's structured response.
struct CloudPlanPayload: Decodable {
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
