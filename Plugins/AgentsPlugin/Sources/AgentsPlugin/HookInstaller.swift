import Foundation

struct HookInstaller: Sendable {
    static let scriptName = "islet-hook.sh"
    static let stalledName = "islet-hook.stalled"
    static let antigravityHookName = "islet"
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
        self.init(agent: agent, directory: home.appending(path: agent.hookPath, directoryHint: .isDirectory), port: port, token: token)
    }

    var events: [String] {
        switch agent {
        case .claudeCode: ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PermissionDenied", "Notification", "Stop", "StopFailure"]
        case .codex: ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop"]
        case .antigravity: ["PreInvocation", "PostToolUse", "Stop"]
        case .cursor: Array(Self.cursorEvents.keys).sorted()
        case .pi: []
        }
    }

    static let cursorEvents = ["sessionStart": "SessionStart", "sessionEnd": "SessionEnd", "beforeSubmitPrompt": "UserPromptSubmit", "preToolUse": "PreToolUse", "postToolUse": "PostToolUse", "postToolUseFailure": "PostToolUseFailure", "subagentStart": "SubagentStart", "stop": "Stop"]

    var settingsFileName: String {
        switch agent {
        case .claudeCode, .pi: "settings.json"
        case .codex, .antigravity, .cursor: "hooks.json"
        }
    }

    private var remoteDirectoryExpression: String {
        switch agent {
        case .claudeCode: "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
        case .codex: "${CODEX_HOME:-$HOME/.codex}"
        case .antigravity: "$HOME/.gemini/config"
        case .cursor: "$HOME/.cursor"
        case .pi: "${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
        }
    }

    var scriptURL: URL { directory.appending(path: agent == .pi ? "extensions/islet.js" : Self.scriptName) }
    var settingsURL: URL { directory.appending(path: settingsFileName) }
    private var settingsFile: SettingsFile { SettingsFile(url: settingsURL) }

    var script: String {
        (agent == .pi ? ScriptTemplate.piExtension : .hook).filled(agent: agent, port: port, token: token)
    }

    func remoteInstallCommand(code: String, scriptHash: String) -> String {
        let verify = #"import hashlib,subprocess,sys; s=sys.stdin.buffer.read(); sys.exit("Islet: could not reach Islet, is the SSH tunnel up?" if not s else "Islet: this install command expired or was replaced, copy a new one in Islet" if s.startswith(b"{") else "Islet: unexpected install script, not running it" if hashlib.sha256(s).hexdigest()!="\#(scriptHash)" else subprocess.run(["sh"],input=s).returncode)"#
        return "printf 'header = \"Authorization: Bearer \(code)\"\\n' | curl -q --noproxy '*' -s -K - http://127.0.0.1:\(port)\(HookServer.installPath) | python3 -c '\(verify)'"
    }

    var sshConfigSnippet: String {
        "RemoteForward \(port) 127.0.0.1:\(port)"
    }

    static func remoteInstallScript(for installers: [HookInstaller]) -> String {
        var script = ScriptTemplate.remoteInstall.text
        for installer in installers {
            if installer.agent == .pi {
                script += "[ -d \"\(installer.remoteDirectoryExpression)\" ] && install_extension \"\(installer.remoteDirectoryExpression)\" \(installer.script.trimmingCharacters(in: .newlines).shellQuoted)\n"
                continue
            }
            let entries = installer.events.reduce(into: [String: Any]()) { $0[$1] = hookEntry(for: $1, script: scriptPlaceholder) }
            let data = try! JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys, .withoutEscapingSlashes])
            let arguments = "\"\(installer.remoteDirectoryExpression)\" \(installer.settingsFileName) \(installer.script.trimmingCharacters(in: .newlines).shellQuoted) \(String(decoding: data, as: UTF8.self).shellQuoted)"
            let condition = installer.agent == .claudeCode ? "" : "[ -d \"\(installer.remoteDirectoryExpression)\" ] && "
            script += "\(condition)install_hooks \(arguments)\n"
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
        if agent == .pi { return FileManager.default.fileExists(atPath: scriptURL.path) }
        if agent == .antigravity {
            return (try? settingsFile.read())??[Self.antigravityHookName] != nil
        }
        guard let settings = try? settingsFile.read(), let hooks = settings["hooks"] as? [String: Any] else { return false }
        return events.contains { !Self.isletHooks(in: hooks[$0]).isEmpty }
    }

    private var hasAllHooks: Bool {
        if agent == .pi { return hasAnyHooks }
        if agent == .antigravity {
            guard let hook = (try? settingsFile.read())??[Self.antigravityHookName] as? [String: Any] else { return false }
            return NSDictionary(dictionary: hook).isEqual(to: antigravityHook)
        }
        guard let settings = try? settingsFile.read(), let hooks = settings["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { event in
            Self.isletHooks(in: hooks[event]).contains { NSDictionary(dictionary: $0).isEqual(to: hookEntry(for: event)) }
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
        guard agent != .pi else { return }

        var settings = try settingsFile.read() ?? [:]
        if agent == .antigravity {
            settings[Self.antigravityHookName] = antigravityHook
            try settingsFile.write(settings)
            return
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for event in events {
            var groups = Self.withoutIsletHooks(hooks[event])
            let entry: [String: Any] = agent == .cursor ? hookEntry(for: event) : ["hooks": [hookEntry(for: event)]]
            groups.append(entry)
            hooks[event] = groups
        }
        settings["hooks"] = hooks
        if agent == .cursor, settings["version"] == nil { settings["version"] = 1 }
        try settingsFile.write(settings)
    }

    func uninstall() throws {
        if agent == .antigravity {
            if var settings = try settingsFile.read(), settings[Self.antigravityHookName] != nil {
                settings[Self.antigravityHookName] = nil
                try settingsFile.write(settings)
            }
        } else if agent != .pi, var settings = try settingsFile.read(), var hooks = settings["hooks"] as? [String: Any] {
            for (event, value) in hooks {
                guard let groups = value as? [Any], !Self.isletHooks(in: groups).isEmpty else { continue }
                let kept = Self.withoutIsletHooks(groups)
                hooks[event] = kept.isEmpty ? nil : kept
            }
            settings["hooks"] = hooks.isEmpty && agent != .cursor ? nil : hooks
            try settingsFile.write(settings)
        }
        try? FileManager.default.removeItem(at: scriptURL)
        try? FileManager.default.removeItem(at: directory.appending(path: Self.stalledName))
    }

    private func hookEntry(for event: String) -> [String: Any] {
        guard agent == .cursor, let name = Self.cursorEvents[event] else { return Self.hookEntry(for: event, script: scriptURL.path) }
        let quoted = scriptURL.path.shellQuoted
        return name == "SessionEnd" ? ["command": "\(quoted) 2 \(name)", "timeout": 3] : ["command": "\(quoted) 2 \(name)", "timeout": 5]
    }

    static func hookEntry(for event: String, script: String) -> [String: Any] {
        let quoted = script.shellQuoted
        switch event {
        case "PermissionRequest":
            let seconds = Int(HookServer.replyTimeout.components.seconds)
            return ["type": "command", "command": "\(quoted) \(seconds)", "timeout": seconds + 5]
        case "SessionEnd":
            return ["type": "command", "command": "\(quoted) 2", "timeout": 3]
        default:
            return ["type": "command", "command": quoted, "timeout": 10]
        }
    }

    var antigravityHook: [String: Any] {
        let quoted = scriptURL.path.shellQuoted
        return events.reduce(into: [String: Any]()) { hook, event in
            let entry: [String: Any] = ["type": "command", "command": "\(quoted) 2 \(event)", "timeout": 5]
            hook[event] = event == "PostToolUse" ? [["matcher": "*", "hooks": [entry]]] : [entry]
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
