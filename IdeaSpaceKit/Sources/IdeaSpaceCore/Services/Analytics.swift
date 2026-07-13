import Foundation
import os

// Privacy rule (design §12): events carry NO user content, ever.

public struct AnalyticsEvent: Sendable, Equatable {
    public var name: String
    public var properties: [String: String]

    public init(_ name: String, _ properties: [String: String] = [:]) {
        self.name = name
        self.properties = properties
    }

    public static func captureCreated(modality: IdeaSource) -> Self {
        .init("capture_created", ["modality": modality.rawValue])
    }
    public static func ideaTriaged(destination: String) -> Self {
        .init("idea_triaged", ["destination": destination])
    }
    public static func planGenerated(origin: PlanOrigin, complexity: Complexity, accepted: Bool) -> Self {
        .init("plan_generated", [
            "engine": origin.rawValue,
            "complexity": complexity.rawValue,
            "accepted": String(accepted),
        ])
    }
    public static func planAssessed(sufficient: Bool, questionCount: Int) -> Self {
        .init("plan_assessed", [
            "sufficient": String(sufficient),
            "question_count": String(questionCount),
        ])
    }
    public static func planClarified(answeredCount: Int) -> Self {
        .init("plan_clarified", ["answered_count": String(answeredCount)])
    }
    public static func stepCompleted() -> Self { .init("step_completed") }
    public static func projectCompleted() -> Self { .init("project_completed") }
    public static func trialStarted() -> Self { .init("trial_started") }
    public static func paywallViewed() -> Self { .init("paywall_viewed") }
    public static func subscribed(plan: String) -> Self { .init("subscribed", ["plan": plan]) }
    public static func adImpression(surface: AdSurface) -> Self {
        .init("ad_impression", ["surface": surface.rawValue])
    }
}

public protocol Analytics: Sendable {
    func track(_ event: AnalyticsEvent)
}

/// Debug builds: logs to the console. Swap for a TelemetryDeck adapter once
/// an app ID exists — the protocol is the seam.
public struct ConsoleAnalytics: Analytics {
    private static let logger = Logger(subsystem: "com.lukesmith.ideaspace", category: "analytics")
    public init() {}
    public func track(_ event: AnalyticsEvent) {
        Self.logger.info("\(event.name, privacy: .public) \(event.properties.description, privacy: .public)")
    }
}

public struct NoopAnalytics: Analytics {
    public init() {}
    public func track(_ event: AnalyticsEvent) {}
}
