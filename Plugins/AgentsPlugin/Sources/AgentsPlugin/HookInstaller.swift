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

    var script: String { agent == .pi ? piExtension : hookScript }

    private var hookScript: String {
        """
        #!/bin/sh
        timeout="${1:-2}"
        event="$2"
        payload=$(cat)
        \(agent == .claudeCode ? Self.skipsCursorLines : "")\(agent == .antigravity || agent == .cursor ? "printf '{}\\n'\n" : "")title=""
        transcript=""
        name="${event:-$(printf '%s' "$payload" | sed -n 's/.*"hook_event_name":"\\([A-Za-z]*\\)".*/\\1/p')}"
        # A tunnel to a sleeping laptop accepts events without answering, which would delay every tool call.
        stalled="${0%/*}/\(Self.stalledName)"
        case "$name" in
          PreToolUse|PostToolUse|PostToolUseFailure) [ ! -e "$stalled" ] || [ -z "$(find "$stalled" -mmin -1)" ] || exit 0 ;;
        esac
        case "$name" in
          SessionStart|UserPromptSubmit|Stop|StopFailure) transcript=$(printf '%s' "$payload" | sed -n 's/.*"transcript_path":"\\([^"]*\\)".*/\\1/p') ;;
        esac
        if [ -n "$transcript" ] && [ -f "$transcript" ]; then
          titles=$(LC_ALL=C grep -E '^\\{"type":"(custom|ai)-title"' "$transcript" 2>/dev/null | grep -oE '"(customTitle|aiTitle)":"([^"\\\\]|\\\\.)*"')
          title=$(printf '%s\\n' "$titles" | grep '^"customTitle"' | tail -n 1)
          [ -n "$title" ] || title=$(printf '%s\\n' "$titles" | grep '^"aiTitle"' | tail -n 1)
          title=$(printf '%s' "$title" | sed 's/^"[A-Za-z]*":"//; s/"$//; s/\\\\"/"/g; s/\\\\\\\\/\\\\/g')
        fi
        if [ -n "$transcript" ] && [ -z "$title" ] && [ -f "${0%/*}/session_index.jsonl" ]; then
          session=$(printf '%s' "$payload" | sed -n 's/.*"session_id":"\\([^"]*\\)".*/\\1/p')
          title=$(grep -F "\\"id\\":\\"$session\\"" "${0%/*}/session_index.jsonl" 2>/dev/null | tail -n 1 | sed -nE 's/.*"thread_name":"(([^"\\\\]|\\\\.)*)".*/\\1/p' | sed 's/\\\\"/"/g; s/\\\\\\\\/\\\\/g')
        fi
        \(agent == .cursor ? Self.cursorTitleLines : "")\(agent == .claudeCode ? Self.claudeModelLines : "")branch=""
        if [ -n "$transcript" ] && [ -f "$transcript" ]; then
          branch=$(head -n 1 "$transcript" | sed -nE 's/.*"git":\\{[^}]*"branch":"([^"]*)".*/\\1/p')
        fi
        \(agent == .antigravity ? Self.antigravityBranchLines : "")\(agent == .codex ? Self.codexAutoReviewLines : "")terminal="${__CFBundleIdentifier:-$TERM_PROGRAM}"
        tty=""
        agent_pid=""
        pid=$$
        case "$name" in
          PreToolUse|PostToolUse|PostToolUseFailure|PermissionDenied|SessionEnd) ;;
          *)
            set -f
            while [ "$pid" -gt 1 ]; do
              set -- $(ps -o ppid=,tty=,comm= -p "$pid" 2>/dev/null)
              [ $# -ge 2 ] || break
              parent=$1
              case "$2" in "?"|"??") ;; *) tty="/dev/$2" ;; esac
              shift 2
              command="$*"
              command="${command##*/}"
              if [ -z "$agent_pid" ]; then
                case "${command%% *}" in \(agent == .cursor ? "Cursor|" : "")claude|claude-*|node|bun|codex|codex-*|agy|[0-9]*.[0-9]*.[0-9]*) agent_pid=$pid ;; esac
              fi
              if [ -z "$terminal" ] && [ "$(uname)" = Darwin ]; then
                vars=$(ps -E -o command= -p "$pid" 2>/dev/null | tr ' ' '\n')
                terminal=$(printf '%s\n' "$vars" | sed -n 's/^__CFBundleIdentifier=//p' | head -n 1)
                [ -n "$terminal" ] || terminal=$(printf '%s\n' "$vars" | sed -n 's/^TERM_PROGRAM=//p' | head -n 1)
              fi
              pid=$parent
            done
            ;;
        esac
        case "$terminal" in vscode) case "$VSCODE_GIT_ASKPASS_MAIN" in *[Cc]ursor*) terminal=cursor ;; esac ;; esac
        if [ -r /proc/net/tcp ]; then
          owner=$(awk '($2 == "0100007F:\(hexPort)" || $2 == "00000000:\(hexPort)") && $4 == "0A" { print $8; exit }' /proc/net/tcp)
          [ "$owner" = "$(id -u)" ] || exit 0
        fi
        case "$name" in
          PermissionRequest)
            if [ "$(uname)" = Darwin ]; then
              owner=$(PATH="$PATH:/usr/sbin" lsof -nP -a -iTCP@127.0.0.1:\(port) -sTCP:LISTEN -Fu 2>/dev/null | sed -n 's/^u//p' | head -n 1)
              [ "$owner" = "$(id -u)" ] || exit 0
            fi
            ;;
          *) exec >/dev/null ;;
        esac
        request=""
        trap '[ -n "$request" ] && kill "$request" 2>/dev/null; exit 0' HUP INT TERM
        printf '%s' "$payload" | curl -q --noproxy '*' -sf --connect-timeout 1 -m "$timeout" -K /dev/fd/3 -X POST "http://127.0.0.1:\(port)\(HookServer.hookPath)" \\
          -H "Content-Type: application/json" \\
          -H "Expect:" \\
          -H "X-Islet-Agent: \(agent.rawValue)" \\
          -H "X-Islet-Event: $event" \\
          -H "X-Islet-Host: $(hostname -s 2>/dev/null || hostname)" \\
          -H "X-Islet-Terminal: $terminal" \\
          -H "X-Islet-TTY: $tty" \\
          -H "X-Islet-PID: $agent_pid" \\
          -H "X-Islet-Tmux: $TMUX" \\
          -H "X-Islet-Tmux-Pane: $TMUX_PANE" \\
          -H "X-Islet-Title: $title" \\
          -H "X-Islet-Branch: $branch" \\
          -H "X-Islet-Model: $model" \\
          -H "X-Islet-Effort: $effort" \\
          -H "X-Islet-Context-Tokens: $tokens" \\
          -H "X-Islet-Permission-Mode: $permission_mode" \\
          --data-binary @- \(agent == .antigravity ? ">/dev/null " : "")2>/dev/null 3<<'ISLET_CONFIG' &
        header = "Authorization: Bearer \(token)"
        ISLET_CONFIG
        request=$!
        wait "$request"
        [ $? -ne 28 ] || [ "$name" = PermissionRequest ] || touch "$stalled" 2>/dev/null
        exit 0

        """
    }

    private static let claudeModelLines = """
        model=""
        effort=""
        tokens=""
        replies=$transcript
        size=2000000
        case "$name" in
          PostToolUse)
            replies=$(printf '%s' "$payload" | sed -n 's/.*"transcript_path":"\\([^"]*\\)".*/\\1/p')
            size=200000 ;;
        esac
        if [ -n "$replies" ] && [ -f "$replies" ]; then
          reply=$(tail -c "$size" "$replies" 2>/dev/null | grep -a '"type":"assistant"' | grep -a -v '"model":"<synthetic>"' | tail -n 1)
          model=$(printf '%s' "$reply" | sed -nE 's/.*"message":\\{"model":"([^"]*)".*/\\1/p')
          effort=$(printf '%s' "$reply" | sed -nE 's/.*"type":"assistant".*"effort":"([a-z]*)".*/\\1/p')
          tokens=$(printf '%s' "$reply" | sed -nE 's/.*"usage":\\{"input_tokens":([0-9]+),"cache_creation_input_tokens":([0-9]+),"cache_read_input_tokens":([0-9]+).*/\\1+\\2+\\3/p')
          [ -z "$tokens" ] || tokens=$(($tokens))
        fi

        """

    private static let antigravityBranchLines = """
        branch=""
        case "$event" in
          PreInvocation|Stop)
            workspace=$(printf '%s' "$payload" | sed -n 's/.*"workspacePaths":\\["\\([^"]*\\)".*/\\1/p')
            [ -n "$workspace" ] && branch=$(git -C "$workspace" branch --show-current 2>/dev/null) ;;
        esac

        """

    // Codex asks its hooks before its automatic reviewer decides, and only the rollout tells who reviews.
    private static let codexAutoReviewLines = """
        permission_mode=""
        case "$name" in
          PermissionRequest)
            rollout=$(printf '%s' "$payload" | sed -n 's/.*"transcript_path":"\\([^"]*\\)".*/\\1/p')
            case "$(grep '"type":"turn_context"' "$rollout" 2>/dev/null | tail -n 1)" in
              *'"approval_policy":"untrusted"'*) ;;
              *'"approvals_reviewer":"auto_review"'*|*'"approvals_reviewer":"guardian_subagent"'*) permission_mode=auto ;;
            esac ;;
        esac

        """

    private static let skipsCursorLines = """
        case "$payload" in *'"cursor_version":"'*) exit 0 ;; esac

        """

    private static let cursorTitleLines = """
        case "$name" in
          SessionStart|SessionEnd) ;;
          *)
            conversation=$(printf '%s' "$payload" | grep -oE '"conversation_id":"[0-9A-Za-z-]*"' | head -n 1 | sed 's/.*:"//; s/"$//')
            database="$HOME/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
            if [ -n "$conversation" ] && [ -f "$database" ]; then
              title=$(sqlite3 -readonly -cmd '.timeout 500' "$database" "select json_extract(value, '$.name') from cursorDiskKV where key = 'composerData:$conversation'" 2>/dev/null | tr '\\r\\n' '  ' | sed 's/ *$//')
            fi ;;
        esac

        """

    var hexPort: String {
        String(format: "%04X", port)
    }

    func remoteInstallCommand(code: String, scriptHash: String) -> String {
        let verify = #"import hashlib,subprocess,sys; s=sys.stdin.buffer.read(); sys.exit("Islet: could not reach Islet, is the SSH tunnel up?" if not s else "Islet: this install command expired or was replaced, copy a new one in Islet" if s.startswith(b"{") else "Islet: unexpected install script, not running it" if hashlib.sha256(s).hexdigest()!="\#(scriptHash)" else subprocess.run(["sh"],input=s).returncode)"#
        return "printf 'header = \"Authorization: Bearer \(code)\"\\n' | curl -q --noproxy '*' -s -K - http://127.0.0.1:\(port)\(HookServer.installPath) | python3 -c '\(verify)'"
    }

    var sshConfigSnippet: String {
        "RemoteForward \(port) 127.0.0.1:\(port)"
    }

    static func remoteInstallScript(for installers: [HookInstaller]) -> String {
        var script = """
        #!/bin/sh
        set -e
        command -v python3 >/dev/null 2>&1 || { echo "Islet: python3 is required to update hook settings" >&2; exit 1; }
        install_hooks() {
          dir="$1"
          script="$dir/\(scriptName)"
          mkdir -p "$dir"
          (umask 077 && printf '%s\n' "$3" > "$script")
          chmod 700 "$script"
          python3 - "$dir/$2" "$script" "$4" <<'ISLET_SETTINGS'
        import json, os, sys, tempfile
        path, script, entries = os.path.realpath(sys.argv[1]), sys.argv[2], json.loads(sys.argv[3])
        settings = {}
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                text = f.read()
            settings = json.loads(text) if text.strip() else {}
        if not isinstance(settings, dict) or not isinstance(settings.setdefault("hooks", {}), dict):
            sys.exit(f"Islet: {path} has an unexpected format, not changing it")
        hooks = settings["hooks"]
        def islet(hook):
            return isinstance(hook, dict) and "\(scriptName)" in str(hook.get("command", ""))
        for event, entry in entries.items():
            entry["command"] = entry["command"].replace("'\(scriptPlaceholder)'", "'" + script.replace("'", "'\\\\''") + "'")
            groups = []
            for group in hooks.get(event) if isinstance(hooks.get(event), list) else []:
                if isinstance(group, dict) and isinstance(group.get("hooks"), list) and any(islet(h) for h in group["hooks"]):
                    kept = [h for h in group["hooks"] if not islet(h)]
                    if not kept:
                        continue
                    group = dict(group, hooks=kept)
                groups.append(group)
            groups.append({"hooks": [entry]})
            hooks[event] = groups
        fd, temp = tempfile.mkstemp(prefix=".islet-", dir=os.path.dirname(path))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(settings, f, indent=2, sort_keys=True, ensure_ascii=False)
                f.write("\\n")
            if os.path.exists(path):
                os.chmod(temp, os.stat(path).st_mode & 0o7777)
            os.replace(temp, path)
        except BaseException:
            os.unlink(temp)
            raise
        ISLET_SETTINGS
          echo "Islet hooks installed in $dir."
        }
        install_extension() {
          mkdir -p "$1/extensions"
          (umask 077 && printf '%s\n' "$2" > "$1/extensions/islet.js")
          echo "Islet extension installed in $1."
        }

        """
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
