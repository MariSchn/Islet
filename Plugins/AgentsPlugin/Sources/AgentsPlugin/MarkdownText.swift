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

    init(_ markdown: String) {
        blocks = Self.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text, let level):
                    inline(text)
                        .font(.system(size: level == 1 ? 13 : 12, weight: .semibold))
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
                        .font(.system(size: 10, design: .monospaced))
                        .padding(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.08)))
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
        .font(.system(size: 11))
        .textSelection(.enabled)
    }

    private func inline(_ text: String) -> Text {
        Text(Self.attributed(text))
    }

    static func attributed(_ text: String) -> AttributedString {
        let parsed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        return parsed.transformingAttributes(\.link) { link in
            if let url = link.value, !["http", "https"].contains(url.scheme?.lowercased()) {
                link.value = nil
            }
        }
    }

    /// The first sentences without their formatting, for a preview. Leaves out what needs its layout to be read.
    static func excerpt(of markdown: String) -> String {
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

    private static func plain(_ text: String) -> String {
        String(attributed(text).characters)
    }

    static func parse(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?

        func flushParagraph() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph = []
            }
        }

        for rawLine in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flushParagraph()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(line)
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
            } else if trimmed.hasPrefix("|") {
                flushParagraph()
                var cells = trimmed.dropFirst().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.last?.isEmpty == true { cells.removeLast() }
                guard case .table(let rows) = blocks.last else {
                    blocks.append(.table([cells]))
                    continue
                }
                // The second line only separates the header.
                if !cells.allSatisfy({ $0.allSatisfy { "-:".contains($0) } }) { blocks[blocks.count - 1] = .table(rows + [cells]) }
            } else if trimmed.hasPrefix("#") {
                flushParagraph()
                let level = trimmed.prefix { $0 == "#" }.count
                blocks.append(.heading(trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces), level: level))
            } else if let marker = ["- ", "* ", "+ "].first(where: trimmed.hasPrefix) {
                flushParagraph()
                blocks.append(.bullet(String(trimmed.dropFirst(marker.count))))
            } else if let dot = trimmed.firstIndex(of: "."), trimmed[..<dot].allSatisfy(\.isNumber), !trimmed[..<dot].isEmpty, trimmed[trimmed.index(after: dot)...].hasPrefix(" ") {
                flushParagraph()
                blocks.append(.numbered(trimmed[trimmed.index(after: dot)...].trimmingCharacters(in: .whitespaces), number: String(trimmed[..<dot])))
            } else {
                paragraph.append(trimmed)
            }
        }
        if let lines = code {
            blocks.append(.code(lines.joined(separator: "\n")))
        }
        flushParagraph()
        return blocks
    }
}
