#!/bin/sh
set -e
command -v python3 >/dev/null 2>&1 || { echo "Islet: python3 is required to update hook settings" >&2; exit 1; }
install_hooks() {
  dir="$1"
  script="$dir/islet-hook.sh"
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
    return isinstance(hook, dict) and "islet-hook.sh" in str(hook.get("command", ""))
for event, entry in entries.items():
    entry["command"] = entry["command"].replace("'__ISLET_SCRIPT__'", "'" + script.replace("'", "'\\''") + "'")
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
        f.write("\n")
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
