import Foundation
import Testing
@testable import ShelfPlugin

@MainActor
struct AirDropTests {
    @Test func onlyASingleSavedLinkIsSentAsALink() throws {
        let directory = URL.temporaryDirectory.appending(path: "AirDropTests." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ShelfStore(directory: directory)
        let link = URL(string: "https://example.com/page?id=1")!
        let savedLink = try #require(store.addLink(link))
        let otherLink = try #require(store.addLink(URL(string: "https://example.org")!))
        let text = try #require(store.addText("Hello"))

        #expect(AirDrop.sendable([savedLink.url]) == [link])
        #expect(AirDrop.sendable([savedLink.url, otherLink.url]) == [savedLink.url, otherLink.url])
        #expect(AirDrop.sendable([text.url]) == [text.url])
    }
}
