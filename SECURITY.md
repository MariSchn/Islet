# Security

Please report vulnerabilities privately through [GitHub's security advisories](https://github.com/MariSchn/Islet/security/advisories/new) rather than in a public issue. I'll reply within a few days.

## What Islet exposes

- The Agents plugin listens on `127.0.0.1:7365` and the Scripts plugin on `127.0.0.1:7366`. Both only accept requests with a random bearer token that is stored in files only your user can read. Neither can run commands or read files on your behalf, and neither approves agent requests by itself.
- The agent hook scripts in `~/.claude`, `~/.codex` and `~/.gemini` forward session events to Islet and pass its answers to permission requests back to the agent. They talk to Islet directly even when a proxy is configured, pass nothing else back, and on a Mac they only send a permission request to a listener that runs as your user, so a program that takes over the port while Islet isn't running can't answer for you. The Pi extension in `~/.pi` only forwards session events and passes nothing back.
- For remote machines, an SSH `RemoteForward` makes the remote's `127.0.0.1:7365` reach Islet. Remote hosts get their own token, which you can revoke in Settings › Agents. On Linux, the hook scripts and the Pi extension only talk to the forwarded port when your own SSH session owns it.
- For T3 Code on other machines, the Agents plugin keeps a connection open to every machine you add, through T3 Connect. The key it uses can read the conversations in T3 Code there, but change nothing. It is valid for a year and stored in Islet's settings, which only your user can read. **Disconnect** removes it from Islet; `t3 auth session list` and `t3 auth session revoke` on the other machine end it for good.
- The Slurm plugin, which is off until you turn it on, logs in to the clusters you choose with your own `ssh` and only runs `squeue` and `sacct` there. It keeps one connection per cluster open, without port or agent forwarding. While that connection is open, programs that run as your user can log in to the cluster through it.

Islet doesn't collect analytics. It connects to the internet itself only to check for updates on GitHub and to load Spotify artwork; the GitHub plugin asks the GitHub CLI for your pull requests, the Slurm plugin asks your clusters for your jobs over SSH once you add some, and the Agents plugin asks Claude Code and Codex for your usage limits if you show them, and stays connected to T3 Code on the machines you add.
