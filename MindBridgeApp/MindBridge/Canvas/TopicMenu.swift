import MindBridgeCore
import SwiftUI

/// Right-click menu of a topic.
struct TopicMenu: View {
    @ObservedObject var state: DocumentState
    let topic: Topic

    /// The menu acts on the clicked topic, or on the whole selection when
    /// the topic is part of it.
    private func on(_ action: @escaping () -> Void) -> () -> Void {
        {
            if !state.isSelected(topic.id) { state.select(topicId: topic.id) }
            action()
        }
    }

    private var isRoot: Bool { topic.id == state.visibleRootId }

    var body: some View {
        Button("編輯文字", action: on { state.editingTopicId = topic.id })
        Menu("新增") {
            Button("子主題", action: on { state.addChild(to: topic.id) })
            Button("同級主題", action: on { state.addSibling(to: topic.id) }).disabled(isRoot)
            Button("父主題", action: on { state.addParent(to: topic.id) }).disabled(isRoot)
            Divider()
            Button("標註", action: on { state.addCallout(to: topic.id) })
            Button("外框", action: on { state.addBoundary() }).disabled(isRoot)
            Button("概要", action: on { state.addSummary() }).disabled(isRoot)
            Button("關聯線", action: on { state.startRelationship() })
            Divider()
            Button("圖片…", action: on { state.chooseImage() })
            Button("附件…", action: on { state.chooseAttachment() })
            if topic.equation == nil { Button("數學公式…", action: on { state.editEquation() }) }
        }
        if topic.equation != nil { Button("編輯公式…", action: on { state.editEquation() }) }
        if topic.href != nil {
            Button(topic.topicLink != nil ? "前往連結的主題" : "開啟連結") {
                state.openLink(of: topic.id)
            }
        }
        Divider()
        Button("剪下", action: on { state.cutSelected() }).disabled(isRoot)
        Button("拷貝", action: on { state.copySelected() })
        Button("貼上", action: on { state.paste() })
        Button("製作副本", action: on { state.duplicateSelected() }).disabled(isRoot)
        Button("拷貝樣式", action: on { state.copyStyle() })
        Button("貼上樣式", action: on { state.pasteStyle() }).disabled(state.copiedStyle == nil)
        Divider()
        if !topic.children.isEmpty {
            Menu("結構") {
                ForEach(StructureType.allCases, id: \.self) { type in
                    Button(type.displayName, action: on { state.setStructure(topicId: topic.id, type) })
                }
            }
            Button(topic.collapsed ? "展開分支" : "摺疊分支") {
                state.toggleCollapse(topicId: topic.id)
            }
            .disabled(isRoot)
            if !isRoot { Button("僅顯示此分支") { state.focus(on: topic.id) } }
        }
        Button("從此主題新增圖面") { state.addSheet(from: topic) }
        Divider()
        if !isRoot, !topic.children.isEmpty {
            Button("僅刪除此主題（保留子主題）", action: on { state.deleteKeepingChildren() })
        }
        Button("刪除", role: .destructive, action: on { state.deleteSelected() }).disabled(isRoot)
    }
}

extension StructureType {
    var displayName: String {
        switch self {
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
}

/// Icon buttons in the floating capsules: quiet, with a hover shape.
struct CapsuleIconButtonStyle: ButtonStyle {
    var width: CGFloat = 26
    var height: CGFloat = 24
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: width, minHeight: height)
            .background(Color.primary.opacity(configuration.isPressed ? 0.14 : isHovering ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.35)
            .onHover { isHovering = $0 && isEnabled }
    }
}
