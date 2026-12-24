import Foundation

struct SettingsFile: Sendable {
    struct Unreadable: Error, LocalizedError {
        let path: String
        var errorDescription: String? { "\(path) is not a JSON object" }
    }

    struct RepeatedKey: Error, LocalizedError {
        let path: String
        let key: String
        var errorDescription: String? { "\(path) contains \(key) more than once" }
    }

    let url: URL

    var description: String {
        let home = URL.homeDirectory.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }

    func read() throws -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        if text.allSatisfy(\.isWhitespace) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Unreadable(path: description) }
        if let key = Self.repeatedKey(in: text) { throw RepeatedKey(path: description, key: key) }
        return object
    }

    func write(_ settings: [String: Any]) throws {
        let current = try? String(contentsOf: url, encoding: .utf8)
        let text = try current.flatMap { try Self.replaceChangedMembers(in: $0, with: settings) } ?? Self.encode(settings)
        try Data(text.utf8).write(to: Self.destination(of: url), options: .atomic)
    }

    /// Agents use the last of them, but `JSONSerialization` the first, so writing the file would lose settings.
    private static func repeatedKey(in text: String) -> String? {
        var keys: [Set<Substring>] = []
        for match in text.matches(of: /("(?:[^"\\]|\\.)*")(\s*:)?|[{}]/) {
            switch match.0 {
            case "{": keys.append([])
            case "}": keys.removeLast()
            default:
                if let key = match.1, match.2 != nil, !keys[keys.count - 1].insert(key).inserted { return String(key) }
            }
        }
        return nil
    }

    private static func encode(_ settings: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    /// Leaves the order and format of everything else as the user wrote it, or returns `nil` if the members aren't on lines of their own.
    private static func replaceChangedMembers(in text: String, with settings: [String: Any]) throws -> String? {
        let bytes = Array(text.utf8)
        let bounds = memberBounds(in: bytes)
        guard let start = bounds.first, let end = bounds.last,
              let contentEnd = bytes[..<end].lastIndex(where: { !" \t\r\n".utf8.contains($0) }), contentEnd > start
        else { return nil }
        let members = zip(bounds, bounds.dropFirst().dropLast() + [contentEnd + 1]).map { String(decoding: bytes[($0 + 1)..<$1], as: UTF8.self) }
        let lead = members[0].prefix(while: \.isWhitespace)
        guard let newline = lead.lastIndex(where: \.isNewline) else { return nil }
        let indentation = String(lead[lead.index(after: newline)...])

        var remaining = settings
        var updated: [String] = []
        for member in members {
            guard let object = try JSONSerialization.jsonObject(with: Data("{\(member)}".utf8)) as? [String: Any], let key = object.keys.first else { return nil }
            guard let value = remaining.removeValue(forKey: key) else { continue }
            let isUnchanged = NSDictionary(dictionary: object).isEqual(to: [key: value])
            updated.append(isUnchanged ? member : try member.prefix(while: \.isWhitespace) + encodeMember(key, value, indentation: indentation))
        }
        for (key, value) in remaining.sorted(by: { $0.key < $1.key }) {
            updated.append(try lead + encodeMember(key, value, indentation: indentation))
        }
        return String(decoding: bytes[...start], as: UTF8.self) + updated.joined(separator: ",") + String(decoding: bytes[(contentEnd + 1)...], as: UTF8.self)
    }

    /// The positions of the outermost braces and of the commas between the members.
    private static func memberBounds(in text: [UInt8]) -> [Int] {
        var bounds: [Int] = []
        var depth = 0
        var isInString = false
        var isEscaped = false
        for (index, byte) in text.enumerated() {
            if isInString {
                if !isEscaped, byte == UInt8(ascii: "\"") { isInString = false }
                isEscaped = !isEscaped && byte == UInt8(ascii: "\\")
                continue
            }
            switch byte {
            case UInt8(ascii: "\""):
                isInString = true
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                if depth == 1 { bounds.append(index) }
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                depth -= 1
                if depth == 0 { bounds.append(index) }
            case UInt8(ascii: ","):
                if depth == 1 { bounds.append(index) }
            default:
                break
            }
        }
        return bounds
    }

    private static func encodeMember(_ key: String, _ value: Any, indentation: String) throws -> String {
        let lines = try encode([key: value]).split(separator: "\n", omittingEmptySubsequences: false).dropFirst().dropLast()
        return lines.map { line in
            let depth = line.prefix { $0 == " " }.count / 2
            return String(repeating: indentation, count: depth) + line.dropFirst(2 * depth)
        }.joined(separator: "\n").trimmingPrefix(indentation).description
    }

    static func destination(of url: URL) -> URL {
        var current = url
        for _ in 0..<16 {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path) else { return current }
            current = URL(filePath: target, relativeTo: current.deletingLastPathComponent()).absoluteURL
        }
        return current
    }
}
