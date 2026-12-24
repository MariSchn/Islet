import Foundation

struct HookInstaller: Sendable {
    static let scriptName = "islet-hook.sh"
    static let stalledName = "islet-hook.stalled"
    private static let scriptPlaceholder = "__ISLET_SCRIPT__"

    let agent: AgentSession.Agent
    let directory: URL
    let port: UInt16
    let token: String

    init(agent: AgentSession.Agent = .claudeCode, directory: URL, port: UInt16, token: String) {
        self.agent = agent
        self.directory = directory
        self.port = port
        self.token = token
    }

    init(agent: AgentSession.Agent, home: URL, port: UInt16, token: String) {
        self.init(agent: agent, directory: home.appending(path: agent.profile.hookFolder, directoryHint: .isDirectory), port: port, token: token)
    }

    private var hooks: AgentProfile.Hooks? { agent.profile.hooks }

    var events: [String] {
        switch hooks {
        case .groups(let events), .named(_, let events): events
        case .flat(let events): events.keys.sorted()
        case nil: []
        }
    }

    var settingsURL: URL { directory.appending(path: agent.profile.hookFile) }
    var scriptURL: URL { hooks == nil ? settingsURL : directory.appending(path: Self.scriptName) }
    private var settingsFile: SettingsFile { SettingsFile(url: settingsURL) }

    var script: String {
        agent.profile.script.filled(agent: agent, port: port, token: token)
    }

    func remoteInstallCommand(code: String, scriptHash: String) -> String {
        let stalled = "Islet: port \(port) on this machine does not answer. An old SSH connection probably still holds it. To close all your SSH connections to this machine, run: pkill -u $USER sshd. Then connect again and retry."
        let install = #"import hashlib,subprocess as p,sys; r=p.run(["curl","-q","--noproxy","*","-s","-m","10","-K","-","http://127.0.0.1:\#(port)\#(HookServer.installPath)"],stdout=p.PIPE); s=r.stdout; sys.exit("\#(stalled)" if r.returncode==28 else "Islet: could not reach Islet, is the SSH tunnel up?" if not s else "Islet: this install command expired or was replaced, copy a new one in Islet" if s.startswith(b"{") else "Islet: unexpected install script, not running it" if hashlib.sha256(s).hexdigest()!="\#(scriptHash)" else p.run(["sh"],input=s).returncode)"#
        return "printf 'header = \"Authorization: Bearer \(code)\"\\n' | python3 -c '\(install)'"
    }

    var sshConfigSnippet: String {
        "RemoteForward \(port) 127.0.0.1:\(port)"
    }

    static func remoteInstallScript(for installers: [HookInstaller]) -> String {
        var script = ScriptTemplate.remoteInstall.text
        for installer in installers {
            let profile = installer.agent.profile
            guard let folder = profile.remoteHookFolder else { continue }
            if profile.installationFolder != nil { script += "[ -d \"\(folder)\" ] && " }
            let content = installer.script.trimmingCharacters(in: .newlines).shellQuoted
            if profile.hooks == nil {
                script += "install_extension \"\(folder)\" \(profile.hookFile) \(content)\n"
            } else {
                let hooks = installer.events.reduce(into: [String: Any]()) { $0[$1] = installer.hook(for: $1, script: scriptPlaceholder) }
                let data = try! JSONSerialization.data(withJSONObject: hooks, options: [.sortedKeys, .withoutEscapingSlashes])
                script += "install_hooks \"\(folder)\" \(profile.hookFile) \(content) \(String(decoding: data, as: UTF8.self).shellQuoted)\n"
            }
        }
        script += "echo \"Restart agent sessions on this machine to report them to Islet.\"\n"
        return script
    }

    var isInstalled: Bool {
        hasAllHooks && isScriptCurrent
    }

    var needsUpgrade: Bool {
        hasAnyHooks && !isInstalled
    }

    private var hasAnyHooks: Bool {
        guard let hooks else { return FileManager.default.fileExists(atPath: scriptURL.path) }
        guard let settings = try? settingsFile.read() else { return false }
        switch hooks {
        case .groups, .flat:
            let installed = settings["hooks"] as? [String: Any]
            return events.contains { !Self.isletHooks(in: installed?[$0]).isEmpty }
        case .named(let name, _):
            return settings[name] != nil
        }
    }

    private var hasAllHooks: Bool {
        guard let hooks else { return true }
        guard let settings = try? settingsFile.read() else { return false }
        switch hooks {
        case .groups, .flat:
            let installed = settings["hooks"] as? [String: Any]
            return events.allSatisfy { event in
                Self.isletHooks(in: installed?[event]).contains { NSDictionary(dictionary: $0).isEqual(to: hook(for: event, script: scriptURL.path)) }
            } && (installed ?? [:]).allSatisfy { events.contains($0.key) || Self.isletHooks(in: $0.value).isEmpty }
        case .named(let name, _):
            guard let installed = settings[name] as? [String: Any] else { return false }
            return NSDictionary(dictionary: installed).isEqual(to: namedHook)
        }
    }

    private var isScriptCurrent: Bool {
        (try? String(contentsOf: scriptURL, encoding: .utf8)) == script
    }

    func install() throws {
        try FileManager.default.createDirectory(at: scriptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: scriptURL.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard let hooks else { return }

        var settings = try settingsFile.read() ?? [:]
        switch hooks {
        case .groups, .flat:
            // Also drops the hooks for events that earlier versions of Islet listened to.
            var installed = Self.removingIsletHooks(from: settings["hooks"] as? [String: Any] ?? [:])
            for event in events {
                installed[event] = (installed[event] as? [Any] ?? []) + [entry(for: event)]
            }
            settings["hooks"] = installed
        case .named(let name, _):
            settings[name] = namedHook
        }
        if case .flat = hooks, settings["version"] == nil { settings["version"] = 1 }
        try settingsFile.write(settings)
    }

    func uninstall() throws {
        switch hooks {
        case .groups, .flat:
            if var settings = try settingsFile.read(), let hooksByEvent = settings["hooks"] as? [String: Any] {
                let installed = Self.removingIsletHooks(from: hooksByEvent)
                settings["hooks"] = installed
                if case .groups = hooks, installed.isEmpty { settings["hooks"] = nil }
                try settingsFile.write(settings)
            }
        case .named(let name, _):
            if var settings = try settingsFile.read(), settings[name] != nil {
                settings[name] = nil
                try settingsFile.write(settings)
            }
        case nil:
            break
        }
        try? FileManager.default.removeItem(at: scriptURL)
        try? FileManager.default.removeItem(at: directory.appending(path: Self.stalledName))
    }

    private var namedHook: [String: Any] {
        events.reduce(into: [:]) { $0[$1] = [entry(for: $1)] }
    }

    /// What the list of an event gets.
    private func entry(for event: String) -> [String: Any] {
        let hook = hook(for: event, script: scriptURL.path)
        switch hooks {
        case .groups: return ["hooks": [hook]]
        case .named where event == "PostToolUse": return ["matcher": "*", "hooks": [hook]]
        case .flat, .named, nil: return hook
        }
    }

    private func hook(for event: String, script: String) -> [String: Any] {
        let script = script.shellQuoted
        switch (hooks, event) {
        case (.flat(let names), _):
            let name = names[event] ?? event
            return ["command": "\(script) 2 \(name)", "timeout": 5]
        case (.named, _):
            return ["type": "command", "command": "\(script) 2 \(event)", "timeout": 5]
        case (_, "PermissionRequest"):
            let seconds = Int(HookServer.replyTimeout.components.seconds)
            return ["type": "command", "command": "\(script) \(seconds)", "timeout": seconds + 5]
        case (_, "SessionEnd"):
            return ["type": "command", "command": "\(script) 2", "timeout": 3]
        default:
            return ["type": "command", "command": script, "timeout": 10]
        }
    }

    private static func isIsletHook(_ hook: Any) -> Bool {
        ((hook as? [String: Any])?["command"] as? String)?.contains(scriptName) == true
    }

    private static func isletHooks(in groups: Any?) -> [[String: Any]] {
        (groups as? [Any] ?? []).flatMap { group in
            isIsletHook(group) ? [group] : ((group as? [String: Any])?["hooks"] as? [Any] ?? []).filter(isIsletHook)
        }.compactMap { $0 as? [String: Any] }
    }

    private static func removingIsletHooks(from hooksByEvent: [String: Any]) -> [String: Any] {
        hooksByEvent.compactMapValues { value in
            guard !isletHooks(in: value).isEmpty else { return value }
            let kept = withoutIsletHooks(value)
            return kept.isEmpty ? nil : kept
        }
    }

    private static func withoutIsletHooks(_ groups: Any?) -> [Any] {
        (groups as? [Any] ?? []).compactMap { element in
            guard !isIsletHook(element) else { return nil }
            guard var group = element as? [String: Any], let hooks = group["hooks"] as? [Any], hooks.contains(where: isIsletHook) else { return element }
            let kept = hooks.filter { !isIsletHook($0) }
            guard !kept.isEmpty else { return nil }
            group["hooks"] = kept
            return group
        }
    }
}

extension String {
    var shellQuoted: String {
        "'" + replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
