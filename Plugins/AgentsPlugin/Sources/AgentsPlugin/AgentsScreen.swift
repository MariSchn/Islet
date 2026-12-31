import SwiftUI

struct AgentsScreen: View {
    let controller: AgentsController
    @State private var installError: String?

    var body: some View {
        VStack(spacing: AgentsPlugin.errorSpacing) {
            if let error = controller.listError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .frame(height: AgentsPlugin.errorHeight)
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
            ScrollViewReader { proxy in
                FadingScrollView {
                    SessionList(sessions: controller.listedSessions, controller: controller) { id in proxy.scrollTo(id) }
                }
            }
            .onHover { isHovering in
                controller.frozenOrder = isHovering ? controller.store.orderedSessions.map(\.id) : nil
            }
            .onDisappear { controller.frozenOrder = nil }
        }
    }
}

/// The sessions as cards, without the scrolling, so that the plugin can measure it.
struct SessionList: View {
    let sessions: [AgentSession]
    let controller: AgentsController
    var show: (AgentSession.ID) -> Void = { _ in }
    @Environment(\.notchAnimation) private var animation
    /// Passes over the others on the way to its new place.
    @State private var movedSessionID: AgentSession.ID?

    var body: some View {
        let edges = SessionCard.edges(of: sessions, opened: controller.openedSessionID)
        VStack(spacing: 0) {
            ForEach(Array(zip(sessions, edges)), id: \.0.id) { session, edges in
                SessionCard(session: session, controller: controller, edges: edges) {
                    controller.toggleOpened(session.id)
                    if controller.openedSessionID == session.id {
                        withAnimation(animation) { show(session.id) }
                    }
                }
                .zIndex(session.id == movedSessionID ? 1 : 0)
            }
        }
        .animation(animation, value: sessions.map(\.id))
        .animation(animation, value: controller.openedSessionID)
        .animation(animation, value: sessions.map(\.status))
        .onChange(of: sessions.map(\.id)) { old, new in
            // The others only make room.
            let distances = new.enumerated().map { index, id in abs(index - (old.firstIndex(of: id) ?? index)) }
            movedSessionID = distances.max().flatMap(distances.firstIndex).map { new[$0] }
        }
    }
}
