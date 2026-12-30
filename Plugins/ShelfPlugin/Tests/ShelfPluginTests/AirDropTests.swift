import Foundation
import Testing
@testable import ShelfPlugin

@MainActor
struct AirDropTests {
    @Test func savedLinksAreSentAsLinksAndFilesAsTheyAre() throws {
        let directory = URL.temporaryDirectory.appending(path: "AirDropTests." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ShelfStore(directory: directory)
        let link = URL(string: "https://example.com/page?id=1")!
        let savedLink = try #require(store.addLink(link))
        let text = try #require(store.addText("Hello"))

        #expect(AirDrop.sendable(savedLink.url) == link)
        #expect(AirDrop.sendable(text.url) == text.url)
    }
}
