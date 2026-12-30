import IsletCore
import SwiftUI

enum SlurmPill {
    static let failedTint = Color.Resolved(red: 1, green: 0.27, blue: 0.23)
    static let runningTint = Color.Resolved(red: 0.4, green: 0.65, blue: 1)
    static let queuedTint = Color.Resolved(red: 0.56, green: 0.56, blue: 0.58)
    static let finishedTint = Color.Resolved(red: 0.2, green: 0.78, blue: 0.35)

    static func ring(for counts: JobCounts) -> PillStatus.Ring {
        PillStatus.Ring(segments: [
            PillStatus.Ring.Segment(value: Double(counts.failed), tint: failedTint),
            PillStatus.Ring.Segment(value: Double(counts.running), tint: runningTint),
            PillStatus.Ring.Segment(value: Double(counts.queued), tint: queuedTint),
            PillStatus.Ring.Segment(value: Double(counts.finished), tint: finishedTint),
            PillStatus.Ring.Segment(value: Double(counts.ended), tint: queuedTint),
        ].filter { $0.value > 0 })
    }

    static func status(for rows: [JobRow]) -> PillStatus? {
        let counts = JobCounts(rows.filter { !$0.isEarlier })
        let ring = ring(for: counts)
        guard !ring.segments.isEmpty else { return nil }
        return PillStatus(
            text: counts.text,
            systemImage: "server.rack",
            priority: counts.failed > 0 ? .attention : .ambient,
            ring: ring
        )
    }
}
