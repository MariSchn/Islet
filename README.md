<div align="center">

<img src="docs/assets/icon.png" width="128" height="128" alt="Islet app icon">

# Islet

**Your MacBook's notch, finally pulling its weight.**

Islet turns the notch into a home for small, glanceable tools: your coding agents, music, files, calendar and more.<br>Every screen is a plugin, and you can write your own in a few lines of SwiftUI.

<a href="https://github.com/MariSchn/Islet/releases/latest"><b>Download</b></a>

<sub>Free and open source · macOS 15 Sequoia or later · works on Macs without a notch too</sub>

<br>

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/islet-notch-demo.webp">
  <source type="image/avif" srcset="docs/assets/islet-notch-demo.avif">
  <img src="docs/assets/islet-notch-demo.webp" width="880" alt="A day with Islet: in the morning, an agent asks to run a test and is allowed from the notch. A meeting is joined and a file dropped on the notch for later. In the afternoon, pull requests, timers, downloads, system stats and scripts pass by. At sunset, the answer of a finished agent is read in the notch, and music plays at night">
</picture>

</div>

<br>

## Why Islet?

- **Answer your coding agents from the notch.** Allow a command, answer a question or jump to the right terminal tab without leaving what you're doing.
- **Useful out of the box.** Ten built-in plugins, from music controls to a file shelf, calendar, timers and system stats.
- **Everything is a plugin.** The built-in screens use the same public API as yours, and Islet handles the notch shape, hover, animations, displays and settings.
- **Private by design.** No account, no analytics. Your data stays on your Mac.

<br>

## Install

1. Download `Islet-<version>.dmg` from the [latest release](https://github.com/MariSchn/Islet/releases/latest), open it and drag Islet into Applications.
2. Open Islet. It isn't notarized by Apple (that needs a paid developer account), so macOS blocks the first launch: click **Done**, open **System Settings › Privacy & Security** and click **Open Anyway** next to the message about Islet. You only do this once; Islet installs its own updates.
3. The settings window opens on first launch; turn on **Open Islet at login** there.
4. Hover over the notch to open it.

Some plugins need a one-time setup:

| Plugin | Setup |
| --- | --- |
| Agents | Under **Settings › Agents**, click **Connect** next to Claude Code, Codex, Antigravity or Pi and restart running sessions. For usage limits, also turn on **Show usage limits**. |
| Media, Calendar, Downloads | Allow access when macOS asks. |
| GitHub | Install the [GitHub CLI](https://cli.github.com) with `brew install gh` and run `gh auth login`. |
| Scripts | Install the `islet` command under **Settings › Scripts**. |
| Slurm | Turn it on under **Settings › Plugins** and choose your clusters under **Settings › Slurm**. Logging in with `ssh` has to work without a password prompt. |

### Build from source

You need macOS 15 or later, Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen). No Apple Developer account is needed.

```sh
brew install xcodegen
git clone https://github.com/MariSchn/Islet.git
cd Islet
xcodegen generate
xcodebuild -project Islet.xcodeproj -scheme Islet -configuration Release -derivedDataPath DerivedData build
cp -R DerivedData/Build/Products/Release/Islet.app /Applications/
```

To update, quit Islet, run `git pull` and the last three commands again.

<br>

## Built-in plugins

They are ordinary plugins on the same API as yours. Turn off the ones you don't need under **Settings › Plugins**, and drag them into your favourite order. Slurm is off until you turn it on.

### Agents

<img src="docs/assets/agents.png" alt="The Agents screen: the Claude and Codex usage limits next to the settings button, a session asking to run a test command with Allow, Always allow and Deny buttons, a finished Codex session with the beginning of its answer, a working session and an older one">

Every **Claude Code**, **Codex**, **Antigravity** and **Pi** session, live:

- Allow or deny permission requests and answer questions from the notch.
- Read what an agent answered as soon as it's done. New results stay on top until you've opened them.
- See each session's state, current tool call, model, context use, cost, branch and pull request.
- Jump to the session's terminal tab, tmux pane or editor window in one click.
- Follow sessions on remote machines over SSH or through T3 Code, and keep an eye on your Claude and Codex usage limits.

### Media

<img src="docs/assets/media.png" alt="The Media screen: album artwork that glows onto the notch, track title and artist, shuffle, previous, pause, next and repeat buttons, a timeline, and buttons for the output device, the volume and playlists">

Controls **Spotify** and **Apple Music**, with volume, output devices and Apple Music playlists. The player takes its colors from the artwork.

### Shelf

<img src="docs/assets/shelf.png" alt="The Shelf screen with a PDF, a Keynote file, a selected image, a folder and a zip archive, and AirDrop next to them">

Drop files, text, links or images on the notch to park them, then drag them into any app, preview them with Quick Look or share them. Drop something on AirDrop to send it to a device nearby.

### Calendar

<img src="docs/assets/calendar.png" alt="The Calendar screen: the meeting in progress with a ring that counts down and a Join button, and the other events of today and tomorrow">

Today's and tomorrow's events, a **Join** button for Zoom, Meet, Teams and Webex, and a countdown to the next one in the collapsed notch.

### GitHub

<img src="docs/assets/github.png" alt="The GitHub screen: three of your pull requests with their review state and CI status, and one pull request waiting for your review">

Your pull requests and review requests with their review and CI status, and an announcement when checks fail or someone approves. Uses the [GitHub CLI](https://cli.github.com).

### Timer

<img src="docs/assets/timer.png" alt="The Timer screen: presets, a custom duration, a running 25-minute timer and a paused 5-minute timer">

Countdown timers, a Pomodoro mode and a stopwatch. The soonest timer shows as a ring in the collapsed notch.

### System

<img src="docs/assets/system.png" alt="The System screen: CPU, memory and network with graphs, free disk space, battery and the top three processes">

CPU, memory, network, disk and battery with your busiest processes. The collapsed notch only speaks up when something needs attention.

### Downloads

<img src="docs/assets/downloads.png" alt="The Downloads screen: a download in progress and three recent downloads">

Progress and time left of what is arriving in your Downloads folder, and the most recent files ready to open or drag into any app.

### Scripts

<img src="docs/assets/scripts.png" alt="The Scripts screen: a build and an export with their progress and the time left, and a running backup">

Put your own scripts in the notch with the `islet` command-line tool or a local HTTP API:

```sh
islet run backup -- rsync -a ~/Projects /Volumes/Backup
islet progress export 40% "Exporting promo-v3.mp4"
islet announce "Deploy finished" --symbol checkmark
```

If Islet isn't running, `islet` only prints a message, so your scripts go on without it.

### Slurm

<img src="docs/assets/slurm.png" alt="The Slurm screen: a job that ran out of memory, a running job opened to show when it started and has to end, a job array with running and queued tasks, and a line with earlier results">

Your queued and running jobs on one or more **Slurm** clusters with the time they have left or still wait, and an announcement when a job starts, finishes or fails. Results stay on top until you have looked at them and leave the list a day later. Islet asks the clusters over your own `ssh`, as often as you choose.

<br>

## The notch

<img src="docs/assets/pill.png" alt="The collapsed notch showing an orange terminal icon, a status ring and the announcement 'Flaky retry test · Wants to run a command'">

While collapsed, the notch shows a small pill next to the camera with whatever matters most right now, and splits the others off into small circles beside it when several things are going on. It opens on hover, click or a keyboard shortcut, works on every display (with a virtual notch where there is none), and hides while your Mac is locked.

<br>

## Build your own plugin

This is a complete clock for your notch:

```swift
import IsletCore
import SwiftUI

@MainActor
public final class ClockPlugin: IsletPlugin {
    public static let manifest = PluginManifest(
        id: "com.example.clock",
        displayName: "Clock",
        systemImage: "clock"
    )

    private let context: PluginContext

    public init(context: PluginContext) {
        self.context = context
    }

    public func activate() async throws {
        context.contentSize = CGSize(width: 320, height: 120)
    }

    public func makeScreen() -> AnyView {
        AnyView(
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(timeline.date, style: .time)
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        )
    }
}
```

A plugin can also:

| | |
|---|---|
| **`context.contentSize`** | Resize the notch to fit its content. |
| **`context.pillStatus`**, **`context.announce(_:)`** | Show an icon, ring, text or artwork in the collapsed notch, or flash a short message below it. |
| **`context.settings`**, **`makeSettingsView()`** | Persist preferences and add its own settings page. |
| **`acceptedDropTypes`** | Accept files, links, text or images dragged onto the notch. |
| **`context.derive`**, **`context.observe`**, **`context.isScreenVisible`** | Keep size and pill in sync with its model, and pause work while hidden. |
| **`context.storageDirectory`**, **`context.logger`** | Store data in its own folder and log through its own `os.Logger`. |

To start one, run the `/new-plugin` skill in Claude Code or follow the [getting started guide](docs/plugins/getting-started.md). The [plugin developer guide](docs/plugins/README.md) covers the full API. Plugins are compiled into the app, so add yours in a fork and [build from source](#install).

<br>

## Privacy

Islet has no account and collects no analytics. It connects to the internet only to load Spotify artwork; the GitHub plugin asks the GitHub CLI for your pull requests, the Slurm plugin asks your clusters for your jobs over SSH once you add some, and the Agents plugin asks Claude Code and Codex for your usage limits if you show them, and stays connected to T3 Code on the machines you add.

To follow your agents, Islet adds a small script to `~/.claude`, `~/.codex`, `~/.gemini` or `~/.pi` that forwards session events to Islet on your Mac (`127.0.0.1`). The optional status line connection wraps your Claude Code status line command and keeps showing your own status line. Both are removed again with **Disconnect**. See [SECURITY.md](SECURITY.md) for details.

<br>

## Uninstall

1. Under **Settings › Agents**, disconnect your agents and the status line. This restores your previous status line.
2. Under **Settings › Scripts**, remove the `islet` command if you installed it.
3. Quit Islet and move it to the Trash.
4. To remove its data too: `rm -rf ~/Library/Application\ Support/Islet` and `defaults delete com.marischn.Islet`.

<br>

## Architecture

```mermaid
flowchart LR
    subgraph plugins["Plugins"]
        direction TB
        yours["<b>Your plugin</b>"]
        builtin["Agents · Media · Shelf<br/>Calendar · GitHub · Timer<br/>System · Downloads · Scripts<br/>Slurm"]
    end
    core["<b>IsletCore</b><br/>plugin API · registry<br/>pill · settings store"]
    host["<b>IsletHost</b><br/>notch windows · animations<br/>settings · displays"]
    plugins -->|"uses IsletPlugin + PluginContext"| core
    host -->|uses| core
    style yours stroke-width:3px,stroke-dasharray:6 4
```

Plugins live in `Plugins/`, one Swift package each, and only import `IsletCore`. `IsletHost` owns the windows and animations and is the only package that uses private macOS frameworks.

<br>

## FAQ

<details>
<summary><b>Does it work on a Mac without a notch?</b></summary>
<br>
Yes. Islet draws a virtual notch at the top centre of displays without one, including external displays.
</details>

<details>
<summary><b>Will the agent hooks slow down my agent?</b></summary>
<br>
No. The hook only forwards events to Islet and gives up within a second if Islet isn't running. Only permission requests wait for your answer, and you can still answer them in the terminal.
</details>

<details>
<summary><b>Why are my usage limits not showing?</b></summary>
<br>
Connect the agent and turn on <b>Show usage limits</b> under <b>Settings › Agents</b>, and make sure <code>claude</code> and <code>codex</code> are in <code>~/.local/bin</code>, <code>/opt/homebrew/bin</code> or <code>/usr/local/bin</code>. Claude Code only reports limits for Pro, Max and Ultra plans.
</details>

<details>
<summary><b>Can I follow agents running on another machine?</b></summary>
<br>
Yes, over SSH. <b>Settings › Agents › Remote Machines</b> has the line for your SSH config and a one-time install command for the remote machine. Sessions in T3 Code also show up without SSH: run the command from <b>T3 Code on Other Machines</b> there and paste its output. That needs T3 Connect on the other machine and shows whether an agent works, needs you or is done, but not its single steps.
</details>

<br>

## Contributing

Bug reports, ideas and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and report security issues privately as described in [SECURITY.md](SECURITY.md).

## License

Islet is released under the [MIT License](LICENSE). It includes [Sparkle](https://sparkle-project.org) for updates; see [ACKNOWLEDGEMENTS.md](ACKNOWLEDGEMENTS.md).
