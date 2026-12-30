import Foundation
import Testing
@testable import DownloadsPlugin

@MainActor
struct DownloadTextTests {
    @Test func describesHowMuchHasArrived() {
        #expect(DownloadsPlugin.size(of: ActiveDownload(name: "a.zip")) == "Downloading")
        #expect(DownloadsPlugin.size(of: ActiveDownload(name: "a.zip", bytes: 3_100_000)) == DownloadsPlugin.formatted(bytes: 3_100_000))
        let known = ActiveDownload(name: "a.zip", bytes: 3_100_000, totalBytes: 7_400_000)
        #expect(DownloadsPlugin.size(of: known) == "\(DownloadsPlugin.formatted(bytes: 3_100_000)) of \(DownloadsPlugin.formatted(bytes: 7_400_000))")
    }

    @Test func describesTheTimeLeft() {
        func timeLeft(_ bytesPerSecond: Double?) -> String? {
            DownloadsPlugin.timeLeft(of: ActiveDownload(name: "a.zip", bytes: 1_000, totalBytes: 7_000, bytesPerSecond: bytesPerSecond))
        }
        #expect(timeLeft(nil) == nil)
        #expect(timeLeft(20) == "~5m left")
        #expect(timeLeft(1) == "~1h 40m left")
        #expect(timeLeft(1_000) == "less than 1m left")
    }

    @Test func describesAFinishedDownload() {
        let now = Date()
        var item = RecentDownload(url: URL(filePath: "/tmp/\(UUID().uuidString).pdf"), finishedAt: now)
        #expect(DownloadsPlugin.details(of: item, now: now) == "just now")
        item.bytes = 1_200_000
        #expect(DownloadsPlugin.details(of: item, now: now + 720) == "\(DownloadsPlugin.formatted(bytes: 1_200_000)) · 12m ago")
    }
}
