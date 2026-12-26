// AIPanelView.swift — on-device AI for the selected topic, sized for the
// 300 pt inspector column, plus a small chat about the current sheet.
//
// Actions only produce suggestions. The map changes when the user applies
// the checked ones, in a single undo step per apply.

import SwiftUI
import MindBridgeCore

// MARK: - Model

@MainActor
final class AIPanelModel: ObservableObject {
    enum Action: Equatable {
        case expand, breakDown, summarize
        case rewrite(AIAssistant.RewriteStyle)
        case translate(AIAssistant.Language)

        var title: String {
            switch self {
            case .expand: return "延伸想法"
            case .breakDown: return "拆解成任務"
            case .summarize: return "產生摘要"
            case .rewrite: return "改寫標題"
            case .translate: return "翻譯"
            }
        }

        /// Alternatives for one title: exactly one can be used.
        var isSingleChoice: Bool {
            if case .rewrite = self { return true }
            return false
        }
    }

    struct Suggestion: Identifiable, Equatable {
        /// The new topic's id, or the id of the topic being translated.
        let id: String
        var title: String
        var original: String?
        var topic: Topic?
        var warning: String?
        var isOn = true
    }

    struct Result: Equatable {
        let action: Action
        let sheetId: String
        let topicId: String
        let topicTitle: String
        var suggestions: [Suggestion] = []
        var summary = ""
        var remark: String?
    }

    struct Running: Equatable {
        let action: Action
        let topicTitle: String
        var progress: String?
    }

    @Published var running: Running?
    @Published var result: Result?
    @Published var errorMessage: String?
    /// Confirmation of the last apply.
    @Published var notice: String?
    /// The document right after the change the notice is about.
    private(set) var noticeRevision = 0

    @Published var question = ""
    @Published var turns: [AIAssistant.ChatTurn] = []
    /// The question being answered, with the answer so far.
    @Published var pending: AIAssistant.ChatTurn?
    @Published var chatError: String?

    private var actionTask: Task<Void, Never>?
    private var chatTask: Task<Void, Never>?

    /// One model per document, so a chat or a running request survives the
    /// panel being hidden by another inspector tab.
    private static let models =
        NSMapTable<DocumentState, AIPanelModel>.weakToStrongObjects()

    static func model(for state: DocumentState) -> AIPanelModel {
        if let model = models.object(forKey: state) { return model }
        let model = AIPanelModel()
        models.setObject(model, forKey: state)
        return model
    }

    // MARK: Topic actions

    func start(_ action: Action, on topic: Topic, in sheet: Sheet) {
        actionTask?.cancel()
        result = nil
        errorMessage = nil
        notice = nil
        running = Running(action: action, topicTitle: topic.title)
        var draft = Result(action: action, sheetId: sheet.id,
                           topicId: topic.id, topicTitle: topic.title)
        let path = AIAssistant.path(to: topic.id, in: sheet.rootTopic)
        let siblings = (sheet.rootTopic.parent(of: topic.id)?.children ?? [])
            .filter { $0.id != topic.id }.map(\.title)

        actionTask = Task {
            do {
                switch action {
                case .expand:
                    draft.suggestions = try await AIAssistant.expand(
                        topic: topic, path: path, siblings: siblings).map(Self.suggestion)
                case .breakDown:
                    draft.suggestions = try await AIAssistant.breakDownTask(
                        topic: topic, path: path).map(Self.suggestion)
                case .summarize:
                    let summary = try await AIAssistant.summarize(topic: topic)
                    draft.summary = summary.text
                    if summary.isPartial { draft.remark = "這個分支很大，只摘要了較上層的內容。" }
                case .rewrite(let style):
                    draft.suggestions = try await AIAssistant.rewrite(
                        title: topic.title, style: style).enumerated().map {
                            Suggestion(id: "option-\($0.offset)", title: $0.element,
                                       isOn: $0.offset == 0)
                        }
                case .translate(let language):
                    let translated = try await AIAssistant.translate(
                        topic: topic, to: language) { done, total in
                            if total > 15 { self.running?.progress = "\(done)／\(total)" }
                        }
                    draft.suggestions = Self.translations(from: topic, to: translated)
                    var total = 0
                    topic.walk { _ in total += 1 }
                    let unchanged = total - draft.suggestions.count
                    if draft.suggestions.isEmpty { throw AIError.emptyResult }
                    if unchanged > 0 { draft.remark = "另有 \(unchanged) 個標題不需要變更。" }
                }
                guard !Task.isCancelled else { return }
                result = draft
            } catch {
                // Stopped by the user, or replaced by a newer action.
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            running = nil
        }
    }

    func stopAction() {
        actionTask?.cancel()
        running = nil
    }

    private static func suggestion(for topic: Topic) -> Suggestion {
        Suggestion(id: topic.id, title: topic.title, topic: topic)
    }

    private static func translations(from original: Topic, to translated: Topic) -> [Suggestion] {
        var titles: [String: String] = [:]
        translated.walk { titles[$0.id] = $0.title }
        var suggestions: [Suggestion] = []
        original.walk { topic in
            guard let title = titles[topic.id], title != topic.title else { return }
            let isSuspect = AIText.changesNumbers(from: topic.title, to: title)
            suggestions.append(Suggestion(id: topic.id, title: title, original: topic.title,
                                          warning: isSuspect ? "數字和原文不同，請確認" : nil,
                                          isOn: !isSuspect))
        }
        return suggestions
    }

    // MARK: Applying

    var chosen: [Suggestion] { result?.suggestions.filter(\.isOn) ?? [] }

    func toggle(_ id: String) {
        guard var result, let index = result.suggestions.firstIndex(where: { $0.id == id })
        else { return }
        if result.action.isSingleChoice {
            for other in result.suggestions.indices { result.suggestions[other].isOn = other == index }
        } else {
            result.suggestions[index].isOn.toggle()
        }
        self.result = result
    }

    func setAll(_ isOn: Bool) {
        guard var result else { return }
        for index in result.suggestions.indices { result.suggestions[index].isOn = isOn }
        self.result = result
    }

    func discard() {
        result = nil
        errorMessage = nil
    }

    func apply(to state: DocumentState) {
        guard let result else { return }
        let chosen = chosen
        // The map may have changed since the request was made.
        guard let sheet = state.workbook.sheets.first(where: { $0.id == result.sheetId }),
              sheet.rootTopic.find(id: result.topicId) != nil else {
            self.result = nil
            errorMessage = "原本的主題已經不在圖裡，沒有套用任何變更。"
            return
        }
        state.mutate("AI \(result.action.title)") { workbook in
            guard let index = workbook.sheets.firstIndex(where: { $0.id == result.sheetId })
            else { return }
            func update(_ id: String, _ change: (inout Topic) -> Void) {
                workbook.sheets[index].rootTopic.update(id: id, change)
            }
            switch result.action {
            case .expand, .breakDown:
                update(result.topicId) { topic in
                    topic.collapsed = false
                    topic.children += chosen.compactMap(\.topic)
                }
            case .summarize:
                update(result.topicId) { topic in
                    var note = topic.note ?? Note(plainText: "")
                    note.plainText += (note.plainText.isEmpty ? "" : "\n\n") + result.summary
                    topic.note = note
                }
            case .rewrite:
                if let title = chosen.first?.title {
                    update(result.topicId) { $0.setTitle(title) }
                }
            case .translate:
                for suggestion in chosen { update(suggestion.id) { $0.setTitle(suggestion.title) } }
            }
        }
        switch result.action {
        case .expand, .breakDown: notice = "已加入 \(chosen.count) 個主題"
        case .summarize: notice = "已加到「\(result.topicTitle)」的備註"
        case .rewrite: notice = "已更新標題"
        case .translate: notice = "已更新 \(chosen.count) 個標題"
        }
        noticeRevision = state.revision
        self.result = nil
    }

    // MARK: Chat

    func ask(about sheet: Sheet) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, pending == nil else { return }
        question = ""
        chatError = nil
        pending = AIAssistant.ChatTurn(question: text, answer: "")
        let history = turns
        chatTask = Task {
            do {
                let turn = try await AIAssistant.ask(
                    question: text, sheet: sheet, history: history) { answer in
                        self.pending?.answer = answer
                    }
                guard !Task.isCancelled else { return }
                turns.append(turn)
            } catch {
                guard !Task.isCancelled else { return }
                chatError = error.localizedDescription
                question = text // ready to send again
            }
            pending = nil
        }
    }

    func stopAnswer() {
        chatTask?.cancel()
        // Keep what was already written; put an unanswered question back.
        if let pending {
            if pending.answer.isEmpty { question = pending.question } else { turns.append(pending) }
        }
        pending = nil
    }

    func clearChat() {
        turns = []
        chatError = nil
    }
}

// MARK: - View

struct AIPanelView: View {
    @ObservedObject var state: DocumentState
    @ObservedObject private var model: AIPanelModel

    init(state: DocumentState) {
        self.state = state
        model = AIPanelModel.model(for: state)
    }

    private var topic: Topic {
        state.selectedTopicId.flatMap { state.sheet.rootTopic.find(id: $0) }
            ?? state.sheet.rootTopic
    }

    var body: some View {
        if case .unavailable(let reason, let canTurnOn) = AIAssistant.availability {
            AIUnavailableView(reason: reason, canTurnOn: canTurnOn)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            actionSection
                            outcomeSection
                            Divider()
                            chatSection
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: model.pending) { _, pending in
                        if pending != nil { proxy.scrollTo("end", anchor: .bottom) }
                    }
                    .onChange(of: model.turns.count) { proxy.scrollTo("end", anchor: .bottom) }
                }
                Divider()
                questionField
            }
            .onAppear { AIAssistant.prewarm() }
        }
    }

    // MARK: Actions

    private var actionSection: some View {
        let topic = topic
        let canSummarize = !topic.children.isEmpty || !(topic.note?.plainText.isEmpty ?? true)
        return VStack(alignment: .leading, spacing: 8) {
            Text("對「\(topic.title.isEmpty ? "未命名主題" : topic.title)」")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)

            VStack(spacing: 0) {
                actionButton(.expand, icon: "plus.square.on.square", hint: "想出新的子主題")
                Divider().padding(.leading, 36)
                actionButton(.breakDown, icon: "checklist", hint: "列出可以動手做的步驟")
                Divider().padding(.leading, 36)
                actionButton(.summarize, icon: "text.alignleft",
                             hint: canSummarize ? "寫成一段摘要，放進備註" : "需要先有子主題或備註")
                    .disabled(!canSummarize)
                Divider().padding(.leading, 36)
                actionMenu("改寫標題", icon: "pencil") {
                    ForEach(AIAssistant.RewriteStyle.allCases) { style in
                        Button(style.rawValue) { start(.rewrite(style)) }
                    }
                }
                Divider().padding(.leading, 36)
                actionMenu("翻譯", icon: "character.bubble") {
                    ForEach(AIAssistant.translationLanguages) { language in
                        Button(language.rawValue) { start(.translate(language)) }
                    }
                }
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .disabled(model.running != nil)
        }
    }

    private func actionButton(_ action: AIPanelModel.Action, icon: String,
                              hint: String) -> some View {
        Button { start(action) } label: {
            AIActionRow(title: action.title, icon: icon, hint: hint)
        }
        .buttonStyle(AIRowButtonStyle())
        .accessibilityHint(hint)
    }

    private func actionMenu(_ title: String, icon: String,
                            @ViewBuilder items: () -> some View) -> some View {
        Menu(content: items) {
            AIActionRow(title: title, icon: icon, hint: nil, isMenu: true)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(AIRowButtonStyle())
        .accessibilityLabel(title)
    }

    private func start(_ action: AIPanelModel.Action) {
        model.start(action, on: topic, in: state.sheet)
    }

    // MARK: Outcome: running / error / suggestions / confirmation

    @ViewBuilder
    private var outcomeSection: some View {
        if let running = model.running {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("\(running.action.title)中… \(running.progress ?? "")")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("停止") { model.stopAction() }
            }
            .font(.callout)
        } else if let result = model.result {
            resultSection(result)
        } else if let message = model.errorMessage {
            errorLine(message)
        } else if let notice = model.notice, model.noticeRevision == state.revision {
            SwiftUI.Label("\(notice)，可按 ⌘Z 復原", systemImage: "checkmark")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func resultSection(_ result: AIPanelModel.Result) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.action.title)
                        .font(.subheadline.weight(.semibold))
                    // The selection may have moved on since.
                    if result.topicId != topic.id {
                        Text("對象：\(result.topicTitle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if !result.suggestions.isEmpty, !result.action.isSingleChoice {
                    let allOn = model.chosen.count == result.suggestions.count
                    Button(allOn ? "全不選" : "全選") { model.setAll(!allOn) }
                        .buttonStyle(.link)
                        .font(.callout)
                }
            }

            if result.action == .summarize {
                Text(result.summary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(result.suggestions) { suggestion in
                        suggestionRow(suggestion, isSingleChoice: result.action.isSingleChoice)
                    }
                }
            }

            if let remark = result.remark {
                Text(remark)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button(applyTitle(result)) { model.apply(to: state) }
                    .buttonStyle(.borderedProminent)
                    .disabled(result.action != .summarize && model.chosen.isEmpty)
                Button("重新產生") { retry(result) }
                Spacer(minLength: 0)
                Button("捨棄") { model.discard() }
            }
        }
    }

    private func suggestionRow(_ suggestion: AIPanelModel.Suggestion,
                               isSingleChoice: Bool) -> some View {
        let icon = isSingleChoice
            ? (suggestion.isOn ? "largecircle.fill.circle" : "circle")
            : (suggestion.isOn ? "checkmark.square.fill" : "square")
        return Button { model.toggle(suggestion.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(suggestion.isOn ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    if let original = suggestion.original {
                        Text(original)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(suggestion.title)
                    if let warning = suggestion.warning {
                        SwiftUI.Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .buttonStyle(AIRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(suggestion.isOn ? .isSelected : [])
    }

    private func applyTitle(_ result: AIPanelModel.Result) -> String {
        switch result.action {
        case .expand, .breakDown: return "加入 \(model.chosen.count) 個"
        case .summarize: return "加到備註"
        case .rewrite: return "套用"
        case .translate: return "套用 \(model.chosen.count) 個"
        }
    }

    private func retry(_ result: AIPanelModel.Result) {
        guard let sheet = state.workbook.sheets.first(where: { $0.id == result.sheetId }),
              let topic = sheet.rootTopic.find(id: result.topicId) else {
            model.discard()
            return
        }
        model.start(result.action, on: topic, in: sheet)
    }

    // MARK: Chat

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("詢問這張圖")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !model.turns.isEmpty, model.pending == nil {
                    Button("清除對話") { model.clearChat() }
                        .buttonStyle(.link)
                        .font(.callout)
                }
            }
            if model.turns.isEmpty, model.pending == nil {
                Text("可以查內容、問任務進度，或請它說明某個分支在談什麼。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.turns) { turnView($0, isPending: false) }
            if let pending = model.pending { turnView(pending, isPending: true) }
            if let error = model.chatError { errorLine(error) }
        }
    }

    private func turnView(_ turn: AIAssistant.ChatTurn, isPending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(turn.question)
                .foregroundStyle(.secondary)
                .accessibilityLabel("你問：\(turn.question)")
            if turn.answer.isEmpty, isPending {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("正在回答")
            } else {
                Text(turn.answer)
                    .textSelection(.enabled)
            }
            if turn.usedPartOfMap {
                Text("這張圖較大，只參考了最相關的部分。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var questionField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("輸入問題…", text: $model.question, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onSubmit { model.ask(about: state.sheet) }
                    .accessibilityLabel("詢問這張圖")
                if model.pending == nil {
                    Button("送出") { model.ask(about: state.sheet) }
                        .disabled(AIText.key(model.question).isEmpty)
                } else {
                    Button("停止") { model.stopAnswer() }
                }
            }
            SwiftUI.Label("在這台 Mac 上執行，內容可能有誤", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
    }

    private func errorLine(_ message: String) -> some View {
        SwiftUI.Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.red)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Rows

private struct AIActionRow: View {
    let title: String
    let icon: String
    let hint: String?
    var isMenu = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let hint {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if isMenu {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }
}

/// Whole row is the target, with a hover and pressed state.
private struct AIRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.45)
                .background(Color.primary.opacity(
                    !isEnabled ? 0 : configuration.isPressed ? 0.12 : isHovering ? 0.06 : 0),
                            in: RoundedRectangle(cornerRadius: 6))
                .onHover { isHovering = $0 }
        }
    }
}
