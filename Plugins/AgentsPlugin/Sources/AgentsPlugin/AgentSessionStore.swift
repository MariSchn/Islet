import AppKit
import IsletCore
import Observation

@MainActor
@Observable
final class AgentSessionStore {
    static let unreachableTimeout: TimeInterval = 5 * 60
    static let remoteExpiry: TimeInterval = 12 * 60 * 60
    /// An agent that needs the user may still wait after a weekend.
    static let remoteAttentionExpiry: TimeInterval = 3 * 24 * 60 * 60
    static let replyTimeout = TimeInterval(HookServer.replyTimeout.components.seconds) - 10

    enum Alert: Sendable, Equatable {
        case needsAttention(AgentSession)
        case finished(AgentSession)

        var session: AgentSession {
            switch self {
            case .needsAttention(let session), .finished(let session): session
            }
        }
    }

    struct Dismissal: Sendable, Equatable, Codable {
        var pid: Int32?
        var isRemote: Bool
        var updatedAt: Date?
        /// Sessions from a T3 Code server come back with the user's next message.
        var t3Server: String?
        var t3PromptedAt: Date?
    }

    private(set) var sessions: [AgentSession] = []
    var answersCodexPermissionsInTerminal = false
    var onAlert: ((Alert) -> Void)?
    var isScreenVisible = false {
        didSet {
            if isScreenVisible { markFinishedSessionsSeen() }
        }
    }

    private let now: () -> Date
    private let localHost: () -> String
    private let appPID: (String) -> Int32?
    private let lastPrompt: @Sendable (String) -> String?
    private let finishedTasks: @Sendable (String, [BackgroundTask]) -> [String]
    @ObservationIgnored private var dismissed: [String: Dismissal] = [:]
    @ObservationIgnored private var hiddenSessions: [String: AgentSession] = [:]
    /// The names of the machines on which T3 Code reports its sessions itself, by server. Hooks would report them a second time.
    @ObservationIgnored private var t3Hosts: [String: [String]] = [:]
    @ObservationIgnored private var unreachableTask: Task<Void, Never>?
    @ObservationIgnored private var decisions: [UUID: CheckedContinuation<PermissionDecision?, Never>] = [:]

    convenience init(now: @escaping () -> Date = Date.init, localHost: @escaping () -> String = { AgentSessionStore.localHostName }, appPID: @escaping (String) -> Int32? = { AgentSessionStore.runningAppPID(bundleIdentifier: $0) }) {
        self.init(now: now, localHost: localHost, appPID: appPID, lastPrompt: TranscriptReader.lastPrompt(at:))
    }

    init(now: @escaping () -> Date = Date.init, localHost: @escaping () -> String = { AgentSessionStore.localHostName }, appPID: @escaping (String) -> Int32? = { AgentSessionStore.runningAppPID(bundleIdentifier: $0) }, lastPrompt: @escaping @Sendable (String) -> String?, finishedTasks: @escaping @Sendable (String, [BackgroundTask]) -> [String] = TranscriptReader.finishedTasks(at:among:)) {
        self.now = now
        self.localHost = localHost
        self.appPID = appPID
        self.lastPrompt = lastPrompt
        self.finishedTasks = finishedTasks
    }

    static var localHostName: String {
        var buffer = [CChar](repeating: 0, count: 256)
        gethostname(&buffer, buffer.count)
        let name = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return String(name.prefix { $0 != "." })
    }

    static func runningAppPID(bundleIdentifier: String) -> Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.processIdentifier
    }

    var orderedSessions: [AgentSession] {
        SessionOrder.sorted(sessions)
    }

    var attentionSessions: [AgentSession] {
        sessions.filter(\.state.requiresAttention)
    }

    var workingSessions: [AgentSession] {
        sessions.filter { ($0.state == .working || $0.state == .waiting) && !$0.isUnreachable }
    }

    func handle(_ event: HookEvent) async -> HookReply {
        let before = Set(sessions.first { $0.id == event.sessionID }?.pendingRequests.map(\.id) ?? [])
        let requestedAt = now()
        apply(event)
        guard event.kind == .permissionRequest,
              let request = sessions.first(where: { $0.id == event.sessionID })?.pendingRequests.first(where: { !before.contains($0.id) }),
              let decision = await awaitDecision(for: request.id, requestedAt: requestedAt)
        else { return .empty }
        return decision.reply(for: request)
    }

    func apply(_ event: HookEvent) {
        let timestamp = now()
        if event.kind == .other { return }
        if isReportedByT3(host: event.host, terminal: event.terminal) {
            // Until its update, the hook script there didn't recognize T3 Code.
            remove(event.sessionID)
            return
        }
        if event.kind == .sessionEnd {
            dismissed[event.sessionID] = nil
            hiddenSessions[event.sessionID] = nil
            endSession(event.sessionID)
            return
        }
        if event.kind == .sessionStart, event.source == "compact" {
            return
        }
        if dismissed[event.sessionID] != nil {
            guard event.kind == .userPromptSubmit, !event.isTaskNotification else {
                dismissed[event.sessionID]?.updatedAt = timestamp
                return
            }
            dismissed[event.sessionID] = nil
        }

        let previous = sessions.first { $0.id == event.sessionID }
        var session = previous ?? hiddenSessions[event.sessionID] ?? AgentSession(id: event.sessionID, agent: event.agent, turn: .starting, startedAt: timestamp, turnStartedAt: timestamp, updatedAt: timestamp)
        session.updateDetails(from: event, localHost: localHost())
        session.updatedAt = timestamp
        guard session.advance(on: event, at: timestamp, answersCodexPermissionsInTerminal: answersCodexPermissionsInTerminal) else { return }

        if session.agent == .claudeCode || session.agent == .antigravity, let pid = session.pid {
            let replacesAll = event.kind == .sessionStart || (session.agent == .antigravity && event.kind == .userPromptSubmit)
            let isReplaced = { (other: AgentSession) in
                other.id != session.id && other.agent == session.agent && other.pid == pid && other.host == session.host
                    && (replacesAll || (other.task == nil && other.state == .starting))
            }
            sessions.filter(isReplaced).forEach { remove($0.id) }
            hiddenSessions = hiddenSessions.filter { !isReplaced($0.value) }
        }
        if previous != nil || (Self.isActivity(event) && (event.agent != .cursor || event.kind == .userPromptSubmit)) {
            hiddenSessions[session.id] = nil
            show(session, replacing: previous)
        } else {
            hiddenSessions[session.id] = session
        }
        guard !session.isRemote, let path = session.transcriptPath else { return }
        if event.kind == .sessionStart, session.task == nil, event.source == "fork" || event.source == "resume" {
            loadLastPrompt(from: path, for: session.id)
        }
        if event.kind == .stop, event.runningTasks == nil {
            endFinishedTasks(in: path, of: session)
        }
        if session.state == .done, session.answer == nil {
            loadAnswer(from: path, of: session)
        }
    }

    /// Every change of a visible session ends up here, so what follows from its new state happens no matter what caused it.
    private func show(_ session: AgentSession, replacing previous: AgentSession?) {
        var session = session
        guard session.isListed else {
            remove(session.id)
            // Its questions are answered elsewhere, also when it is listed again.
            session.leaveRequestsToTerminal()
            hiddenSessions[session.id] = session
            return
        }
        if session.state == .done, previous?.state != .done {
            session.isSeen = isScreenVisible
            session.isRead = false
        }
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.insert(session, at: 0)
        }
        for request in previous?.pendingRequests ?? [] where !session.pendingRequests.contains(where: { $0.id == request.id }) {
            resolve(request.id, with: nil)
        }
        if let alert = Self.alert(from: previous?.state, to: session.state, in: session) {
            onAlert?(alert)
        }
        scheduleUnreachableCheck()
    }

    private func update(_ id: String, _ change: (inout AgentSession) -> Void) {
        guard let previous = sessions.first(where: { $0.id == id }) else { return }
        var session = previous
        change(&session)
        if session != previous { show(session, replacing: previous) }
    }

    private func remove(_ id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        for request in sessions.remove(at: index).pendingRequests {
            resolve(request.id, with: nil)
        }
    }

    private static func isActivity(_ event: HookEvent) -> Bool {
        switch event.kind {
        case .userPromptSubmit: !event.isTaskNotification
        case .preToolUse, .postToolUse, .postToolUseFailure, .permissionRequest, .permissionDenied, .elicitationResult, .stop, .stopFailure: true
        case .notification: event.notificationType == "permission_prompt" || event.notificationType == "elicitation_dialog"
        case .sessionStart, .sessionEnd, .other: false
        }
    }

    private static func alert(from previous: AgentSession.State?, to current: AgentSession.State, in session: AgentSession) -> Alert? {
        if current.requiresAttention {
            return previous?.requiresAttention == true ? nil : .needsAttention(session)
        }
        return current == .done && previous != .done ? .finished(session) : nil
    }

    func applyStatusLine(_ update: StatusLineUpdate) {
        if let index = sessions.firstIndex(where: { $0.id == update.sessionID }) {
            if let name = update.sessionName, sessions[index].title != name || !sessions[index].hasStatusLineTitle {
                sessions[index].title = name
                sessions[index].hasStatusLineTitle = true
            }
            sessions[index].details = sessions[index].details.merging(update.details)
            if update.details.model != nil { sessions[index].hasStatusLineModel = true }
        } else if var session = hiddenSessions[update.sessionID] {
            if let name = update.sessionName {
                session.title = name
                session.hasStatusLineTitle = true
            }
            session.details = session.details.merging(update.details)
            if update.details.model != nil { session.hasStatusLineModel = true }
            hiddenSessions[update.sessionID] = session
        }
    }

    /// Takes over the whole list of a T3 Code server.
    func replaceT3Sessions(of server: String, on hosts: [String], with current: [AgentSession]) {
        t3Hosts[server] = hosts
        let ids = Set(current.map(\.id))
        dismissed = dismissed.filter { $1.t3Server != server || ids.contains($0) }
        for session in sessions where session.t3Server == server ? !ids.contains(session.id) : session.t3Server == nil && isReportedByT3(host: session.host, terminal: session.terminal) {
            remove(session.id)
        }
        current.sorted { $0.turnStartedAt < $1.turnStartedAt }.forEach(updateT3Session)
    }

    func updateT3Session(_ session: AgentSession) {
        if let dismissal = dismissed[session.id] {
            guard session.t3PromptedAt != dismissal.t3PromptedAt else { return }
            dismissed[session.id] = nil
        }
        let previous = sessions.first { $0.id == session.id }
        guard previous != nil || belongsInList(session) else { return }
        var session = session
        let isSameRun = previous?.t3Run == session.t3Run
        session.isSeen = isScreenVisible || previous?.isSeen == true && isSameRun
        session.isRead = previous?.isRead == true && isSameRun
        // New sessions that are already over don't alert. They ended while Islet wasn't connected.
        if session != previous { show(session, replacing: previous ?? (session.state.isFinished ? session : nil)) }
    }

    /// Whether Islet lists a session of a T3 Code server that hasn't been in its list.
    private func belongsInList(_ session: AgentSession) -> Bool {
        switch session.state {
        case .working, .waiting, .needsAttention: true
        case .done, .failed: session.updatedAt > now().addingTimeInterval(-Self.remoteExpiry)
        case .starting, .interrupted: false
        }
    }

    func removeT3Session(_ id: String) {
        dismissed[id] = nil
        remove(id)
    }

    func removeT3Sessions(of server: String) {
        t3Hosts[server] = nil
        dismissed = dismissed.filter { $1.t3Server != server }
        sessions.filter { $0.t3Server == server }.forEach { remove($0.id) }
    }

    func markT3SessionsUnreachable(of server: String) {
        t3Hosts[server] = nil
        for index in sessions.indices where sessions[index].t3Server == server && !sessions[index].state.isFinished && !sessions[index].isUnreachable {
            sessions[index].isUnreachable = true
            sessions[index].updatedAt = now()
        }
    }

    private func isReportedByT3(host: String?, terminal: TerminalApp?) -> Bool {
        guard let host, terminal?.isT3Code == true else { return false }
        return t3Hosts.values.joined().contains { $0.caseInsensitiveCompare(host) == .orderedSame }
    }

    func dismiss(_ id: String) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        dismissed[id] = Dismissal(pid: session.pid, isRemote: session.isRemote, updatedAt: now(), t3Server: session.t3Server, t3PromptedAt: session.t3PromptedAt)
        remove(id)
    }

    func markRead(_ id: String) {
        update(id) {
            if $0.hasNewResult { $0.isRead = true }
        }
    }

    func decide(_ requestID: UUID, _ decision: PermissionDecision) {
        guard let session = session(asking: requestID) else { return }
        resolve(requestID, with: decision)
        update(session.id) {
            $0.answerRequest(requestID, with: decision)
            $0.updatedAt = now()
        }
    }

    private func session(asking requestID: UUID) -> AgentSession? {
        sessions.first { $0.pendingRequests.contains { $0.id == requestID } }
    }

    private func awaitDecision(for requestID: UUID, requestedAt: Date) async -> PermissionDecision? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                decisions[requestID] = continuation
            }
        } onCancel: {
            Task { @MainActor in
                self.withdraw(requestID, timedOut: self.now().timeIntervalSince(requestedAt) >= Self.replyTimeout)
            }
        }
    }

    private func withdraw(_ requestID: UUID, timedOut: Bool) {
        resolve(requestID, with: nil)
        guard let session = session(asking: requestID) else { return }
        update(session.id) { $0.releaseRequest(requestID, isStillOpen: timedOut || $0.isRemote) }
    }

    func leavePendingRequestsToTerminal() {
        for session in sessions {
            update(session.id) { $0.leaveRequestsToTerminal() }
        }
    }

    func markInterrupted(_ sessionID: String) {
        update(sessionID) {
            guard $0.turn == .working else { return }
            $0.interrupt()
            $0.updatedAt = now()
        }
    }

    func closeRequests(answeredIn sessionID: String, calls: Set<String>) {
        update(sessionID) { $0.closeRequests(answeredCalls: calls) }
    }

    func setAskingQuestion(_ sessionID: String, _ isAsking: Bool) {
        update(sessionID) {
            switch $0.state {
            case .working where isAsking: $0.notice = CursorQuestionMonitor.attentionReason
            case .needsAttention(CursorQuestionMonitor.attentionReason) where !isAsking: $0.notice = nil
            default: return
            }
            $0.updatedAt = now()
        }
    }

    /// No hook tells when the user stops what an agent waits for.
    func updateT3Tasks(from database: T3Database) async {
        for id in sessions.filter({ $0.state == .waiting && !$0.t3Tasks.isEmpty }).map(\.id) {
            guard let continuation = await Task.detached(priority: .utility, operation: { database.continuation(of: id) }).value,
                  let session = sessions.first(where: { $0.id == id }), session.state == .waiting, !session.t3Tasks.isEmpty else { continue }
            if continuation == .gone {
                remove(id)
                continue
            }
            update(id) {
                $0.updateT3Tasks(continuation)
                if $0.state != .waiting { $0.updatedAt = now() }
            }
        }
    }

    private func loadLastPrompt(from path: String, for sessionID: String) {
        let lastPrompt = lastPrompt
        Task {
            let prompt = await Task.detached(priority: .utility) { lastPrompt(path) }.value
            guard let prompt else { return }
            if let index = sessions.firstIndex(where: { $0.id == sessionID }) {
                guard sessions[index].task == nil else { return }
                sessions[index].task = AgentSession.summarize(prompt)
            } else if hiddenSessions[sessionID]?.task == nil {
                hiddenSessions[sessionID]?.task = AgentSession.summarize(prompt)
            }
        }
    }

    private func loadAnswer(from path: String, of session: AgentSession) {
        Task {
            let answer = await Task.detached(priority: .utility) { TranscriptReader.lastAnswer(at: path, of: session.agent) }.value
            update(session.id) {
                if $0.state == .done, $0.updatedAt == session.updatedAt { $0.answer = answer }
            }
        }
    }

    private func endFinishedTasks(in path: String, of session: AgentSession) {
        guard !session.backgroundTasks.isEmpty else { return }
        let finishedTasks = finishedTasks
        Task {
            let finished = await Task.detached(priority: .utility) { finishedTasks(path, session.backgroundTasks) }.value
            update(session.id) { $0.endTasks(Set(finished)) }
        }
    }

    private func closeRequestsAnsweredMeanwhile(in path: String, of session: AgentSession) {
        guard session.askingCalls.contains(where: { $0.id != nil }) else { return }
        Task {
            let (answered, isRunning) = await Task.detached(priority: .utility) {
                (TranscriptReader.answeredCalls(at: path, among: session.askingCalls), TranscriptReader.isTurnRunning(in: session))
            }.value
            update(session.id) {
                guard $0.askingCalls == session.askingCalls else { return }
                $0.closeRequests(answeredCalls: answered)
                if !isRunning { $0.suspendUnfinishedTurn() }
            }
        }
    }

    func snapshot() -> SessionSnapshot {
        let saved = sessions.map { session in
            var session = session
            session.leaveRequestsToTerminal()
            return session
        }
        return SessionSnapshot(sessions: saved, hiddenSessions: Array(hiddenSessions.values), dismissed: dismissed)
    }

    func restore(_ snapshot: SessionSnapshot, bootTime: Date = .distantPast, isRunning: (Int32) -> Bool) {
        let cutoff = now().addingTimeInterval(-Self.remoteExpiry)
        func isAlive(pid: Int32?, isRemote: Bool) -> Bool {
            guard !isRemote else { return true }
            guard let pid else { return false }
            return isRunning(pid)
        }
        func isAlive(_ session: AgentSession) -> Bool {
            if session.t3Server != nil, !session.state.isFinished { return true }
            guard session.updatedAt > (session.isRemote ? cutoff : bootTime) else { return false }
            return isAlive(pid: session.pid, isRemote: session.isRemote)
        }
        func revived(_ session: AgentSession) -> AgentSession {
            var session = session
            if session.t3Server != nil, !session.state.isFinished {
                session.isUnreachable = true
                session.updatedAt = now()
            } else if session.state == .working, !TranscriptReader.isTurnRunning(in: session) {
                session.suspendUnfinishedTurn()
            }
            return session
        }
        sessions = snapshot.sessions.filter(isAlive).map(revived)
        hiddenSessions = Dictionary(snapshot.hiddenSessions.filter(isAlive).map { ($0.id, revived($0)) }, uniquingKeysWith: { first, _ in first })
        dismissed = (snapshot.dismissed ?? [:])
            .filter { isAlive(pid: $0.value.pid, isRemote: $0.value.isRemote) }
            .mapValues { dismissal in
                var dismissal = dismissal
                dismissal.updatedAt = dismissal.updatedAt ?? now()
                return dismissal
            }
        for session in sessions where !session.isRemote {
            guard let path = session.transcriptPath else { continue }
            endFinishedTasks(in: path, of: session)
            closeRequestsAnsweredMeanwhile(in: path, of: session)
        }
        scheduleUnreachableCheck()
    }

    func removeExitedSessions(isRunning: (Int32) -> Bool) {
        let cutoff = now().addingTimeInterval(-Self.remoteExpiry)
        let attentionCutoff = now().addingTimeInterval(-Self.remoteAttentionExpiry)
        hiddenSessions = hiddenSessions.filter { _, session in
            guard !session.isRemote, let pid = session.pid else { return session.updatedAt > cutoff }
            return isRunning(pid)
        }
        dismissed = dismissed.filter { _, dismissal in
            if dismissal.t3Server != nil { return true }
            guard !dismissal.isRemote, let pid = dismissal.pid else { return (dismissal.updatedAt ?? .distantPast) > cutoff }
            return isRunning(pid)
        }
        let exited = sessions.filter { session in
            // T3 Code tells when these end.
            if session.t3Server != nil, !session.isUnreachable, belongsInList(session) { return false }
            if session.isRemote {
                // After a failed turn, T3 Code ends the agent, so nothing waits for the user.
                let isWaiting = session.state.requiresAttention && !(session.state.isFinished && session.terminal?.isT3Code == true)
                return session.updatedAt <= (isWaiting ? attentionCutoff : cutoff)
            }
            guard let pid = session.pid else { return false }
            return !isRunning(pid) || (session.updatedAt <= cutoff && pid == t3CodePID(for: session))
        }
        for session in exited {
            endSession(session.id)
        }
    }

    /// T3 Code ends the agents of idle threads, so sessions there that are finished or wait for its tasks stay until the app quits or they expire.
    private func endSession(_ id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let session = sessions[index]
        let app = t3CodePID(for: session)
        let isResumable = app != nil || (session.isRemote && session.terminal?.isT3Code == true)
        if isResumable, session.state.isFinished || !session.t3Tasks.isEmpty, session.updatedAt > now().addingTimeInterval(-Self.remoteExpiry) {
            sessions[index].pid = app
            sessions[index].backgroundTasks = []
        } else {
            remove(id)
        }
    }

    private func t3CodePID(for session: AgentSession) -> Int32? {
        guard !session.isRemote, let terminal = session.terminal, terminal.isT3Code else { return nil }
        return appPID(terminal.bundleIdentifier)
    }

    private func resolve(_ requestID: UUID, with decision: PermissionDecision?) {
        decisions.removeValue(forKey: requestID)?.resume(returning: decision)
    }

    func pillStatus(for display: DisplaySettings) -> PillStatus? {
        let ring = display.pillContent == .ring ? statusRing(keepingFinishedSessions: display.ringKeepsFinishedSessions) : nil
        let attention = attentionSessions
        if let first = attention.first {
            let text = attention.count == 1 ? "\(first.displayName) needs you" : "\(attention.count) agents need you"
            return PillStatus(text: text, systemImage: "terminal.fill", priority: .attention, ring: ring)
        }
        let working = workingSessions
        if display.pillShowsWorking, !working.isEmpty {
            let text = working.count == 1 ? (working[0].activity ?? working[0].displayName) : "\(working.count) agents working"
            return PillStatus(text: text, systemImage: "terminal", priority: .info, ring: ring)
        }
        let finished = unseenFinishedSessions
        guard display.pillShowsFinished, let first = finished.first else { return nil }
        let text = finished.count == 1 ? "\(first.displayName) finished" : "\(finished.count) agents finished"
        return PillStatus(text: text, systemImage: "checkmark.circle.fill", priority: .ambient, ring: ring)
    }

    func statusRing(keepingFinishedSessions: Bool) -> PillStatus.Ring {
        var counts = (attention: 0, working: 0, finished: 0, idle: 0)
        for session in sessions {
            switch session.state {
            case .needsAttention, .failed: counts.attention += 1
            case .working where !session.isUnreachable, .waiting where !session.isUnreachable: counts.working += 1
            case .done where keepingFinishedSessions || !session.isSeen: counts.finished += 1
            case .starting, .working, .waiting, .done, .interrupted: counts.idle += 1
            }
        }
        return PillStatus.Ring(segments: [
            .init(value: Double(counts.attention), tint: SessionColors.attentionTint),
            .init(value: Double(counts.working), tint: SessionColors.workingTint),
            .init(value: Double(counts.finished), tint: SessionColors.finishedTint),
            .init(value: Double(counts.idle), tint: SessionColors.idleTint),
        ].filter { $0.value > 0 })
    }

    private var unseenFinishedSessions: [AgentSession] {
        sessions.filter { $0.state == .done && !$0.isSeen }
    }

    private func markFinishedSessionsSeen() {
        for index in sessions.indices where sessions[index].state == .done && !sessions[index].isSeen {
            sessions[index].isSeen = true
        }
    }

    private var reachabilityCandidates: [AgentSession] {
        sessions.filter { $0.isRemote && $0.t3Server == nil && $0.state == .working && !$0.isUnreachable }
    }

    private func scheduleUnreachableCheck() {
        unreachableTask?.cancel()
        guard let oldest = reachabilityCandidates.map(\.updatedAt).min() else { return }
        let delay = oldest.addingTimeInterval(Self.unreachableTimeout).timeIntervalSince(now())
        unreachableTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(delay, 0) + 1))
            guard !Task.isCancelled else { return }
            self?.markUnreachableSessions()
        }
    }

    func markUnreachableSessions() {
        let cutoff = now().addingTimeInterval(-Self.unreachableTimeout)
        let unreachable = Set(reachabilityCandidates.filter { $0.updatedAt <= cutoff }.map(\.id))
        for index in sessions.indices where unreachable.contains(sessions[index].id) {
            sessions[index].isUnreachable = true
        }
        scheduleUnreachableCheck()
    }
}
