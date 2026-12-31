import Foundation
import IsletCore
import Testing
@testable import AgentsPlugin

@MainActor
struct MarkdownTextTests {
    @Test func splitsMarkdownIntoBlocks() {
        let blocks = MarkdownText.parse("# Title\n\nSome *text*\nthat wraps\n\n- one\n* two\n1. first\n```\nlet x = 1\n```\n| Test | Time |\n|:--|--:|\n| all | |\n")
        let expected: [MarkdownText.Block] = [
            .heading("Title", level: 1),
            .paragraph("Some *text* that wraps"),
            .bullet("one"),
            .bullet("two"),
            .numbered("first", number: "1"),
            .code("let x = 1"),
            .table([["Test", "Time"], ["all", ""]]),
        ]
        #expect(blocks == expected)
    }

    @Test func blankLinesEndATableAndSeparatorsAreLeftOut() {
        let blocks = MarkdownText.parse("| A |\n|---|\n| 1 \\| 2 |\n\n| B |\n|---|\nText\n\n---\n* * *\n--")
        #expect(blocks == [.table([["A"], ["1 | 2"]]), .table([["B"]]), .paragraph("Text"), .paragraph("--")])
    }

    @Test func excerptsLeaveOutTheFormattingAndWhatNeedsIt() {
        #expect(MarkdownText.excerpt(of: "## Result\n\nAll **322** tests pass.\n\n```\nswift test\n```\n| a | b |\n|---|---|\n- Fixed `Store`\n2. Next") == "All 322 tests pass. \n• Fixed Store \n2. Next")
        #expect(MarkdownText.excerpt(of: "```\n42\n```").isEmpty)
    }

    @Test func onlyWebLinksStayClickable() {
        let text = MarkdownText.attributed("See [docs](https://example.com), [app](file:///Applications/Calculator.app) and [share](smb://host/share)")
        #expect(text.runs.compactMap(\.link) == [URL(string: "https://example.com")!])
        #expect(String(text.characters) == "See docs, app and share")
    }
}
