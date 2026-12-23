import Foundation
import IsletTestSupport
import Testing
@testable import ScriptsPlugin

@MainActor
struct ScriptsSizingTests {
    @Test func emptyStateHasAFixedHeight() {
        let size = ScriptsPlugin.contentSize(activityCount: 0)
        #expect(size.width == 420)
        #expect(size.height == ScriptsPlugin.emptyHeight)
    }

    @Test func eachRowAddsItsHeightInsideTheHostPadding() {
        #expect(ScriptsPlugin.contentSize(activityCount: 1).height == 60)
        #expect(ScriptsPlugin.contentSize(activityCount: 3).height == 132)
    }

    @Test func heightStopsGrowingAfterFiveRows() {
        #expect(ScriptsPlugin.contentSize(activityCount: 5).height == 204)
        #expect(ScriptsPlugin.contentSize(activityCount: 6) == ScriptsPlugin.contentSize(activityCount: 5))
        #expect(ScriptsPlugin.contentSize(activityCount: 50) == ScriptsPlugin.contentSize(activityCount: 5))
    }

    @Test func theScreenFillsTheSize() {
        let controller = ScriptsController(token: "secret", storageDirectory: .temporaryDirectory, announce: { _ in }, saveToken: { _ in })
        for count in 1...5 {
            controller.store.upsert(ScriptActivityRequest(id: "\(count)", text: "Backup", symbol: nil, progress: count == 1 ? 0.5 : nil, priority: .info, ttl: 600))
            #expect(abs(unusedHeight(of: ScriptsPlugin.contentSize(activityCount: count), showing: ScriptsScreen(controller: controller))) <= 1)
        }
    }
}
