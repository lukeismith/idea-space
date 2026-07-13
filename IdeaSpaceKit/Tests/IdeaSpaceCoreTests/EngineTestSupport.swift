import Foundation
import SwiftData
@testable import IdeaSpaceCore

// Shared builders for engine tests. Graphs are assembled inside an in-memory
// ModelContext (the pattern SchemaSmokeTests proves) so SwiftData maintains
// the parent/children/project inverse relationships the engines read.

enum EngineTestSupport {
    static func makeContext() throws -> ModelContext {
        let container = try Persistence.modelContainer(inMemory: true)
        return ModelContext(container)
    }

    @discardableResult
    static func addProject(
        _ context: ModelContext,
        title: String = "Project",
        status: ProjectStatus = .active,
        createdAt: Date = .now,
        completedAt: Date? = nil
    ) -> Project {
        let project = Project(title: title)
        context.insert(project)
        project.status = status
        project.createdAt = createdAt
        project.completedAt = completedAt
        return project
    }

    @discardableResult
    static func addNode(
        _ context: ModelContext,
        project: Project,
        title: String,
        kind: NodeKind = .task,
        orderIndex: Int = 0,
        parent: PlanNode? = nil,
        isComplete: Bool = false,
        completedAt: Date? = nil,
        pinned: Bool = false
    ) -> PlanNode {
        let node = PlanNode(title: title, kind: kind, orderIndex: orderIndex)
        context.insert(node)
        node.project = project
        node.parent = parent
        node.isComplete = isComplete
        node.completedAt = completedAt
        node.isPinnedNextAction = pinned
        return node
    }
}

// A Gregorian calendar pinned to a fixed UTC offset — no DST tables, so day
// boundaries are exactly `offsetHours` from UTC in every test.
func fixedCalendar(offsetHours: Int) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: offsetHours * 3600)!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

/// An absolute instant expressed as a UTC wall-clock time.
func utcInstant(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    return utc.date(from: DateComponents(
        year: year, month: month, day: day, hour: hour, minute: minute
    ))!
}
