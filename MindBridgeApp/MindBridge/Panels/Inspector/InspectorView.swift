import MindBridgeCore
import SwiftUI

/// Right-hand column. What it shows follows the selection, as in Xmind:
/// a selected object has its settings here, and only while nothing is
/// selected does the column belong to the whole sheet.
struct InspectorView: View {
    @ObservedObject var state: DocumentState

    var body: some View {
        VStack(spacing: 0) {
            tabs
            Divider()
            page
        }
        .onChange(of: state.viewMode) { _, mode in
            if mode == .gantt, state.selectedTopicId != nil { state.open(tab: .task) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .controlSize(.regular)
    }

    /// Not a segmented picker: that cannot grey out single segments.
    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.offered, id: \.self) { tab in
                let isOn = state.inspectorTab == tab
                Button { state.open(tab: tab) } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background {
                            if isOn {
                                Capsule().fill(Color(nsColor: .controlColor))
                                    .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!state.offers(tab: tab))
                .help(!state.offers(tab: tab) ? "先在畫布上點選主題"
                      : tab == .sheet ? "整張圖面的設定（點畫布空白處也會到這裡）" : tab.rawValue)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("檢視器分頁")
    }

    @ViewBuilder private var page: some View {
        let topic = state.selectedTopicId.flatMap(state.topic)
        switch (state.inspectorTab, state.selectedMark, topic) {
        case (.ai, _, _): AIPanelView(state: state)
        case (.style, .relationship(let id), _): scroll {
            title("關聯線", icon: "arrow.triangle.swap")
            RelationshipPanel(state: state, id: id)
        }
        case (.style, .boundary(let owner, let id), _): scroll {
            title("外框", icon: "square.dashed")
            BoundaryPanel(state: state, ownerId: owner, id: id)
        }
        case (.style, .zone(let id), _): scroll {
            title("專區", icon: "rectangle.inset.filled")
            ZonePanel(state: state, id: id)
        }
        case (.style, nil, let topic?): scroll {
            SummaryRangeSection(state: state, topicId: topic.id)
            StylePanel(state: state, topic: topic)
        }
        case (.content, _, let topic?): scroll { ContentPanel(state: state, topic: topic).id(topic.id) }
        case (.task, _, let topic?): scroll { TaskPanel(state: state, topic: topic).id(topic.id) }
        default: scroll { SheetPanel(state: state) }
        }
    }

    private func title(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.headline)
    }

    private func scroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20, content: content)
                .padding(12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Building blocks

struct InspectorSection<Content: View, Accessory: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let accessory: Accessory

    init(_ title: String, @ViewBuilder content: () -> Content,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                accessory.font(.system(size: 12)).buttonStyle(.link)
            }
            content
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Label on the left, control on the right edge.
struct InspectorRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            content
        }
        .frame(minHeight: 24)
    }
}

/// Slider that reports one value when it is let go, so that a drag is one
/// undo step.
struct CommitSlider: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let commit: (Double) -> Void
    @State private var draft: Double?
    @State private var isDragging = false

    init(_ label: String, value: Double, in range: ClosedRange<Double>, step: Double = 1,
         unit: String = "", commit: @escaping (Double) -> Void) {
        self.label = label
        self.value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.commit = commit
    }

    var body: some View {
        Slider(value: Binding(get: { min(max(draft ?? value, range.lowerBound), range.upperBound) },
                              set: { draft = $0; if !isDragging { send() } }),
               in: range) { dragging in
            isDragging = dragging
            if !dragging { send() }
        }
        .accessibilityLabel(label)
        Text("\(Int(rounded(draft ?? value)))\(unit)").monospacedDigit()
            .frame(width: 40, alignment: .trailing)
    }

    private func rounded(_ value: Double) -> Double { (value / step).rounded() * step }

    private func send() {
        guard let draft else { return }
        self.draft = nil
        if rounded(draft) != value { commit(rounded(draft)) }
    }
}

/// A colour well with a palette, "automatic" and, where it makes sense,
/// "none".
struct ColorField: View {
    /// Colour in effect; nil when there is none.
    let shown: String?
    /// Whether it was set by hand.
    let isCustom: Bool
    var allowsNone = false
    var label: String
    /// nil = automatic, "none" = no colour.
    let onPick: (String?) -> Void
    @State private var isOpen = false
    @State private var mixing: Color?
    @State private var mixed: Task<Void, Never>?

    static let swatches = [
        "#FFFFFF", "#E9ECEF", "#ADB5BD", "#495057", "#212529", "#F8D7DA", "#FFE5D0", "#FFF3CD",
        "#D1E7DD", "#CFE2FF", "#E2D9F3", "#E5484D", "#F08C2E", "#E8B400", "#3FA66A", "#2FA7A0",
        "#3B82F6", "#5B5BD6", "#8E5BD0", "#D6568C", "#9B2C2C", "#8A5A2B", "#1F6F54", "#1F3C88",
    ]

    var body: some View {
        Button { isOpen.toggle() } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color(hex: shown) ?? .clear)
                if shown == nil {
                    // Diagonal stroke for "no colour".
                    Path { $0.move(to: CGPoint(x: 4, y: 18)); $0.addLine(to: CGPoint(x: 40, y: 4)) }
                        .stroke(Color.red.opacity(0.7), lineWidth: 1.5)
                }
                RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.2))
            }
            .frame(width: 44, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(shown ?? "無")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { palette }
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 6), count: 6),
                      spacing: 6) {
                ForEach(Self.swatches, id: \.self) { hex in
                    Button { onPick(hex) } label: {
                        Circle().fill(Color(hex: hex)!)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
                            .padding(shown?.caseInsensitiveCompare(hex) == .orderedSame ? 3 : 0)
                            .overlay {
                                if shown?.caseInsensitiveCompare(hex) == .orderedSame {
                                    Circle().strokeBorder(Color.accentColor, lineWidth: 2)
                                }
                            }
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(hex)
                }
            }
            Divider()
            ColorPicker("自訂顏色", selection: Binding(
                get: { mixing ?? Color(hex: shown) ?? .white },
                set: { color in
                    // The colour panel reports every step of a drag; one
                    // change, and one undo, once it rests.
                    mixing = color
                    mixed?.cancel()
                    mixed = Task {
                        try? await Task.sleep(for: .seconds(0.3))
                        guard !Task.isCancelled else { return }
                        onPick(color.hexString)
                        mixing = nil
                    }
                }), supportsOpacity: false)
            HStack {
                Button("自動") { onPick(nil); isOpen = false }.disabled(!isCustom)
                    .help("使用配色主題的顏色")
                if allowsNone { Button("無") { onPick("none"); isOpen = false } }
            }
        }
        .padding(12)
        .frame(width: 204)
    }
}

/// Grid of picture buttons, one of them on.
struct OptionGrid<Item: Hashable, Picture: View>: View {
    let items: [Item]
    var columns = 5
    let isOn: (Item) -> Bool
    let name: (Item) -> String
    var showsNames = false
    let onPick: (Item) -> Void
    @ViewBuilder let picture: (Item) -> Picture

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns),
                  spacing: 6) {
            ForEach(items, id: \.self) { item in
                Button { onPick(item) } label: {
                    VStack(spacing: 4) {
                        picture(item)
                        if showsNames { Text(name(item)).font(.system(size: 11)).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .padding(.vertical, showsNames ? 6 : 0)
                    .background(isOn(item) ? Color.accentColor.opacity(0.14)
                                : Color.primary.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        if isOn(item) {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(name(item))
                .accessibilityLabel(name(item))
                .accessibilityAddTraits(isOn(item) ? .isSelected : [])
            }
        }
    }
}

/// Wraps its children onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                       cache: inout ()) {
        for (subview, point) in zip(subviews, arrange(subviews, width: bounds.width).points) {
            subview.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: min(widest, width), height: y + line), points)
    }
}
