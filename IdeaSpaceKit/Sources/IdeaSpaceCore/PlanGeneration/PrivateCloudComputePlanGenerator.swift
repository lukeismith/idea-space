import Foundation

/// Honest stub for Apple Private Cloud Compute (contract v4). PCC would let the
/// system escalate a request from the small on-device model to a larger
/// Apple-hosted model under the same privacy guarantees — but the public API to
/// target it does not exist yet, so this generator is ALWAYS unavailable and
/// every method throws `.modelUnavailable`. It carries `backendID
/// .privateCloudCompute` so the router and UI can name it truthfully, and shares
/// `origin .foundationModel` with the on-device path (a PCC draft is an Apple
/// foundation-model draft, and consumes the Basic AI cap the same way).
///
/// To enable it when Apple ships support:
///   1. Join the paid Apple Developer Program (a personal team cannot sign the
///      server-model / PCC entitlement).
///   2. Add the PCC / server-model entitlement to `project.yml` and adopt the
///      FoundationModels server-model SDK surface once it is public.
///   3. Replace `isAvailable` with a real capability probe and implement the
///      three methods against that SDK — the router already prefers PCC over the
///      on-device model when both are available (composition order
///      `[claude, pcc, onDevice, template]`).
public struct PrivateCloudComputePlanGenerator: PlanGenerating {
    public let origin: PlanOrigin = .foundationModel
    public var backendID: ModelBackendID? { .privateCloudCompute }

    public init() {}

    /// Always false until the entitlement and SDK exist (see the doc comment).
    public var isAvailable: Bool { false }

    public func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        throw PlanGenerationError.modelUnavailable
    }

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        throw PlanGenerationError.modelUnavailable
    }

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        throw PlanGenerationError.modelUnavailable
    }
}
