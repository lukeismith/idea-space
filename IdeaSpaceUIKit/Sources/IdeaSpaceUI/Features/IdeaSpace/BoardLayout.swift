import CoreGraphics
import Foundation

/// Deterministic geometry for the Idea Space board. Everything here is pure
/// math keyed off idea UUIDs so placement and rotation are stable across
/// launches and devices — positions persist in board points via
/// `Idea.boardX`/`boardY`, and unplaced ideas always compute the same scatter
/// spot until it is written back.
enum BoardLayout {
    static let cardSize = IdeaCard.boardSize
    static let margin: CGFloat = 24

    /// The "New" shelf strip at the top of the canvas (unplaced ideas).
    static let shelfOrigin = CGPoint(x: 16, y: 12)
    static let shelfHeight: CGFloat = 176
    static let shelfInset: CGFloat = 14
    static let shelfLabelHeight: CGFloat = 24
    static let shelfSpacing: CGFloat = 12
    static var shelfBottom: CGFloat { shelfOrigin.y + shelfHeight }

    /// Placed cards never sit above this line (centers), keeping the shelf
    /// strip visually clear.
    static var placedMinYCenter: CGFloat { shelfBottom + cardSize.height / 2 + 8 }

    /// Device-independent scatter field. The canvas can outgrow this once the
    /// user drags cards toward its edges; scatter itself always uses the base
    /// width so first-layout results match everywhere.
    static let baseCanvasSize = CGSize(width: 1400, height: 1500)
    static let cellSize = CGSize(width: 206, height: 168)

    // MARK: - Shelf

    static func shelfSlot(index: Int) -> CGPoint {
        CGPoint(
            x: shelfOrigin.x + shelfInset + cardSize.width / 2
                + CGFloat(index) * (cardSize.width + shelfSpacing),
            y: shelfOrigin.y + shelfLabelHeight + 10 + cardSize.height / 2
        )
    }

    static func shelfWidth(count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return shelfInset * 2
            + CGFloat(count) * cardSize.width
            + CGFloat(count - 1) * shelfSpacing
    }

    // MARK: - Scatter placement

    /// Deterministic scatter for unplaced ideas: each id seeds a cell in a
    /// loose grid; collisions relax by linear probing so cards never stack.
    /// Pass ids in a stable order (creation date) — probing consumes cells in
    /// iteration order.
    static func scatterPlacements(ids: [UUID], occupied: [CGPoint]) -> [UUID: CGPoint] {
        let cols = max(3, Int((baseCanvasSize.width - margin * 2) / cellSize.width))
        let baseRows = max(3, Int((baseCanvasSize.height - placedMinYCenter - margin) / cellSize.height))
        let needed = ids.count + occupied.count
        let rows = max(baseRows, Int((Double(needed) / Double(cols)) * 1.7) + 2)
        let cellCount = cols * rows

        var taken = Set<Int>()
        for point in occupied {
            let col = min(max(Int((point.x - margin) / cellSize.width), 0), cols - 1)
            let row = min(max(Int((point.y - placedMinYCenter) / cellSize.height), 0), rows - 1)
            taken.insert(row * cols + col)
        }

        var placements: [UUID: CGPoint] = [:]
        for id in ids {
            var rng = SeededGenerator(seed: seed(for: id))
            var cell = Int(rng.next() % UInt64(cellCount))
            var probes = 0
            while taken.contains(cell), probes < cellCount {
                cell = (cell + 1) % cellCount
                probes += 1
            }
            taken.insert(cell)
            let col = cell % cols
            let row = cell / cols
            placements[id] = CGPoint(
                x: margin + cellSize.width * (CGFloat(col) + 0.5) + rng.unit(in: -16...16),
                y: placedMinYCenter + cellSize.height * (CGFloat(row) + 0.5) + rng.unit(in: -12...12)
            )
        }
        return placements
    }

    /// Corkboard tilt: a stable ±2° per idea. Callers zero this out under
    /// Reduce Motion.
    static func rotationDegrees(for id: UUID) -> Double {
        var rng = SeededGenerator(seed: seed(for: id) ^ 0xC0FFEE)
        return Double(rng.unit(in: -2...2))
    }

    // MARK: - Canvas extent

    static func canvasSize(positions: [CGPoint], shelfCount: Int, viewport: CGSize) -> CGSize {
        var width = max(baseCanvasSize.width, viewport.width)
        var height = max(baseCanvasSize.height, viewport.height)
        width = max(width, shelfOrigin.x + shelfWidth(count: shelfCount) + margin)
        for point in positions {
            width = max(width, point.x + cardSize.width / 2 + margin * 3)
            height = max(height, point.y + cardSize.height / 2 + margin * 3)
        }
        return CGSize(width: width, height: height)
    }

    static func clampedPosition(_ point: CGPoint, in canvas: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(point.x, margin + cardSize.width / 2), canvas.width - margin / 2 - cardSize.width / 2),
            y: min(max(point.y, placedMinYCenter), canvas.height - margin / 2 - cardSize.height / 2)
        )
    }

    // MARK: - Seeding

    /// Folds a UUID's bytes into a stable 64-bit seed. Deliberately not
    /// `Hasher` (its seed is randomized per process).
    static func seed(for id: UUID) -> UInt64 {
        let b = id.uuid
        let hi = UInt64(b.0) << 56 | UInt64(b.1) << 48 | UInt64(b.2) << 40 | UInt64(b.3) << 32
            | UInt64(b.4) << 24 | UInt64(b.5) << 16 | UInt64(b.6) << 8 | UInt64(b.7)
        let lo = UInt64(b.8) << 56 | UInt64(b.9) << 48 | UInt64(b.10) << 40 | UInt64(b.11) << 32
            | UInt64(b.12) << 24 | UInt64(b.13) << 16 | UInt64(b.14) << 8 | UInt64(b.15)
        return hi ^ (lo &* 0x9E3779B97F4A7C15)
    }
}

/// SplitMix64 — tiny, deterministic, good-enough distribution for layout.
struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func unit(in range: ClosedRange<CGFloat>) -> CGFloat {
        let unit = CGFloat(next() >> 11) / CGFloat(1 << 53)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }
}
