struct DisplaySettings: Sendable, Equatable {
    enum PillContent: String, Sendable, CaseIterable, Identifiable {
        case ring
        case summary

        var id: Self { self }

        var displayName: String {
            switch self {
            case .ring: "Status ring"
            case .summary: "Summary text"
            }
        }
    }

    /// Which limit the numbers next to the usage rings belong to.
    enum UsagePriority: String, Sendable, CaseIterable, Identifiable {
        case fiveHour
        case mostUsed

        var id: Self { self }

        var displayName: String {
            switch self {
            case .fiveHour: "5-hour limit"
            case .mostUsed: "Most used limit"
            }
        }
    }

    static let historyLengthRange = 1...ActivityEntry.limit

    var showsFiveHourLimit = true
    var showsWeeklyLimit = true
    var usagePriority = UsagePriority.fiveHour
    var showsResetTimes = true
    var pillContent = PillContent.ring
    var pillShowsWorking = true
    var pillShowsFinished = true
    var ringKeepsFinishedSessions = true
    var historyLength = 8 {
        didSet { historyLength = min(max(historyLength, Self.historyLengthRange.lowerBound), Self.historyLengthRange.upperBound) }
    }

    init() {}

    func visibleLimits(_ usage: UsageLimits) -> [AgentUsage.Limit] {
        [("5-hour limit", showsFiveHourLimit ? usage.fiveHour : nil), ("Weekly limit", showsWeeklyLimit ? usage.sevenDay : nil)]
            .compactMap { name, window in window.map { AgentUsage.Limit(name: name, window: $0) } }
    }
}
