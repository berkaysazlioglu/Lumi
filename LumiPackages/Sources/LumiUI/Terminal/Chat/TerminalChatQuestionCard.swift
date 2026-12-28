import LumiKit
import LumiState
import LumiWire
import SwiftUI

/// Soru kartı (karar 214, Orca §5.4): tek soru başlıkta, birden çoğu `1 / 3`
/// adımlarıyla. Tek seçimde şık kısa bir an seçili görünür, sonra ilerler /
/// gönderilir. Cevaplar store'da durur; kart katlanınca kaybolmaz.
struct TerminalChatQuestionCard: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer
    let questions: [ChatPromptQuestion]
    let keys: (@escaping (TerminalChatPromptKeys.Key) -> Void) -> TerminalChatPromptKeys
    let onFold: () -> Void
    /// Metin alanından çıkıldı: klavye karta döner.
    let onReturnToCard: () -> Void

    @State private var advance: Task<Void, Never>?
    @FocusState private var isFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var step: Int { min(composer.prompt.step, questions.count - 1) }
    private var question: ChatPromptQuestion { questions[step] }
    private var isStepped: Bool { questions.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isStepped { stepHeader }
            TerminalChatBoundedScroll(maxHeight: Theme.Chat.Dock.planMaxHeight) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    title
                    options
                    if isStepped, question.allowOther { field.padding(.horizontal, Theme.Spacing.md).padding(.top, Theme.Spacing.xs) }
                }
                .padding(.bottom, Theme.Spacing.sm)
            }
            footer
        }
        .background { keys(handle) }
        .composerChrome(border: Theme.Chat.Dock.cardBorder)
        .onDisappear { advance?.cancel() }
        .onChange(of: composer.decision?.id) { _, _ in advance?.cancel() }
    }

    // MARK: - Başlık

    private var stepHeader: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text("\(step + 1) / \(questions.count)")
                .font(Theme.Chat.Dock.control)
                .monospacedDigit()
                .foregroundStyle(Theme.Chat.textSecondary)
                .accessibilityLabel("Question \(step + 1) of \(questions.count)")
            Spacer(minLength: 0)
            headerButtons
        }
        .padding(.leading, Theme.Spacing.xl)
        .padding(.trailing, Theme.Spacing.lg)
        .padding(.top, Theme.Spacing.md)
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Text(question.question)
                .font(Theme.Chat.body.weight(.medium))
                .foregroundStyle(Theme.Chat.textStrong)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Spacing.md)
            if !isStepped { headerButtons }
        }
        .padding(.leading, Theme.Spacing.xl)
        .padding(.trailing, Theme.Spacing.lg)
        .padding(.top, isStepped ? Theme.Spacing.xs : Theme.Spacing.lg)
        .padding(.bottom, Theme.Spacing.sm)
    }

    private var headerButtons: some View {
        HStack(spacing: 0) {
            if composer.isAnswering {
                LumiSpinner(size: .caption, color: Theme.Chat.textMuted, label: "Sending your answer")
            }
            TerminalChatIconButton(systemName: "terminal", label: "Answer in the terminal") { store.toggle(meta.id) }
            TerminalChatIconButton(systemName: "chevron.down", label: "Collapse", action: onFold)
            TerminalChatIconButton(systemName: "xmark", label: "Cancel the question") { store.dismissDecision(meta.id) }
        }
    }

    // MARK: - Şıklar

    private var options: some View {
        VStack(spacing: Theme.Spacing.xxs) {
            ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
                TerminalChatQuestionOption(
                    option: option, number: index + 1, isMultiple: question.multiSelect,
                    isSelected: composer.questionDraft.isSelected(question: step, option: index),
                    isFocused: composer.prompt.focusedOption == index && !isFieldFocused
                ) { pick(index) }
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
    }

    private var field: some View {
        let isParked = composer.questionDraft.texts[step]?.isEmpty ?? true
        return HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
            Image(systemName: "pencil")
                .foregroundStyle(Theme.Chat.textMuted)
                .frame(width: Theme.Chat.Dock.glyphColumn)
                .accessibilityHidden(true)
            TextField("", text: answerBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .labelsHidden()
                .lineLimit(1...Theme.Chat.fieldMaxLines)
                .foregroundStyle(Theme.Chat.textStrong)
                .opacity(isParked ? Theme.Chat.Dock.parkedOpacity : 1)
                .chatPlaceholder("Type your answer", isShown: composer.answerText(question: step).isEmpty)
                .focused($isFieldFocused)
                .onSubmit(confirm)
                .onKeyPress(.escape) {
                    isFieldFocused = false
                    onReturnToCard()
                    return .handled
                }
                .accessibilityLabel("Type your answer")
        }
        .font(Theme.Chat.body)
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(minHeight: Theme.Chat.Dock.controlSide)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius)
                .strokeBorder(isFieldFocused ? Theme.Chat.Dock.focusRing : .clear, lineWidth: Theme.Stroke.hairline)
        )
        .contentShape(Rectangle())
        .onTapGesture { isFieldFocused = true }
    }

    private var answerBinding: Binding<String> {
        let step = step
        let isMultiple = question.multiSelect
        return Binding(
            get: { composer.answerText(question: step) },
            set: { composer.typeAnswer($0, question: step, multiSelect: isMultiple) }
        )
    }

    // MARK: - Alt satır

    private var footer: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.md) {
            if isStepped {
                if step > 0 {
                    TerminalChatTextButton(title: "Back", kind: .ghost, isTall: true) { go(to: step - 1) }
                }
                Spacer(minLength: 0)
            } else if question.allowOther {
                field
            } else {
                Spacer(minLength: 0)
            }
            TerminalChatTextButton(title: confirmTitle, kind: isAnswered ? .primary : .secondary, isTall: true, action: confirm)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.xs)
    }

    private var isLast: Bool { step == questions.count - 1 }
    private var isAnswered: Bool { composer.isAnswered(question: step) }
    private var hasAnyAnswer: Bool { questions.indices.contains { composer.isAnswered(question: $0) } }

    private var confirmTitle: String {
        if isAnswered { return isLast ? "Submit" : "Next" }
        return isLast && hasAnyAnswer ? "Skip and submit" : "Skip"
    }

    /// Cevapsız son soruda hiçbir cevap yoksa atlamak soruyu kapatmaktır.
    private func confirm() {
        advance?.cancel()
        guard !composer.isAnswering else { return }
        guard isLast else { return go(to: step + 1) }
        if hasAnyAnswer {
            Task { await store.answerQuestions(meta.id) }
        } else {
            store.dismissDecision(meta.id)
        }
    }

    private func go(to step: Int) {
        advance?.cancel()
        guard questions.indices.contains(step) else { return }
        withAnimation(reduceMotion ? nil : Theme.Chat.Dock.fade) {
            composer.prompt.step = step
            composer.prompt.focusedOption = nil
        }
        if isFieldFocused {
            isFieldFocused = false
            onReturnToCard()
        }
    }

    // MARK: - Seçim ve tuşlar

    private func pick(_ option: Int) {
        guard question.options.indices.contains(option), !composer.isAnswering else { return }
        advance?.cancel()
        composer.pickOption(option, question: step, multiSelect: question.multiSelect)
        guard !question.multiSelect, composer.questionDraft.isSelected(question: step, option: option) else { return }
        advance = Task {
            try? await Task.sleep(for: Theme.Chat.Dock.answerAdvance)
            guard !Task.isCancelled else { return }
            confirm()
        }
    }

    private func handle(_ key: TerminalChatPromptKeys.Key) {
        switch key {
        case .digit(let number):
            composer.prompt.focusedOption = nil
            pick(number - 1)
        case .up: moveFocus(by: -1)
        case .down: moveFocus(by: 1)
        case .left: go(to: step - 1)
        case .right: if !isLast { go(to: step + 1) }
        case .tab: if question.allowOther { isFieldFocused = true }
        case .enter: enter()
        case .escape: onFold()
        }
    }

    /// Seçili şıkta ↩ onaylar, seçili olmayanda seçer; şık odaklı değilken
    /// yalnız cevaplanmış adımı onaylar.
    private func enter() {
        if let option = composer.prompt.focusedOption,
           !composer.questionDraft.isSelected(question: step, option: option) {
            pick(option)
        } else if isAnswered {
            confirm()
        }
    }

    private func moveFocus(by delta: Int) {
        let count = question.options.count
        guard count > 0 else { return isFieldFocused = question.allowOther }
        // Fareyle seçilmiş şıktan başlar; yoksa uçtan.
        let from = composer.prompt.focusedOption ?? composer.questionDraft.selections[step]?.last
        let next = from.map { $0 + delta } ?? (delta > 0 ? 0 : count - 1)
        guard question.options.indices.contains(next) else {
            // Son şıkkın altı serbest metindir; yoksa başa sarar.
            guard question.allowOther else { return composer.prompt.focusedOption = (next + count) % count }
            isFieldFocused = true
            return
        }
        composer.prompt.focusedOption = next
    }
}

/// Tek şık: gösterge, etiket (+ `Recommended`), açıklama, rakamı.
struct TerminalChatQuestionOption: View {
    let option: ChatPromptOption
    let number: Int
    let isMultiple: Bool
    let isSelected: Bool
    let isFocused: Bool
    let action: () -> Void

    var body: some View {
        let label = Self.label(option.label)
        HoverReader { isHovering in
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                    Image(systemName: indicator)
                        .foregroundStyle(isSelected ? Theme.Chat.accent : Theme.Chat.textSecondary)
                        .frame(width: Theme.Chat.Dock.glyphColumn)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                            Text(label.text)
                                .foregroundStyle(Theme.Chat.textStrong)
                                .fixedSize(horizontal: false, vertical: true)
                            if label.isRecommended { recommended }
                        }
                        if let description = option.description, !description.isEmpty {
                            Text(description)
                                .font(Theme.Chat.Dock.control)
                                .foregroundStyle(Theme.Chat.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if number <= 9 {
                        Text("\(number)")
                            .font(Theme.Chat.Dock.control)
                            .monospacedDigit()
                            .foregroundStyle(Theme.Chat.textSecondary)
                            .accessibilityHidden(true)
                    }
                }
                .font(Theme.Chat.body)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .background(fill(isHovering), in: RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius))
                .overlay {
                    if isFocused {
                        RoundedRectangle(cornerRadius: Theme.Chat.Dock.innerRadius)
                            .strokeBorder(Theme.Chat.Dock.focusRing, lineWidth: Theme.Chat.Dock.dropLine)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel([option.label, option.description].compactMap { $0 }.joined(separator: ". "))
    }

    private var indicator: String {
        if isMultiple { return isSelected ? "checkmark.square.fill" : "square" }
        return isSelected ? "largecircle.fill.circle" : "circle"
    }

    private func fill(_ isHovering: Bool) -> Color {
        if isSelected { return Theme.Chat.Dock.optionSelected }
        return isHovering ? Theme.Chat.Dock.optionHover : .clear
    }

    private var recommended: some View {
        Text("Recommended")
            .font(Theme.Chat.caption.weight(.semibold))
            .foregroundStyle(Theme.Chat.success)
            .padding(.horizontal, Theme.Spacing.sm)
            .background(Theme.Chat.Dock.recommended, in: Capsule())
            .fixedSize()
    }

    private static let recommendedSuffix = "(Recommended)"

    /// Sondaki `(Recommended)` rozete çıkar; cevap olarak yine tam etiket gider.
    static func label(_ text: String) -> (text: String, isRecommended: Bool) {
        guard text.lowercased().hasSuffix(recommendedSuffix.lowercased()) else { return (text, false) }
        let head = text.dropLast(recommendedSuffix.count).trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? (text, false) : (head, true)
    }
}
