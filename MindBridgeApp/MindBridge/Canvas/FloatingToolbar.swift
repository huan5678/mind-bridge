import MindBridgeCore
import SwiftUI

/// The tool capsule at the top of the canvas. The commands themselves are
/// in the menus as well; this is for the ones used all the time.
struct FloatingToolbar: View {
    @ObservedObject var state: DocumentState
    let present: (DocumentSheet) -> Void
    /// Labels under the icons, when there is room.
    var showsLabels = true

    private var hasTopic: Bool { state.selectedTopicId != nil }

    var body: some View {
        HStack(spacing: 2) {
            tool("arrow.uturn.backward", "復原", "復原（⌘Z）", state.canUndo) { state.undo() }
            tool("arrow.uturn.forward", "重做", "重做（⇧⌘Z）", state.canRedo) { state.redo() }
            divider
            tool("arrow.turn.down.right", "子主題", "新增子主題（Tab）", hasTopic) { state.addChild(to: nil) }
            tool("plus.rectangle", "同級", "新增同級主題（Return）", hasTopic) { state.addSibling(to: nil) }
            divider
            // These draw on the map, so only the map offers them.
            if state.viewMode == .canvas {
                tool("point.topleft.down.to.point.bottomright.curvepath", "關聯",
                     "關聯線（⇧⌘R）：選兩個主題，或點選另一端", hasTopic,
                     isOn: state.pendingRelationshipFromId != nil) { state.startRelationship() }
                tool("square.dashed", "外框", "替選取的主題加外框（⇧⌘B）", state.canAddRange) { state.addBoundary() }
                tool("curlybraces", "概要", "替選取的主題加概要（⌥⌘B）", state.canAddRange) { state.addSummary() }
                tool("text.bubble", "標註", "新增標註", hasTopic) { state.addCallout(to: nil) }
                divider
            }
            insertMenu
            tool("play.rectangle", "簡報", "開始簡報：每個分支一頁", true) { state.startPitch() }
            moreMenu
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 1)
    }

    private var divider: some View {
        Divider().frame(height: 20).padding(.horizontal, 4)
    }

    private func tool(_ icon: String, _ label: String, _ help: String, _ isEnabled: Bool,
                      isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { face(icon, label) }
            .buttonStyle(CapsuleIconButtonStyle(width: showsLabels ? 40 : 28,
                                                height: showsLabels ? 38 : 28))
            .foregroundStyle(isOn ? Color.accentColor : .primary)
            .disabled(!isEnabled)
            .help(help)
            .accessibilityLabel(label)
    }

    private func face(_ icon: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 14)).frame(height: 18)
            if showsLabels { Text(label).font(.system(size: 10)) }
        }
    }

    private var insertMenu: some View {
        menu("plus.circle", "插入", "插入圖片、附件、自由主題") {
            Button("圖片…") { state.chooseImage() }.disabled(!hasTopic)
            Button("附件…") { state.chooseAttachment() }.disabled(!hasTopic)
            Button("數學公式…") { state.editEquation() }.disabled(!hasTopic)
            Button("自由主題") { state.addFreeTopicInView() }.disabled(!state.canAddFreeTopic)
            if state.viewMode == .canvas {
                Button("專區") { state.addZone() }.disabled(!state.canAddFreeTopic)
                    .help("選取自由主題時會把它們圍起來")
            }
            Divider()
            Button("快速輸入…") { present(.quickEntry) }
            Button("腦力激盪…") { present(.brainstorm) }
        }
    }

    private var moreMenu: some View {
        menu("square.and.arrow.up", "輸出", "匯出、列印、專注模式") {
            Button("匯出…") { present(.export) }
            Button("列印…") { MapPrinter.print(state) }
            Divider()
            Button("專注模式") { state.toggleZen() }
        }
    }

    private func menu<Items: View>(_ icon: String, _ label: String, _ help: String,
                                   @ViewBuilder items: () -> Items) -> some View {
        Menu(content: items) { face(icon, label) }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(CapsuleIconButtonStyle(width: showsLabels ? 40 : 28,
                                                height: showsLabels ? 38 : 28))
            .fixedSize()
            .help(help)
            .accessibilityLabel(label)
    }
}
