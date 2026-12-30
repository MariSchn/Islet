import Foundation

struct GitHubSnapshot: Sendable, Equatable {
    var mine: [PullRequest]
    var reviewRequested: [PullRequest]

    init(mine: [PullRequest], reviewRequested: [PullRequest]) {
        self.mine = mine.sorted { $0.updatedAt > $1.updatedAt }
        self.reviewRequested = reviewRequested.sorted { $0.updatedAt > $1.updatedAt }
    }

    var isEmpty: Bool {
        mine.isEmpty && reviewRequested.isEmpty
    }

    static func decode(_ data: Data) throws -> GitHubSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let response = try decoder.decode(Response.self, from: data)
        guard let data = response.data else {
            throw GitHubError.failed(response.errors?.first?.message ?? "GitHub returned no data.")
        }
        return GitHubSnapshot(
            mine: data.mine.nodes.compactMap { $0?.pullRequest },
            reviewRequested: data.review.nodes.compactMap { $0?.pullRequest }
        )
    }

    private struct Response: Decodable {
        var data: Sections?
        var errors: [Message]?
    }

    private struct Message: Decodable {
        var message: String
    }

    private struct Sections: Decodable {
        var mine: Search
        var review: Search
    }

    private struct Search: Decodable {
        var nodes: [Node?]
    }

    private struct Node: Decodable {
        var number: Int?
        var title: String?
        var url: URL?
        var isDraft: Bool?
        var reviewDecision: String?
        var updatedAt: Date?
        var author: Login?
        var repository: Repository?
        var commits: Commits?

        var pullRequest: PullRequest? {
            guard let number, let title, let url, let updatedAt, let repository else { return nil }
            let rollup = commits?.nodes.last??.commit.statusCheckRollup
            return PullRequest(
                number: number,
                title: title,
                url: url,
                repository: repository.nameWithOwner,
                isDraft: isDraft ?? false,
                reviewDecision: reviewDecision.flatMap(ReviewDecision.init(rawValue:)),
                author: author?.login,
                updatedAt: updatedAt,
                checks: rollup.flatMap { CheckStatus(rollupState: $0.state) },
                checkProgress: rollup?.contexts?.progress
            )
        }
    }

    private struct Login: Decodable {
        var login: String
    }

    private struct Repository: Decodable {
        var nameWithOwner: String
    }

    private struct Commits: Decodable {
        var nodes: [CommitNode?]
    }

    private struct CommitNode: Decodable {
        var commit: Commit
    }

    private struct Commit: Decodable {
        var statusCheckRollup: Rollup?
    }

    private struct Rollup: Decodable {
        var state: String
        var contexts: Contexts?
    }

    private struct Contexts: Decodable {
        var totalCount: Int
        var checkRunCountsByState: [StateCount]?
        var statusContextCountsByState: [StateCount]?

        var progress: CheckProgress? {
            guard let checkRunCountsByState, let statusContextCountsByState else { return nil }
            let unfinished: Set = ["EXPECTED", "IN_PROGRESS", "PENDING", "QUEUED", "WAITING"]
            let counts = (checkRunCountsByState + statusContextCountsByState).filter { unfinished.contains($0.state) }
            return CheckProgress(done: totalCount - counts.map(\.count).reduce(0, +), total: totalCount)
        }
    }

    private struct StateCount: Decodable {
        var state: String
        var count: Int
    }
}

struct PullRequest: Sendable, Equatable, Identifiable {
    var number: Int
    var title: String
    var url: URL
    var repository: String
    var isDraft: Bool
    var reviewDecision: ReviewDecision?
    var author: String?
    var updatedAt: Date
    var checks: CheckStatus?
    var checkProgress: CheckProgress?

    var id: URL { url }

    var reference: String {
        "\(repository) #\(number)"
    }

    /// The state of the review, or of the checks if there is no review.
    var status: String {
        reviewChip?.title ?? checks?.title(checkProgress) ?? "Open"
    }

    func age(at now: Date) -> String {
        guard now.timeIntervalSince(updatedAt) >= 60 else { return "just now" }
        return Date.AnchoredRelativeFormatStyle(anchor: updatedAt, presentation: .numeric, unitsStyle: .narrow).format(now)
    }

    var reviewChip: ReviewChip? {
        if isDraft { return .draft }
        switch reviewDecision {
        case .approved: return .approved
        case .changesRequested: return .changesRequested
        case .reviewRequired: return .reviewRequired
        case nil: return nil
        }
    }
}

enum CheckStatus: Sendable {
    case passing
    case failing
    case pending

    init?(rollupState: String) {
        switch rollupState {
        case "SUCCESS": self = .passing
        case "FAILURE", "ERROR": self = .failing
        case "PENDING", "EXPECTED": self = .pending
        default: return nil
        }
    }

    func title(_ progress: CheckProgress?) -> String {
        switch self {
        case .passing: "Checks passed"
        case .failing: "Checks failed"
        case .pending: progress.map { "\($0.done) of \($0.total) checks done" } ?? "Checks running"
        }
    }
}

/// How many checks of the last commit are done.
struct CheckProgress: Sendable, Equatable {
    var done: Int
    var total: Int
}

enum ReviewDecision: String, Sendable {
    case approved = "APPROVED"
    case changesRequested = "CHANGES_REQUESTED"
    case reviewRequired = "REVIEW_REQUIRED"
}

enum ReviewChip: Sendable {
    case approved
    case changesRequested
    case reviewRequired
    case draft

    var title: String {
        switch self {
        case .approved: "Approved"
        case .changesRequested: "Changes requested"
        case .reviewRequired: "Waiting for review"
        case .draft: "Draft"
        }
    }
}
