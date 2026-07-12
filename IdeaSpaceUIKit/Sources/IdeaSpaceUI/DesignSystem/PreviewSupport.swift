#if DEBUG
import SwiftData
import SwiftUI
import IdeaSpaceCore

/// Shared preview fixtures. Models are created in an in-memory container via
/// `Persistence.modelContainer(inMemory: true)` so previews exercise the real
/// SwiftData types the feature waves will pass in.
@MainActor
enum PreviewSampleData {

    /// A complex, milestone-shaped project mid-flight: the first milestone is
    /// fully checked (so it dims), and the second milestone's second task is the
    /// highlighted next action.
    static func kitchenProject() -> (ModelContainer, Project, highlighted: UUID) {
        let container = try! Persistence.modelContainer(inMemory: true)
        let context = container.mainContext

        let project = Project(title: "Redo the kitchen", domainTag: "diy")
        context.insert(project)

        func milestone(_ title: String, _ order: Int) -> PlanNode {
            let node = PlanNode(title: title, kind: .milestone, orderIndex: order)
            node.project = project
            context.insert(node)
            return node
        }

        func task(
            _ title: String,
            under parent: PlanNode,
            order: Int,
            done: Bool = false,
            effort: Int? = nil
        ) -> PlanNode {
            let node = PlanNode(title: title, kind: .task, orderIndex: order)
            node.parent = parent
            node.project = project
            node.isComplete = done
            node.completedAt = done ? .now : nil
            node.effortMinutes = effort
            context.insert(node)
            return node
        }

        let demo = milestone("Demo & prep", 0)
        _ = task("Clear the counters", under: demo, order: 0, done: true, effort: 20)
        _ = task("Protect the floors", under: demo, order: 1, done: true, effort: 15)

        let cabinets = milestone("Cabinets", 1)
        _ = task("Measure every opening", under: cabinets, order: 0, done: true, effort: 30)
        let nextAction = task("Order the new doors", under: cabinets, order: 1, effort: 45)
        _ = task("Install hardware", under: cabinets, order: 2, effort: 60)

        let paint = milestone("Paint", 2)
        _ = task("Prime the walls", under: paint, order: 0, effort: 90)
        _ = task("Two finish coats", under: paint, order: 1, effort: 120)

        return (container, project, nextAction.id)
    }

    /// A flat checklist (a tree of depth one) — the "simple" plan shape.
    static func flatChecklist() -> (ModelContainer, Project) {
        let container = try! Persistence.modelContainer(inMemory: true)
        let context = container.mainContext

        let project = Project(title: "Paint the bedroom wall", domainTag: "diy")
        context.insert(project)

        let steps = [
            ("Wash and sand the wall", true, 30),
            ("Tape the trim", true, 20),
            ("Cut in the edges", false, 25),
            ("Roll the first coat", false, 40),
            ("Roll the second coat", false, 40),
        ]
        for (index, step) in steps.enumerated() {
            let node = PlanNode(title: step.0, kind: .task, orderIndex: index)
            node.project = project
            node.isComplete = step.1
            node.completedAt = step.1 ? .now : nil
            node.effortMinutes = step.2
            context.insert(node)
        }

        return (container, project)
    }

    /// An `AppEnvironment` wired for Basic-with-ads so `AdSlotView` actually
    /// renders (the production stub keeps ads off).
    static func adsOnEnvironment() -> AppEnvironment {
        let env = AppEnvironment.preview()
        env.entitlements = DebugBasicEntitlements()
        env.adProvider = DebugHouseAdProvider()
        return env
    }
}

@MainActor
@Observable
final class DebugBasicEntitlements: EntitlementProviding {
    var entitlement: Entitlement { .basic }
    var adsEnabled: Bool { true }
    var activeProjectLimit: Int? { EntitlementLimits.basicActiveProjectLimit }
    func canGenerateAIPlan(in context: ModelContext) -> Bool { false }
    func recordAIPlanGeneration(in context: ModelContext) {}
    func remainingAIPlans(in context: ModelContext) -> Int? { 0 }
    func refresh() async {}
}

@MainActor
final class DebugHouseAdProvider: AdProviding {
    func banner(for surface: AdSurface) -> AnyView? { AnyView(HouseAdBanner()) }
}
#endif
