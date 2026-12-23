import AppKit
import SwiftUI

extension AgentSession.Agent {
    var logo: AgentLogo.Kind {
        switch self {
        case .claudeCode: .claude
        case .codex: .codex
        case .antigravity: .gemini
        case .cursor: .cursor
        case .pi: .pi
        }
    }
}

struct AgentLogo: View {
    enum Kind {
        case claude
        case codex
        case gemini
        case cursor
        case pi
    }

    private static let claudeColor = Color(red: 0.85, green: 0.47, blue: 0.34)
    private static let claude = image(named: "claude", isTemplate: true)
    private static let codex = image(named: "codex", isTemplate: false)
    private static let gemini = image(named: "gemini", isTemplate: false)
    private static let cursor = image(named: "cursor", withExtension: "png", isTemplate: false)
    private static let pi = image(named: "pi", isTemplate: false)

    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
    }

    var body: some View {
        switch kind {
        case .claude:
            template(Self.claude, color: Self.claudeColor)
        case .codex:
            original(Self.codex)
        case .gemini:
            original(Self.gemini)
        case .cursor:
            original(Self.cursor)
        case .pi:
            original(Self.pi)
        }
    }

    @ViewBuilder
    private func template(_ image: NSImage?, color: Color) -> some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .renderingMode(.template)
                .foregroundStyle(color)
        }
    }

    @ViewBuilder
    private func original(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image)
                .resizable()
        }
    }

    private static func image(named name: String, withExtension fileExtension: String = "svg", isTemplate: Bool) -> NSImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: fileExtension), let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = isTemplate
        return image
    }
}
