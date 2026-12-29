import Foundation
import Testing
@testable import SlurmPlugin

struct SSHConfigTests {
    @Test func listsTheNamedHostsOfTheConfigAndItsIncludes() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SSHConfigTests." + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "config.d"), withIntermediateDirectories: true)
        func write(_ text: String, to file: String) throws {
            try text.write(to: folder.appending(path: file), atomically: true, encoding: .utf8)
        }
        try write("""
            # Host commented
            Include config.d/*.conf missing "\(folder.path)/absolute"
            Host alpha beta *.example.com !gamma # comment
            \tHostName alpha.example.com
            host=delta
              HOST "epsilon" alpha
            Host *
              ServerAliveInterval 60
            Include config
            """, to: "config")
        try write("Host one\n", to: "config.d/1.conf")
        try write("Host two\r\n  User me\r\n", to: "config.d/2.conf")
        try write("Host three\n", to: "config.d/ignored")
        try write("Host four\n", to: "absolute")

        #expect(SSHConfig.hosts(in: folder.appending(path: "config")) == ["one", "two", "four", "alpha", "beta", "delta", "epsilon"])
        #expect(SSHConfig.hosts(in: folder.appending(path: "missing")).isEmpty)
    }
}
