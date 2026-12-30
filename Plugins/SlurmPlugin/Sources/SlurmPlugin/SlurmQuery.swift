import Foundation

/// The jobs of the user, and what time it was on the cluster.
struct SlurmReply: Sendable, Equatable {
    var date: Date
    var jobs: [SlurmJob]
}

/// What to ask a cluster.
enum SlurmQuery: Sendable, Equatable {
    /// The jobs in the queue, and those that ended in the last few minutes.
    case queue
    /// The jobs of the last seconds from Slurm's accounting, which not every cluster has.
    case history(seconds: Int)

    /// The login shell can be any shell, so the command is one line without `'`, `!` and `\` inside the quotes.
    var command: String {
        let query = switch self {
        case .queue: #"squeue -h -a -t all -u "$(id -un)" -o "%l|%r|%i|%T|%V|%S|%e|%D|%P|%j""#
        case .history(let seconds): "sacct -X -n -P -S now-\(seconds)seconds -o JobID,State,Submit,Start,End,NNodes,Partition,JobName"
        }
        return #"sh -c 'command -v squeue >/dev/null 2>&1 || . /etc/profile >/dev/null 2>&1; export SLURM_TIME_FORMAT=%s SLURM_BITSTR_LEN=0; echo; echo "islet $(date +%s)"; \#(query)'"#
    }

    /// `nil` if the command didn't run. Startup files of the shell can print something before it.
    func reply(from output: String) -> SlurmReply? {
        let lines = output.split(whereSeparator: \.isNewline)
        guard let first = lines.firstIndex(where: { $0.hasPrefix("islet ") }), let date = Date(epoch: lines[first].dropFirst(6)) else { return nil }
        return SlurmReply(date: date, jobs: lines[(first + 1)...].compactMap(job))
    }

    private func job(from line: Substring) -> SlurmJob? {
        guard self == .queue else { return SlurmJob(line: line) }
        let fields = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }
        var job = SlurmJob(line: fields[2])
        job?.timeLimit = TimeInterval(slurmDuration: fields[0])
        job?.reason = fields[1] == "None" ? nil : String(fields[1])
        return job
    }
}

private extension SlurmJob {
    /// Reads `id|state|submitted|start|end|nodes|partition|name`. The name comes last because it can contain anything.
    init?(line: Substring) {
        let fields = line.split(separator: "|", maxSplits: 7, omittingEmptySubsequences: false)
        guard fields.count == 8, let state = State(slurmState: fields[1]) else { return nil }
        let start = Date(epoch: fields[3])
        let end = Date(epoch: fields[4])
        self.init(
            id: String(fields[0]),
            name: String(fields[7]),
            state: state,
            submitted: Date(epoch: fields[2]),
            // Slurm sets both dates when a job is cancelled before it starts.
            start: state == .cancelled && start == end ? nil : start,
            // Slurm already lists the real end here, not the time limit.
            end: fields[1] == "COMPLETING" ? nil : end,
            nodes: String(fields[5]),
            partition: String(fields[6])
        )
    }
}

private extension TimeInterval {
    /// Reads `days-hours:minutes:seconds`, where the days and hours can be missing. `nil` without a limit.
    init?(slurmDuration: Substring) {
        let parts = slurmDuration.split(separator: "-")
        let clock = parts.last?.split(separator: ":").compactMap { Double($0) } ?? []
        guard clock.count > 1 else { return nil }
        let days = parts.count > 1 ? Double(parts[0]) ?? 0 : 0
        self = clock.reduce(0) { $0 * 60 + $1 } + days * 24 * 60 * 60
    }
}

private extension Date {
    /// `nil` for the words that Slurm prints for unknown times.
    init?(epoch: Substring) {
        guard let seconds = Int(epoch) else { return nil }
        self.init(timeIntervalSince1970: TimeInterval(seconds))
    }
}
