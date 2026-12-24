import Foundation
import Observation

struct UsageWindow: Sendable, Equatable {
    var utilization: Double
    var resetsAt: Date?

    static let unused = UsageWindow(utilization: 0, resetsAt: nil)
    static let resetTolerance: TimeInterval = 60

    func current(at date: Date) -> UsageWindow {
        guard let resetsAt, resetsAt <= date else { return self }
        return Self.unused
    }

    func merged(with newer: UsageWindow) -> UsageWindow {
        guard let current = resetsAt else { return newer }
        // An unused window has no reset, so this is from before the known one started.
        guard let next = newer.resetsAt else { return self }
        if next > current.addingTimeInterval(Self.resetTolerance) { return newer }
        if next < current.addingTimeInterval(-Self.resetTolerance) { return self }
        return newer.utilization >= utilization ? newer : self
    }
}

extension UsageWindow {
    func timeToReset(at date: Date) -> Duration? {
        guard let resetsAt, resetsAt > date else { return nil }
        return .seconds(resetsAt.timeIntervalSince(date))
    }
}

/// The limits of one agent as the usage bar shows them.
struct AgentUsage: Sendable, Equatable, Identifiable {
    struct Limit: Sendable, Equatable {
        var name: String
        var window: UsageWindow
    }

    static let staleAge: TimeInterval = 10 * 60

    let agent: AgentSession.Agent
    /// From the outer to the inner ring, the 5-hour limit first.
    let limits: [Limit]
    /// The limit whose numbers are shown next to the rings.
    let headline: Limit
    let updatedAt: Date?

    var id: AgentSession.Agent { agent }

    init?(agent: AgentSession.Agent, limits: [Limit], priority: DisplaySettings.UsagePriority = .fiveHour, updatedAt: Date?) {
        guard let mostUsed = limits.max(by: { $0.window.utilization < $1.window.utilization }) else { return nil }
        // Blocks the agent until it resets, whatever is left of the others.
        let usedUp = limits.filter { $0.window.utilization >= 100 }.max { ($0.window.resetsAt ?? .distantPast) < ($1.window.resetsAt ?? .distantPast) }
        self.agent = agent
        self.limits = limits
        headline = switch priority {
        case .fiveHour: usedUp ?? limits.first { $0.window.utilization > 0 } ?? mostUsed
        case .mostUsed: usedUp ?? mostUsed
        }
        self.updatedAt = updatedAt
    }

    func isStale(at date: Date) -> Bool {
        updatedAt.map { date.timeIntervalSince($0) >= Self.staleAge } ?? false
    }

    func summary(at date: Date) -> String {
        let limits = limits.map { limit in
            let reset = limit.window.timeToReset(at: date).map { ", resets in \($0.formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)))" } ?? ""
            return "\(limit.name): \(SessionDetails.percentText(limit.window.utilization))% used\(reset)"
        }
        let age = isStale(at: date) ? updatedAt.map { ["Updated \($0.formatted(.relative(presentation: .numeric)))"] } ?? [] : []
        return ([agent.displayName] + limits + age).joined(separator: "\n")
    }
}

struct UsageLimits: Sendable, Equatable {
    var fiveHour: UsageWindow?
    var sevenDay: UsageWindow?

    var isEmpty: Bool { fiveHour == nil && sevenDay == nil }

    func current(at date: Date) -> UsageLimits {
        UsageLimits(fiveHour: fiveHour?.current(at: date), sevenDay: sevenDay?.current(at: date))
    }

    /// The usage Claude Code caches in `~/.claude.json` whenever it checks it, e.g. with /usage or in its IDE extension, which never runs the status line.
    static func cached(in data: Data) -> (usage: UsageLimits, fetchedAt: Date)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = object["cachedUsageUtilization"] as? [String: Any],
              let fetchedAt = cache["fetchedAtMs"] as? Double,
              let windows = cache["utilization"] as? [String: Any]
        else { return nil }
        let usage = UsageLimits(fiveHour: cachedWindow(windows["five_hour"]), sevenDay: cachedWindow(windows["seven_day"]))
        return usage.isEmpty ? nil : (usage, Date(timeIntervalSince1970: fetchedAt / 1000))
    }

    private static func cachedWindow(_ value: Any?) -> UsageWindow? {
        guard let object = value as? [String: Any], let utilization = object["utilization"] as? Double else { return nil }
        return UsageWindow(utilization: utilization, resetsAt: (object["resets_at"] as? String).flatMap { try? Date($0, strategy: .iso8601) })
    }
}

struct AntigravityQuota: Sendable, Equatable {
    struct Bucket: Sendable, Equatable {
        var name: String
        var window: UsageWindow

        var label: String {
            let base = name.hasSuffix("-weekly") ? String(name.dropLast(7)) : name
            return base.count <= 2 ? base.uppercased() : base.prefix(1).uppercased() + base.dropFirst()
        }
    }

    var buckets: [Bucket]

    func current(at date: Date) -> AntigravityQuota {
        AntigravityQuota(buckets: buckets.map { Bucket(name: $0.name, window: $0.window.current(at: date)) })
    }
}

@MainActor
@Observable
final class UsageMonitor {
    typealias Check = @Sendable (AgentSession.Agent) async -> (usage: UsageLimits, fetchedAt: Date)?

    /// Claude Code repeats its last answer for a minute anyway.
    static let checkInterval: TimeInterval = 60
    static let cachePollInterval: Duration = .seconds(10)

    var isEnabled: Bool
    private(set) var updatedAt: [AgentSession.Agent: Date] = [:]
    private var latest: [AgentSession.Agent: UsageLimits] = [:]
    private var latestAntigravity: AntigravityQuota?
    private var expiries = 0
    @ObservationIgnored private(set) var costs = CostTracker()
    private var costTick = 0
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var costResetTask: Task<Void, Never>?
    @ObservationIgnored private var cacheTask: Task<Void, Never>?
    @ObservationIgnored private var checkedAt: [AgentSession.Agent: Date] = [:]
    @ObservationIgnored private var statusLines: [String: (usage: UsageLimits, cost: Double?)] = [:]
    @ObservationIgnored private let check: Check
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar

    init(isEnabled: Bool = false, now: @escaping () -> Date = Date.init, calendar: Calendar = .current, check: @escaping Check = { _ in nil }) {
        self.isEnabled = isEnabled
        self.now = now
        self.calendar = calendar
        self.check = check
        costs = CostTracker(calendar: calendar)
    }

    func usage(of agent: AgentSession.Agent) -> UsageLimits? {
        _ = expiries
        guard let current = latest[agent]?.current(at: now()), !current.isEmpty else { return nil }
        return current
    }

    var antigravityQuota: AntigravityQuota? {
        _ = expiries
        guard let current = latestAntigravity?.current(at: now()), !current.buckets.isEmpty else { return nil }
        return current
    }

    func receive(_ quota: AntigravityQuota) {
        guard !quota.buckets.isEmpty else { return }
        updatedAt[.antigravity] = now()
        guard quota != latestAntigravity else { return }
        latestAntigravity = quota
        scheduleExpiry()
    }

    var dailyCost: Double {
        _ = costTick
        return costs.total(at: now())
    }

    func restore(_ costs: CostTracker) {
        self.costs = costs
        self.costs.calendar = calendar
        costTick += 1
        scheduleCostReset()
    }

    func record(sessionID: String, cost: Double, sessionDuration: Duration? = nil) {
        costs.record(sessionID: sessionID, cost: cost, at: now(), sessionDuration: sessionDuration)
        costTick += 1
        scheduleCostReset()
    }

    /// Status lines have no date, and an idle session can repeat its old one for hours.
    func receive(_ usage: UsageLimits, fromStatusLineOf sessionID: String, cost: Double?) {
        if let last = statusLines[sessionID], last == (usage, cost) { return }
        statusLines[sessionID] = (usage, cost)
        receive(usage, from: .claudeCode)
    }

    func receive(_ usage: UsageLimits, from agent: AgentSession.Agent, asOf date: Date? = nil) {
        guard !usage.isEmpty else { return }
        let previous = updatedAt[agent] ?? .distantPast
        updatedAt[agent] = max(previous, date ?? now())
        // Limits can be reset early, so the newest check may also lower them.
        let known = date.map { $0 > previous } == true ? nil : latest[agent]
        let merged = UsageLimits(fiveHour: Self.merge(known?.fiveHour, usage.fiveHour), sevenDay: Self.merge(known?.sevenDay, usage.sevenDay))
        guard merged != latest[agent] else { return }
        latest[agent] = merged
        scheduleExpiry()
    }

    /// An agent that runs in an editor or another app reports no limits by itself.
    func refresh(_ agent: AgentSession.Agent) {
        let date = now()
        let latest = max(updatedAt[agent] ?? .distantPast, checkedAt[agent] ?? .distantPast)
        guard isEnabled, date.timeIntervalSince(latest) >= Self.checkInterval else { return }
        checkedAt[agent] = date
        Task {
            guard let report = await check(agent) else { return }
            receive(report.usage, from: agent, asOf: report.fetchedAt)
        }
    }

    func startReadingCache(at url: URL) {
        guard cacheTask == nil else { return }
        cacheTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.readCache(at: url)
                try? await Task.sleep(for: Self.cachePollInterval)
            }
        }
    }

    func stopReadingCache() {
        cacheTask?.cancel()
        cacheTask = nil
    }

    private func readCache(at url: URL) async {
        guard isEnabled, let cached = await Task.detached(priority: .utility, operation: { (try? Data(contentsOf: url)).flatMap(UsageLimits.cached(in:)) }).value else { return }
        receive(cached.usage, from: .claudeCode, asOf: cached.fetchedAt)
    }

    private static func merge(_ known: UsageWindow?, _ reported: UsageWindow?) -> UsageWindow {
        switch (known, reported) {
        case let (known?, reported?): known.merged(with: reported)
        case let (known?, nil): known
        case let (nil, reported?): reported
        case (nil, nil): .unused
        }
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        let date = now()
        let resets = latest.values.flatMap { [$0.fiveHour?.resetsAt, $0.sevenDay?.resetsAt] } + (latestAntigravity?.buckets ?? []).map(\.window.resetsAt)
        guard let next = resets.compactMap({ $0 }).filter({ $0 > date }).min() else { return }
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(date) + 1))
            guard !Task.isCancelled, let self else { return }
            expiries += 1
            scheduleExpiry()
        }
    }

    private func scheduleCostReset() {
        costResetTask?.cancel()
        let date = now()
        let start = calendar.startOfDay(for: date)
        guard let next = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        costResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(date) + 1))
            guard !Task.isCancelled, let self else { return }
            costTick += 1
            scheduleCostReset()
        }
    }
}
