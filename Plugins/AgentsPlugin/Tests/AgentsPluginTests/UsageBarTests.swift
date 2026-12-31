import Foundation
import SwiftUI
import Testing
@testable import AgentsPlugin

@MainActor
struct UsageBarTests {
    /// Next to the notch of a MacBook, at the default size.
    private let usualRoom: CGFloat = 112

    private func width(ofLimitsAt utilization: Double, agents: [AgentSession.Agent], in room: CGFloat) -> CGFloat {
        let usage = UsageMonitor(isEnabled: true)
        let window = UsageWindow(utilization: utilization, resetsAt: .now.addingTimeInterval(45 * 60))
        for agent in agents {
            usage.receive(UsageLimits(fiveHour: window, sevenDay: window), from: agent)
        }
        let controller = AgentsController(token: "t", home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), port: 0, alerts: .silent, usage: usage)
        return NSHostingController(rootView: UsageBar(controller: controller)).sizeThatFits(in: CGSize(width: room, height: 38)).width
    }

    @Test(arguments: [73, 112, 164] as [CGFloat])
    func theLimitsStayWithinTheirRoom(room: CGFloat) {
        for agents in [[.claudeCode], [.claudeCode, .codex]] as [[AgentSession.Agent]] {
            #expect(width(ofLimitsAt: 100, agents: agents, in: room) <= room)
        }
    }

    @Test func twoUsedUpLimitsStillShowWhenTheyReset() {
        let onlyRings = width(ofLimitsAt: 100, agents: [.claudeCode, .codex], in: 50)
        #expect(width(ofLimitsAt: 100, agents: [.claudeCode, .codex], in: usualRoom) > 2 * onlyRings)
    }
}
