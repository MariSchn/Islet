import Foundation

enum SessionOrder {
    /// Results that the user has opened go below the work. The order of results follows their age, that of the others doesn't change.
    static func sorted(_ sessions: [AgentSession]) -> [AgentSession] {
        sessions.enumerated()
            .map { (session: $1, position: position(of: $1), offset: $0) }
            .sorted { ($0.position.group, $0.position.age, $0.offset) < ($1.position.group, $1.position.age, $1.offset) }
            .map(\.session)
    }

    static func applying(frozen: [String]?, to sorted: [AgentSession]) -> [AgentSession] {
        guard let frozen else { return sorted }
        let positions = Dictionary(frozen.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let known = sorted.filter { positions[$0.id] != nil }.sorted { positions[$0.id]! < positions[$1.id]! }
        return known + sorted.filter { positions[$0.id] == nil }
    }

    private static func position(of session: AgentSession) -> (group: Int, age: TimeInterval) {
        switch session.state {
        case .needsAttention: (0, 0)
        case .failed: (1, -session.updatedAt.timeIntervalSince1970)
        case .done where !session.isRead: (1, -session.updatedAt.timeIntervalSince1970)
        case .working where !session.isUnreachable, .waiting where !session.isUnreachable: (2, 0)
        case .starting, .working, .waiting: (3, 0)
        case .done, .interrupted: (4, -session.updatedAt.timeIntervalSince1970)
        }
    }
}
