import Foundation
import SwiftData

public enum Persistence {
    public static let appGroupID = "group.com.lukesmith.ideaspace"

    /// CloudKit sync is flag-gated OFF until an Apple Developer team is
    /// configured (design §3); flip to .automatic once iCloud entitlements
    /// are added to the targets.
    public static func modelContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV2.self)
        if inMemory {
            // A fresh in-memory store has nothing to migrate, so skip the
            // migration plan entirely. This is load-bearing for the test
            // suite: evaluating the plan materializes the legacy SchemaV1
            // entities, and two same-named entity sets in one process corrupt
            // SwiftData's global registry under parallel container creation
            // ("Failed to cast model … to Idea"). Migration coverage lives in
            // the isolated IdeaSpaceMigrationTests target.
            let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: configuration)
        }
        let configuration = ModelConfiguration(
            schema: schema,
            url: storeURL(),
            cloudKitDatabase: .none
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: IdeaSpaceMigrationPlan.self,
            configurations: [configuration]
        )
    }

    /// The store lives in the app group so the widget and share extension
    /// read/write the same data. Falls back to Application Support when the
    /// app group container is unavailable (unit tests, CLI).
    public static func baseDirectory() -> URL {
        if let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) {
            return group
        }
        return URL.applicationSupportDirectory.appending(path: "IdeaSpace", directoryHint: .isDirectory)
    }

    public static func storeURL() -> URL {
        let dir = baseDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "IdeaSpace.store")
    }

    /// Voice recordings live on disk (never synced) and expire after 30 days.
    public static func audioDirectory() -> URL {
        let dir = baseDirectory().appending(path: "Audio", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
