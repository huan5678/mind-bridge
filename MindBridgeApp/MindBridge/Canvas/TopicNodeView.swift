import MindBridgeCore
import SwiftUI

/// A topic on the canvas: its look plus selection, folding, editing in
/// place and the width handle.
struct TopicNodeView: View {
    @ObservedObject var state: DocumentState
    let topic: Topic
    let style: ResolvedStyle
    let isSelected: Bool
    let isPrimary: Bool
    let isSearchHit: Bool
    let isCurrentHit: Bool
    let isDimmed: Bool
    let isDropTarget: Bool
    let isCell: Bool
    /// Children are on the left, so the folding button goes there.
    let opensLeft: Bool
    let opensDown: Bool
    let scale: CGFloat
    var onEditFinished: () -> Void = {}
    var onActivate: () -> Void = {}

    /// The title being edited, with its formatting.
    @State private var draft: [TitleRun] = []
    /// `restoreCount` when the editing began.
    @State private var restoreCount = 0
    @State private var isHovering = false
    @State private var isOverFold = false
    @State private var widthAtDragStart: Double?

    private var isEditing: Bool { state.editingTopicId == topic.id }

    var body: some View {
        TopicContentView(topic: topic, style: style,
                         image: TopicImages.shared.image(topic, in: state.workbook.extraEntries),
                         isCell: isCell, scale: scale, showsTitle: !isEditing)
            // Here, not around everything: the buttons beside the topic
            // have to take clicks as well.
            .contentShape(Rectangle())
            .overlay { ring }
            .overlay(alignment: opensDown ? .bottom : opensLeft ? .leading : .trailing) {
                if !topic.children.isEmpty, topic.id != state.visibleRootId {
                    foldButton
                } else if topic.children.isEmpty, isPrimary, !isEditing, !isCell {
                    addButton
                }
            }
            .overlay(alignment: .trailing) {
                if isPrimary, !isCell, !isEditing { widthHandle }
            }
            // Where the title is, not over the image and the task card.
            .overlayPreferenceValue(TopicTitleBounds.self) { bounds in
                if isEditing {
                    GeometryReader { geometry in
                        let title = bounds.map { geometry[$0] } ?? geometry.frame(in: .local)
                        editor.position(x: title.midX, y: title.midY)
                    }
                }
            }
            .opacity(isDimmed ? 0.25 : 1)
            .onHover { isHovering = $0 }
            // `initial`: a topic added with Tab / Enter appears already editing.
            .onChange(of: isEditing, initial: true) { wasEditing, editing in
                if editing {
                    draft = titleRuns
                    restoreCount = state.restoreCount
                } else if wasEditing {
                    // Every way out keeps the text (Enter, Tab, clicking
                    // elsewhere); Esc resets the draft first.
                    rename()
                }
            }
            .accessibilityElement(children: isEditing ? .contain : .ignore)
            .accessibilityLabel(topic.title.isEmpty ? "沒有文字的主題" : topic.title)
            .accessibilityValue(topic.children.isEmpty ? ""
                                : "\(topic.children.count) 個子主題，\(topic.collapsed ? "已摺疊" : "已展開")")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { onActivate() }
            .accessibilityAction(named: "編輯文字") {
                state.select(topicId: topic.id)
                state.editingTopicId = topic.id
            }
            .accessibilityAction(named: topic.collapsed ? "展開" : "摺疊") {
                state.toggleCollapse(topicId: topic.id)
            }
    }

    // MARK: Selection

    @ViewBuilder private var ring: some View {
        let color: Color? = isDropTarget ? .green : isCurrentHit ? .orange
            : isSelected ? .accentColor : isSearchHit ? .yellow : nil
        if let color {
            // Set off from the topic: on a filled branch a border alone
            // would be blue on blue.
            RoundedRectangle(cornerRadius: isCell ? 0 : (style.depth == 0 ? 15 : 11) * scale)
                .stroke(color, lineWidth: max(1.5, 2 * scale))
                .padding((isCell ? 2 : -4) * scale)
        }
    }

    // MARK: Folding

    private var foldButton: some View {
        // Clear of the topic, and of the width handle when that is there.
        let gap = isCell ? -11 * scale : isPrimary && !opensLeft && !opensDown ? 11 : 3 * scale
        let count = topic.collapsed ? "\(descendantCount)" : "−"
        let height = 15 * scale, width = max(height, (6.4 * CGFloat(count.count) + 8) * scale)
        // Shown when wanted; a folded branch always shows its count.
        let isShown = topic.collapsed || isSelected || isHovering || isOverFold
        return Button {
            state.toggleCollapse(topicId: topic.id)
        } label: {
            Text(count)
                .font(.system(size: 9.5 * scale, weight: .bold))
                .foregroundStyle(topic.collapsed
                    ? Color(hex: HexColor.contrastingTextColor(forFill: style.branchColor)) ?? .white : tint)
                .frame(width: width, height: height)
                .background(Capsule().fill(topic.collapsed ? tint
                                           : Color(hex: state.styles.background)
                                               ?? Color(nsColor: .windowBackgroundColor)))
                .overlay(Capsule().stroke(tint, lineWidth: 1.2 * scale))
                // Only the picture: the button is there for the pointer
                // before it shows.
                .opacity(isShown ? 1 : 0.011)
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        // Just outside the edge it is aligned with.
        .offset(x: opensDown ? 0 : opensLeft ? -(width + gap) : width + gap,
                y: opensDown ? height + gap : 0)
        .onHover { isOverFold = $0 }
        .animation(.easeOut(duration: 0.12), value: isShown)
        .help(topic.collapsed ? "展開分支（⌘/）" : "摺疊分支（⌘/）")
        .accessibilityLabel(topic.collapsed ? "展開 \(topic.title)" : "摺疊 \(topic.title)")
    }

    /// Where the first child will be.
    private var addButton: some View {
        let distance = 24.0
        return Button { state.addChild(to: topic.id) } label: {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor))
                .contentShape(Circle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .offset(x: opensDown ? 0 : opensLeft ? -distance : distance, y: opensDown ? distance : 0)
        .help("新增子主題（Tab）")
        .accessibilityLabel("新增子主題")
    }

    private var tint: Color { Color(hex: style.branchColor) ?? .accentColor }

    private var descendantCount: Int {
        var count = -1
        topic.walk { _ in count += 1 }
        return count
    }

    // MARK: Width

    private var widthHandle: some View {
        Capsule().fill(Color.accentColor)
            .frame(width: 4, height: max(12, 14 * scale))
            .contentShape(Rectangle().inset(by: -5))
            .offset(x: 6 * scale)
            .onContinuousHover { phase in
                if case .active = phase { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
            }
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = widthAtDragStart
                        ?? state.layout.frames[topic.id]?.size.width ?? 100
                    if widthAtDragStart == nil { widthAtDragStart = start }
                    // Both sides move for a centred root, one side otherwise.
                    let factor = style.depth == 0 ? 2.0 : 1
                    state.previewWidth(topicId: topic.id,
                                       start + value.translation.width / scale * factor)
                }
                .onEnded { _ in
                    widthAtDragStart = nil
                    state.commitWidth(topicId: topic.id)
                })
            .help("拖曳調整寬度，雙擊恢復自動")
            .onTapGesture(count: 2) { state.resetWidth(topicId: topic.id) }
            .accessibilityHidden(true)
    }

    // MARK: Editing

    private var titleRuns: [TitleRun] {
        topic.titleRuns.isEmpty ? [TitleRun(text: topic.title)].merged : topic.titleRuns.merged
    }

    private func rename() {
        guard draft != titleRuns, restoreCount == state.restoreCount else { return }
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        state.mutateSheet("編輯文字") { sheet in
            sheet.rootTopic.update(id: topic.id) { topic in
                topic.setTitle(text)
                topic.titleRuns = draft.replacingText(with: topic.title)
            }
        }
    }

    private var editor: some View {
        TitleEditor(state: state, runs: titleRuns, style: style, scale: scale) { draft = $0 } onCommand: { command in
            // Also called when the editor goes because another topic is edited.
            guard isEditing else { return }
            if command == .save { return rename() }
            if command == .cancel { draft = titleRuns }
            endEdit()
            // Tab goes on to a child, as it does without editing.
            if command == .addChild { DispatchQueue.main.async { state.addChild(to: topic.id) } }
        }
            .overlay(alignment: style.alignment == "left" ? .leading
                     : style.alignment == "right" ? .trailing : .center) {
                if draft.isEmpty { Text("輸入文字").foregroundStyle(.tertiary).allowsHitTesting(false) }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            // Grows with the text; the topic itself follows afterwards.
            .fixedSize()
            .background(Color(hex: style.fill) ?? Color(hex: state.styles.background)
                            ?? Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.accentColor, lineWidth: 2))
    }

    private func endEdit() {
        state.titleEditor = nil
        state.editingTopicId = nil
        onEditFinished()
    }
}
