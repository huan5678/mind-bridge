// InspectorView.swift — MindBridge 右側檢視器（⌘\ 收合由父層控制）
//
// 四分頁：樣式 / 結構 / 備註 / 標籤。未選取節點時改顯示整張圖設定
// （Sheet 名稱、根結構、整圖配色主題、畫布背景、統計、篩選狀態）。
//
// TODO-VERIFY（核心擴充中，以下為假設 API，整合時請核對）：
// - MapTheme 為 enum，applyTheme(_:) 接受 case：
//   .rainbow / .deepSea / .paper / .mono / .morandi / .forest
// - Topic.taskInfo: TaskInfo?，TaskInfo 欄位：
//   priority: Int? / progress: Double?（0...1）/ startDate: Date? / dueDate: Date?
// - Support：Color(hex: String) -> Color?（failable）、Color.hexString: String
// - 標記 id 沿用 XMind：priority-1...5、task-start / task-quarter /
//   task-half / task-3quar / task-done、flag-<color>、star-yellow
// - shape-class 值：org.xmind.topicShape.<roundedRect|rect|ellipse|diamond|underline|none>

import SwiftUI
import AppKit
import MindBridgeCore

struct InspectorView: View {
    @ObservedObject var state: DocumentState

    private enum Tab: String, CaseIterable {
        case style = "樣式"
        case structure = "結構"
        case note = "備註"
        case tags = "標籤"
    }

    @State private var tab: Tab = .style

    // 備註 / 超連結草稿：切換選取時先提交舊草稿再載入新草稿，
    // 避免每個按鍵都走 mutate（會灌爆 undo 堆疊）。
    @State private var noteDraft = ""
    @State private var noteDraftTopicId: String?
    @State private var hrefDraft = ""

    @State private var newLabelDraft = ""
    @State private var linkSearchQuery = ""
    @State private var editingRelationshipId: String?

    @AppStorage("mindbridge.pref.canvasBackground") private var canvasBackground = "dots"

    private var selectedTopic: Topic? {
        state.selectedTopicId.flatMap { state.topic($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let topic = selectedTopic {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch tab {
                        case .style: styleTab(topic)
                        case .structure: structureTab(topic)
                        case .note: noteTab(topic)
                        case .tags: tagsTab(topic)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ScrollView {
                    wholeMapSettings
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: 288)
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: state.selectedTopicId) { oldId, newId in
            commitNoteDraft(for: oldId)
            loadDrafts(for: newId)
            linkSearchQuery = ""
            newLabelDraft = ""
        }
        .onAppear { loadDrafts(for: state.selectedTopicId) }
        .onDisappear { commitNoteDraft(for: noteDraftTopicId) }
        .sheet(isPresented: Binding(
            get: { editingRelationshipId != nil },
            set: { if !$0 { editingRelationshipId = nil } }
        )) {
            if let relationshipId = editingRelationshipId {
                RelationshipEditor(state: state, relationshipId: relationshipId,
                                   isPresented: Binding(
                                       get: { editingRelationshipId != nil },
                                       set: { if !$0 { editingRelationshipId = nil } }))
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: selectedTopic == nil ? "map" : "slider.horizontal.3")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(selectedTopic?.title.isEmpty == false ? selectedTopic!.title : "整張圖設定")
                    .font(.headline)
                    .lineLimit(1)
                if let topic = selectedTopic {
                    Text(topic.isFreeTopic ? "自由主題" : "主題")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(state.sheet.title.isEmpty ? "未命名 Sheet" : state.sheet.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button {
                state.inspectorVisible = false
            } label: {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(.borderless)
            .help("收合檢視器（⌘\\）")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - 整張圖設定（未選節點）

    private var wholeMapSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Sheet") {
                HStack {
                    TextField("Sheet 名稱", text: Binding(
                        get: { state.sheet.title },
                        set: { state.renameSheet(index: state.activeSheetIndex, title: $0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
                Text("\(topicCount) 個主題 · \(state.workbook.sheets.count) 張 Sheet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            section("整張圖結構") {
                structureGrid(current: state.sheet.rootTopic.structure ?? .mindMap) { type in
                    state.setStructure(topicId: state.sheet.rootTopic.id, type)
                }
            }

            section("整圖配色主題") {
                themeGrid
            }

            section("畫布背景") {
                Picker("", selection: $canvasBackground) {
                    Text("點陣").tag("dots")
                    Text("格線").tag("grid")
                    Text("空白").tag("none")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if state.filterLabel != nil || state.filterMarker != nil {
                section("篩選中") {
                    HStack {
                        Text(filterDescription)
                            .font(.callout)
                        Spacer()
                        Button("清除篩選") {
                            state.filterLabel = nil
                            state.filterMarker = nil
                        }
                    }
                }
            }

            Text("選取節點後，這裡會切換為節點的樣式 / 結構 / 備註 / 標籤設定。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var filterDescription: String {
        var parts: [String] = []
        if let label = state.filterLabel { parts.append("標籤「\(label)」") }
        if let marker = state.filterMarker { parts.append("標記 \(marker)") }
        return parts.joined(separator: " ＋ ")
    }

    private var topicCount: Int {
        var count = 0
        state.sheet.rootTopic.walk { _ in count += 1 }
        return count
    }

    // MARK: - 樣式分頁

    private static let fillSwatches = [
        "#FFFFFF", "#F5F5F4", "#FDE68A", "#FCA5A5", "#F9A8D4", "#C4B5FD",
        "#93C5FD", "#6EE7B7", "#A7F3D0", "#FDBA74", "#1F2937", "#7C3AED",
    ]
    private static let textSwatches = [
        "#111827", "#374151", "#6B7280", "#FFFFFF", "#DC2626", "#2563EB",
        "#059669", "#D97706", "#7C3AED", "#DB2777",
    ]
    private static let fontFamilies = [
        "", "PingFang TC", "PingFang SC", "Songti TC", "Kaiti TC",
        "Helvetica Neue", "Arial", "Georgia", "Menlo",
    ]
    private static let shapes: [(name: String, shapeClass: String)] = [
        ("圓角矩形", "org.xmind.topicShape.roundedRect"),
        ("矩形", "org.xmind.topicShape.rect"),
        ("橢圓", "org.xmind.topicShape.ellipse"),
        ("菱形", "org.xmind.topicShape.diamond"),
        ("底線", "org.xmind.topicShape.underline"),
        ("無外框", "org.xmind.topicShape.none"),
    ]

    @ViewBuilder
    private func styleTab(_ topic: Topic) -> some View {
        if topic.isFreeTopic {
            HStack {
                Label("自由主題", systemImage: "pin")
                    .font(.callout)
                Spacer()
                Button("吸附到中心主題") {
                    state.move(topicId: topic.id, toParent: state.sheet.rootTopic.id)
                }
            }
            .padding(8)
            .background(Color.purple.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        }

        section("填滿顏色") {
            swatchGrid(colors: Self.fillSwatches, current: topic.style?.fillColor) { hex in
                setStyleProperty("svg:fill", hex)
            }
            HStack {
                ColorPicker("自訂顏色", selection: colorBinding(
                    currentHex: topic.style?.fillColor, fallback: .white, key: "svg:fill"),
                            supportsOpacity: false)
                Spacer()
                Button("清除") { setStyleProperty("svg:fill", nil) }
                    .disabled(topic.style?.fillColor == nil)
            }
        }

        section("文字顏色") {
            swatchGrid(colors: Self.textSwatches, current: topic.style?.textColor) { hex in
                setStyleProperty("fo:color", hex)
            }
            HStack {
                ColorPicker("自訂顏色", selection: colorBinding(
                    currentHex: topic.style?.textColor, fallback: .primary, key: "fo:color"),
                            supportsOpacity: false)
                Spacer()
                Button("清除") { setStyleProperty("fo:color", nil) }
                    .disabled(topic.style?.textColor == nil)
            }
        }

        section("形狀") {
            Picker("", selection: Binding(
                get: { topic.style?.shapeClass ?? Self.shapes[0].shapeClass },
                set: { setStyleProperty("shape-class", $0) }
            )) {
                ForEach(Self.shapes, id: \.shapeClass) { shape in
                    Text(shape.name).tag(shape.shapeClass)
                }
            }
            .labelsHidden()
        }

        section("字體") {
            Picker("字型", selection: Binding(
                get: { topic.style?.fontFamily ?? "" },
                set: { setStyleProperty("fo:font-family", $0.isEmpty ? nil : $0) }
            )) {
                ForEach(Self.fontFamilies, id: \.self) { family in
                    Text(family.isEmpty ? "系統預設" : family).tag(family)
                }
            }
            HStack {
                Text("大小")
                Slider(value: Binding(
                    get: { topic.style?.fontSize ?? 14 },
                    set: { setStyleProperty("fo:font-size", "\(Int($0.rounded()))pt") }
                ), in: 10...36, step: 1)
                Text("\(Int((topic.style?.fontSize ?? 14).rounded()))")
                    .monospacedDigit()
                    .frame(width: 28, alignment: .trailing)
            }
            Toggle("粗體", isOn: Binding(
                get: { topic.style?.isBold ?? false },
                set: { setStyleProperty("fo:font-weight", $0 ? "bold" : "normal") }
            ))
        }

        section("套用範圍") {
            HStack {
                Button("樣式套用到子主題") { applyStyleToDescendants(topic) }
                Spacer()
                Button("清除樣式", role: .destructive) {
                    mutateTopic("清除樣式") { $0.style = nil }
                }
            }
            Text("手動改過顏色的節點在套用整圖主題時預設保留。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func swatchGrid(colors: [String], current: String?,
                            onPick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 6),
                  alignment: .leading, spacing: 6) {
            ForEach(colors, id: \.self) { hex in
                Button {
                    onPick(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex) ?? .gray)
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
                        .overlay {
                            if current?.caseInsensitiveCompare(hex) == .orderedSame {
                                Image(systemName: "checkmark")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.primary)
                                    .shadow(color: .white, radius: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(hex)
            }
        }
    }

    private func colorBinding(currentHex: String?, fallback: Color, key: String) -> Binding<Color> {
        Binding(
            get: { currentHex.flatMap { Color(hex: $0) } ?? fallback },
            set: { setStyleProperty(key, $0.hexString) }
        )
    }

    private func setStyleProperty(_ key: String, _ value: String?) {
        mutateTopic("變更樣式") { topic in
            var style = topic.style ?? TopicStyle()
            style.properties[key] = value.map(JSONValue.string)
            topic.style = style
        }
    }

    private func applyStyleToDescendants(_ topic: Topic) {
        let style = topic.style
        mutateTopic("樣式套用到子主題") { root in
            func apply(_ node: inout Topic) {
                for index in node.children.indices {
                    node.children[index].style = style
                    apply(&node.children[index])
                }
                for index in node.detachedChildren.indices {
                    node.detachedChildren[index].style = style
                    apply(&node.detachedChildren[index])
                }
            }
            apply(&root)
        }
    }

    // MARK: - 結構分頁

    @ViewBuilder
    private func structureTab(_ topic: Topic) -> some View {
        section(topic.id == state.sheet.rootTopic.id ? "整張圖結構" : "此分支結構") {
            structureGrid(current: topic.structure ?? inheritedStructure(of: topic)) { type in
                state.setStructure(topicId: topic.id, type)
            }
            Text("結構是分支屬性：同一畫布可混用多種結構，切換只改版面不改樹資料。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        section("整圖配色主題") {
            themeGrid
            Text("點按即整圖套用（分支配色、中心主題、連線、背景），⌘Z 可還原。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 未自帶 structureClass 的分支繼承根主題結構（僅供顯示目前值）。
    private func inheritedStructure(of topic: Topic) -> StructureType {
        state.sheet.rootTopic.structure ?? .mindMap
    }

    private func structureGrid(current: StructureType,
                               onPick: @escaping (StructureType) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                  spacing: 8) {
            ForEach(StructureType.allCases, id: \.self) { type in
                Button {
                    onPick(type)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: Self.structureIcon(type))
                            .font(.title3)
                        Text(Self.structureName(type))
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(current == type
                                ? Color.accentColor.opacity(0.16)
                                : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        if current == type {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private static func structureName(_ type: StructureType) -> String {
        switch type {
        case .mindMap: return "心智圖"
        case .logic: return "邏輯圖"
        case .brace: return "括弧圖"
        case .orgChart: return "組織圖"
        case .tree: return "樹狀圖"
        case .timeline: return "時間軸"
        case .fishbone: return "魚骨圖"
        case .treeTable: return "樹格圖"
        case .matrix: return "矩陣圖"
        }
    }

    private static func structureIcon(_ type: StructureType) -> String {
        switch type {
        case .mindMap: return "brain"
        case .logic: return "list.bullet.indent"
        case .brace: return "curlybraces"
        case .orgChart: return "person.3.sequence"
        case .tree: return "arrow.triangle.branch"
        case .timeline: return "timeline.selection"
        case .fishbone: return "fish"
        case .treeTable: return "tablecells"
        case .matrix: return "square.grid.3x3"
        }
    }

    // MARK: 整圖配色主題（6 種）

    private struct ThemeDescriptor: Identifiable {
        let id: String
        let name: String
        let backgroundHex: String
        let branchHexes: [String]
        let apply: (DocumentState) -> Void
    }

    // 核心 Themes.all（6 種）；預覽色票直接取核心定義。
    private static let themes: [ThemeDescriptor] = Themes.all.map { theme in
        ThemeDescriptor(id: theme.id, name: theme.name,
                        backgroundHex: theme.backgroundColor,
                        branchHexes: theme.branchColors,
                        apply: { $0.applyTheme(theme) })
    }

    private var themeGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(Self.themes) { theme in
                Button {
                    theme.apply(state)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            ForEach(theme.branchHexes, id: \.self) { hex in
                                Circle()
                                    .fill(Color(hex: hex) ?? .gray)
                                    .frame(width: 14, height: 14)
                            }
                            Spacer()
                        }
                        Text(theme.name)
                            .font(.callout)
                            .foregroundStyle(.primary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: theme.backgroundHex) ?? .white,
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.primary.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("套用「\(theme.name)」主題")
            }
        }
    }

    // MARK: - 備註分頁

    @ViewBuilder
    private func noteTab(_ topic: Topic) -> some View {
        section("備註") {
            TextEditor(text: $noteDraft)
                .font(.body)
                .frame(minHeight: 160)
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.primary.opacity(0.15)))
            HStack {
                Text("\(noteDraft.count) 字")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("清除") { noteDraft = "" }
                    .disabled(noteDraft.isEmpty)
                Button("儲存備註") { commitNoteDraft(for: topic.id) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(noteDraft == (topic.note?.plainText ?? ""))
            }
            Text("切換選取節點時會自動儲存。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        section("超連結") {
            TextField("https://…", text: $hrefDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { commitHrefDraft(for: topic.id) }
            HStack {
                Button("套用連結") { commitHrefDraft(for: topic.id) }
                if let href = topic.href, !href.hasPrefix("xmind:#"),
                   let url = URL(string: href) {
                    Button("開啟") { NSWorkspace.shared.open(url) }
                }
                Spacer()
                if topic.href != nil && topic.topicLink == nil {
                    Button("移除", role: .destructive) {
                        hrefDraft = ""
                        mutateTopic("移除超連結") { $0.href = nil }
                    }
                }
            }
            Text("主題連結（跳到另一主題）在「標籤」分頁設定。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        section("附件") {
            Text("圖片 / 附件插入規劃於第二期。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func loadDrafts(for topicId: String?) {
        noteDraftTopicId = topicId
        guard let topicId, let topic = state.topic(topicId) else {
            noteDraft = ""
            hrefDraft = ""
            return
        }
        noteDraft = topic.note?.plainText ?? ""
        hrefDraft = (topic.topicLink == nil) ? (topic.href ?? "") : ""
    }

    private func commitNoteDraft(for topicId: String?) {
        guard let topicId, noteDraftTopicId == topicId,
              let topic = state.topic(topicId) else { return }
        let trimmed = noteDraft
        guard trimmed != (topic.note?.plainText ?? "") else { return }
        let sheetIndex = state.activeSheetIndex
        state.mutate("編輯備註") { workbook in
            guard workbook.sheets.indices.contains(sheetIndex) else { return }
            _ = workbook.sheets[sheetIndex].rootTopic.updateTopic(id: topicId) { node in
                if trimmed.isEmpty {
                    node.note = nil
                } else if var note = node.note {
                    note.plainText = trimmed
                    node.note = note
                } else {
                    node.note = Note(plainText: trimmed)
                }
            }
        }
    }

    private func commitHrefDraft(for topicId: String) {
        let value = hrefDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateTopic("編輯超連結") { topic in
            topic.href = value.isEmpty ? nil : value
        }
    }

    // MARK: - 標籤分頁

    @ViewBuilder
    private func tagsTab(_ topic: Topic) -> some View {
        labelsSection(topic)
        markersSection(topic)
        filterSection
        taskSection(topic)
        topicLinkSection(topic)
        relationshipsSection(topic)
    }

    // MARK: 標籤增刪

    @ViewBuilder
    private func labelsSection(_ topic: Topic) -> some View {
        section("標籤") {
            if topic.labels.isEmpty {
                Text("尚無標籤")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                FlowChips(items: topic.labels.map(\.title)) { title in
                    HStack(spacing: 4) {
                        Text(title)
                        Button {
                            mutateTopic("移除標籤") { node in
                                node.labels.removeAll { $0.title == title }
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
            }
            HStack {
                TextField("新增標籤…", text: $newLabelDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addLabel(to: topic) }
                Button("加入") { addLabel(to: topic) }
                    .disabled(newLabelDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !suggestedLabels(excluding: topic).isEmpty {
                Text("本圖已有：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                FlowChips(items: suggestedLabels(excluding: topic)) { title in
                    Button(title) {
                        mutateTopic("加入標籤") { $0.labels.append(Label(title: title)) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func addLabel(to topic: Topic) {
        let title = newLabelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !topic.labels.contains(where: { $0.title == title }) else { return }
        mutateTopic("加入標籤") { $0.labels.append(Label(title: title)) }
        newLabelDraft = ""
    }

    private var allLabelsInSheet: [String] {
        var titles = Set<String>()
        state.sheet.rootTopic.walk { node in
            node.labels.forEach { titles.insert($0.title) }
        }
        return titles.sorted()
    }

    private func suggestedLabels(excluding topic: Topic) -> [String] {
        let mine = Set(topic.labels.map(\.title))
        return allLabelsInSheet.filter { !mine.contains($0) }
    }

    // MARK: 標記選擇

    private static let priorityMarkers = (1...5).map { "priority-\($0)" }
    private static let progressMarkers: [(id: String, name: String)] = [
        ("task-start", "未開始"), ("task-quarter", "25%"), ("task-half", "50%"),
        ("task-3quar", "75%"), ("task-done", "完成"),
    ]
    private static let flagMarkers: [(id: String, name: String, hex: String)] = [
        ("flag-red", "紅旗", "#DC2626"), ("flag-orange", "橘旗", "#EA580C"),
        ("flag-yellow", "黃旗", "#CA8A04"), ("flag-green", "綠旗", "#16A34A"),
        ("flag-blue", "藍旗", "#2563EB"), ("flag-purple", "紫旗", "#9333EA"),
        ("star-yellow", "星星", "#EAB308"),
    ]

    @ViewBuilder
    private func markersSection(_ topic: Topic) -> some View {
        section("標記") {
            Text("優先級")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(Array(Self.priorityMarkers.enumerated()), id: \.offset) { index, markerId in
                    markerButton(topic, markerId: markerId,
                                 group: Self.priorityMarkers) {
                        Text("\(index + 1)")
                            .font(.callout.bold())
                            .frame(width: 26, height: 26)
                    }
                }
            }
            Text("進度")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(Self.progressMarkers, id: \.id) { marker in
                    markerButton(topic, markerId: marker.id,
                                 group: Self.progressMarkers.map(\.id)) {
                        Text(marker.name)
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .frame(height: 26)
                    }
                }
            }
            Text("旗幟 / 星星")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(Self.flagMarkers, id: \.id) { marker in
                    markerButton(topic, markerId: marker.id, group: [marker.id]) {
                        Image(systemName: marker.id.hasPrefix("star") ? "star.fill" : "flag.fill")
                            .foregroundStyle(Color(hex: marker.hex) ?? .gray)
                            .frame(width: 26, height: 26)
                    }
                    .help(marker.name)
                }
            }
        }
    }

    private func markerButton<Content: View>(_ topic: Topic, markerId: String,
                                             group: [String],
                                             @ViewBuilder content: () -> Content) -> some View {
        let isOn = topic.markers.contains { $0.markerId == markerId }
        return Button {
            mutateTopic(isOn ? "移除標記" : "加入標記") { node in
                if isOn {
                    node.markers.removeAll { $0.markerId == markerId }
                } else {
                    // 同組（優先級 / 進度）互斥
                    node.markers.removeAll { group.contains($0.markerId) }
                    node.markers.append(Marker(markerId: markerId))
                }
            }
        } label: {
            content()
                .background(isOn ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    if isOn {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: 篩選

    @ViewBuilder
    private var filterSection: some View {
        section("篩選（淡化不符合節點）") {
            if allLabelsInSheet.isEmpty && allMarkersInSheet.isEmpty {
                Text("本圖尚無標籤或標記可篩選")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !allLabelsInSheet.isEmpty {
                FlowChips(items: allLabelsInSheet) { title in
                    filterChip(title, isOn: state.filterLabel == title) {
                        state.filterLabel = state.filterLabel == title ? nil : title
                    }
                }
            }
            if !allMarkersInSheet.isEmpty {
                FlowChips(items: allMarkersInSheet) { markerId in
                    filterChip(markerId, isOn: state.filterMarker == markerId) {
                        state.filterMarker = state.filterMarker == markerId ? nil : markerId
                    }
                }
            }
            HStack {
                Text("命中 \(filterHitCount) 個主題")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("清除篩選") {
                    state.filterLabel = nil
                    state.filterMarker = nil
                }
                .disabled(state.filterLabel == nil && state.filterMarker == nil)
            }
        }
    }

    private func filterChip(_ title: String, isOn: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(isOn ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.06),
                            in: Capsule())
                .overlay {
                    if isOn { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) }
                }
        }
        .buttonStyle(.plain)
    }

    private var allMarkersInSheet: [String] {
        var ids = Set<String>()
        state.sheet.rootTopic.walk { node in
            node.markers.forEach { ids.insert($0.markerId) }
        }
        return ids.sorted()
    }

    private var filterHitCount: Int {
        var count = 0
        state.sheet.rootTopic.walk { node in
            let labelOK = state.filterLabel.map { label in
                node.labels.contains { $0.title == label }
            } ?? true
            let markerOK = state.filterMarker.map { marker in
                node.markers.contains { $0.markerId == marker }
            } ?? true
            if labelOK && markerOK { count += 1 }
        }
        return count
    }

    // MARK: 任務欄位

    @ViewBuilder
    private func taskSection(_ topic: Topic) -> some View {
        section("任務") {
            Toggle("啟用任務欄位", isOn: Binding(
                get: { !topic.taskInfo.isEmpty },
                set: { enabled in
                    mutateTopic(enabled ? "啟用任務" : "停用任務") { node in
                        node.taskInfo = enabled ? TaskInfo(priority: 2, progress: 0) : TaskInfo()
                    }
                }
            ))
            let task = topic.taskInfo
            if !task.isEmpty {
                Picker("優先級", selection: Binding(
                    get: { task.priority ?? 0 },
                    set: { value in
                        mutateTopic("任務優先級") { var info = $0.taskInfo; info.priority = value == 0 ? nil : value; $0.taskInfo = info }
                    }
                )) {
                    Text("無").tag(0)
                    ForEach(1...3, id: \.self) { level in
                        Text("P\(level)").tag(level)
                    }
                }
                HStack {
                    Text("進度")
                    Slider(value: Binding(
                        get: { Double(task.progress ?? 0) / 100 },
                        set: { value in
                            mutateTopic("任務進度") { var info = $0.taskInfo; info.progress = Int((value * 100).rounded()); $0.taskInfo = info }
                        }
                    ), in: 0...1, step: 0.05)
                    Text("\(task.progress ?? 0)%")
                        .monospacedDigit()
                        .frame(width: 42, alignment: .trailing)
                }
                dateRow(title: "開始日期", date: task.startDate) { newDate in
                    mutateTopic("任務開始日期") { var info = $0.taskInfo; info.startDate = newDate; $0.taskInfo = info }
                }
                dateRow(title: "截止日期", date: task.dueDate) { newDate in
                    mutateTopic("任務截止日期") { var info = $0.taskInfo; info.dueDate = newDate; $0.taskInfo = info }
                }
                if let start = task.startDate, let due = task.dueDate, due < start {
                    Label("截止日期早於開始日期", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func dateRow(title: String, date: Date?,
                         onChange: @escaping (Date?) -> Void) -> some View {
        HStack {
            Toggle(title, isOn: Binding(
                get: { date != nil },
                set: { onChange($0 ? Date() : nil) }
            ))
            Spacer()
            if date != nil {
                DatePicker("", selection: Binding(
                    get: { date ?? Date() },
                    set: { onChange($0) }
                ), displayedComponents: .date)
                .labelsHidden()
            }
        }
    }

    // MARK: 主題連結

    @ViewBuilder
    private func topicLinkSection(_ topic: Topic) -> some View {
        section("主題連結") {
            if let link = topic.topicLink {
                let target = findTopicAnywhere(id: link.targetTopicId)
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .foregroundStyle(target == nil ? .secondary : Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target?.topic.title ?? "目標已不存在")
                            .lineLimit(1)
                            .foregroundStyle(target == nil ? .secondary : .primary)
                        if let target {
                            Text(target.sheetTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("跳轉") { jump(to: link.targetTopicId) }
                        .disabled(target == nil)
                    Button("移除", role: .destructive) {
                        mutateTopic("移除主題連結") { $0.topicLink = nil }
                    }
                }
            } else {
                Text("尚未連結到其他主題（⌘⇧L）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextField("搜尋主題以建立連結…", text: $linkSearchQuery)
                .textFieldStyle(.roundedBorder)
            if !linkSearchQuery.isEmpty {
                let results = linkCandidates(excluding: topic.id, query: linkSearchQuery)
                if results.isEmpty {
                    Text("找不到符合的主題")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(results, id: \.topic.id) { candidate in
                            Button {
                                mutateTopic("加入主題連結") { node in
                                    node.topicLink = TopicLink(targetTopicId: candidate.topic.id)
                                }
                                linkSearchQuery = ""
                            } label: {
                                HStack {
                                    Image(systemName: "link.badge.plus")
                                    Text(candidate.topic.title.isEmpty ? "（未命名）" : candidate.topic.title)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(candidate.sheetTitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 3)
                        }
                    }
                }
            }

            let incoming = incomingLinks(to: topic.id)
            if !incoming.isEmpty {
                Text("被連自")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(incoming, id: \.topic.id) { source in
                    Button {
                        jump(to: source.topic.id)
                    } label: {
                        HStack {
                            Image(systemName: "arrow.turn.up.left")
                            Text(source.topic.title.isEmpty ? "（未命名）" : source.topic.title)
                                .lineLimit(1)
                            Spacer()
                            Text(source.sheetTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private struct TopicCandidate {
        let topic: Topic
        let sheetIndex: Int
        let sheetTitle: String
    }

    private func allCandidates() -> [TopicCandidate] {
        var result: [TopicCandidate] = []
        for (index, sheet) in state.workbook.sheets.enumerated() {
            sheet.rootTopic.walk { node in
                result.append(TopicCandidate(topic: node, sheetIndex: index,
                                             sheetTitle: sheet.title))
            }
        }
        return result
    }

    private func findTopicAnywhere(id: String) -> TopicCandidate? {
        allCandidates().first { $0.topic.id == id }
    }

    private func linkCandidates(excluding selfId: String, query: String) -> [TopicCandidate] {
        Array(allCandidates()
            .filter { $0.topic.id != selfId
                && $0.topic.title.localizedCaseInsensitiveContains(query) }
            .prefix(30))
    }

    private func incomingLinks(to topicId: String) -> [TopicCandidate] {
        allCandidates().filter { $0.topic.topicLink?.targetTopicId == topicId }
    }

    private func jump(to topicId: String) {
        guard let target = findTopicAnywhere(id: topicId) else { return }
        if target.sheetIndex != state.activeSheetIndex {
            state.activeSheetIndex = target.sheetIndex
        }
        state.reveal(topicId: topicId)
        state.select(topicId: topicId)
    }

    // MARK: 關聯線

    @ViewBuilder
    private func relationshipsSection(_ topic: Topic) -> some View {
        let related = state.sheet.relationships.filter {
            $0.end1Id == topic.id || $0.end2Id == topic.id
        }
        section("關聯線") {
            if related.isEmpty {
                Text("尚無關聯線")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(related, id: \.id) { relationship in
                let otherId = relationship.end1Id == topic.id
                    ? relationship.end2Id : relationship.end1Id
                HStack(spacing: 6) {
                    Image(systemName: "arrow.left.and.right")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.topic(otherId)?.title ?? "（目標已不存在）")
                            .lineLimit(1)
                        Text(relationship.title.isEmpty ? "（無標籤）" : relationship.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("編輯") { editingRelationshipId = relationship.id }
                }
            }
            Menu("加入關聯線到…") {
                ForEach(linkCandidatesAll(excluding: topic.id), id: \.topic.id) { candidate in
                    Button(candidate.topic.title.isEmpty ? "（未命名）" : candidate.topic.title) {
                        state.addRelationship(from: topic.id, to: candidate.topic.id)
                    }
                }
            }
            .disabled(linkCandidatesAll(excluding: topic.id).isEmpty)
        }
    }

    /// 關聯線只能連同一 Sheet 內的主題。
    private func linkCandidatesAll(excluding selfId: String) -> [TopicCandidate] {
        var result: [TopicCandidate] = []
        state.sheet.rootTopic.walk { node in
            if node.id != selfId {
                result.append(TopicCandidate(topic: node,
                                             sheetIndex: state.activeSheetIndex,
                                             sheetTitle: state.sheet.title))
            }
        }
        return Array(result.prefix(50))
    }

    // MARK: - 共用小元件 / 變更輔助

    @ViewBuilder
    private func section<Content: View>(_ title: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
            content()
        }
    }

    /// 對目前選取節點做一次 mutate（undo 一步）。
    private func mutateTopic(_ label: String, _ change: @escaping (inout Topic) -> Void) {
        guard let topicId = state.selectedTopicId else { return }
        let sheetIndex = state.activeSheetIndex
        state.mutate(label) { workbook in
            guard workbook.sheets.indices.contains(sheetIndex) else { return }
            _ = workbook.sheets[sheetIndex].rootTopic.updateTopic(id: topicId, change)
        }
    }
}

/// 簡易流式 chips 排版（標籤 / 篩選用）。
private struct FlowChips<Item, Chip: View>: View {
    let items: [Item]
    @ViewBuilder let chip: (Item) -> Chip

    var body: some View {
        // v1 用 LazyVGrid 近似流式排版，避免自寫 Layout 的複雜度；
        // 欄寬自適應，chip 過長時會截斷（TODO: 之後換真正的 flow layout）。
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), alignment: .leading)],
                  alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                chip(item)
            }
        }
    }
}

private extension Topic {
    /// 遞迴尋找 id 並就地修改（含自由主題）。回傳是否找到。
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
