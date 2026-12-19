import SwiftUI

public enum PillSplit: String, Sendable, Codable, CaseIterable, Identifiable {
    case off
    case left
    case right

    public static let `default` = PillSplit.right

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .left: "Left"
        case .right: "Right"
        }
    }

    public var edge: HorizontalEdge? {
        switch self {
        case .off: nil
        case .left: .leading
        case .right: .trailing
        }
    }
}
