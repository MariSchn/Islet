import Foundation
import IsletCore
import Observation
import SwiftUI

struct ScriptActivity: Identifiable, Equatable {
    struct Report: Equatable {
        var progress: Double
        var date: Date
    }

    var id: String
    var text: String
    var symbol: String
    var progress: Double?
    var priority: PillStatus.Priority
    var startedAt: Date
    /// The first and the latest progress since `startedAt`.
    var firstReport: Report?
    var latestReport: Report?
    var updatedAt: Date
    var expiresAt: Date

    /// When the script is done if it goes on at the same pace.
    private var expectedEnd: Date? {
        guard progress != nil, let firstReport, let latestReport, latestReport.progress > firstReport.progress, latestReport.progress < 1 else { return nil }
        let secondsPerProgress = latestReport.date.timeIntervalSince(firstReport.date) / (latestReport.progress - firstReport.progress)
        return latestReport.date + secondsPerProgress * (1 - latestReport.progress)
    }

    func timeLeft(at now: Date) -> String? {
        guard let expectedEnd, expectedEnd > now else { return nil }
        let seconds = expectedEnd.timeIntervalSince(now)
        guard seconds >= 60 else { return "less than 1m left" }
        return "~\(Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))) left"
    }

    /// When it started or, if it should be done by now, when it was last updated.
    func age(at now: Date) -> String {
        let isOverdue = expectedEnd.map { $0 <= now } ?? false
        let (event, date) = isOverdue ? ("Updated", updatedAt) : ("Started", startedAt)
        guard now.timeIntervalSince(date) >= 60 else { return "\(event) just now" }
        return "\(event) \(Date.AnchoredRelativeFormatStyle(anchor: date, presentation: .numeric, unitsStyle: .narrow).format(now))"
    }
}

@MainActor
@Observable
final class ScriptActivityStore {
    static let limit = 50
    static let progressTint = Color.Resolved(red: 0.4, green: 0.65, blue: 1)
    static let remainingTint = Color.Resolved(red: 0.56, green: 0.56, blue: 0.58)

    private(set) var activities: [ScriptActivity] = []
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    deinit {
        expiryTask?.cancel()
    }

    var newestFirst: [ScriptActivity] {
        activities.reversed()
    }

    func upsert(_ request: ScriptActivityRequest) {
        let date = now()
        let report = request.progress.map { ScriptActivity.Report(progress: $0, date: date) }
        var activity = ScriptActivity(id: request.id, text: request.text, symbol: ScriptSymbol.resolved(request.symbol), progress: request.progress, priority: request.priority, startedAt: date, firstReport: report, latestReport: report, updatedAt: date, expiresAt: date.addingTimeInterval(request.ttl))
        if let index = activities.firstIndex(where: { $0.id == request.id }) {
            let previous = activities[index]
            // Progress that goes back belongs to a new run.
            if request.progress ?? 1 >= previous.latestReport?.progress ?? 0 {
                activity.startedAt = previous.startedAt
                activity.firstReport = previous.firstReport ?? report
                activity.latestReport = report ?? previous.latestReport
            }
            activities[index] = activity
        } else {
            activities.append(activity)
        }
        if activities.count > Self.limit, let longestUnchanged = activities.indices.min(by: { activities[$0].updatedAt < activities[$1].updatedAt }) {
            activities.remove(at: longestUnchanged)
        }
        scheduleExpiry()
    }

    func remove(id: String) {
        guard activities.contains(where: { $0.id == id }) else { return }
        activities.removeAll { $0.id == id }
        scheduleExpiry()
    }

    func removeAll() {
        activities = []
        scheduleExpiry()
    }

    func removeExpired() {
        let date = now()
        let remaining = activities.filter { $0.expiresAt > date }
        if remaining.count != activities.count {
            activities = remaining
        }
        scheduleExpiry()
    }

    var pillStatus: PillStatus? {
        guard let current = activities.enumerated().max(by: { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) })?.element else { return nil }
        var ring: PillStatus.Ring?
        if let progress = current.progress {
            ring = PillStatus.Ring(segments: [
                .init(value: progress, tint: Self.progressTint),
                .init(value: 1 - progress, tint: Self.remainingTint),
            ].filter { $0.value > 0 })
        }
        return PillStatus(text: current.text, systemImage: current.symbol, priority: current.priority, ring: ring)
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        guard let next = activities.map(\.expiresAt).min() else { return }
        let delay = max(next.timeIntervalSince(now()), 0) + 0.1
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.removeExpired()
        }
    }
}
