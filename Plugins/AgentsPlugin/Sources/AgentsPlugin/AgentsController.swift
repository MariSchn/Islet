import Foundation
import IsletCore
import Observation
import os

@MainActor
@Observable
final class AgentsController {
    let store: AgentSessionStore
    let port: UInt16
    private(set) var installedHooks: Set<AgentSession.Agent> = []
    private(set) var statusLineStates: [AgentSession.Agent: StatusLineInstaller.State] = [:]
    private(set) var serverError: String?
    private(set) var remoteToken: String
    private(set) var t3Connections: [T3Connection]
    /// The one that shows its details.
    private(set) var openedSessionID: String?
    /// The order while the pointer is over the list, so that no row moves away from it.
    var frozenOrder: [String]?
    var listedSessions: [AgentSession] { SessionOrder.applying(frozen: frozenOrder, to: store.orderedSessions) }
    private(set) var mutedSessionIDs: Set<String> = []
    /// By request. The screen, and with it an answer that isn't sent yet, goes away when the notch closes.
    var begunAnswers: [UUID: QuestionAnswers] = [:]
    let usage: UsageMonitor
    var showsUsage: Bool {
        get { usage.isEnabled }
        set {
            usage.isEnabled = newValue
            refreshUsage()
        }
    }
    var visibleUsage: [AgentUsage] {
        guard usage.isEnabled else { return [] }
        return AgentSession.Agent.allCases.compactMap { agent in
            let limits = agent == .antigravity ? antigravityLimits : usage.usage(of: agent).map(display.visibleLimits) ?? []
            return AgentUsage(agent: agent, limits: limits, priority: display.usagePriority, updatedAt: usage.updatedAt[agent])
        }
    }
    private var antigravityLimits: [AgentUsage.Limit] {
        (usage.antigravityQuota?.buckets ?? [])
            .map { AgentUsage.Limit(name: $0.label, window: $0.window) }
            .sorted { $0.window.utilization > $1.window.utilization }
    }
    var answersCodexPermissionsInTerminal: Bool {
        get { store.answersCodexPermissionsInTerminal }
        set { store.answersCodexPermissionsInTerminal = newValue }
    }
    var dailyCost: Double { usage.dailyCost }
    /// Why sessions are missing until the user does something.
    var connectionError: String? {
        serverError ?? t3Connections.lazy.compactMap(\.status.refusal).first
    }
    /// Shown above the sessions.
    var listError: String? { store.sessions.isEmpty ? nil : connectionError }

    func shouldAnnounce(_ announcement: PillAnnouncement) -> Bool {
        alerts.announcesInNotch && (announcement.priority == .attention || display.pillShowsFinished)
    }
    func shouldAlert(_ alert: AgentSessionStore.Alert) -> Bool {
        !mutedSessionIDs.contains(alert.session.id)
    }

    func toggleMute(_ sessionID: String) {
        if !mutedSessionIDs.insert(sessionID).inserted {
            mutedSessionIDs.remove(sessionID)
        }
    }

    func pruneSessionState() {
        let ids = Set(store.sessions.map(\.id))
        if !mutedSessionIDs.isSubset(of: ids) {
            mutedSessionIDs.formIntersection(ids)
        }
        if let openedSessionID, !ids.contains(openedSessionID) {
            self.openedSessionID = nil
        }
        if !begunAnswers.isEmpty {
            let requestIDs = Set(store.sessions.flatMap(\.pendingRequests).map(\.id))
            begunAnswers = begunAnswers.filter { requestIDs.contains($0.key) }
        }
    }

    var display: DisplaySettings
    var alerts: AlertSettings {
        didSet { alerter.settings = alerts }
    }

    let transcripts: TranscriptMonitor
    let questions: CursorQuestionMonitor
    private let processes: ProcessMonitor
    private let home: URL
    private let token: String
    private let server: HookServer
    private let alerter: SessionAlerter
    private let persistence: SessionPersistence?
    private let logger: Logger
    private let saveDelay: Duration
    private var saveTask: Task<Void, Never>?
    private(set) var closeTask: Task<Void, Never>?
    private var hasRestored = false
    @ObservationIgnored private var announcer = StatusAnnouncer()
    @ObservationIgnored private var contextAlert = ContextAlert()
    @ObservationIgnored private var reviewAlert = ReviewAlert()

    init(token: String, remoteToken: String = HookServer.makeToken(), home: URL, port: UInt16 = HookServer.defaultPort, alerts: AlertSettings = AlertSettings(), display: DisplaySettings = DisplaySettings(), showsUsage: Bool = false, usage: UsageMonitor? = nil, storageDirectory: URL? = nil, t3Servers: [T3Server] = [], saveDelay: Duration = .seconds(1), logger: Logger = Logger()) {
        persistence = storageDirectory.map { SessionPersistence(directory: $0, logger: logger) }
        self.logger = logger
        self.saveDelay = saveDelay
        let store = AgentSessionStore()
        self.store = store
        t3Connections = t3Servers.map { T3Connection(server: $0, store: store, logger: logger) }
        self.usage = usage ?? UsageMonitor(isEnabled: showsUsage, check: { await UsageCheck.run(for: $0, home: home) })
        self.home = home
        self.port = port
        self.token = token
        self.remoteToken = remoteToken
        let usage = self.usage
        let t3Database = T3Database(home: home)
        server = HookServer(port: port, token: token, remoteToken: remoteToken, installScript: Self.remoteInstallScript(port: port, token: remoteToken)) { update in
            logger.debug("Status line update for \(update.sessionID, privacy: .public): 5h \(update.usage?.fiveHour.map { "\($0.utilization)%" } ?? "absent", privacy: .public), 7d \(update.usage?.sevenDay.map { "\($0.utilization)%" } ?? "absent", privacy: .public)")
            await store.applyStatusLine(update)
            if let limits = update.usage {
                await usage.receive(limits, fromStatusLineOf: update.sessionID, cost: update.details.costUSD)
            }
            if let quota = update.antigravityQuota {
                await usage.receive(quota)
            }
            if update.agent == .claudeCode, let cost = update.details.costUSD {
                await usage.record(sessionID: update.sessionID, cost: cost, sessionDuration: update.details.duration)
            }
        } handler: { event in
            if event.kind == .stop || event.kind == .stopFailure { await usage.refresh(event.agent) }
            return await store.handle(t3Database.completing(event))
        }
        let alerter = SessionAlerter(settings: alerts)
        self.alerter = alerter
        self.alerts = alerts
        self.display = display
        transcripts = TranscriptMonitor { store.markInterrupted($0) } onFailure: { failure in
            usage.refresh(failure.agent)
            store.apply(failure)
        } onAnswer: { store.closeRequests(answeredIn: $0, calls: $1) }
        questions = CursorQuestionMonitor(database: CursorQuestionMonitor.database(in: home)) { store.setAskingQuestion($0, $1) }
        processes = ProcessMonitor {
            store.removeExitedSessions(isRunning: ProcessMonitor.isRunning)
            Task { await store.updateT3Tasks(from: t3Database) }
        }
        alerter.onOpenSession = { [weak self] in self?.showTerminal(forSession: $0) }
        store.onAlert = { [weak self] alert in
            guard self?.shouldAlert(alert) ?? true else { return }
            alerter.handle(alert)
        }
        refreshInstallState()
    }

    func hookInstaller(for agent: AgentSession.Agent) -> HookInstaller {
        HookInstaller(agent: agent, home: home, port: port, token: token)
    }

    func statusLineInstaller(for agent: AgentSession.Agent) -> StatusLineInstaller? {
        StatusLineInstaller(agent: agent, home: home, port: port, token: token)
    }

    var sshConfigSnippet: String {
        hookInstaller(for: .claudeCode).sshConfigSnippet
    }

    static func remoteInstallScript(port: UInt16, token: String) -> String {
        HookInstaller.remoteInstallScript(for: AgentSession.Agent.allCases.map { HookInstaller(agent: $0, home: URL(filePath: "/"), port: port, token: token) })
    }

    func makeRemoteInstallCommand() async -> String {
        let code = await server.issueInstallCode()
        return hookInstaller(for: .claudeCode).remoteInstallCommand(code: code, scriptHash: await server.installScriptHash ?? "")
    }

    func resetRemoteAccess() async {
        let token = HookServer.makeToken()
        remoteToken = token
        await server.setRemoteAccess(token: token, installScript: Self.remoteInstallScript(port: port, token: token))
    }

    func connect(to server: T3Server) {
        let connection = T3Connection(server: server, store: store, logger: logger)
        if let index = t3Connections.firstIndex(where: { $0.id == connection.id }) {
            t3Connections[index].stop()
            t3Connections[index] = connection
        } else {
            t3Connections.append(connection)
        }
        connection.start()
    }

    func disconnect(_ connection: T3Connection) {
        connection.stop()
        t3Connections.removeAll { $0 === connection }
        store.removeT3Sessions(of: connection.id)
    }

    func terminal(for session: AgentSession) -> InstalledTerminal? {
        session.terminal.flatMap(InstalledTerminal.lookup)
    }

    func showTerminal(for session: AgentSession) {
        store.markRead(session.id)
        if openedSessionID == session.id { openedSessionID = nil }
        guard let tmux = session.tmux, !session.isRemote else {
            activateTerminal(for: session)
            return
        }
        Task {
            if await InstalledTerminal.showTmuxPane(tmux) { return }
            activateTerminal(for: session)
        }
    }

    private func activateTerminal(for session: AgentSession) {
        guard !session.isRemote else {
            terminal(for: session)?.activate(tty: nil, cwd: nil)
            return
        }
        terminal(for: session)?.activate(tty: session.tty, cwd: Self.windowDirectory(of: session))
    }

    static func windowDirectory(of session: AgentSession) -> String? {
        guard let pid = session.pid else { return session.cwd }
        if let directory = ProcessTree.terminalDirectory(of: pid) { return directory }
        // Editor extensions run Claude Code in the workspace's folder, while the session's folder follows its `cd` commands.
        return (session.agent == .claudeCode ? ProcessTree.workingDirectory(of: pid) : nil) ?? session.cwd
    }

    func showTerminal(forSession id: String) {
        guard let session = store.sessions.first(where: { $0.id == id }) else { return }
        showTerminal(for: session)
    }

    func start() async {
        // Events are missed while the plugin is off, just as while Islet isn't running.
        if let snapshot = hasRestored ? store.snapshot() : persistence?.load() {
            store.restore(snapshot, bootTime: ProcessMonitor.bootTime, isRunning: ProcessMonitor.isRunning)
            if let costs = snapshot.costs { usage.restore(costs) }
            while announcement(for: store.sessions) != nil {}
        }
        hasRestored = true
        await server.start { [weak self] in await self?.serverDidChange(isListening: $0) }
        for agent in AgentSession.Agent.allCases {
            let hooks = hookInstaller(for: agent)
            if hooks.needsUpgrade { try? hooks.install() }
            if let statusLine = statusLineInstaller(for: agent), statusLine.state == .outdated { try? statusLine.install() }
        }
        refreshInstallState()
        transcripts.start()
        transcripts.track(store.sessions)
        questions.start()
        questions.track(store.sessions)
        processes.start()
        t3Connections.forEach { $0.start() }
        usage.startReadingCache(at: home.appending(path: ".claude.json"))
        refreshUsage()
    }

    func refreshUsage() {
        for agent in installedHooks {
            usage.refresh(agent)
        }
    }

    func isAvailable(_ agent: AgentSession.Agent) -> Bool {
        guard let folder = agent.profile.installationFolder else { return true }
        return installedHooks.contains(agent) || FileManager.default.fileExists(atPath: home.appending(path: folder).path)
    }

    var availableAgents: [AgentSession.Agent] {
        AgentSession.Agent.allCases.filter(isAvailable)
    }

    @discardableResult
    func sessionsDidChange() -> PillAnnouncement? {
        pruneSessionState()
        alerter.withdrawResolvedNotifications(for: store.sessions)
        let announcement = announcement(for: store.sessions)
        transcripts.track(store.sessions)
        questions.track(store.sessions)
        scheduleSave()
        return announcement
    }

    /// The notch shows one at a time, so an alert that has to wait is left for a later change.
    private func announcement(for sessions: [AgentSession]) -> PillAnnouncement? {
        if let announcement = announcer.announcement(for: sessions, muted: mutedSessionIDs), shouldAnnounce(announcement) { return announcement }
        let alert = contextAlert.announcement(for: sessions, muted: mutedSessionIDs) ?? reviewAlert.announcement(for: sessions, muted: mutedSessionIDs)
        return alerts.announcesInNotch ? alert : nil
    }

    private func scheduleSave() {
        guard persistence != nil, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: self?.saveDelay ?? .zero)
            guard !Task.isCancelled, let self else { return }
            saveTask = nil
            persistence?.save(snapshot())
        }
    }

    private func snapshot() -> SessionSnapshot {
        var snapshot = store.snapshot()
        snapshot.costs = usage.costs
        return snapshot
    }

    func stop() async {
        saveTask?.cancel()
        saveTask = nil
        store.leavePendingRequestsToTerminal()
        persistence?.save(snapshot())
        await server.stop()
        transcripts.stop()
        questions.stop()
        processes.stop()
        t3Connections.forEach { $0.stop() }
        usage.stopReadingCache()
    }

    private func serverDidChange(isListening: Bool) {
        serverError = isListening ? nil : "Could not listen on 127.0.0.1:\(port). Is another app using the port?"
    }

    func refreshInstallState() {
        installedHooks = Set(AgentSession.Agent.allCases.filter { hookInstaller(for: $0).isInstalled })
        statusLineStates = AgentSession.Agent.allCases.reduce(into: [:]) { states, agent in
            states[agent] = statusLineInstaller(for: agent)?.state
        }
    }

    func installHooks(for agent: AgentSession.Agent) throws {
        try hookInstaller(for: agent).install()
        refreshInstallState()
    }

    func toggleHooks(for agent: AgentSession.Agent) throws {
        let installer = hookInstaller(for: agent)
        try installedHooks.contains(agent) ? installer.uninstall() : installer.install()
        refreshInstallState()
    }

    func toggleStatusLine(for agent: AgentSession.Agent) throws {
        guard let installer = statusLineInstaller(for: agent) else { return }
        switch statusLineStates[agent] {
        case .installed, .outdated: try installer.uninstall()
        case .notInstalled, .replaced, nil: try installer.install()
        }
        refreshInstallState()
    }

    func decide(_ requestID: UUID, _ decision: PermissionDecision) {
        store.decide(requestID, decision)
    }

    /// The user has read a result once they close it or open another session.
    func toggleOpened(_ sessionID: String) {
        let previous = openedSessionID
        openedSessionID = previous == sessionID ? nil : sessionID
        if let previous { store.markRead(previous) }
    }

    /// An opened session that is over also closes once the notch has been closed for a while. The pointer may have left it by accident.
    func screenVisibilityChanged(to isVisible: Bool, closeDelay: Duration = .seconds(60)) {
        store.isScreenVisible = isVisible
        closeTask?.cancel()
        guard !isVisible else { return refreshUsage() }
        guard let seen = store.sessions.first(where: { $0.id == openedSessionID }), seen.state.isFinished else { return }
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: closeDelay)
            guard !Task.isCancelled, let self, openedSessionID == seen.id, store.sessions.contains(where: { $0.id == seen.id && $0.turnStartedAt == seen.turnStartedAt }) else { return }
            toggleOpened(seen.id)
        }
    }
}
