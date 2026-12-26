import MindBridgeCore
import SwiftUI

/// Settings of the whole sheet, in the order Xmind has them. Everything
/// here is saved with the sheet except the canvas pattern.
struct SheetPanel: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var state: DocumentState
    @AppStorage(Prefs.canvasBackground.key)
    private var canvasBackground = Prefs.canvasBackground.defaultValue
    /// Read through `Prefs`; here so that the panel notices changes.
    @AppStorage(Prefs.customThemesKey) private var customThemes: Data?
    @AppStorage(Prefs.customStylesKey) private var customStyles: Data?
    @State private var resetsTopics = false
    @State private var namedStyle: MapStyle?
    @State private var editedTheme: MapTheme?
    @State private var removedWatermark: Watermark?

    private var sheet: Sheet { state.sheet }
    private var map: JSONValue? { .object(sheet.mapProperties) }
    private var root: Topic { state.topic(state.visibleRootId) ?? sheet.rootTopic }

    var body: some View {
        StructurePicker(state: state, topic: root)
        looks
        background
        watermark
        fontAndLines
        mapStyle
        topicDisplay
        InspectorSection("統計") {
            let characters = characterCount
            Text("\(state.topicCount) 個主題　\(characters) 個字　\(state.workbook.sheets.count) 張圖面")
                .foregroundStyle(.secondary)
        }
    }

    private var characterCount: Int {
        var count = 0
        sheet.rootTopic.walk { count += $0.title.count }
        return count
    }

    private func setUp(_ label: String, _ change: @escaping (inout Sheet) -> Void) {
        state.setUpSheet(label, change)
    }

    // MARK: Style and colours

    private var looks: some View {
        InspectorSection("風格與配色") {
            let skeletonId = sheet.theme?["skeletonId"]?.stringValue
            let themeId = sheet.theme?["id"]?.stringValue
            let ownStyles = Prefs.customStyles
            let ownStyle = ownStyles.first { $0.id == skeletonId }
            HStack(spacing: 8) {
                DropDown(name: "風格", value: ownStyle?.name ?? MapSkeleton.all.first { $0.id == skeletonId }?.name ?? "檔案原本的風格",
                         background: sheet.themeBackgroundColor) {
                    // One side only: larger, so shapes and lines show.
                    LookPreview(theme: sheet.theme, structure: .logic) { $0 }
                } content: {
                    if !ownStyles.isEmpty {
                        Text("我的風格").font(.headline)
                        grid(columns: 3) { styleCards(ownStyles, skeletonId) }
                        Toggle("同時清除手動設定的樣式", isOn: $resetsTopics).toggleStyle(.checkbox)
                        Text("內建風格").font(.headline)
                    }
                    grid(columns: 3) {
                        ForEach(MapSkeleton.all) { skeleton in
                            LookCard(isOn: skeletonId == skeleton.id, name: skeleton.name,
                                     background: sheet.themeBackgroundColor) {
                                LookPreview(theme: sheet.theme, structure: .logic, skeleton.applied)
                            } action: { state.applySkeleton(skeleton) }
                        }
                    }
                    HStack {
                        Button("匯入風格…") { StyleFiles.importStyles() }
                        if !ownStyles.isEmpty { Button("匯出我的風格…") { StyleFiles.export(ownStyles) } }
                    }
                }
                PlusButton(name: "把目前的樣子存成自己的風格") {
                    namedStyle = MapStyle(name: "我的風格 \(ownStyles.count + 1)", from: sheet)
                }
            }
            HStack(spacing: 8) {
                DropDown(name: "配色", value: Prefs.allThemes.first { $0.id == themeId }?.name
                            ?? (themeId == ownStyle?.id ? ownStyle?.name : nil) ?? "檔案原本的配色",
                         background: sheet.themeBackgroundColor) {
                    LookPreview(theme: sheet.theme) { $0 }
                } content: {
                    if !Prefs.customThemes.isEmpty {
                        Text("我的配色").font(.headline)
                        grid(columns: 4) { themeCards(Prefs.customThemes, themeId, isCustom: true) }
                        Text("內建配色").font(.headline)
                    }
                    grid(columns: 4) { themeCards(Themes.all, themeId, isCustom: false) }
                    Toggle("同時清除手動設定的顏色", isOn: $resetsTopics).toggleStyle(.checkbox)
                }
                PlusButton(name: "新增自己的配色") { editedTheme = newTheme }
            }
        }
        .sheet(item: $editedTheme) { theme in
            ThemeEditorView(theme: theme) { saved in
                editedTheme = nil
                guard let saved else { return }
                if let index = Prefs.customThemes.firstIndex(where: { $0.id == saved.id }) {
                    Prefs.customThemes[index] = saved
                } else {
                    Prefs.customThemes.append(saved)
                }
                state.applyTheme(saved, resettingTopics: resetsTopics)
            }
            .preferredColorScheme(scheme)
        }
        .sheet(item: $namedStyle) { style in
            StyleNameView(style: style) { saved in
                namedStyle = nil
                guard let saved else { return }
                if let index = Prefs.customStyles.firstIndex(where: { $0.id == saved.id }) {
                    Prefs.customStyles[index] = saved
                } else {
                    Prefs.customStyles.append(saved)
                }
            }
            .preferredColorScheme(scheme)
        }
    }

    private func styleCards(_ styles: [MapStyle], _ current: String?) -> some View {
        ForEach(styles) { style in
            LookCard(isOn: current == style.id, name: style.name, background: style.applied(to: sheet).themeBackgroundColor) {
                LookPreview(theme: sheet.theme, structure: .logic) { style.applied(to: $0) }
            } action: { state.applyStyle(style, resettingTopics: resetsTopics) }
                .overlay(alignment: .topTrailing) {
                    CardMenu(name: style.name) {
                        Button("重新命名…") { namedStyle = style }
                        Button("換成這張圖目前的樣子") {
                            guard let index = Prefs.customStyles.firstIndex(where: { $0.id == style.id }) else { return }
                            Prefs.customStyles[index] = MapStyle(id: style.id, name: style.name, from: sheet)
                        }
                        Button("匯出…") { StyleFiles.export([style]) }
                        Divider()
                        Button("刪除", role: .destructive) { Prefs.customStyles.removeAll { $0.id == style.id } }
                    }
                }
        }
    }

    /// Starts from the colours on screen.
    private var newTheme: MapTheme {
        let central = state.styles[sheet.rootTopic.id]
        let colors = sheet.branchColors.isEmpty ? sheet.suggestedBranchColors : sheet.branchColors
        return MapTheme(id: "custom-" + Topic.makeId(), name: "我的配色 \(Prefs.customThemes.count + 1)",
                        branchColors: colors, backgroundColor: sheet.themeBackgroundColor ?? "#FFFFFF",
                        centralColor: central.fill ?? central.branchColor)
    }

    private func grid<Cards: View>(columns: Int, @ViewBuilder _ cards: () -> Cards) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(108), spacing: 10), count: columns),
                  spacing: 10, content: cards)
    }

    private func themeCards(_ themes: [MapTheme], _ current: String?, isCustom: Bool) -> some View {
        ForEach(themes) { theme in
            LookCard(isOn: current == theme.id, name: theme.name, background: theme.backgroundColor) {
                LookPreview(theme: sheet.theme) { theme.applied(to: $0, resettingTopics: true) }
            } action: { state.applyTheme(theme, resettingTopics: resetsTopics) }
                .overlay(alignment: .topTrailing) {
                    if isCustom {
                        CardMenu(name: theme.name) {
                            Button("編輯…") { editedTheme = theme }
                            Button("刪除", role: .destructive) { Prefs.customThemes.removeAll { $0.id == theme.id } }
                        }
                    }
                }
        }
    }

    // MARK: Background and watermark

    private var background: some View {
        InspectorSection("背景") {
            InspectorRow("顏色") {
                ColorField(shown: state.styles.background, isCustom: false, label: "背景顏色") { hex in
                    if let hex { state.setThemeProperties("map", "變更背景顏色", ["svg:fill": hex]) }
                }
            }
            InspectorRow("花紋") {
                Picker("背景花紋", selection: $canvasBackground) {
                    Text("點陣").tag("dots")
                    Text("格線").tag("grid")
                    Text("空白").tag("none")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private var watermark: some View {
        InspectorSection("浮水印") {
            SwitchRow("顯示浮水印", isOn: sheet.watermark != nil) { isOn in
                if !isOn { removedWatermark = sheet.watermark }
                state.mutateSheet(isOn ? "加上浮水印" : "移除浮水印") {
                    $0.watermark = isOn ? removedWatermark ?? Watermark(text: "草稿") : nil
                }
            }
            if let mark = sheet.watermark { WatermarkFields(state: state, mark: mark) }
        }
    }

    // MARK: Font and lines

    private static let widths = [(1, "極細"), (2, "細"), (3, "中"), (5, "粗"), (8, "極粗")]

    private var fontAndLines: some View {
        InspectorSection("字型與線條") {
            let font = sheet.globalFont, width = sheet.globalLineWidth.map { Int($0) }
            InspectorRow("整體字型") {
                Picker("整體字型", selection: Binding(
                    get: { font ?? "" },
                    set: { name in setUp("變更整體字型") { $0.globalFont = name.isEmpty ? nil : name } })) {
                    Text("預設").tag("")
                    Divider()
                    ForEach(StylePanel.families, id: \.self) { Text($0).tag($0) }
                    if let font, !StylePanel.families.contains(font) { Text(font).tag(font) }
                }
                .labelsHidden()
                .frame(width: 150)
            }
            InspectorRow("分支線條寬度") {
                Picker("分支線條寬度", selection: Binding(
                    get: { width ?? 0 },
                    set: { width in setUp("變更分支線條寬度") { $0.globalLineWidth = width == 0 ? nil : Double(width) } })) {
                    Text("預設").tag(0)
                    Divider()
                    ForEach(Self.widths, id: \.0) { Text($0.1).tag($0.0) }
                    if let width, !Self.widths.contains(where: { $0.0 == width }) { Text("\(width) 點").tag(width) }
                }
                .labelsHidden()
                .frame(width: 150)
            }
            SwitchRow("線條由粗到細", isOn: map?["line-tapered"]?.stringValue == "tapered") {
                state.setThemeProperties("map", "線條漸細", ["line-tapered": $0 ? "tapered" : "none"])
            }
            // Without a theme the colours are the built-in ones.
            let colors = sheet.hasTheme ? sheet.branchColors : sheet.suggestedBranchColors
            SwitchRow("多彩分支", isOn: !colors.isEmpty) { isOn in
                setBranchColors(isOn ? sheet.suggestedBranchColors : [])
            }
            if !colors.isEmpty {
                InspectorRow("分支顏色") { PalettePicker(colors: colors, suggested: sheet.suggestedBranchColors,
                                                      onPick: setBranchColors) }
            }
        }
    }

    private func setBranchColors(_ colors: [String]) {
        setUp(colors.isEmpty ? "關閉多彩分支" : "變更分支顏色") {
            if !$0.hasTheme { $0 = Prefs.styled($0) }
            $0.branchColors = colors
        }
    }

    // MARK: Map and topics

    private var mapStyle: some View {
        InspectorSection("圖面樣式") {
            if sheet.effectiveStructure(of: root.id) == .mindMap {
                SwitchRow("平衡心智圖", isOn: !root.isUnbalancedMap,
                          help: "關閉後，分支會留在自己那一側，不會自動換邊") {
                    state.setStructure(topicId: root.id, structureClass: $0
                                       ? "org.xmind.ui.map.clockwise" : "org.xmind.ui.map.unbalanced")
                }
            }
            SwitchRow("緊密圖面", isOn: sheet.isCompact, help: "縮小主題之間與主題裡的空間") { isOn in
                setUp("緊密圖面") { $0.isCompact = isOn }
            }
        }
    }

    private var topicDisplay: some View {
        InspectorSection("主題顯示") {
            SwitchRow("統一同級主題長度", isOn: sheet.alignsWidths, help: "同一層的主題都跟最寬的一樣寬") { isOn in
                setUp("統一同級主題長度") { $0.alignsWidths = isOn }
            }
            SwitchRow("顯示所有備註", isOn: sheet.showsNotes, help: "把備註內容直接寫在主題裡，最多五行") { isOn in
                setUp("顯示所有備註") { $0.showsNotes = isOn }
            }
            SwitchRow("自動著色自由主題", isOn: sheet.colorsFreeTopics,
                      help: sheet.branchColors.isEmpty ? "要先開啟多彩分支" : "自由主題依序使用分支顏色") { isOn in
                setUp("自動著色自由主題") { $0.colorsFreeTopics = isOn }
            }
            .disabled(sheet.branchColors.isEmpty)
            SwitchRow("自由主題可以重疊", isOn: sheet.allowsOverlap, help: "關閉時，自由主題會讓開，不壓在圖上") { isOn in
                setUp("變更重疊設定") { $0.allowsOverlap = isOn }
            }
        }
    }
}

// MARK: - Parts

/// Name on the left, switch on the right edge.
struct SwitchRow: View {
    let title: String
    let isOn: Bool
    var help = ""
    let set: (Bool) -> Void

    init(_ title: String, isOn: Bool, help: String = "", set: @escaping (Bool) -> Void) {
        self.title = title
        self.isOn = isOn
        self.help = help
        self.set = set
    }

    var body: some View {
        InspectorRow(title) {
            Toggle(title, isOn: Binding(get: { isOn }, set: set))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .help(help)
    }
}

/// Beside a DropDown, for adding a choice of one's own.
private struct PlusButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus").frame(width: 30, height: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12)))
        .help(name)
        .accessibilityLabel(name)
    }
}

/// "…" on the card of a choice of one's own.
private struct CardMenu<Items: View>: View {
    let name: String
    @ViewBuilder let items: () -> Items

    var body: some View {
        Menu(content: items) { Image(systemName: "ellipsis.circle.fill") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .fixedSize().padding(5)
            .accessibilityLabel("「\(name)」的選項")
    }
}

/// What is chosen, as a card; the choices open beside the inspector.
private struct DropDown<Picture: View, Content: View>: View {
    let name: String
    let value: String
    let background: String?
    @ViewBuilder let picture: () -> Picture
    @ViewBuilder let content: () -> Content
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 10) {
                picture()
                    .frame(width: 72, height: 38)
                    .background(Color(hex: background) ?? Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.14)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(value).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
            .padding(7)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name)：\(value)")
        .popover(isPresented: $isOpen, arrowEdge: .leading) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12, content: content).padding(14)
            }
            .frame(maxHeight: 520)
            .fixedSize(horizontal: true, vertical: false)
        }
    }
}

private struct LookCard<Picture: View>: View {
    let isOn: Bool
    let name: String
    let background: String?
    @ViewBuilder let picture: () -> Picture
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                picture()
                    .frame(maxWidth: .infinity)
                    .frame(height: 62)
                    .background(Color(hex: background) ?? Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isOn ? Color.accentColor : Color.primary.opacity(0.14),
                                      lineWidth: isOn ? 2 : 1))
                Text(name).font(.system(size: 11)).lineLimit(1)
                    .foregroundStyle(isOn ? Color.accentColor : .primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The real drawing of a small map with a look applied.
struct LookPreview: View {
    let theme: JSONValue?
    var structure = StructureType.mindMap
    let apply: (Sheet) -> Sheet

    init(theme: JSONValue?, structure: StructureType = .mindMap, _ apply: @escaping (Sheet) -> Sheet) {
        self.theme = theme
        self.structure = structure
        self.apply = apply
    }

    var body: some View {
        let sheet = apply(sample)
        GeometryReader { geometry in
            let picture = MapSnapshotView(sheet: sheet, entries: [:], margin: 14)
            let scale = min(geometry.size.width / picture.size.width,
                            geometry.size.height / picture.size.height)
            picture.scaleEffect(scale)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var sample: Sheet {
        var root = Topic(id: "r", title: "主題", children: (0..<4).map {
            Topic(id: "\($0)", title: "分支", children: $0 % 2 == 0 ? [Topic(id: "s\($0)", title: "內容")] : [])
        })
        if structure == .logic {
            root.children = ["一", "二"].map {
                Topic(id: $0, title: "分支", children: [Topic(id: "s" + $0, title: "內容")])
            }
        }
        root.structure = structure
        return Sheet(rootTopic: root, theme: theme)
    }
}

/// The colours the branches take in turn, and others to change to.
private struct PalettePicker: View {
    let colors: [String]
    let suggested: [String]
    let onPick: ([String]) -> Void
    @State private var isOpen = false

    private var choices: [(name: String, colors: [String])] {
        var result = [("這張圖的配色", suggested)]
        for theme in Prefs.allThemes where !result.contains(where: { $0.1 == theme.branchColors }) {
            result.append((theme.name, theme.branchColors))
        }
        return result
    }

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                strip(colors.prefix(8))
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("分支顏色")
        .popover(isPresented: $isOpen, arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(choices, id: \.name) { choice in
                    let isOn = choice.colors == colors
                    Button { onPick(choice.colors) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(isOn ? 1 : 0)
                            Text(choice.name).frame(width: 90, alignment: .leading)
                            strip(choice.colors.prefix(10))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(8)
            .frame(width: 300)
        }
    }

    private func strip(_ colors: ArraySlice<String>) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(colors.enumerated()), id: \.offset) {
                Circle().fill(Color(hex: $0.element) ?? .gray).frame(width: 11, height: 11)
            }
        }
    }
}

private struct WatermarkFields: View {
    @ObservedObject var state: DocumentState
    let mark: Watermark

    private func change(_ change: @escaping (inout Watermark) -> Void) {
        state.mutateSheet("變更浮水印") {
            guard var mark = $0.watermark else { return }
            change(&mark)
            $0.watermark = mark
        }
    }

    var body: some View {
        Picker("浮水印種類", selection: Binding(
            get: { mark.isImage },
            set: { wantsImage in
                if wantsImage { state.chooseWatermarkImage() }
                else { state.mutateSheet("變更浮水印") { $0.watermark = Watermark(text: "草稿") } }
            })) {
            Text("文字").tag(false)
            Text("圖片").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        if mark.isImage {
            HStack {
                Button("更換圖片…") { state.chooseWatermarkImage() }
                Spacer()
            }
            InspectorRow("大小") {
                CommitSlider("浮水印大小", value: mark.imageScale * 100, in: 1...100, unit: "%") { value in
                    change { $0.imageScale = value / 100 }
                }
            }
        } else {
            CommittedField("浮水印文字", text: mark.text) { text in change { $0.text = text } }
            InspectorRow("字級") {
                CommitSlider("浮水印字級", value: mark.fontSize, in: 10...80) { value in change { $0.fontSize = value } }
            }
            InspectorRow("顏色") {
                ColorField(shown: mark.color(on: state.styles.background), isCustom: mark.color != nil,
                           label: "浮水印顏色") { hex in change { $0.color = hex } }
            }
        }
        InspectorRow("不透明度") {
            CommitSlider("浮水印不透明度", value: (mark.opacity * 100).rounded(), in: 5...100, unit: "%") { value in
                change { $0.opacity = value / 100 }
            }
        }
        InspectorRow("旋轉") {
            CommitSlider("浮水印旋轉角度", value: mark.degrees, in: -90...90, step: 5, unit: "°") { value in
                change { $0.degrees = value }
            }
        }
        InspectorRow("密度") {
            Picker("浮水印密度", selection: Binding(
                get: { mark.density }, set: { density in change { $0.density = density } })) {
                Text("稀疏").tag(Watermark.Density.sparse)
                Text("標準").tag(Watermark.Density.normal)
                Text("密集").tag(Watermark.Density.dense)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

// MARK: - Summary, relationship and boundary

/// For a summary topic: which of the owner's children it sums up.
struct SummaryRangeSection: View {
    @ObservedObject var state: DocumentState
    let topicId: String

    var body: some View {
        if let (owner, summary) = state.summary(ofTopic: topicId), let range = summary.childRange,
           !owner.children.isEmpty {
            InspectorSection("概要範圍") {
                RangeSteppers(range: range, count: owner.children.count) {
                    state.setSummaryRange(ofTopic: topicId, $0)
                }
            }
        }
    }
}

private struct RangeSteppers: View {
    let range: ClosedRange<Int>
    let count: Int
    let set: (ClosedRange<Int>) -> Void

    var body: some View {
        Stepper("從第 \(range.lowerBound + 1) 個子主題", value: Binding(
            get: { range.lowerBound }, set: { set($0...range.upperBound) }), in: 0...range.upperBound)
        Stepper("到第 \(range.upperBound + 1) 個子主題", value: Binding(
            get: { range.upperBound }, set: { set(range.lowerBound...$0) }),
                in: range.lowerBound...max(range.upperBound, count - 1))
    }
}

struct RelationshipPanel: View {
    @ObservedObject var state: DocumentState
    let id: String

    private static let shapes = [("curved", "曲線"), ("straight", "直線"), ("angled", "折線")]
    private static let arrows = [("none", "無"), ("triangle", "三角"), ("normal", "箭頭"),
                                 ("dot", "圓點"), ("diamond", "菱形"), ("square", "方塊")]

    var body: some View {
        if let relationship = state.sheet.relationships.first(where: { $0.id == id }) {
            let style = state.sheet.style(of: relationship)
            InspectorSection("文字") {
                CommittedField("關聯線上的文字", text: relationship.title) { title in
                    state.updateRelationship(id: id) { $0.title = title }
                }
                .id(id)
                Text("\(state.topic(relationship.end1Id)?.title ?? "—") → \(state.topic(relationship.end2Id)?.title ?? "—")")
                    .foregroundStyle(.secondary).lineLimit(2)
            }
            InspectorSection("線條") {
                Picker("形狀", selection: binding(style.shape, "shape-class", "org.xmind.relationshipShape.")) {
                    ForEach(Self.shapes, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                InspectorRow("顏色") {
                    ColorField(shown: style.color ?? "#D65A7E", isCustom: true, label: "線條顏色") {
                        set("line-color", $0)
                    }
                }
                InspectorRow("樣式") {
                    LinePatternPickers(pattern: style.pattern, width: style.width, set: set)
                }
                InspectorRow("起點") { arrowPicker("起點", style.beginArrow, "arrow-begin-class") }
                InspectorRow("終點") { arrowPicker("終點", style.endArrow, "arrow-end-class") }
            }
            HStack {
                Button("對調方向") {
                    state.updateRelationship(id: id, "對調關聯線方向") {
                        swap(&$0.end1Id, &$0.end2Id)
                        $0.straighten()
                    }
                }
                Button("恢復弧度") {
                    state.updateRelationship(id: id) { $0.straighten() }
                }
                .disabled(!relationship.isBent)
                Spacer()
                Button("刪除", role: .destructive) { state.deleteSelected() }
            }
        }
    }

    private func set(_ key: String, _ value: String?) {
        state.updateRelationship(id: id) { setMarkStyle(&$0.rawFields, key, value) }
    }

    private func binding(_ value: String, _ key: String, _ prefix: String) -> Binding<String> {
        Binding(get: { value }, set: { set(key, prefix + $0) })
    }

    private func arrowPicker(_ name: String, _ value: String, _ key: String) -> some View {
        Picker(name, selection: binding(value, key, "org.xmind.arrowShape.")) {
            ForEach(Self.arrows, id: \.0) { Text($0.1).tag($0.0) }
            if !Self.arrows.contains(where: { $0.0 == value }) { Text("其他").tag(value) }
        }
        .labelsHidden()
        .fixedSize()
    }
}

struct BoundaryPanel: View {
    @ObservedObject var state: DocumentState
    let ownerId: String
    let id: String

    private static let shapes = [("roundedRect", "圓角"), ("rect", "直角"), ("scallops", "扇貝"),
                                 ("waves", "波浪")]

    var body: some View {
        if let boundary = state.topic(ownerId)?.boundaries.first(where: { $0.id == id }) {
            let style = state.sheet.style(of: boundary)
            InspectorSection("標題") {
                CommittedField("外框標題", text: boundary.title) { title in
                    state.updateBoundary(ownerId: ownerId, id: id) { $0.title = title }
                }
                .id(id)
            }
            InspectorSection("外形") {
                Picker("外形", selection: Binding(
                    get: { style.shape }, set: { set("shape-class", "org.xmind.boundaryShape." + $0) })) {
                    ForEach(Self.shapes, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                InspectorRow("線條顏色") {
                    ColorField(shown: style.color ?? state.styles[ownerId].branchColor,
                               isCustom: true, label: "線條顏色") { set("line-color", $0) }
                }
                InspectorRow("底色") {
                    ColorField(shown: style.fill ?? style.color ?? state.styles[ownerId].branchColor,
                               isCustom: true, label: "底色") { set("svg:fill", $0) }
                }
                InspectorRow("樣式") {
                    LinePatternPickers(pattern: style.pattern, width: style.width, set: set)
                }
            }
            if let range = boundary.childRange, let owner = state.topic(ownerId) {
                InspectorSection("範圍") {
                    RangeSteppers(range: range, count: owner.children.count, set: setRange)
                }
            }
            Button("刪除外框", role: .destructive) { state.deleteSelected() }
        }
    }

    private func set(_ key: String, _ value: String?) {
        state.updateBoundary(ownerId: ownerId, id: id) { setMarkStyle(&$0.rawFields, key, value) }
    }

    private func setRange(_ range: ClosedRange<Int>) {
        state.updateBoundary(ownerId: ownerId, id: id, "調整外框範圍") { $0.range = RangeString.format(range) }
    }
}

struct ZonePanel: View {
    @ObservedObject var state: DocumentState
    let id: String

    var body: some View {
        if let zone = state.sheet.zones.first(where: { $0.id == id }) {
            let style = state.sheet.style(of: zone)
            InspectorSection("標題") {
                CommittedField("專區標題", text: zone.title) { title in state.updateZone(id: id) { $0.title = title } }
                    .id(id)
                Text(zone.topicIds.isEmpty ? "把自由主題拖進來，移動專區時會一起移動。"
                     : "裡面有 \(zone.topicIds.count) 個自由主題，會跟著專區移動。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InspectorSection("外觀") {
                InspectorRow("線條顏色") {
                    ColorField(shown: style.color ?? "#8A9099", isCustom: true, label: "線條顏色") { set("border-line-color", $0) }
                }
                InspectorRow("底色") {
                    ColorField(shown: style.fill ?? "#FFFFFF", isCustom: true, label: "底色") { set("svg:fill", $0) }
                }
                InspectorRow("樣式") {
                    LinePatternPickers(pattern: style.pattern, width: max(style.width, 1)) { set("border-" + $0, $1) }
                }
            }
            InspectorSection("大小") {
                SwitchRow("跟著內容調整大小", isOn: zone.fitsContent) { state.setZoneFitsContent(id: id, $0) }
                SwitchRow("收合，只顯示標題", isOn: zone.isFolded) { folded in
                    state.updateZone(id: id, folded ? "收合專區" : "展開專區") { $0.isFolded = folded }
                }
            }
            Button("刪除專區", role: .destructive) { state.deleteSelected() }
                .help("只刪除專區，裡面的主題會留下")
        }
    }

    private func set(_ key: String, _ value: String?) {
        state.updateZone(id: id) { setMarkStyle(&$0.rawFields, key, value) }
    }
}

struct LinePatternPickers: View {
    let pattern: LineStyle.Pattern
    let width: Double
    let set: (String, String?) -> Void

    var body: some View {
        Picker("線條樣式", selection: Binding(get: { pattern }, set: { set("line-pattern", $0.rawValue) })) {
            ForEach(LineStyle.Pattern.allCases, id: \.self) { Text($0.name).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        Picker("線條粗細", selection: Binding(get: { Int(width.rounded()) }, set: { set("line-width", "\($0)") })) {
            ForEach(1...8, id: \.self) { Text("\($0) 點").tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// Text field that reports its text on Return and when it loses focus.
struct CommittedField: View {
    let prompt: String
    let text: String
    var axis: Axis = .horizontal
    let commit: (String) -> Void
    @State private var draft: String
    @FocusState private var isFocused: Bool

    init(_ prompt: String, text: String, axis: Axis = .horizontal, commit: @escaping (String) -> Void) {
        self.prompt = prompt
        self.text = text
        self.axis = axis
        self.commit = commit
        _draft = State(initialValue: text)
    }

    var body: some View {
        TextField(prompt, text: $draft, axis: axis)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onSubmit(send)
            .onExitCommand {
                draft = text
                NotificationCenter.default.post(name: .mindBridgeFocusMap, object: nil)
            }
            .onChange(of: isFocused) { _, focused in if !focused { send() } }
            .onChange(of: text) { _, text in draft = text }
            .onReceive(NotificationCenter.default.publisher(for: .mindBridgeCommitEditing)) { _ in send() }
            .onDisappear(perform: send)
    }

    private func send() { if draft != text { commit(draft) } }
}
