import Foundation

enum SSHConfig {
    /// The names of the hosts in an SSH config and the files it includes, without patterns such as `*.example.com`.
    static func hosts(in file: URL = .homeDirectory.appending(path: ".ssh/config")) -> [String] {
        var hosts: [String] = []
        read(file, folder: file.deletingLastPathComponent(), depth: 0, into: &hosts)
        return hosts
    }

    private static func read(_ file: URL, folder: URL, depth: Int, into hosts: inout [String]) {
        guard depth < 16, let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        for line in text.split(whereSeparator: \.isNewline) {
            let (keyword, values) = parse(line)
            switch keyword {
            case "host":
                for name in values where !name.contains(where: { "*?!".contains($0) }) && !hosts.contains(name) {
                    hosts.append(name)
                }
            case "include":
                for file in values.flatMap({ files(matching: $0, in: folder) }) {
                    read(file, folder: folder, depth: depth + 1, into: &hosts)
                }
            default:
                break
            }
        }
    }

    /// `Keyword value "quoted value"` or `Keyword=value`.
    private static func parse(_ line: Substring) -> (keyword: String, values: [String]) {
        let line = line.trimmingCharacters(in: .whitespaces)
        let keyword = line.prefix { !$0.isWhitespace && $0 != "=" }
        let rest = line.dropFirst(keyword.count).drop { $0.isWhitespace || $0 == "=" }
        var values: [String] = []
        for (index, part) in rest.split(separator: "\"", omittingEmptySubsequences: false).enumerated() {
            if index.isMultiple(of: 2) {
                values += part.split(whereSeparator: \.isWhitespace).map(String.init)
            } else {
                values.append(String(part))
            }
        }
        return (keyword.lowercased(), Array(values.prefix { !$0.hasPrefix("#") }))
    }

    private static func files(matching pattern: String, in folder: URL) -> [URL] {
        let isAbsolute = pattern.hasPrefix("/") || pattern.hasPrefix("~")
        var matches = glob_t()
        defer { globfree(&matches) }
        guard glob(isAbsolute ? pattern : folder.appending(path: pattern).path, GLOB_TILDE, nil, &matches) == 0 else { return [] }
        return (0..<Int(matches.gl_matchc)).compactMap { index in
            matches.gl_pathv[index].map { URL(filePath: String(cString: $0)) }
        }
    }
}
