import AppKit
import IsletCore
import SwiftUI

struct AgentsSettings: View {
    @Bindable var controller: AgentsController
    @State private var error: String?
    @State private var confirmsRemoteReset = false
    @State private var t3Line = ""

    private var claudeStatusLine: StatusLineInstaller.State {
        controller.statusLineStates[.claudeCode] ?? .notInstalled
    }

    var body: some View {
        Section {
            ForEach(controller.availableAgents, id: \.self) { agent in
                AgentRow(agent: agent, isInstalled: controller.installedHooks.contains(agent), error: $error) {
                    try controller.toggleHooks(for: agent)
                }
            }
            if controller.isAvailable(.codex) {
                Toggle(isOn: $controller.answersCodexPermissionsInTerminal) {
                    SettingLabel("Answer Codex permission prompts in the terminal", info: "Codex shows a permission prompt either in Islet or in its terminal or editor, never both. When you answer them there, Islet still tells you when Codex needs you.")
                }
            }
            if let serverError = controller.serverError {
                Label(serverError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
        } header: {
            SettingLabel("Connected Agents", info: "Connecting adds a small script to the agent's settings folder, so the agent reports its sessions to Islet. Nothing leaves your Mac.")
        } footer: {
            Text("After connecting an agent, restart its running sessions.")
        }
        .onAppear { controller.refreshInstallState() }

        Section {
            Toggle(isOn: $controller.showsUsage) {
                SettingLabel("Show usage limits", info: "Islet asks Claude Code and Codex for your limits after a reply and when you open the Agents screen. Claude Code has limits only on Pro, Max and Ultra plans.")
            }
            if controller.showsUsage {
                Toggle("5-hour limit", isOn: $controller.display.showsFiveHourLimit)
                    .disabled(!controller.display.showsWeeklyLimit)
                Toggle("Weekly limit", isOn: $controller.display.showsWeeklyLimit)
                    .disabled(!controller.display.showsFiveHourLimit)
                if controller.display.showsFiveHourLimit, controller.display.showsWeeklyLimit {
                    Picker(selection: $controller.display.usagePriority) {
                        ForEach(DisplaySettings.UsagePriority.allCases) { priority in
                            Text(priority.displayName).tag(priority)
                        }
                    } label: {
                        SettingLabel("Percentage shown", info: "While no 5-hour window is in use, or once the weekly limit is used up, the weekly limit is shown either way.")
                    }
                }
                Toggle("Time until the limits reset", isOn: $controller.display.showsResetTimes)
            }
            StatusLineRow(title: "Claude Code status line", info: "In a terminal, Claude Code reports limits and session names live to its status line. Islet reads them there and then runs your own status line command, so your status line stays the same. While any status line is set, Claude Code hides its keyboard hints.", state: claudeStatusLine, error: $error) {
                try controller.toggleStatusLine(for: .claudeCode)
            }
            if claudeStatusLine == .replaced {
                Label("The status line was changed outside Islet, so live usage limits and session names no longer arrive. Reconnecting keeps your new status line.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if controller.showsUsage, controller.usage.usage(of: .claudeCode) == nil {
                Text("Claude Code hasn't reported any limits yet.")
                    .foregroundStyle(.secondary)
            }
            if controller.isAvailable(.antigravity), let state = controller.statusLineStates[.antigravity] {
                StatusLineRow(title: "Antigravity status line", info: "Antigravity reports its limits only to its status line in a terminal. Your own status line stays the same.", state: state, error: $error) {
                    try controller.toggleStatusLine(for: .antigravity)
                }
            }
        } header: {
            Text("Usage Limits")
        }

        Section {
            Toggle("Play a sound when an agent needs you", isOn: $controller.alerts.attentionSound)
            Toggle("Notify me when an agent needs you", isOn: $controller.alerts.attentionNotification)
            Toggle("Play a sound when an agent finishes", isOn: $controller.alerts.finishedSound)
            Toggle("Notify me when an agent finishes", isOn: $controller.alerts.finishedNotification)
            Toggle("Announce status changes below the notch", isOn: $controller.alerts.announcesInNotch)
        } header: {
            SettingLabel("Alerts", info: "An agent needs you when it asks for permission, has a question or waits for input.")
        }

        Section {
            Picker(selection: $controller.display.pillContent) {
                ForEach(DisplaySettings.PillContent.allCases) { content in
                    Text(content.displayName).tag(content)
                }
            } label: {
                SettingLabel("Show", info: "The status ring counts sessions that need you, are working, have finished or are idle. The notch always shows an agent that needs you.")
            }
            if controller.display.pillContent == .ring {
                Picker(selection: $controller.display.ringKeepsFinishedSessions) {
                    Text("Stay green until the next prompt").tag(true)
                    Text("Turn gray once seen").tag(false)
                } label: {
                    SettingLabel("Finished sessions", info: "A finished session counts as seen once you open the Agents screen in the notch.")
                }
            }
            Toggle("Show while agents are working", isOn: $controller.display.pillShowsWorking)
            Toggle("Show when an agent has finished", isOn: $controller.display.pillShowsFinished)
        } header: {
            Text("Collapsed Notch")
        }

        Section {
            LabeledContent("Recent actions per session") {
                Stepper(value: $controller.display.historyLength, in: DisplaySettings.historyLengthRange) {
                    Text("\(controller.display.historyLength)")
                        .monospacedDigit()
                }
            }
        } header: {
            Text("Session List")
        }

        Section {
            CopyableCommand(title: "SSH config line", info: "To follow agents on another machine over SSH, add \"\(controller.sshConfigSnippet)\" to its Host entry in ~/.ssh/config and connect again.") { [snippet = controller.sshConfigSnippet] in snippet }
            CopyableCommand(title: "Install command", info: "Run it on the remote machine while you are connected, and again after an update of Islet. A copied command works once within \(Int(HookServer.installCodeLifetime.components.seconds / 60)) minutes.", makeText: controller.makeRemoteInstallCommand)
            LabeledContent("Disconnect every remote machine") {
                Button("Reset Remote Access…") { confirmsRemoteReset = true }
            }
        } header: {
            Text("Remote Machines")
        }
        .confirmationDialog("Reset remote access?", isPresented: $confirmsRemoteReset) {
            Button("Reset", role: .destructive) { Task { await controller.resetRemoteAccess() } }
        } message: {
            Text("Remote machines stop reporting to Islet until you run a new install command on them.")
        }

        Section {
            ForEach(controller.t3Connections) { connection in
                T3ConnectionRow(connection: connection) { controller.disconnect(connection) }
            }
            CopyableCommand(title: "Command for the other machine", info: "Run it where T3 Code runs, for example in T3 Code's own terminal. T3 Connect has to be on there. It prints the machine's address and name, and a new key that can only read and is valid for a year.") { T3Server.command }
            LabeledContent("Output of the command") {
                HStack {
                    SecureField("Output", text: $t3Line, prompt: Text("Paste it here"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(connectToT3)
                    Button("Connect", action: connectToT3)
                        .disabled(t3Line.isEmpty || t3LineError != nil)
                }
            }
            if let t3LineError {
                Label(t3LineError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        } header: {
            SettingLabel("T3 Code on Other Machines", info: "Islet shows when the sessions there work, need you or finish. It doesn't need an SSH connection for that, and you answer them in T3 Code.")
        }
    }

    private var t3LineError: String? {
        guard !t3Line.isEmpty else { return nil }
        guard let server = T3Server(line: t3Line) else { return "This isn't what the command prints." }
        // The key would go over the network unencrypted, or the address only works on the machine itself.
        return server.address.scheme == "https" ? nil : "T3 Connect is off on that machine, so Islet can't reach it. Turn it on and run the command again."
    }

    private func connectToT3() {
        guard t3LineError == nil, let server = T3Server(line: t3Line) else { return }
        controller.connect(to: server)
        t3Line = ""
    }
}

private struct T3ConnectionRow: View {
    let connection: T3Connection
    let disconnect: () -> Void

    var body: some View {
        LabeledContent {
            Button("Disconnect", action: disconnect)
        } label: {
            HStack(spacing: 8) {
                ConnectionDot(isConnected: connection.status == .connected)
                Text(connection.host)
            }
        }
        if let error = connection.status.error {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}

private struct ConnectionDot: View {
    let isConnected: Bool

    var body: some View {
        Circle()
            .fill(isConnected ? Color.green : Color.secondary.opacity(0.4))
            .frame(width: 8, height: 8)
            .accessibilityLabel(isConnected ? "Connected" : "Not connected")
    }
}

private struct AgentRow: View {
    let agent: AgentSession.Agent
    let isInstalled: Bool
    @Binding var error: String?
    let toggle: () throws -> Void

    var body: some View {
        LabeledContent {
            Button(isInstalled ? "Disconnect" : "Connect") {
                do {
                    try toggle()
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
            }
        } label: {
            HStack(spacing: 8) {
                ConnectionDot(isConnected: isInstalled)
                SettingLabel(agent.displayName, info: agent.profile.settingsNote)
            }
        }
    }
}

private struct StatusLineRow: View {
    let title: String
    let info: String
    let state: StatusLineInstaller.State
    @Binding var error: String?
    let perform: () throws -> Void

    private var action: String {
        switch state {
        case .installed, .outdated: "Disconnect"
        case .notInstalled: "Connect"
        case .replaced: "Reconnect"
        }
    }

    var body: some View {
        LabeledContent {
            Button(action) {
                do {
                    try perform()
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                SettingLabel(title, info: info)
                if state == .replaced {
                    Text("Changed outside Islet")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}

private struct CopyableCommand: View {
    let title: String
    let info: String
    let makeText: () async -> String
    @State private var copied = false

    var body: some View {
        LabeledContent {
            Button(copied ? "Copied" : "Copy") {
                Task {
                    let text = await makeText()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
        } label: {
            SettingLabel(title, info: info)
        }
    }
}
