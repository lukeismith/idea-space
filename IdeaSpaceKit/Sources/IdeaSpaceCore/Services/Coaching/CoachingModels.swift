import Foundation

/// The tiny, self-contained input a `NextActionCoach` reframes into a
/// when/where/first-move sentence (research §H2, implementation intentions).
/// A value type so it crosses task boundaries freely and carries ONLY the few
/// fields the on-device model is allowed to see — never a SwiftData object.
public struct CoachingRequest: Sendable, Equatable {
    /// Identity of the next-action node — the cache key and the deterministic
    /// seed for fallback variant selection, so a given step always renders the
    /// same fallback line (rows differ from one another, but never flicker
    /// between variants of themselves).
    public var nodeID: UUID
    public var stepTitle: String
    public var stepDetail: String?
    public var projectTitle: String
    public var milestoneTitle: String?
    public var tone: ToneProfile

    public init(
        nodeID: UUID,
        stepTitle: String,
        stepDetail: String? = nil,
        projectTitle: String,
        milestoneTitle: String? = nil,
        tone: ToneProfile = ToneProfile()
    ) {
        self.nodeID = nodeID
        self.stepTitle = stepTitle
        self.stepDetail = stepDetail
        self.projectTitle = projectTitle
        self.milestoneTitle = milestoneTitle
        self.tone = tone
    }

    /// Stable digest of the content that a cached line depends on: the step
    /// title, its detail, and the tone. Node identity is the OTHER half of the
    /// cache key, so it is excluded here; editing the step or changing tone
    /// changes this hash and naturally invalidates the stale cached line.
    ///
    /// Uses a deterministic FNV-1a hash (NOT Swift's per-process-seeded
    /// `Hasher`, which would make an on-disk cache key useless across launches).
    /// Components are length-prefixed so "ab"+"c" can never collide with
    /// "a"+"bc" (the repo's canonicalization idiom).
    public var contentHash: String {
        var canonical = ""
        for field in [stepTitle, stepDetail ?? "", tone.tone.rawValue] {
            canonical += "\(field.utf8.count):\(field)\u{1F}"
        }
        return FNV1a.hex(of: canonical)
    }
}

/// A coaching framing plus its provenance. The UI shows the ✨ AI caption only
/// when `isModelGenerated`, so a deterministic fallback is never mislabeled as
/// on-device AI.
public struct CoachingLine: Sendable, Equatable {
    public var text: String
    public var isModelGenerated: Bool

    public init(text: String, isModelGenerated: Bool) {
        self.text = text
        self.isModelGenerated = isModelGenerated
    }
}

/// Deterministic 64-bit FNV-1a over a string's UTF-8 bytes, rendered as hex.
/// Stable across processes and platforms — the property `Swift.Hasher` lacks
/// and the reason we cannot key a persisted cache on `hashValue`.
enum FNV1a {
    static func hex(of string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let prime: UInt64 = 0x0000_0100_0000_01b3
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return String(hash, radix: 16)
    }
}
