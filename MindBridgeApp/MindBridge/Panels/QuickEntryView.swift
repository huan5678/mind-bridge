// QuickEntryView.swift — 快速輸入浮層（⌘⇧⏎，浮在畫布中央）
//
// 像大綱一樣連續打字：每行一個主題，Tab 縮排表示層級（也接受
// 2/4 空格縮排與 - / * / • 條列符號，貼上多行文字自動拆節點）。
// ⌘⏎ 套用到選取節點之下（未選取時加到中心主題下），Esc 取消不留痕。
// 左側即時預覽將建立的樹。
//
// 文字編輯用 NSTextView 包裝（SwiftUI TextEditor 的 Tab 行為不保證
// 插入 tab 字元）；NSTextView 預設 Tab 插入 \t，符合縮排需求。

import SwiftUI
import AppKit
import MindBridgeCore

struct QuickEntryView: View {
    @ObservedObject var state: DocumentState
    @Binding var isPresented: Bool

    @State private var text = ""

    private var targetTopic: Topic {
        state.selectedTopicId.flatMap { state.topic($0) } ?? state.sheet.rootTopic
    }

    private var parsedLines: [ParsedLine] {
        Self.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("快速輸入")
                        .font(.headline)
                    Text("加入到「\(targetTopic.title.isEmpty ? "中心主題" : targetTopic.title)」之下")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("⌘⇧⏎")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 12) {
                ZStack(alignment: .topLeading) {
                    QuickEntryTextView(text: $text)
                        .frame(minHeight: 220)
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.primary.opacity(0.15)))
                    if text.isEmpty {
                        Text("搜尋\n\t全文檢索\n\t篩選器\n匯出格式")
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity)

                preview
                    .frame(width: 200)
            }

            HStack {
                Text("⏎ 同級　Tab 降層　⇧Tab 升層（刪去一個 tab）　貼上多行自動依縮排拆節點")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("加入（\(parsedLines.count) 個主題）") { confirm() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(parsedLines.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 640)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("預覽")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if parsedLines.isEmpty {
                        Text("輸入後即時顯示將建立的樹")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(Array(parsedLines.enumerated()), id: \.offset) { _, line in
                        HStack(spacing: 4) {
                            Color.clear.frame(width: CGFloat(line.level) * 14, height: 1)
                            Text(line.level == 0 ? "•" : "└")
                                .foregroundStyle(.secondary)
                            Text(line.title)
                                .lineLimit(1)
                        }
                        .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 220)
            .padding(8)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - 解析與套用

    struct ParsedLine: Equatable {
        let level: Int
        let title: String
    }

    /// 每行一主題；縮排：tab = 1 層，2 或 4 空格 = 1 層（混用時取較大者）。
    /// 層級最多比上一行深一層（跳級自動夾住）。
    static func parse(_ text: String) -> [ParsedLine] {
        var result: [ParsedLine] = []
        var previousLevel = 0
        for rawLine in text.components(separatedBy: "\n") {
            var level = 0
            var rest = Substring(rawLine)
            while rest.hasPrefix("\t") {
                level += 1
                rest = rest.dropFirst()
            }
            var spaces = 0
            while rest.hasPrefix(" ") {
                spaces += 1
                rest = rest.dropFirst()
            }
            if spaces >= 2 {
                level = max(level, spaces / 2)
            }
            var title = rest.trimmingCharacters(in: .whitespaces)
            for bullet in ["- ", "* ", "• ", "+ "] where title.hasPrefix(bullet) {
                title = String(title.dropFirst(bullet.count))
                    .trimmingCharacters(in: .whitespaces)
                break
            }
            guard !title.isEmpty else { continue }
            let clamped = result.isEmpty ? 0 : min(level, previousLevel + 1)
            result.append(ParsedLine(level: clamped, title: title))
            previousLevel = clamped
        }
        return result
    }

    /// 依層級組裝 Topic 樹（回傳最上層主題清單）。
    static func buildTopics(from lines: [ParsedLine]) -> [Topic] {
        var index = 0
        func build(level: Int) -> [Topic] {
            var topics: [Topic] = []
            while index < lines.count {
                let line = lines[index]
                if line.level < level { break }
                if line.level > level {
                    // 理論上 parse 已夾住層級；保險起見把更深的行掛到上一個主題
                    let children = build(level: line.level)
                    if !topics.isEmpty {
                        topics[topics.count - 1].children.append(contentsOf: children)
                    } else {
                        topics.append(contentsOf: children)
                    }
                    continue
                }
                index += 1
                var topic = Topic(title: line.title)
                topic.children = build(level: level + 1)
                topics.append(topic)
            }
            return topics
        }
        return build(level: 0)
    }

    private func confirm() {
        let topics = Self.buildTopics(from: parsedLines)
        guard !topics.isEmpty else { return }
        let targetId = targetTopic.id
        let sheetIndex = state.activeSheetIndex
        let firstId = topics[0].id
        state.mutate("快速輸入（\(parsedLines.count) 個主題）") { workbook in
            guard workbook.sheets.indices.contains(sheetIndex) else { return }
            _ = workbook.sheets[sheetIndex].rootTopic.updateTopic(id: targetId) { node in
                node.children.append(contentsOf: topics)
                node.collapsed = false
            }
        }
        state.select(topicId: firstId)
        text = ""
        isPresented = false
    }
}

// MARK: - NSTextView 包裝（保證 Tab 插入 tab 字元）

private struct QuickEntryTextView: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String

        init(text: Binding<String>) {
            _text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text = textView.string
        }
    }
}

private extension Topic {
    @discardableResult
    mutating func updateTopic(id: String, _ change: (inout Topic) -> Void) -> Bool {
        if self.id == id {
            change(&self)
            return true
        }
        for index in children.indices where children[index].updateTopic(id: id, change) {
            return true
        }
        for index in detachedChildren.indices
        where detachedChildren[index].updateTopic(id: id, change) {
            return true
        }
        return false
    }
}
