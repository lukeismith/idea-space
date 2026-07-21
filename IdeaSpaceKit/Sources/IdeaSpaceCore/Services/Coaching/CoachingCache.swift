import Foundation

/// Persistent, bounded cache of generated coaching lines. Keyed by node id plus
/// a content hash, so an edited step (new hash) misses naturally and the stale
/// line is never served. Backed by a single JSON file in Application Support —
/// no SwiftData schema change, no migration.
///
/// An `actor` because it is read and written off the main actor from concurrent
/// row tasks; serialization is the actor's job. Only MODEL-generated lines are
/// stored: the deterministic fallback is instant and pure, so caching it would
/// only risk pinning a fallback in place of a later genuine generation.
public actor CoachingCache {

    /// The two halves of the key: identity (which step) and content (which
    /// version of that step + tone). Both must match for a hit.
    public struct Key: Sendable, Equatable {
        public var nodeID: UUID
        public var contentHash: String

        public init(nodeID: UUID, contentHash: String) {
            self.nodeID = nodeID
            self.contentHash = contentHash
        }

        var storageKey: String { "\(nodeID.uuidString)#\(contentHash)" }
    }

    private struct Entry: Codable, Sendable {
        var line: String
        var lastAccess: Date
    }

    private let fileURL: URL
    private let maxEntries: Int
    private var entries: [String: Entry] = [:]
    private var loaded = false

    /// `fileURL` is injectable so tests can point at a temp file; the default
    /// lives alongside the store in the app group / Application Support.
    public init(fileURL: URL = CoachingCache.defaultFileURL, maxEntries: Int = 200) {
        self.fileURL = fileURL
        self.maxEntries = maxEntries
    }

    public static var defaultFileURL: URL {
        let dir = Persistence.baseDirectory()
            .appending(path: "Coaching", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "coaching-cache.json")
    }

    /// A hit returns the stored line and bumps its recency in memory (the LRU
    /// order is approximate — reads are not flushed to disk, only writes are).
    public func value(for key: Key) -> String? {
        loadIfNeeded()
        guard var entry = entries[key.storageKey] else { return nil }
        entry.lastAccess = .now
        entries[key.storageKey] = entry
        return entry.line
    }

    public func store(_ line: String, for key: Key) {
        loadIfNeeded()
        entries[key.storageKey] = Entry(line: line, lastAccess: .now)
        evictIfNeeded()
        persist()
    }

    /// Drops the whole cache from memory and disk (test/reset hook).
    public func removeAll() {
        loadIfNeeded()
        entries.removeAll()
        persist()
    }

    public func count() -> Int {
        loadIfNeeded()
        return entries.count
    }

    // MARK: - Internals

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data)
        else { return }
        entries = decoded
    }

    private func evictIfNeeded() {
        guard entries.count > maxEntries else { return }
        let overflow = entries.count - maxEntries
        let stalest = entries
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
            .prefix(overflow)
        for (storageKey, _) in stalest { entries.removeValue(forKey: storageKey) }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
