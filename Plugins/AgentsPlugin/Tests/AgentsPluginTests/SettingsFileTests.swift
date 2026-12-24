import Foundation
import Testing
@testable import AgentsPlugin

struct SettingsFileTests {
    @Test func installingAndUninstallingLeavesTheRestOfTheFileAsItIs() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SettingsFileTests." + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let hooks = HookInstaller(agent: .claudeCode, directory: directory, port: 1, token: "t")
        let statusLine = StatusLineInstaller(directory: directory, port: 1, token: "t")
        let original = """
        {
            "model": "opus",
            "env": { "RATIO": 0.1, "TEXT": "a \\"quoted\\" }, b\\\\" },
            "statusLine" : {
                "command" : "echo hi",
                "type" : "command"
            },
            "permissions": {"allow": ["Bash(ls:*)", "Read"], "deny": []}
        }

        """
        try original.write(to: hooks.settingsURL, atomically: true, encoding: .utf8)

        try hooks.install()
        let installed = try String(contentsOf: hooks.settingsURL, encoding: .utf8)
        #expect(installed.hasPrefix(original.dropLast(3) + ",\n    \"hooks\" : {\n        \""))
        #expect(hooks.isInstalled)
        try statusLine.install()
        #expect(statusLine.state == .installed)
        try statusLine.uninstall()
        try hooks.uninstall()
        #expect(try String(contentsOf: hooks.settingsURL, encoding: .utf8) == original)
    }

    @Test(arguments: [
        "", "{}", "{\n}\n", #"{"a": 1, "b": [1, 2]}"#, "{\n  \"a\": 1\n}", "\n{\r\n\t\"a\": 1,\r\n\t\"b\": {\"a\": [\"}\", \"\\\\\"]}\r\n}", "{\n  \"b\" : \"x,\\\"\" ,\n\n  \"a\"\n  :\n  null }",
    ]) func writesTheGivenSettings(_ text: String) throws {
        let file = SettingsFile(url: FileManager.default.temporaryDirectory.appending(path: "SettingsFileTests.\(UUID().uuidString).json"))
        defer { try? FileManager.default.removeItem(at: file.url) }
        let changes: [(inout [String: Any]) -> Void] = [
            { _ in },
            { $0["a"] = nil },
            { $0["a"] = 3; $0["z"] = ["k": [Any]()] },
            { $0["b"] = "\"},"; $0["0"] = false },
            { $0 = [:] },
        ]
        for change in changes {
            try text.write(to: file.url, atomically: true, encoding: .utf8)
            var settings = try #require(try file.read())
            change(&settings)
            try file.write(settings)
            #expect(NSDictionary(dictionary: try #require(try file.read())).isEqual(to: settings))
        }
    }

    @Test(arguments: [
        #"{"hooks": {"Stop": []}, "model": "opus", "hooks" : {"PreToolUse": []}}"#,
        #"{"model": "opus", "hooks": {"Stop": [{"hooks": []}], "Stop": []}}"#,
    ]) func filesWithARepeatedKeyAreLeftAlone(_ text: String) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "SettingsFileTests." + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let hooks = HookInstaller(agent: .claudeCode, directory: directory, port: 1, token: "t")
        try text.write(to: hooks.settingsURL, atomically: true, encoding: .utf8)
        #expect(throws: SettingsFile.RepeatedKey.self) { try hooks.install() }
        #expect(try String(contentsOf: hooks.settingsURL, encoding: .utf8) == text)
    }
}
