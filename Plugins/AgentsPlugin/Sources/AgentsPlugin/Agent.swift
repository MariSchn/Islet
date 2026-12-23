extension AgentSession {
    /// A new agent needs a profile and a logo, and `islet-hook.sh` and `HookEvent.decode` have to know what is special about its events.
    enum Agent: String, Sendable, CaseIterable, Codable {
        case claudeCode = "claude-code"
        case codex
        case antigravity
        case cursor
        case pi

        var displayName: String { profile.displayName }
        var logo: AgentLogo.Kind { profile.logo }
    }
}

/// How an agent is shown and connected. Folders are relative to the home folder.
struct AgentProfile {
    /// The events to report, and how the hook file lists hooks.
    enum Hooks {
        /// `{"hooks": {event: [{"hooks": [hook]}]}}`
        case groups([String])
        /// `{"hooks": {event: [hook]}, "version": 1}`, with Islet's names for the events.
        case flat([String: String])
        /// `{name: {event: [hook]}}`
        case named(String, [String])
    }

    var displayName: String
    var logo: AgentLogo.Kind
    /// Exists if the agent is installed. An agent without one is always offered.
    var installationFolder: String?
    var hookFolder: String
    /// The hook folder on other machines as a shell expression, for agents that can be followed there.
    var remoteHookFolder: String?
    var hookFile: String
    /// `nil` if the hook file is a script that the agent runs by itself.
    var hooks: Hooks?
    var script = ScriptTemplate.hook
    var statusLineFolder: String?
    var settingsNote: String
}

extension AgentSession.Agent {
    var profile: AgentProfile {
        switch self {
        case .claudeCode:
            AgentProfile(
                displayName: "Claude Code",
                logo: .claude,
                hookFolder: ".claude",
                remoteHookFolder: "${CLAUDE_CONFIG_DIR:-$HOME/.claude}",
                hookFile: "settings.json",
                hooks: .groups(["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "PermissionDenied", "Notification", "Stop", "StopFailure"]),
                statusLineFolder: ".claude",
                settingsNote: "In auto mode, Claude Code's permission prompts can only be answered in its terminal or editor."
            )
        case .codex:
            AgentProfile(
                displayName: "Codex",
                logo: .codex,
                installationFolder: ".codex",
                hookFolder: ".codex",
                remoteHookFolder: "${CODEX_HOME:-$HOME/.codex}",
                hookFile: "hooks.json",
                hooks: .groups(["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop"]),
                settingsNote: "Codex also needs its hooks feature turned on in ~/.codex/config.toml, and the hooks trusted once with /hooks. Codex shows a permission prompt either in Islet or in its terminal or editor, never both. When you answer them there, Islet still tells you when Codex needs you."
            )
        case .antigravity:
            AgentProfile(
                displayName: "Antigravity",
                logo: .gemini,
                installationFolder: ".gemini/antigravity-cli",
                hookFolder: ".gemini/config",
                hookFile: "hooks.json",
                hooks: .named("islet", ["PreInvocation", "PostToolUse", "Stop"]),
                statusLineFolder: ".gemini/antigravity-cli",
                settingsNote: "Antigravity can't ask for permission through hooks, so answer its prompts in the terminal."
            )
        case .cursor:
            AgentProfile(
                displayName: "Cursor",
                logo: .cursor,
                installationFolder: ".cursor",
                hookFolder: ".cursor",
                hookFile: "hooks.json",
                hooks: .flat(["sessionStart": "SessionStart", "sessionEnd": "SessionEnd", "beforeSubmitPrompt": "UserPromptSubmit", "preToolUse": "PreToolUse", "postToolUse": "PostToolUse", "postToolUseFailure": "PostToolUseFailure", "subagentStart": "SubagentStart", "stop": "Stop"]),
                settingsNote: "Cursor's approval prompts don't reach Islet, so answer them in Cursor."
            )
        case .pi:
            AgentProfile(
                displayName: "Pi",
                logo: .pi,
                installationFolder: ".pi/agent",
                hookFolder: ".pi/agent",
                remoteHookFolder: "${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}",
                hookFile: "extensions/islet.js",
                script: .piExtension,
                settingsNote: "Islet tells you when a Pi extension asks you something, but you answer it in Pi."
            )
        }
    }
}
