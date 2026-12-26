import MindBridgeCore
import SwiftUI

/// What a topic carries besides its text: labels, markers, stickers,
/// note, link, image.
struct ContentPanel: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var state: DocumentState
    let topic: Topic
    @State private var newLabel = ""
    @FocusState private var focus: ContentField?
    @State private var isChoosingTopic = false
    @State private var markerGroup = MarkerCatalog.groups[0].name

    var body: some View {
        labels
            .onChange(of: state.wantedField, initial: true) { _, field in
                guard let field else { return }
                DispatchQueue.main.async {
                    focus = field
                    state.wantedField = nil
                }
            }
        markers
        note
        link
        image
    }

    // MARK: Labels

    private var labels: some View {
        InspectorSection("標籤") {
            if !topic.labels.isEmpty {
                FlowLayout {
                    ForEach(topic.labels, id: \.title) { label in
                        HStack(spacing: 4) {
                            Text(label.title).lineLimit(1)
                            Button {
                                state.updateSelected("移除標籤", for: topic.id) {
                                    $0.labels.removeAll { $0.title == label.title }
                                }
                            } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除標籤 \(label.title)")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.13), in: Capsule())
                    }
                }
            }
            TextField("新增標籤，按 Return 加入", text: $newLabel)
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .label)
                .onExitCommand {
                    newLabel = ""
                    NotificationCenter.default.post(name: .mindBridgeFocusMap, object: nil)
                }
                .onSubmit { state.addLabel(topicId: topic.id, title: newLabel); newLabel = "" }
            let others = usedLabels
            if !others.isEmpty {
                FlowLayout {
                    ForEach(others, id: \.self) { title in
                        Button(title) { state.addLabel(topicId: topic.id, title: title) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    /// Labels used elsewhere in the sheet.
    private var usedLabels: [String] {
        let own = Set(topic.labels.map(\.title))
        var titles: Set<String> = []
        state.sheet.rootTopic.walk { titles.formUnion($0.labels.map(\.title)) }
        return Array(titles.subtracting(own).sorted().prefix(8))
    }

    // MARK: Markers

    private var markers: some View {
        InspectorSection("標記") {
            Picker("標記種類", selection: $markerGroup) {
                ForEach(MarkerCatalog.groups) { Text($0.name).tag($0.name) }
            }
            .labelsHidden()
            if let group = MarkerCatalog.groups.first(where: { $0.name == markerGroup }) {
                OptionGrid(items: group.ids, columns: 7,
                           isOn: { id in topic.markers.contains { $0.markerId == id } },
                           name: MarkerCatalog.name, onPick: state.toggleMarker) { id in
                    MarkerBadge(id: id, size: 18)
                }
            }
            StickerPicker(state: state, topicId: topic.id)
        } accessory: {
            if !topic.markers.isEmpty {
                Button("全部移除") { state.updateSelected("移除標記", for: topic.id) { $0.markers = [] } }
            }
        }
    }

    // MARK: Note

    private var note: some View {
        InspectorSection("備註") {
            NoteEditor(note: topic.note, wantsFocus: state.wantedField == .note) { note in
                state.updateNote(of: topic.id, note)
            } openTopic: { id in
                if state.topic(id) == nil { NSSound.beep() } else { state.reveal(topicId: id) }
            }
        }
    }

    // MARK: Link

    private var link: some View {
        InspectorSection("連結") {
            if let target = topic.topicLink?.targetTopicId {
                InspectorRow(state.topic(target)?.title ?? "連結的主題已不存在") {
                    Button("前往") { state.openLink(of: topic.id) }
                        .disabled(state.topic(target) == nil)
                    removeLink
                }
            } else if topic.href?.hasPrefix("xap:") == true {
                InspectorRow("附件") {
                    Button("在 Finder 顯示") { state.openLink(of: topic.id) }
                    removeLink
                }
            } else {
                CommittedField("https://", text: topic.href ?? "") { text in
                    let text = text.trimmingCharacters(in: .whitespaces)
                    let hasScheme = text.contains("://") || text.hasPrefix("mailto:")
                    state.updateSelected("編輯連結", for: topic.id) {
                        $0.href = text.isEmpty ? nil : hasScheme ? text : "https://" + text
                    }
                }
                .focused($focus, equals: .link)
                HStack {
                    Button("連到其他主題…") { isChoosingTopic = true }
                    Button("附加檔案…") { state.chooseAttachment() }
                    Spacer(minLength: 0)
                    if topic.href != nil { Button("開啟") { state.openLink(of: topic.id) } }
                }
            }
            let incoming = incomingLinks
            if !incoming.isEmpty {
                Text("連到這裡的主題").foregroundStyle(.secondary)
                ForEach(incoming, id: \.id) { source in
                    Button(source.title) { state.reveal(topicId: source.id) }
                        .buttonStyle(.link).lineLimit(1)
                }
            }
        }
        .sheet(isPresented: $isChoosingTopic) {
            TopicChooser(state: state, excluding: topic.id) { id in
                state.updateSelected("連到主題", for: topic.id) { $0.topicLink = TopicLink(targetTopicId: id) }
            }
            .preferredColorScheme(scheme)
        }
    }

    private var removeLink: some View {
        Button("移除") { state.updateSelected("移除連結", for: topic.id) { $0.href = nil } }
    }

    private var incomingLinks: [Topic] {
        var result: [Topic] = []
        for sheet in state.workbook.sheets {
            sheet.rootTopic.walk { if $0.topicLink?.targetTopicId == topic.id { result.append($0) } }
        }
        return result
    }

    // MARK: Image

    private var image: some View {
        InspectorSection(topic.equation == nil ? "圖片" : "數學公式") {
            if let latex = topic.equation {
                Text(latex).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(4).textSelection(.enabled)
            }
            if let image = topic.image, let size = CoreTextMeasurer.imageSize(topic) {
                InspectorRow("寬度") {
                    CommitSlider("圖片寬度", value: size.width, in: 24...600) { width in
                        state.mutateSheet("調整圖片大小") { sheet in
                            sheet.rootTopic.update(id: topic.id) {
                                $0.image?.width = width.rounded()
                                $0.image?.height = (width * size.height / size.width).rounded()
                            }
                        }
                    }
                }
                Picker("位置", selection: Binding(
                    get: { image.align ?? "top" },
                    set: { side in
                        state.updateSelected("圖片位置", for: topic.id) { $0.image?.align = side == "top" ? nil : side }
                    })) {
                    Text("上").tag("top"); Text("下").tag("bottom")
                    Text("左").tag("left"); Text("右").tag("right")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                HStack {
                    if topic.equation == nil {
                        Button("更換…") { state.chooseImage() }
                    } else {
                        Button("編輯公式…") { state.editEquation() }
                    }
                    Button("移除") { state.removeImage(topicId: topic.id) }
                }
            } else {
                HStack {
                    Button("插入圖片…") { state.chooseImage() }
                    Button("數學公式…") { state.editEquation() }
                }
                Text("也可以把圖片拖到主題上，或直接貼上。").foregroundStyle(.secondary)
                    .font(.system(size: 11))
            }
        }
    }
}

/// Emoji as stickers: real images, so Xmind shows them too.
private struct StickerPicker: View {
    @ObservedObject var state: DocumentState
    let topicId: String
    @State private var isOpen = false

    private static let groups: [(String, String)] = [
        ("工作", "💼📈📉📊📌📎📝📅⏰🔍💡🎯🏆🚀⚙️🔧🔒🔑📦🗂️"),
        ("人物", "👤👥🧑‍💻🧑‍🏫🧑‍🎨🧑‍🔧🤝👍👎👏🙌🙋💪🧠👀❤️"),
        ("心情", "😀😄😊🤔😮😢😡😴🤯🥳😎🤓"),
        ("學習", "📚📖✏️📐🧪🔬🌍🎓🧮🎨🎵🎬"),
        ("生活", "🏠🚗✈️🚆🍎🍜☕️🎂🎁🌳🌞🌧️⛰️🏖️"),
        ("符號", "✅❌⚠️❓❗️⭐️🔥💬➕➖🔴🟠🟡🟢🔵🟣"),
    ]

    var body: some View {
        Button("加入貼圖…") { isOpen = true }
            .popover(isPresented: $isOpen, arrowEdge: .leading) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Self.groups, id: \.0) { name, stickers in
                            Text(name).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 4), count: 7),
                                      spacing: 4) {
                                ForEach(stickers.map(String.init), id: \.self) { sticker in
                                    Button { insert(sticker); isOpen = false } label: {
                                        Text(sticker).font(.system(size: 24)).frame(width: 36, height: 36)
                                    }
                                    .buttonStyle(CapsuleIconButtonStyle(width: 36, height: 36))
                                }
                            }
                        }
                    }
                    .padding(12)
                }
                .frame(width: 308, height: 340)
            }
    }

    private func insert(_ sticker: String) {
        let text = NSAttributedString(string: sticker, attributes: [.font: NSFont.systemFont(ofSize: 160)])
        let size = text.size()
        let image = NSImage(size: size, flipped: false) { text.draw(in: $0); return true }
        state.setImage(image, topicId: topicId, maxSide: 48)
    }
}

/// Search field and list of the topics of all sheets.
struct TopicChooser: View {
    @ObservedObject var state: DocumentState
    let excluding: String
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var picked: String?

    private var rows: [(id: String, title: String, sheet: String)] {
        state.workbook.sheets.flatMap { sheet in
            var rows: [(String, String, String)] = []
            sheet.rootTopic.walk { topic in
                if topic.id != excluding,
                   query.isEmpty || topic.title.localizedCaseInsensitiveContains(query) {
                    rows.append((topic.id, topic.title, sheet.title))
                }
            }
            return rows
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("連到其他主題").font(.headline)
            TextField("搜尋主題", text: $query).textFieldStyle(.roundedBorder)
            List(rows, id: \.id, selection: $picked) { row in
                HStack {
                    Text(row.title).lineLimit(1)
                    Spacer()
                    Text(row.sheet).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(height: 280)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("連結") { if let picked { onPick(picked) }; dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(picked == nil)
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}
