import Foundation
import SQLite3

/// Reads what T3 Code on this Mac knows about the agents that it runs, but no hook reports.
struct T3Database: Sendable {
    /// What follows a turn that is over.
    enum Continuation: Sendable, Equatable {
        /// T3 Code wakes the agent once these are done.
        case waiting(for: [BackgroundTask])
        /// It has woken the agent.
        case running
        /// The user has stopped the turn or the tasks after it.
        case stopped
        case nothing
    }

    let path: String

    init(home: URL) {
        path = home.appending(path: ".t3/userdata/statev2.sqlite").path
    }

    /// Adds who wrote a prompt, and what the agent waits for after a turn.
    func completing(_ event: HookEvent) -> HookEvent {
        guard event.terminal?.isT3Code == true else { return event }
        var event = event
        switch event.kind {
        case .userPromptSubmit:
            guard let prompt = event.prompt, let message = message(in: prompt, of: event.sessionID) else { break }
            event.prompt = message.text
            event.isPromptFromT3 = message.isFromT3
        case .stop:
            if case .waiting(let tasks) = continuation(of: event.sessionID) { event.t3Tasks = tasks }
        default:
            break
        }
        return event
    }

    /// Returns `nil` if the database doesn't tell.
    func continuation(of sessionID: String) -> Continuation? {
        let tasks = rows(Self.tasks, [sessionID]).compactMap { row in
            row[0].map { BackgroundTask(id: $0, kind: row[1] ?? "", description: row[2]) }
        }
        if !tasks.isEmpty { return .waiting(for: tasks) }
        guard let run = rows(Self.lastRun, [sessionID]).first else { return nil }
        switch run[0] {
        case "preparing", "starting", "running": return .running
        default: return run[1] == "1" ? .stopped : .nothing
        }
    }

    /// The message behind a prompt. T3 Code adds notes for the agent to what the user writes, and writes messages of its own, such as the result of a task.
    private func message(in prompt: String, of sessionID: String) -> (text: String, isFromT3: Bool)? {
        guard let row = rows(Self.message, [sessionID, prompt]).first, let text = row[0] else { return nil }
        return (text, row[1] == "1")
    }

    /// Pi's sessions go by the names of their files, which contain the ID.
    private static let thread = """
        select thread_id from orchestration_v2_projection_provider_threads
        where instr(json_extract(payload_json, '$.nativeThreadRef.nativeId'), ?1) > 0
        """

    /// Codex gets the ID of a finished task or of another agent's message instead of the text.
    private static let message = """
        select json_extract(payload_json, '$.text') as message, json_extract(payload_json, '$.createdBy') = 'agent' and json_extract(payload_json, '$.creationSource') = 'server'
        from orchestration_v2_projection_messages
        where thread_id in (\(thread)) and role = 'user' and message <> '' and (
            instr(?2, message) > 0
            or exists (select 1 from json_each(payload_json, '$.delegatedCompletion.taskIds') where instr(?2, value) > 0)
            or instr(?2, replace(replace(message_id, '%', '%25'), ':', '%3A')) > 0
        )
        order by length(message) desc, created_at desc limit 1
        """

    /// Follows the rules by which T3 Code itself shows a thread as working (`orchestrationV2PendingBackgroundWork.ts`).
    /// It delivers the result of a task once. The turn that it starts with one claims it until it is over.
    private static let tasks = """
        select subagent_id, 'subagent', coalesce(json_extract(payload_json, '$.title'), json_extract(payload_json, '$.prompt'))
        from orchestration_v2_projection_subagents
        where thread_id in (\(thread)) and origin = 'app_owned' and (
            completion_delivery_state is null and status in ('pending', 'running', 'waiting')
            or completion_delivery_state = 'pending'
            or completion_delivery_state = 'claimed' and exists (select 1 from orchestration_v2_projection_runs where thread_id in (\(thread)) and status = 'queued')
        )
        union all
        select 'pull-request-watch:' || json_extract(link.value, '$.url'), 'monitor', 'Watching pull request #' || json_extract(link.value, '$.number')
        from orchestration_v2_projection_threads, json_each(payload_json, '$.pullRequests') as link
        where thread_id in (\(thread)) and json_extract(link.value, '$.watch') is not null and json_extract(link.value, '$.source') is not 'stack-dismissed' and (
            json_extract(link.value, '$.watch.checksPending') is not 0
            or json_extract(link.value, '$.watch.until') = 'merged'
            or json_extract(link.value, '$.snapshot.state') = 'merged'
        )
        """

    private static let lastRun = """
        select status, exists (select 1 from orchestration_v2_projection_turn_items as item where item.run_id = run.run_id and item.type = 'run_interrupt_request')
        from orchestration_v2_projection_runs as run
        where thread_id in (\(thread)) and status <> 'queued'
        order by ordinal desc limit 1
        """

    private func rows(_ query: String, _ values: [String]) -> [[String?]] {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(connection, 500)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else { return [] }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient)
        }
        var rows: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { column in sqlite3_column_text(statement, column).map { String(cString: $0) } })
        }
        return rows
    }
}
