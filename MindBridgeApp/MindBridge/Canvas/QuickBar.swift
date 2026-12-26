import MindBridgeCore
import SwiftUI

/// What one does most with a topic, next to the one that was clicked.
/// Everything here is in the menus and the inspector as well.
struct QuickBar: View {
    @ObservedObject var state: DocumentState
    let topic: Topic
    @State private var showsMarkers = false

    static let width: CGFloat = 300

    var body: some View {
        HStack(spacing: 2) {
            button("arrow.turn.down.right", "新增子主題（Tab）") { state.addChild(to: topic.id) }
            Divider().frame(height: 18).padding(.horizontal, 2)
            button("flag", "標記") { showsMarkers.toggle() }
                .popover(isPresented: $showsMarkers, arrowEdge: .bottom) { markers }
            button("tag", "標籤（⇧⌘L）") { state.show(field: .label) }
            button("text.alignleft", "備註（⇧⌘N）") { state.show(field: .note) }
            button("link", "連結（⌘K）") { state.show(field: .link) }
            button("photo", "圖片（⇧⌘I）") { state.chooseImage() }
            button("checklist", "待辦（⌥⌘T）") { state.toggleTodo() }
            Divider().frame(height: 18).padding(.horizontal, 2)
            button("paintbrush", "樣式") { state.open(tab: .style) }
            if AIAssistant.isOffered {
                button("text.badge.plus", "AI（⌘J）") { state.open(tab: .ai) }
            }
        }
        .buttonStyle(CapsuleIconButtonStyle(width: 28, height: 28))
        .padding(4)
        .fixedSize()
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主題快捷列")
    }

    private func button(_ icon: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }.help(name).accessibilityLabel(name)
    }

    private var markers: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(MarkerCatalog.groups.prefix(5)) { group in
                HStack(spacing: 4) {
                    ForEach(group.ids.prefix(9), id: \.self) { id in
                        let isOn = topic.markers.contains { $0.markerId == id }
                        Button { state.toggleMarker(id) } label: {
                            MarkerBadge(id: id, size: 18).padding(4)
                                .background(isOn ? Color.accentColor.opacity(0.2) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(MarkerCatalog.name(id))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
            Button("更多標記與貼圖…") {
                showsMarkers = false
                state.open(tab: .content)
            }
            .buttonStyle(.link)
        }
        .padding(12)
    }
}
