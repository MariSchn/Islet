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
        case .queue: #"squeue -h -a -t all -u "$(id -un)" -o "%r|%i|%T|%S|%e|%D|%P|%j""#
        case .history(let seconds): "sacct -X -n -P -S now-\(seconds)seconds -o JobID,State,Start,End,NNodes,Partition,JobName"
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
        guard let end = line.firstIndex(of: "|") else { return nil }
        var job = SlurmJob(line: line[end...].dropFirst())
        job?.reason = line[..<end] == "None" ? nil : String(line[..<end])
        return job
    }
}

private extension SlurmJob {
    /// Reads `id|state|start|end|nodes|partition|name`. The name comes last because it can contain anything.
    init?(line: Substring) {
        let fields = line.split(separator: "|", maxSplits: 6, omittingEmptySubsequences: false)
        guard fields.count == 7, let state = State(slurmState: fields[1]) else { return nil }
        self.init(
            id: String(fields[0]),
            name: String(fields[6]),
            state: state,
            start: Date(epoch: fields[2]),
            end: Date(epoch: fields[3]),
            nodes: String(fields[4]),
            partition: String(fields[5])
        )
    }
}

private extension Date {
    /// `nil` for the words that Slurm prints for unknown times.
    init?(epoch: Substring) {
        guard let seconds = Int(epoch) else { return nil }
        self.init(timeIntervalSince1970: TimeInterval(seconds))
    }
}
