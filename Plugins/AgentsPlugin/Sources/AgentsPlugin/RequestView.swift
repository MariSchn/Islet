import SwiftUI

struct RequestView: View {
    private static let detailFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    let request: PendingRequest
    @Binding var begunAnswers: QuestionAnswers?
    let showTerminal: () -> Void
    let decide: (PermissionDecision) -> Void
    @State private var hiddenLines = 0

    var body: some View {
        switch request.kind {
        case .permission(_, let detail):
            VStack(alignment: .leading, spacing: AgentsPlugin.requestSpacing) {
                ScrollView {
                    Text(detail ?? request.call.name)
                        .font(Font(Self.detailFont))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .onScrollGeometryChange(for: Int.self) { geometry in
                    Int(((geometry.contentSize.height - geometry.visibleRect.maxY) / AgentsPlugin.lineHeight(of: Self.detailFont)).rounded())
                } action: { hiddenLines = $1 }
                .frame(height: AgentsPlugin.requestDetailHeight)
                .help(detail ?? request.call.name)
                HStack(spacing: AgentsPlugin.requestSpacing) {
                    RequestButton("Allow", systemImage: "checkmark", tint: .green) { decide(.allow) }
                    if request.alwaysAllowRule != nil {
                        RequestButton("Always allow", systemImage: "checkmark.circle", tint: .green) { decide(.allowAlways) }
                            .help(request.alwaysAllowDescription ?? "")
                    }
                    RequestButton("Deny", systemImage: "xmark", tint: .red) { decide(.deny) }
                    if hiddenLines > 0 {
                        Spacer(minLength: 0)
                        Label(hiddenLines == 1 ? "1 more line" : "\(hiddenLines) more lines", systemImage: "arrow.down")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, AgentsPlugin.requestPadding)
        case .question(let questions):
            QuestionView(questions: questions, begunAnswers: $begunAnswers, answerInTerminal: request.isAnswerable ? nil : showTerminal) { decide(.answers($0)) }
                .padding(.vertical, AgentsPlugin.requestPadding)
        }
    }
}

private struct QuestionView: View {
    let answerInTerminal: (() -> Void)?
    let submit: ([String: String]) -> Void
    @Binding private var begunAnswers: QuestionAnswers?
    @State private var state: QuestionAnswers
    @FocusState private var fieldFocused: Bool

    init(questions: [PendingRequest.Question], begunAnswers: Binding<QuestionAnswers?>, answerInTerminal: (() -> Void)? = nil, submit: @escaping ([String: String]) -> Void) {
        self.answerInTerminal = answerInTerminal
        self.submit = submit
        _begunAnswers = begunAnswers
        _state = State(initialValue: begunAnswers.wrappedValue ?? QuestionAnswers(questions: questions))
    }

    private var question: PendingRequest.Question { state.question }
    private var detailHeight: CGFloat { AgentsPlugin.questionDetailHeight(for: state.questions) }
    private var text: Binding<String> {
        // A field that is going away reports its text once more.
        Binding { state.typed ?? "" } set: { if state.typed != nil { state.typed = $0 } }
    }
    private var canSubmitText: Bool { !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var confirmTitle: String { state.isLast ? "Submit" : "Next" }

    var body: some View {
        VStack(alignment: .leading, spacing: AgentsPlugin.requestSpacing) {
            HStack(alignment: .top, spacing: 6) {
                if state.canGoBack {
                    Button {
                        state.back()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                    .help("Previous question")
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let header = question.header {
                        Text(state.questions.count > 1 ? "\(header) · \(state.index + 1) of \(state.questions.count)" : header)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .textCase(.uppercase)
                    }
                    Text(question.text)
                        .font(.system(size: 12))
                        .lineLimit(2)
                        .help(question.text)
                }
            }
            .frame(maxWidth: .infinity, minHeight: detailHeight, maxHeight: detailHeight, alignment: .topLeading)
            if state.typed != nil {
                TextField("Your answer", text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .padding(.horizontal, 10)
                    .frame(height: AgentsPlugin.requestButtonHeight)
                    .background(Capsule().fill(Color.primary.opacity(0.1)))
                    .focused($fieldFocused)
                    .onAppear { fieldFocused = true }
                    .onSubmit(submitText)
                HStack(spacing: AgentsPlugin.requestSpacing) {
                    RequestButton(confirmTitle, systemImage: "checkmark", tint: .green, action: submitText)
                        .disabled(!canSubmitText)
                        .opacity(canSubmitText ? 1 : 0.4)
                    RequestButton("Cancel", systemImage: "xmark", tint: .red) { state.typed = nil }
                }
            } else {
                ForEach(Array(question.options.enumerated()), id: \.offset) { offset, option in
                    RequestButton(
                        option.label,
                        subtitle: option.description,
                        systemImage: question.multiSelect ? (state.selection.contains(offset) ? "checkmark.square.fill" : "square") : "arrow.turn.down.right",
                        tint: .accentColor,
                        fullWidth: true
                    ) { choose(offset) }
                    .disabled(answerInTerminal != nil)
                    .opacity(answerInTerminal == nil ? 1 : 0.6)
                }
                if let answerInTerminal {
                    RequestButton("Answer in terminal", systemImage: "terminal", tint: .accentColor, fullWidth: true, action: answerInTerminal)
                } else {
                    RequestButton("Other…", systemImage: "pencil", tint: .accentColor, fullWidth: true) {
                        state.typed = ""
                    }
                }
                if question.multiSelect {
                    RequestButton(confirmTitle, systemImage: "checkmark", tint: .green) {
                        state.submitSelection()
                        finishStep()
                    }
                    .disabled(state.selection.isEmpty)
                    .opacity(state.selection.isEmpty ? 0.4 : 1)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: state) { begunAnswers = state }
    }

    private func choose(_ offset: Int) {
        state.choose(offset)
        finishStep()
    }

    private func submitText() {
        guard canSubmitText else { return }
        state.submitOther(text.wrappedValue)
        finishStep()
    }

    private func finishStep() {
        if state.isComplete { submit(state.answers) }
    }
}

private struct RequestButton: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let tint: Color
    let fullWidth: Bool
    let action: () -> Void

    init(_ title: String, subtitle: String? = nil, systemImage: String, tint: Color, fullWidth: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.fullWidth = fullWidth
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .layoutPriority(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
                .padding(.horizontal, 10)
                .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
                .frame(height: AgentsPlugin.requestButtonHeight)
                .background(Capsule().fill(tint.opacity(0.18)))
                .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
        .help(subtitle ?? "")
    }
}
