import MindBridgeCore
import SwiftUI

/// Structure, shape, text and lines of the selected topics.
struct StylePanel: View {
    @ObservedObject var state: DocumentState
    let topic: Topic

    private var style: ResolvedStyle { state.styles[topic.id] }
    private func set(_ values: [String: String?]) { state.setStyle(values, for: topic.id) }
    private func isSet(_ key: String) -> Bool { topic.style?.properties[key] != nil }

    var body: some View {
        StructurePicker(state: state, topic: topic)
        shapeSection
        textSection
        lineSection
        actions
    }

    // MARK: Shape

    private var shapeSection: some View {
        InspectorSection("外形") {
            OptionGrid(items: TopicShape.allCases, columns: 7, isOn: { $0 == style.shape },
                       name: \.name,
                       onPick: { set(["shape-class": $0.shapeClass]) }) { shape in
                ShapePicture(shape: shape)
            }
            InspectorRow("填滿") {
                ColorField(shown: style.fill, isCustom: isSet("svg:fill"), allowsNone: true,
                           label: "填滿顏色") { set(["svg:fill": $0]) }
            }
            InspectorRow("框線") {
                ColorField(shown: style.borderWidth > 0 ? style.borderColor : nil,
                           isCustom: isSet("border-line-color"), label: "框線顏色") { hex in
                    set(["border-line-color": hex, "border-line-width":
                                        hex != nil && style.borderWidth == 0 ? "2pt"
                                        : topic.style?.properties["border-line-width"]?.stringValue])
                }
                Picker("框線粗細", selection: Binding(
                    get: { Int(style.borderWidth.rounded()) },
                    set: { set(["border-line-width": "\($0)pt"]) })) {
                    Text("無").tag(0)
                    ForEach(1...5, id: \.self) { Text("\($0) 點").tag($0) }
                }
                .labelsHidden()
                .frame(width: 76)
            }
        } accessory: {
            if ["shape-class", "svg:fill", "border-line-color", "border-line-width"].contains(where: isSet) {
                Button("還原") {
                    set(["shape-class": nil, "svg:fill": nil, "border-line-color": nil,
                                    "border-line-width": nil])
                }
            }
        }
    }

    // MARK: Text

    static let families = ["PingFang TC", "Heiti TC", "Songti TC", "Kaiti TC", "BiauKaiTC",
                                   "Yuanti TC", "Hannotate TC", "Helvetica Neue", "Avenir Next",
                                   "Georgia", "Times New Roman", "Menlo"]
        .filter { NSFontManager.shared.availableFontFamilies.contains($0) }

    private var textSection: some View {
        InspectorSection("文字") {
            HStack(spacing: 8) {
                Picker("字型", selection: Binding(
                    get: { style.fontFamily ?? "" },
                    set: { set(["fo:font-family": $0.isEmpty ? nil : $0]) })) {
                    Text("系統字型").tag("")
                    Divider()
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                    // A font of the theme that this Mac may not have.
                    if let family = style.fontFamily, !Self.families.contains(family) {
                        Text(NSFont(name: family, size: 12) == nil
                                && !NSFontManager.shared.availableFontFamilies.contains(family)
                             ? "\(family)（未安裝，以相近字型顯示）" : family).tag(family)
                    }
                }
                .labelsHidden()
                Stepper(value: Binding(
                    get: { Int(style.fontSize) },
                    set: { set(["fo:font-size": "\($0)pt"]) }), in: 8...96, step: 1) {
                    Text("\(Int(style.fontSize))").monospacedDigit().frame(width: 24, alignment: .trailing)
                }
                .help("字級")
                .accessibilityLabel("字級")
            }
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    toggle("bold", "粗體（⌘B）", style.isBold) {
                        set(["fo:font-weight": style.isBold ? "normal" : "bold"])
                    }
                    toggle("italic", "斜體（⌘I）", style.isItalic) {
                        set(["fo:font-style": style.isItalic ? "normal" : "italic"])
                    }
                    toggle("underline", "底線（⌘U）", style.isUnderlined) {
                        setDecoration(underline: !style.isUnderlined, strike: style.isStruckThrough)
                    }
                    toggle("strikethrough", "刪除線", style.isStruckThrough) {
                        setDecoration(underline: style.isUnderlined, strike: !style.isStruckThrough)
                    }
                }
                Divider().frame(height: 16)
                HStack(spacing: 2) {
                    ForEach([("left", "靠左"), ("center", "置中"), ("right", "靠右")], id: \.0) { side, name in
                        toggle("text.align" + side, name, style.alignment == side) {
                            set(["fo:text-align": side])
                        }
                    }
                }
                Spacer(minLength: 0)
                ColorField(shown: style.textColor, isCustom: isSet("fo:color"),
                           label: "文字顏色") { set(["fo:color": $0]) }
            }
            if !topic.children.isEmpty {
                InspectorRow("子主題編號") {
                    Picker("子主題編號", selection: Binding(
                        get: { topic.childNumbering },
                        set: { pattern in
                            state.updateSelected("子主題編號") { $0.childNumbering = pattern }
                        })) {
                        Text("無").tag(NumberingPattern?.none)
                        ForEach(NumberingPattern.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
            }
        } accessory: {
            let keys = ["fo:font-family", "fo:font-size", "fo:font-weight", "fo:font-style",
                        "fo:text-decoration", "fo:text-align", "fo:color"]
            if keys.contains(where: isSet) {
                Button("還原") { set(Dictionary(uniqueKeysWithValues: keys.map { ($0, nil) })) }
            }
        }
    }

    private func setDecoration(underline: Bool, strike: Bool) {
        let value = [underline ? "underline" : nil, strike ? "line-through" : nil]
            .compactMap { $0 }.joined(separator: " ")
        set(["fo:text-decoration": value.isEmpty ? "none" : value])
    }

    private func toggle(_ icon: String, _ name: String, _ isOn: Bool,
                        _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 24, height: 24)
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .background(isOn ? Color.accentColor.opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Lines

    @ViewBuilder private var lineSection: some View {
        if !topic.children.isEmpty {
            InspectorSection("分支線條") {
                OptionGrid(items: LineStyle.Shape.allCases, columns: 8,
                           isOn: { $0 == style.line.shape }, name: \.name,
                           onPick: { set(["line-class": $0.lineClass]) }) { shape in
                    LinePicture(shape: shape)
                }
                InspectorRow("線條") {
                    ColorField(shown: style.line.color ?? style.branchColor,
                               isCustom: isSet("line-color"), label: "線條顏色") {
                        set(["line-color": $0])
                    }
                    Picker("樣式", selection: Binding(
                        get: { style.line.pattern },
                        set: { set(["line-pattern": $0.rawValue]) })) {
                        ForEach(LineStyle.Pattern.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 78)
                    Picker("粗細", selection: Binding(
                        get: { Int(style.line.width.rounded()) },
                        set: { set(["line-width": "\($0)pt"]) })) {
                        ForEach(1...8, id: \.self) { Text("\($0) 點").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 68)
                }
            } accessory: {
                if ["line-class", "line-color", "line-pattern", "line-width"].contains(where: isSet) {
                    Button("還原") {
                        set(["line-class": nil, "line-color": nil, "line-pattern": nil,
                                        "line-width": nil])
                    }
                }
            }
        }
    }

    private var actions: some View {
        InspectorSection("樣式") {
            HStack {
                Button("拷貝") { state.copyStyle() }.help("拷貝樣式（⌥⌘C）")
                Button("貼上") { state.pasteStyle() }.disabled(state.copiedStyle == nil)
                    .help("貼上樣式（⌥⌘V）")
                Menu("套用到") {
                    Button("同級主題") { state.spreadStyle(toDescendants: false) }
                        .disabled(topic.id == state.sheet.rootTopic.id)
                    Button("所有子主題") { state.spreadStyle(toDescendants: true) }
                        .disabled(topic.children.isEmpty)
                }
                .fixedSize()
                Spacer(minLength: 0)
                Button("清除") { state.clearStyle() }.disabled(topic.style == nil)
            }
        }
    }
}

/// The nine structures and the directions of the current one.
struct StructurePicker: View {
    @ObservedObject var state: DocumentState
    let topic: Topic

    var body: some View {
        // A topic without children shows no structure; offer the map's.
        let root = state.topic(state.visibleRootId) ?? state.sheet.rootTopic
        let target = topic.children.isEmpty ? root : topic
        let current = state.sheet.effectiveStructure(of: target.id)
        InspectorSection(target.id == state.sheet.rootTopic.id ? "整張圖的結構" : "分支結構") {
            OptionGrid(items: StructureType.allCases, columns: 3, isOn: { $0 == current },
                       name: \.displayName, showsNames: true,
                       onPick: { state.setStructure(topicId: target.id, $0) }) { type in
                StructurePicture(type: type)
            }
            if current.variants.count > 1 {
                let picker = Picker("方向", selection: Binding(
                    get: {
                        current.variants.first { $0.structureClass == target.structureClass }?
                            .structureClass ?? (opensLeft(target, current) ? current.variants[1].structureClass
                                                : current.defaultStructureClass)
                    },
                    set: { state.setStructure(topicId: target.id, structureClass: $0) })) {
                    ForEach(current.variants, id: \.structureClass) { Text($0.name).tag($0.structureClass) }
                }
                // More would make the inspector wider than it is.
                if current.variants.count > 3 {
                    picker.pickerStyle(.menu)
                } else {
                    picker.pickerStyle(.segmented).labelsHidden()
                }
            }
        }
    }
}

extension StructurePicker {
    /// Without a direction of its own, a branch goes away from the centre.
    private func opensLeft(_ target: Topic, _ current: StructureType) -> Bool {
        guard [.logic, .brace, .tree].contains(current), target.id != state.sheet.rootTopic.id,
              let frame = state.layout.frames[target.id],
              let parent = state.sheet.rootTopic.parent(of: target.id).flatMap({ state.layout.frames[$0.id] })
        else { return false }
        return frame.center.x < parent.center.x
    }
}

// MARK: - Pictures

struct ShapePicture: View {
    let shape: TopicShape

    var body: some View {
        Group {
            switch shape {
            case .none: Text("字").font(.system(size: 11))
            case .underline, .doubleUnderline:
                VStack(spacing: 2) {
                    Text("字").font(.system(size: 10))
                    Rectangle().frame(height: 1.2)
                    if shape == .doubleUnderline { Rectangle().frame(height: 1.2) }
                }
            default: TopicOutline(shape: shape, radius: 3).stroke(lineWidth: 1.2)
            }
        }
        .frame(width: [.circle, .star, .heart, .diamond].contains(shape) ? 17 : 24, height: 16)
        .foregroundStyle(.primary.opacity(0.75))
    }
}

struct LinePicture: View {
    let shape: LineStyle.Shape

    var body: some View {
        Group {
            if shape == .none {
                Image(systemName: "slash.circle").font(.system(size: 12))
            } else {
                Canvas { context, size in
                    let start = LayoutPoint(x: 1, y: size.height / 2)
                    for y in [CGFloat(1.5), size.height - 1.5] {
                        let end = LayoutPoint(x: size.width - 1, y: y)
                        let line = Connector(
                            fromId: "", toId: "", start: start,
                            control1: LayoutPoint(x: size.width / 2, y: start.y),
                            control2: LayoutPoint(x: size.width / 2, y: y), end: end)
                        context.stroke(Path(line.shaped(shape)) { CGPoint(x: $0.x, y: $0.y) },
                                       with: .foreground, lineWidth: 1.3)
                    }
                }
            }
        }
        .frame(width: 20, height: 18)
        .foregroundStyle(.primary.opacity(0.75))
    }
}

/// A small drawing of a structure, made by the real layout engine.
struct StructurePicture: View {
    let type: StructureType

    private struct Boxes: TopicMeasuring {
        func measure(_ topic: Topic) -> LayoutSize {
            LayoutSize(width: topic.title == "r" ? 46 : 34, height: topic.title == "r" ? 22 : 15)
        }
    }

    private static let layouts: [StructureType: LayoutResult] = Dictionary(
        uniqueKeysWithValues: StructureType.allCases.map { type in
            let nested = [.fishbone, .timeline, .treeTable, .matrix].contains(type)
            let count = [.orgChart, .logic, .brace].contains(type) ? 3 : type == .tree ? 3 : 4
            let children = (0..<count).map { _ in
                Topic(title: "c", children: nested ? [Topic(title: "g")] : [])
            }
            let root = Topic(id: "r", title: "r", children: children,
                             structureClass: type.defaultStructureClass)
            return (type, LayoutEngine().layout(sheet: Sheet(rootTopic: root), measurer: Boxes()))
        })

    var body: some View {
        Canvas { context, size in
            guard let layout = Self.layouts[type] else { return }
            let bounds = layout.bounds
            let scale = min(size.width / bounds.size.width, size.height / bounds.size.height)
            func place(_ point: LayoutPoint) -> CGPoint {
                CGPoint(x: size.width / 2 + (point.x - bounds.center.x) * scale,
                        y: size.height / 2 + (point.y - bounds.center.y) * scale)
            }
            func rect(_ frame: LayoutRect) -> CGRect {
                CGRect(origin: place(frame.origin),
                       size: CGSize(width: frame.size.width * scale, height: frame.size.height * scale))
            }
            for connector in layout.connectors {
                context.stroke(Path(connector, transform: place), with: .foreground, lineWidth: 1)
            }
            for box in layout.tableBoxes { context.stroke(Path(rect(box)), with: .foreground, lineWidth: 0.8) }
            for (id, frame) in layout.frames {
                if layout.cellTopicIds.contains(id) {
                    if id == "r" { context.fill(Path(rect(frame)), with: .style(.foreground.opacity(0.55))) }
                    context.stroke(Path(rect(frame)), with: .foreground, lineWidth: 0.8)
                } else {
                    context.fill(Path(roundedRect: rect(frame), cornerRadius: 1.5), with: .foreground)
                }
            }
        }
        .frame(width: 46, height: 30)
        .foregroundStyle(.primary.opacity(0.65))
    }
}
