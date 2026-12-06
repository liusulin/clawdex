import Foundation

/// Codex pet animation rows. Authoritative source:
/// openai/skills/.curated/hatch-pet/references/animation-rows.md
/// Atlas: 1536x1872, 8 cols x 9 rows, 192x208 cell, transparent.
/// v2 atlases (1536x2288, 8 x 11) keep these nine rows on top and add two more.
enum AnimationRow: Int, CaseIterable {
    case idle = 0
    case runningRight = 1
    case runningLeft = 2
    case waving = 3
    case jumping = 4
    case failed = 5
    case waiting = 6
    case running = 7
    case review = 8

    /// Per-frame duration in milliseconds. Length = column count (used cells).
    var frameDurationsMs: [Int] {
        switch self {
        case .idle:         return [280, 110, 110, 140, 140, 320]
        case .runningRight: return [120, 120, 120, 120, 120, 120, 120, 220]
        case .runningLeft:  return [120, 120, 120, 120, 120, 120, 120, 220]
        case .waving:       return [140, 140, 140, 280]
        case .jumping:      return [140, 140, 140, 140, 280]
        case .failed:       return [140, 140, 140, 140, 140, 140, 140, 240]
        case .waiting:      return [150, 150, 150, 150, 150, 260]
        case .running:      return [120, 120, 120, 120, 120, 220]
        case .review:       return [150, 150, 150, 150, 150, 280]
        }
    }

    var frameCount: Int { frameDurationsMs.count }

    /// Total ms for one full cycle. Used to time `transient` plays.
    var cycleDurationMs: Int { frameDurationsMs.reduce(0, +) }
}

enum AnimationConstants {
    static let columns = 8
    static let rows = 9
    static let cellWidth: CGFloat = 192
    static let cellHeight: CGFloat = 208

    /// Rows in an atlas image: 9 for v1 (1536x1872), 11 for v2 (1536x2288).
    /// Measured from the image's own size so scaled atlases slice correctly too.
    static func atlasRows(width: Int, height: Int) -> Int {
        let cell = CGFloat(width) / CGFloat(columns) * cellHeight / cellWidth
        guard cell > 0 else { return rows }
        return max(rows, Int((CGFloat(height) / cell).rounded()))
    }
}
