import SwiftUI

/// What the agent asks. If only its own window can answer, there is a button to go there.
struct RequestView: View {
    let session: AgentSession
    let controller: AgentsController

    var body: some View {
        if let request = session.pendingRequest {
            switch request.kind {
            case .permission(_, let detail):
                PermissionView(detail: detail ?? request.call.name) {
                    Button("Allow") { controller.decide(request.id, .allow) }
                        .buttonStyle(CardButtonStyle(isPrimary: true))
                    if request.alwaysAllowRule != nil {
                        Button("Always allow") { controller.decide(request.id, .allowAlways) }
                            .buttonStyle(CardButtonStyle())
                            .help(request.alwaysAllowDescription ?? "")
                    }
                    Button("Deny") { controller.decide(request.id, .deny) }
                        .buttonStyle(CardButtonStyle())
                }
                .id(request.id)
            case .question(let questions):
                QuestionView(request: request, questions: questions, controller: controller, open: request.isAnswerable ? nil : openButton)
                    .id(request.id)
            }
        } else if let detail = session.detailInApp {
            PermissionView(detail: detail) { openButton }
        } else if let plan = session.openPlan {
            VStack(alignment: .trailing, spacing: 8) {
                PlanBox(plan: plan)
                openButton
            }
        }
    }

    private var openButton: OpenButton? {
        controller.terminal(for: session).map { app in
            OpenButton(app: app, isPrimary: true) { controller.showTerminal(for: session) }
        }
    }
}

private struct PermissionView<Buttons: View>: View {
    let detail: String
    @ViewBuilder let buttons: Buttons
    /// Nobody should allow what they can't see.
    @State private var hiddenLines = 0

    private static var font: NSFont { .monospacedSystemFont(ofSize: 11, weight: .regular) }
    private static var lineHeight: CGFloat { ceil(font.ascender) + ceil(-font.descender) }
    private static var maxLines: CGFloat { 5 }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !detail.contains(where: \.isNewline) {
                HStack(spacing: 6) {
                    text
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 28)
                        .background(box)
                    buttons
                }
            }
            VStack(spacing: 8) {
                ScrollBox(maxHeight: Self.maxLines * Self.lineHeight + 14) {
                    text
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } onScroll: {
                    hiddenLines = Int(($0 / Self.lineHeight).rounded())
                }
                .background(box)
                HStack(spacing: 6) {
                    Text(hiddenLines == 1 ? "1 more line" : "\(hiddenLines) more lines")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .opacity(hiddenLines > 0 ? 1 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    buttons
                }
            }
        }
    }

    private var text: some View {
        Text(detail)
            .font(Font(Self.font))
            .foregroundStyle(.white.opacity(0.85))
            .textSelection(.enabled)
            .padding(.horizontal, 10)
    }

    private var box: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(.black.opacity(0.4))
    }
}

private struct QuestionView: View {
    let request: PendingRequest
    let questions: [PendingRequest.Question]
    let controller: AgentsController
    let open: OpenButton?
    @FocusState private var isTyping: Bool

    private var answers: QuestionAnswers {
        get { controller.begunAnswers[request.id] ?? QuestionAnswers(questions: questions) }
        nonmutating set { controller.begunAnswers[request.id] = newValue }
    }
    private var question: PendingRequest.Question { answers.question }
    private var text: Binding<String> {
        // A field that is going away reports its text once more.
        Binding { answers.typed ?? "" } set: { if answers.typed != nil { answers.typed = $0 } }
    }
    private var canSubmitText: Bool { !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var needsConfirmation: Bool { request.isAnswerable && question.multiSelect }
    private var confirmTitle: String { answers.isLast ? "Submit" : "Next" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(question.text)
                .font(.system(size: 13, weight: .medium))
                .padding(.top, -2)
            VStack(spacing: 0) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { offset, option in
                    ChoiceRow(title: option.label, detail: option.description, isSelected: question.multiSelect ? answers.selection.contains(offset) : nil) {
                        answers.choose(offset)
                        finishStep()
                    }
                    .overlay(alignment: .top) {
                        if offset > 0 { divider }
                    }
                }
                .allowsHitTesting(request.isAnswerable)
                if request.isAnswerable {
                    Group {
                        if answers.typed == nil {
                            ChoiceRow(title: "Other…", detail: "Type your own answer", isSelected: nil) { answers.typed = "" }
                        } else {
                            textField
                        }
                    }
                    .overlay(alignment: .top) { divider }
                }
            }
            .background(.white.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            if open != nil || answers.canGoBack || needsConfirmation {
                HStack(spacing: 6) {
                    if answers.canGoBack {
                        Button {
                            answers.back()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .buttonStyle(CardButtonStyle(isCircle: true))
                        .help("Previous question")
                        .accessibilityLabel("Previous question")
                    }
                    Spacer(minLength: 0)
                    if let open {
                        open
                    } else if needsConfirmation, answers.typed == nil {
                        Button(confirmTitle, action: submitSelection)
                            .buttonStyle(CardButtonStyle(isPrimary: true))
                            .disabled(answers.selection.isEmpty)
                    }
                }
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.12))
            .frame(height: 0.5)
    }

    private var textField: some View {
        HStack(spacing: 6) {
            TextField("Your answer", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isTyping)
                .onAppear { isTyping = true }
                .onSubmit(submitText)
                .onExitCommand { answers.typed = nil }
            Button {
                answers.typed = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(CardButtonStyle(isCircle: true))
            .help("Cancel")
            .accessibilityLabel("Cancel")
            Button(confirmTitle, action: submitText)
                .buttonStyle(CardButtonStyle(isPrimary: true))
                .disabled(!canSubmitText)
        }
        .padding(.leading, 11)
        .padding(.trailing, 9)
        .frame(height: ChoiceRow.height)
    }

    private func submitText() {
        guard canSubmitText else { return }
        answers.submitOther(text.wrappedValue)
        finishStep()
    }

    private func submitSelection() {
        answers.submitSelection()
        finishStep()
    }

    private func finishStep() {
        if answers.isComplete { controller.decide(request.id, .answers(answers.answers)) }
    }
}

private struct ChoiceRow: View {
    /// With one line for each text.
    static let height: CGFloat = 45

    let title: String
    let detail: String?
    /// `nil` if choosing it is the answer.
    let isSelected: Bool?
    let choose: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let isSelected {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.35))
                }
            }
            .padding(.horizontal, 11)
            .padding(.top, 7)
            .padding(.bottom, 8)
            .background(.white.opacity(isHovering ? 0.1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected == true ? .isSelected : [])
    }
}
