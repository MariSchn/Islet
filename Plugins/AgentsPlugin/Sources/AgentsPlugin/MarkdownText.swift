import SwiftUI

struct MarkdownText: View {
    enum Block: Equatable {
        case heading(String, level: Int)
        case bullet(String)
        case numbered(String, number: String)
        case code(String)
        case table([[String]])
        case paragraph(String)
    }

    let blocks: [Block]

    private static let spacing: CGFloat = 6

    init(_ markdown: String) {
        blocks = Self.parse(markdown)
    }

    var body: some View {
        Group {
            // A lazy stack only estimates its height, which doesn't matter for a text that scrolls.
            if blocks.count > 20 {
                LazyVStack(alignment: .leading, spacing: Self.spacing) { content }
            } else {
                VStack(alignment: .leading, spacing: Self.spacing) { content }
            }
        }
        .font(.system(size: 12))
        .lineSpacing(1.5)
        .textSelection(.enabled)
    }

    private var content: some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
            switch block {
            case .heading(let text, let level):
                inline(text)
                    .font(.system(size: level == 1 ? 14 : 13, weight: .semibold))
                    .padding(.top, 2)
            case .bullet(let text):
                HStack(alignment: .top, spacing: 4) {
                    Text("•")
                    inline(text)
                }
                .padding(.leading, 6)
            case .numbered(let text, let number):
                HStack(alignment: .top, spacing: 4) {
                    Text("\(number).")
                    inline(text)
                }
                .padding(.leading, 6)
            case .code(let text):
                Text(text)
                    .font(.system(size: 10.5, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            case .table(let rows):
                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                        GridRow {
                            ForEach(Array(cells.enumerated()), id: \.offset) { inline($1) }
                        }
                        .fontWeight(index == 0 ? .semibold : nil)
                    }
                }
            case .paragraph(let text):
                inline(text)
            }
        }
    }

    private func inline(_ text: String) -> Text {
        Text(Self.attributed(text))
    }

    nonisolated static func attributed(_ text: String) -> AttributedString {
        let parsed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        return parsed.transformingAttributes(\.link) { link in
            if let url = link.value, !["http", "https"].contains(url.scheme?.lowercased()) {
                link.value = nil
            }
        }
    }

    /// The first sentences without their formatting, for a preview. Leaves out what needs its layout to be read.
    nonisolated static func excerpt(of markdown: String) -> String {
        // The space keeps the "…" of a cut text off the full stop.
        parse(String(markdown.prefix(1000))).compactMap { block in
            switch block {
            case .paragraph(let text): plain(text)
            case .bullet(let text): "• " + plain(text)
            case .numbered(let text, let number): "\(number). " + plain(text)
            case .heading, .code, .table: nil
            }
        }.joined(separator: " \n")
    }

    private nonisolated static func plain(_ text: String) -> String {
        String(attributed(text).characters)
    }

    nonisolated static func parse(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var table: [[String]] = []
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            if !table.isEmpty { blocks.append(.table(table)) }
            paragraph = []
            table = []
        }

        for rawLine in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(line)
                continue
            }
            if trimmed.isEmpty || isSeparator(trimmed) {
                flush()
            } else if trimmed.hasPrefix("|") {
                if table.isEmpty { flush() }
                let cells = cells(of: trimmed)
                // The second line only separates the header.
                if table.isEmpty || !cells.allSatisfy({ $0.allSatisfy { "-:".contains($0) } }) { table.append(cells) }
            } else if trimmed.hasPrefix("#") {
                flush()
                let level = trimmed.prefix { $0 == "#" }.count
                blocks.append(.heading(trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces), level: level))
            } else if let marker = ["- ", "* ", "+ "].first(where: trimmed.hasPrefix) {
                flush()
                blocks.append(.bullet(String(trimmed.dropFirst(marker.count))))
            } else if let dot = trimmed.firstIndex(of: "."), trimmed[..<dot].allSatisfy(\.isNumber), !trimmed[..<dot].isEmpty, trimmed[trimmed.index(after: dot)...].hasPrefix(" ") {
                flush()
                blocks.append(.numbered(trimmed[trimmed.index(after: dot)...].trimmingCharacters(in: .whitespaces), number: String(trimmed[..<dot])))
            } else {
                if !table.isEmpty { flush() }
                paragraph.append(trimmed)
            }
        }
        if let lines = code {
            blocks.append(.code(lines.joined(separator: "\n")))
        }
        flush()
        return blocks
    }

    /// A line across the text, such as "---" or "* * *".
    private nonisolated static func isSeparator(_ line: String) -> Bool {
        guard let mark = line.first, "-*_".contains(mark) else { return false }
        return line.allSatisfy { $0 == mark || $0 == " " } && line.count { $0 == mark } >= 3
    }

    private nonisolated static func cells(of row: String) -> [String] {
        // Cells can contain an escaped "|".
        let bar = "\u{1}"
        var cells = row.dropFirst().replacingOccurrences(of: "\\|", with: bar).split(separator: "|", omittingEmptySubsequences: false)
        if cells.last?.isEmpty == true { cells.removeLast() }
        return cells.map { $0.replacingOccurrences(of: bar, with: "|").trimmingCharacters(in: .whitespaces) }
    }
}
