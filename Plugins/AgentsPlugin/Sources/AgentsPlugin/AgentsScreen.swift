import SwiftUI

struct AgentsScreen: View {
    @Bindable var controller: AgentsController
    @Environment(\.notchAnimation) private var animation
    @State private var installError: String?
    @State private var frozenOrder: [String]?

    var body: some View {
        VStack(spacing: AgentsPlugin.rowSpacing) {
            let usage = controller.visibleUsage
            if let error = controller.listError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .frame(height: AgentsPlugin.usageBarHeight)
            } else if !usage.isEmpty {
                UsageBar(usage: usage, showsResetTimes: controller.display.showsResetTimes, dailyCost: controller.dailyCost)
                    .frame(height: AgentsPlugin.usageBarHeight)
            }
            content
        }
    }

    private func installHooks() {
        installError = nil
        for agent in controller.availableAgents {
            do {
                try controller.installHooks(for: agent)
            } catch {
                installError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if controller.store.sessions.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "terminal")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                if let error = controller.connectionError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                } else if !controller.installedHooks.isEmpty {
                    Text("No agent sessions")
                        .foregroundStyle(.secondary)
                    Text("Sessions started after installing the hooks appear here once you send a prompt.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                } else if !controller.t3Connections.isEmpty {
                    Text("No agent sessions")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Agent hooks are not installed")
                        .foregroundStyle(.secondary)
                    Button("Install Hooks", action: installHooks)
                        .buttonStyle(.bordered)
                        .help("Connects \(controller.availableAgents.map(\.displayName).formatted())")
                }
                if let installError {
                    Text(installError)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { controller.refreshInstallState() }
        } else {
            ScrollView {
                VStack(spacing: AgentsPlugin.rowSpacing) {
                    ForEach(SessionOrder.applying(frozen: frozenOrder, to: controller.store.orderedSessions)) { session in
                        SessionRow(
                            session: session,
                            terminal: controller.terminal(for: session),
                            isExpanded: controller.expandedSessionIDs.contains(session.id),
                            historyLength: controller.display.historyLength,
                            begunAnswers: $controller.begunAnswers,
                            showTerminal: { controller.showTerminal(for: session) },
                            isMuted: controller.mutedSessionIDs.contains(session.id),
                            toggleMute: { controller.toggleMute(session.id) },
                            dismiss: { controller.store.dismiss(session.id) },
                            toggleExpanded: { controller.toggleExpanded(session.id) },
                            decide: { controller.decide($0, $1) }
                        )
                    }
                }
                .animation(animation, value: controller.expandedSessionIDs)
                .animation(animation, value: SessionOrder.applying(frozen: frozenOrder, to: controller.store.orderedSessions).map(\.id))
            }
            .onHover { isHovering in
                frozenOrder = isHovering ? controller.store.orderedSessions.map(\.id) : nil
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
