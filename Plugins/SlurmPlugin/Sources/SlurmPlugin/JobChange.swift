import IsletCore
import SwiftUI

/// Something to announce about a job or a job array.
struct JobChange: Sendable, Equatable {
    enum Kind: Int, CaseIterable {
        case failed
        /// With an unknown result.
        case ended
        case finished
        case started

        var name: String {
            switch self {
            case .failed: "failed"
            case .ended: "ended"
            case .finished: "finished"
            case .started: "started"
            }
        }
    }

    var kind: Kind
    var job: SlurmJob

    /// A job array counts as one: its first task that starts or fails is announced, and its end.
    static func changes(from previous: [SlurmJob], to current: [SlurmJob], new: Set<SlurmJob.ID>) -> [JobChange] {
        let previous = Dictionary(grouping: previous, by: \.arrayID)
        return Dictionary(grouping: current, by: \.arrayID).compactMap { arrayID, tasks in
            let before = previous[arrayID] ?? []
            let results = tasks.filter { new.contains($0.id) }
            let hasEnded = !tasks.contains(where: \.isActive)
            if let failed = results.first(where: \.isFailed), hasEnded || !before.contains(where: \.isFailed) {
                return JobChange(kind: .failed, job: failed)
            }
            if hasEnded, let ended = results.first(where: { $0.state == .ended }) {
                return JobChange(kind: .ended, job: ended)
            }
            if hasEnded, let finished = results.first {
                return JobChange(kind: .finished, job: finished)
            }
            if let running = tasks.first(where: { $0.state == .running }), !before.isEmpty, before.allSatisfy({ $0.state == .queued }) {
                return JobChange(kind: .started, job: running)
            }
            return nil
        }
    }

    static func announcement(for changes: [JobChange]) -> PillAnnouncement? {
        let byKind = Dictionary(grouping: changes, by: \.kind)
        guard let kind = Kind.allCases.first(where: { byKind[$0] != nil }) else { return nil }
        let text = if changes.count == 1 {
            changes[0].text
        } else {
            Kind.allCases.compactMap { kind in byKind[kind].map { "\($0.count) \(kind.name)" } }.joined(separator: ", ")
        }
        return switch kind {
        case .failed: PillAnnouncement(text: text, systemImage: "xmark.circle.fill", tint: SlurmPill.failedTint, priority: .attention)
        case .ended: PillAnnouncement(text: text, systemImage: "questionmark.circle.fill", tint: SlurmPill.queuedTint)
        case .finished: PillAnnouncement(text: text, systemImage: "checkmark.circle.fill", tint: SlurmPill.finishedTint)
        case .started: PillAnnouncement(text: text, systemImage: "play.circle.fill", tint: SlurmPill.runningTint)
        }
    }

    private var text: String {
        switch job.state {
        case .failed(let reason): "\(reason): \(job.name)"
        case .running: "Started: \(job.name)"
        case .ended: "Ended: \(job.name)"
        default: "Finished: \(job.name)"
        }
    }
}
