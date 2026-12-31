#!/bin/sh
# Reports the events of a coding agent to Islet. Islet writes this file, so changes to it get lost.
agent="@AGENT@"
timeout="${1:-2}"
event="$2"
payload=$(cat)
value() { printf '%s' "$payload" | sed -n 's/.*"'"$1"'":"\([^"]*\)".*/\1/p'; }

case "$agent" in
  # Cursor also runs the hooks in Claude Code's settings.
  claude-code) case "$payload" in *'"cursor_version":"'*) exit 0 ;; esac ;;
  antigravity|cursor) printf '{}\n' ;;
esac
name="${event:-$(value hook_event_name)}"

# A tunnel to a sleeping laptop accepts events without answering, which would delay every tool call.
stalled="${0%/*}/islet-hook.stalled"
case "$name" in
  PreToolUse|PostToolUse|PostToolUseFailure) [ ! -e "$stalled" ] || [ -z "$(find "$stalled" -mmin -1)" ] || exit 0 ;;
esac

title=""
branch=""
model=""
effort=""
tokens=""
permission_mode=""
# Whether another agent delegated the task in T3 Code. Agents that the user starts in its terminal aren't its own.
delegated=0
[ "$TERM_PROGRAM" = t3code ] || case "$T3CODE_THREAD_ID" in thread:delegated-task:*) delegated=1 ;; esac
case "$agent" in
  claude-code)
    case "$name" in
      SessionStart|UserPromptSubmit|PostToolUse|Stop|StopFailure) transcript=$(value transcript_path) ;;
      *) transcript="" ;;
    esac
    if [ -n "$transcript" ] && [ -f "$transcript" ]; then
      size=200000
      if [ "$name" != PostToolUse ]; then
        size=2000000
        titles=$(LC_ALL=C grep -E '^\{"type":"(custom|ai)-title"' "$transcript" 2>/dev/null | grep -oE '"(customTitle|aiTitle)":"([^"\\]|\\.)*"')
        title=$(printf '%s\n' "$titles" | grep '^"customTitle"' | tail -n 1)
        [ -n "$title" ] || title=$(printf '%s\n' "$titles" | grep '^"aiTitle"' | tail -n 1)
        title=$(printf '%s' "$title" | sed 's/^"[A-Za-z]*":"//; s/"$//; s/\\"/"/g; s/\\\\/\\/g')
      fi
      reply=$(tail -c "$size" "$transcript" 2>/dev/null | grep -a '"type":"assistant"' | grep -a -v '"model":"<synthetic>"' | tail -n 1)
      model=$(printf '%s' "$reply" | sed -nE 's/.*"message":\{"model":"([^"]*)".*/\1/p')
      effort=$(printf '%s' "$reply" | sed -nE 's/.*"type":"assistant".*"effort":"([a-z]*)".*/\1/p')
      tokens=$(printf '%s' "$reply" | sed -nE 's/.*"usage":\{"input_tokens":([0-9]+),"cache_creation_input_tokens":([0-9]+),"cache_read_input_tokens":([0-9]+).*/\1+\2+\3/p')
      [ -z "$tokens" ] || tokens=$(($tokens))
    fi ;;
  codex)
    # T3 Code doesn't tell Codex its thread, but marks its rollout.
    [ "$delegated" = 1 ] || delegated=""
    case "$name" in
      SessionStart|UserPromptSubmit|Stop)
        title=$(grep -F "\"id\":\"$(value session_id)\"" "${0%/*}/session_index.jsonl" 2>/dev/null | tail -n 1 | sed -nE 's/.*"thread_name":"(([^"\\]|\\.)*)".*/\1/p' | sed 's/\\"/"/g; s/\\\\/\\/g')
        meta=$(head -n 1 "$(value transcript_path)" 2>/dev/null)
        branch=$(printf '%s' "$meta" | sed -nE 's/.*"git":\{[^}]*"branch":"([^"]*)".*/\1/p')
        # Codex's own helpers, such as its reviewer, report as the session that they work for.
        case "$CODEX_INTERNAL_ORIGINATOR_OVERRIDE$meta" in *'"source":{"subagent":'*) ;; "T3 Code"*'"thread_source":"subagent"'*) delegated=1 ;; esac
        delegated="${delegated:-0}" ;;
      PermissionRequest)
        # Codex asks its hooks before its automatic reviewer decides, and only the rollout tells who reviews.
        case "$(grep '"type":"turn_context"' "$(value transcript_path)" 2>/dev/null | tail -n 1)" in
          *'"approval_policy":"untrusted"'*) ;;
          *'"approvals_reviewer":"auto_review"'*|*'"approvals_reviewer":"guardian_subagent"'*) permission_mode=auto ;;
        esac ;;
    esac ;;
  antigravity)
    case "$name" in
      PreInvocation|Stop)
        workspace=$(printf '%s' "$payload" | sed -n 's/.*"workspacePaths":\["\([^"]*\)".*/\1/p')
        [ -z "$workspace" ] || branch=$(git -C "$workspace" branch --show-current 2>/dev/null) ;;
    esac ;;
  cursor)
    case "$name" in
      SessionStart) ;;
      *)
        conversation=$(printf '%s' "$payload" | grep -oE '"conversation_id":"[0-9A-Za-z-]*"' | head -n 1 | sed 's/.*:"//; s/"$//')
        database="$HOME/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
        if [ -n "$conversation" ] && [ -f "$database" ]; then
          title=$(sqlite3 -readonly -cmd '.timeout 500' "$database" "select json_extract(value, '$.name') from cursorDiskKV where key = 'composerData:$conversation'" 2>/dev/null | tr '\r\n' '  ' | sed 's/ *$//')
        fi ;;
    esac ;;
esac

terminal="${__CFBundleIdentifier:-$TERM_PROGRAM}"
# Outside of its Mac app, T3 Code has no bundle identifier. Agents that the user starts in its terminal aren't its own.
if [ -z "$__CFBundleIdentifier" ] && [ "$TERM_PROGRAM" != t3code ] && { [ -n "$T3CODE_THREAD_ID" ] || [ "$CODEX_INTERNAL_ORIGINATOR_OVERRIDE" = "T3 Code" ]; }; then
  terminal=com.t3tools.t3code
fi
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
        case "$agent:${command%% *}" in
          cursor:Cursor|*:claude|*:claude-*|*:node|*:bun|*:codex|*:codex-*|*:agy|*:[0-9]*.[0-9]*.[0-9]*) agent_pid=$pid ;;
        esac
      fi
      if [ -z "$terminal" ] && [ "$(uname)" = Darwin ]; then
        vars=$(ps -E -o command= -p "$pid" 2>/dev/null | tr ' ' '\n')
        terminal=$(printf '%s\n' "$vars" | sed -n 's/^__CFBundleIdentifier=//p' | head -n 1)
        [ -n "$terminal" ] || terminal=$(printf '%s\n' "$vars" | sed -n 's/^TERM_PROGRAM=//p' | head -n 1)
      fi
      pid=$parent
    done ;;
esac
case "$terminal" in vscode) case "$VSCODE_GIT_ASKPASS_MAIN" in *[Cc]ursor*) terminal=cursor ;; esac ;; esac

# On a shared machine, someone else could be listening on the port.
if [ -r /proc/net/tcp ]; then
  owner=$(awk '($2 == "0100007F:@HEX_PORT@" || $2 == "00000000:@HEX_PORT@") && $4 == "0A" { print $8; exit }' /proc/net/tcp)
  [ "$owner" = "$(id -u)" ] || exit 0
fi
case "$name" in
  PermissionRequest)
    if [ "$(uname)" = Darwin ]; then
      owner=$(PATH="$PATH:/usr/sbin" lsof -nP -a -iTCP@127.0.0.1:@PORT@ -sTCP:LISTEN -Fu 2>/dev/null | sed -n 's/^u//p' | head -n 1)
      [ "$owner" = "$(id -u)" ] || exit 0
    fi ;;
  *) exec >/dev/null ;;
esac

request=""
trap '[ -n "$request" ] && kill "$request" 2>/dev/null; exit 0' HUP INT TERM
printf '%s' "$payload" | curl -q --noproxy '*' -sf --connect-timeout 1 -m "$timeout" -K /dev/fd/3 -X POST "http://127.0.0.1:@PORT@/hook" \
  -H "Content-Type: application/json" \
  -H "Expect:" \
  -H "X-Islet-Agent: $agent" \
  -H "X-Islet-Event: $event" \
  -H "X-Islet-Host: $(hostname -s 2>/dev/null || hostname)" \
  -H "X-Islet-Terminal: $terminal" \
  -H "X-Islet-TTY: $tty" \
  -H "X-Islet-PID: $agent_pid" \
  -H "X-Islet-Tmux: $TMUX" \
  -H "X-Islet-Tmux-Pane: $TMUX_PANE" \
  -H "X-Islet-Title: $title" \
  -H "X-Islet-Branch: $branch" \
  -H "X-Islet-Model: $model" \
  -H "X-Islet-Effort: $effort" \
  -H "X-Islet-Context-Tokens: $tokens" \
  -H "X-Islet-Permission-Mode: $permission_mode" \
  -H "X-Islet-Delegated: $delegated" \
  --data-binary @- 2>/dev/null 3<<'ISLET_CONFIG' &
header = "Authorization: Bearer @TOKEN@"
ISLET_CONFIG
request=$!
wait "$request"
[ $? -ne 28 ] || [ "$name" = PermissionRequest ] || touch "$stalled" 2>/dev/null
exit 0
