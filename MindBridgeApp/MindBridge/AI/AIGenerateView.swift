// AIGenerateView.swift — sheet that drafts a new map with the on-device model.
//
// Left: a topic, pasted text, or the text of a dropped / picked file.
// Right: the map growing live as an indented tree. Nothing is created until
// the user presses 建立心智圖, which hands a Workbook to `onCreate`.

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MindBridgeCore

// MARK: - Model

@MainActor
final class AIGenerateModel: ObservableObject {
    enum Phase: Equatable {
        case idle, running, finished, stopped
        case failed(String)
    }

    @Published var text = ""
    @Published var detail: AIAssistant.Detail = .standard
    @Published var phase: Phase = .idle
    @Published var preview: Topic?
    /// Part of a long document being read.
    @Published var progress: (part: Int, total: Int)?
    /// Sentences left out because they read like orders to an AI.
    @Published var skippedOrders = 0
    @Published var sourceName: String?
    @Published var isReadingFile = false
    @Published var fileError: String?

    private var task: Task<Void, Never>?
    private var readTask: Task<Void, Never>?

    var hasInput: Bool { !AIText.key(text).isEmpty }
    var isRunning: Bool { phase == .running }
    var topicCount: Int {
        var count = 0
        preview?.walk { _ in count += 1 }
        return count
    }

    func generate() {
        guard hasInput, !isRunning else { return }
        phase = .running
        preview = nil
        progress = nil
        skippedOrders = AIText.withoutOrders(text).removed
        let (text, detail, isFile) = (text, detail, sourceName != nil)
        task = Task {
            do {
                let show: (Topic) -> Void = { topic in
                    if self.isRunning, !topic.children.isEmpty { self.preview = topic }
                }
                let map: Topic
                if isFile || AIAssistant.isSourceText(text) {
                    map = try await AIAssistant.generateMap(
                        fromDocument: text, title: "", detail: detail,
                        onProgress: { self.progress = ($0, $1) },
                        onUpdate: show)
                } else {
                    map = try await AIAssistant.generateMap(prompt: text, detail: detail,
                                                            onUpdate: show)
                }
                guard !Task.isCancelled else { return }
                preview = map
                phase = .finished
            } catch {
                // After `stop()` the phase is already set, or a new run owns it.
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        phase = .stopped
        task?.cancel()
    }

    func cancelAll() {
        task?.cancel()
        readTask?.cancel()
    }

    func load(_ url: URL) {
        stop()
        readTask?.cancel()
        fileError = nil
        isReadingFile = true
        readTask = Task {
            do {
                let content = try await AISourceReader.text(of: url)
                text = content
                sourceName = url.lastPathComponent
            } catch is CancellationError {
                return // a newer file is being read
            } catch {
                fileError = error.localizedDescription
            }
            isReadingFile = false
        }
    }

    func removeSource() {
        sourceName = nil
        text = ""
    }

    func makeWorkbook() -> Workbook? {
        guard var root = preview, !root.children.isEmpty else { return nil }
        if root.title.isEmpty { root.title = "中心主題" }
        root.structure = .mindMap
        return Workbook(sheets: [Sheet(title: root.title, rootTopic: root)])
    }
}

// MARK: - View

struct AIGenerateView: View {
    let onCreate: (Workbook) -> Void
    @Binding var isPresented: Bool
    @StateObject private var model: AIGenerateModel
    @State private var isDropTarget = false

    init(onCreate: @escaping (Workbook) -> Void, isPresented: Binding<Bool>) {
        self.init(onCreate: onCreate, isPresented: isPresented, model: AIGenerateModel())
    }

    init(onCreate: @escaping (Workbook) -> Void, isPresented: Binding<Bool>,
         model: @autoclosure @escaping () -> AIGenerateModel) {
        self.onCreate = onCreate
        _isPresented = isPresented
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("用 AI 產生心智圖")
                    .font(.title2.bold())
                SwiftUI.Label("在這台 Mac 上產生，內容不會上傳", systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if case .unavailable(let reason, let canTurnOn) = AIAssistant.availability {
                AIUnavailableView(reason: reason, canTurnOn: canTurnOn)
                    .frame(maxWidth: .infinity, minHeight: 320)
                HStack {
                    Spacer()
                    Button("關閉") { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                }
            } else {
                HStack(alignment: .top, spacing: 24) {
                    inputColumn.frame(width: 312)
                    previewColumn
                }
                footer
            }
        }
        .padding(24)
        .frame(width: 760)
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget, perform: handleDrop)
        .onAppear { AIAssistant.prewarm() }
        .onDisappear { model.cancelAll() }
    }

    // MARK: Input

    private var inputColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("主題或內容")
                    .font(.headline)
                Spacer()
                if model.hasInput {
                    Text(inputHint)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            editor

            if let name = model.sourceName {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(.secondary)
                    Text(name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Button("移除") { model.removeSource() }
                        .disabled(model.isRunning)
                        .accessibilityLabel("移除檔案 \(name)")
                }
                .font(.callout)
            } else {
                HStack(spacing: 8) {
                    Button("選擇檔案…", action: pickFile)
                        .disabled(model.isReadingFile || model.isRunning)
                    if model.isReadingFile {
                        ProgressView().controlSize(.small)
                        Text("正在讀取文字…")
                    } else {
                        Text("文字、PDF 或筆記照片，也能直接拖進來")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            if let error = model.fileError {
                errorLine(error)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("詳細程度")
                    .font(.headline)
                Picker("詳細程度", selection: $model.detail) {
                    ForEach(AIAssistant.Detail.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(model.isRunning)
                Text(detailHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            AIPlainTextEditor(text: $model.text, isEditable: !model.isRunning)
            if model.text.isEmpty {
                Text("例如：規劃京都五天四夜家庭旅行\n\n也可以貼上會議記錄、文章或讀書筆記，整理成心智圖。")
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 208)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isDropTarget ? Color.accentColor : Color.primary.opacity(0.15),
                              lineWidth: isDropTarget ? 2 : 1)
        }
    }

    /// Says how the text will be treated, since the two modes differ.
    private var inputHint: String {
        if model.sourceName != nil || AIAssistant.isSourceText(model.text) {
            return "整理重點，共 \(model.text.count.formatted()) 字"
        }
        return "依主題發想"
    }

    private var detailHint: String {
        switch model.detail {
        case .brief: return "只列主要面向和少量重點"
        case .standard: return "主要面向加上完整重點"
        case .detailed: return "重點下再展開一層細節，需要較久"
        }
    }

    // MARK: Preview

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("預覽")
                    .font(.headline)
                Spacer()
                if model.preview != nil {
                    Text("\(model.topicCount) 個主題")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            previewBody
                .frame(maxWidth: .infinity)
                .frame(height: 360)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private var previewBody: some View {
        if let preview = model.preview {
            AITreePreview(root: preview, isGrowing: model.isRunning)
        } else {
            VStack(spacing: 8) {
                switch model.phase {
                case .running:
                    ProgressView().controlSize(.small)
                    Text(model.progress.map { $0.total > 1 } == true
                         ? "正在閱讀內容…" : "正在構思…")
                case .failed(let message):
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                    Text(message)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                case .stopped:
                    Text("已停止，還沒有內容。")
                case .idle, .finished:
                    Text("按「產生」後，心智圖的內容會即時出現在這裡。")
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            status
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Button("取消") { isPresented = false }
                .keyboardShortcut(.cancelAction)
            if model.isRunning {
                Button("停止產生") { model.stop() }
            } else if model.preview == nil {
                Button("產生") { model.generate() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.hasInput || model.isReadingFile)
            } else {
                Button("重新產生") { model.generate() }
                    .disabled(!model.hasInput || model.isReadingFile)
                Button("建立心智圖", action: create)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch model.phase {
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                if let progress = model.progress, progress.total > 1 {
                    Text("正在讀第 \(progress.part)／\(progress.total) 段")
                } else {
                    Text("產生中…")
                }
            }
        case .stopped where model.preview != nil:
            Text("已停止，預覽只有部分內容。")
        case .failed(let message) where model.preview != nil:
            errorLine(message)
        case .finished:
            Text((model.skippedOrders > 0
                  ? "已略過 \(model.skippedOrders) 句像是給 AI 的指令。" : "")
                 + "AI 的內容可能有誤，建立後請再確認。")
                .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    private func errorLine(_ message: String) -> some View {
        SwiftUI.Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private func create() {
        guard let workbook = model.makeWorkbook() else { return }
        isPresented = false
        onCreate(workbook)
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AISourceReader.contentTypes
        panel.allowsMultipleSelection = false
        panel.message = "選擇要整理成心智圖的檔案"
        panel.prompt = "選擇"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.load(url)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard AIAssistant.availability == .available, !model.isRunning,
              let provider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) })
        else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in model.load(url) }
        }
        return true
    }
}

// MARK: - Shared pieces

/// Why AI is off, with the way to turn it on when there is one.
struct AIUnavailableView: View {
    let reason: String
    let canTurnOn: Bool

    var body: some View {
        VStack(spacing: 12) {
            Text("目前無法使用 AI")
                .font(.headline)
            Text(reason)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if canTurnOn {
                Button("打開系統設定") {
                    if let url = URL(string:
                        "x-apple.systempreferences:com.apple.Siri-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .frame(maxWidth: 320)
        .padding(16)
    }
}

/// Indented, read-only tree that follows its end while it grows.
private struct AITreePreview: View {
    let root: Topic
    let isGrowing: Bool

    private struct Row: Identifiable {
        let id: Int
        let depth: Int
        let title: String
    }

    /// Row ids are positions: topic ids change with every streamed update.
    private var rows: [Row] {
        var rows: [Row] = []
        func add(_ topic: Topic, depth: Int) {
            rows.append(Row(id: rows.count, depth: depth, title: topic.title))
            topic.children.forEach { add($0, depth: depth + 1) }
        }
        add(root, depth: 0)
        return rows
    }

    var body: some View {
        let rows = rows
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { row in
                        Text(row.title.isEmpty ? "中心主題" : row.title)
                            .font(row.depth == 0 ? .headline : .body)
                            .fontWeight(row.depth <= 1 ? .semibold : .regular)
                            .foregroundStyle(row.depth >= 3 ? .secondary : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, CGFloat(max(row.depth - 1, 0)) * 16)
                            .padding(.top, row.depth == 1 ? 8 : 0)
                            .id(row.id)
                            .accessibilityLabel("第 \(row.depth + 1) 層，\(row.title)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(16)
            }
            .onChange(of: rows.count) { _, count in
                if isGrowing { proxy.scrollTo(count - 1, anchor: .bottom) }
            }
            .onChange(of: isGrowing) { _, growing in
                if !growing { proxy.scrollTo(0, anchor: .top) }
            }
        }
    }
}

/// Plain-text editor that lets dropped files through to the sheet. SwiftUI's
/// TextEditor would take the drop itself and insert the file's path.
private struct AIPlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool

    final class TextView: NSTextView {
        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = TextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .preferredFont(forTextStyle: .body)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("主題或內容")

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable
        // Never touch the text while an input method is composing.
        if !textView.hasMarkedText(), textView.string != text { textView.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AIPlainTextEditor
        init(_ parent: AIPlainTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}
