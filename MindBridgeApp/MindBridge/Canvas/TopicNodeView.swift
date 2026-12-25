import SwiftUI
import MindBridgeCore

// Task progress/priority render from XMind markers; due date from
// Topic.taskInfo (core TaskInfo.swift).

/// Visual appearance of one topic node: fill/shape/font from the topic
/// style, label chips, marker/task badges, note/link icons, collapse
/// badge, and the inline title editor while editing.
struct TopicNodeView: View {
    @ObservedObject var state: DocumentState
    let topic: Topic
    let depth: Int
    let branchColor: Color
    let isSelected: Bool
    let isSearchHit: Bool
    let isCurrentHit: Bool
    let isDimmed: Bool
    let isDropTarget: Bool
    let scale: CGFloat
    var onEditFinished: () -> Void = {}

    @State private var draftTitle: String = ""
    @FocusState private var editorFocused: Bool

    private var isEditing: Bool { state.editingTopicId == topic.id }
    private var isRoot: Bool { depth == 0 }

    private var fillColor: Color {
        if let styled = Color(hex: topic.style?.fillColor) { return styled }
        if isRoot { return branchColor }
        if depth == 1 { return branchColor.opacity(0.85) }
        return Color(nsColor: .controlBackgroundColor)
    }

    private var textColor: Color {
        if let styled = Color(hex: topic.style?.textColor) { return styled }
        return depth <= 1 ? .white : .primary
    }

    private var fontSize: CGFloat {
        let base = topic.style?.fontSize ?? (isRoot ? 20 : depth == 1 ? 15 : 14)
        return CGFloat(base) * scale
    }

    private var font: Font {
        let weight: Font.Weight = (topic.style?.isBold ?? false) || depth <= 1
            ? .semibold : .regular
        if let family = topic.style?.fontFamily {
            return .custom(family, size: fontSize).weight(weight)
        }
        return .system(size: fontSize, weight: weight)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            nodeBody
            if !topic.children.isEmpty {
                collapseBadge
                    .offset(x: 8 * scale, y: 8 * scale)
            }
        }
        .opacity(isDimmed ? 0.25 : 1)
        .onChange(of: isEditing) { _, editing in
            if editing {
                draftTitle = topic.title
                editorFocused = true
            }
        }
    }

    private var nodeBody: some View {
        VStack(spacing: 3 * scale) {
            if isEditing {
                TextField("主題", text: $draftTitle)
                    .textFieldStyle(.plain)
                    .font(font)
                    .foregroundStyle(textColor)
                    .multilineTextAlignment(.center)
                    .focused($editorFocused)
                    .onSubmit { commitEdit() }
                    .onExitCommand { cancelEdit() }
            } else {
                Text(topic.title.isEmpty ? "未命名主題" : topic.title)
                    .font(font)
                    .foregroundStyle(textColor)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
            }
            if !topic.labels.isEmpty || !topic.markers.isEmpty
                || topic.taskInfo.dueDate != nil {
                badgeRow
            }
        }
        .padding(.horizontal, 12 * scale)
        .padding(.vertical, 7 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(fillColor))
        .overlay(shape.stroke(borderColor, lineWidth: borderWidth))
        .overlay(alignment: .topTrailing) { cornerIcons }
        .shadow(color: .black.opacity(isSelected ? 0.25 : 0.12),
                radius: (isSelected ? 6 : 3) * scale, y: 1)
    }

    private var borderColor: Color {
        if isDropTarget { return .green }
        if isCurrentHit { return .orange }
        if isSearchHit { return .yellow }
        if isSelected { return .accentColor }
        return branchColor.opacity(depth <= 1 ? 0 : 0.45)
    }

    private var borderWidth: CGFloat {
        (isSelected || isDropTarget || isCurrentHit ? 2.5 : 1.2) * scale
    }

    /// Shape from XMind shape-class; default rounded rect (root pill-ish).
    private var shape: AnyShape {
        let shapeClass = topic.style?.shapeClass?.lowercased() ?? ""
        if shapeClass.contains("ellipse") || shapeClass.contains("circle") {
            return AnyShape(Ellipse())
        }
        if shapeClass.contains("diamond") {
            return AnyShape(DiamondShape())
        }
        if shapeClass.contains("rect") && !shapeClass.contains("rounded") {
            return AnyShape(Rectangle())
        }
        return AnyShape(RoundedRectangle(cornerRadius: (isRoot ? 16 : 9) * scale))
    }

    private var badgeRow: some View {
        HStack(spacing: 4 * scale) {
            if let dueDate = topic.taskInfo.dueDate {
                HStack(spacing: 2 * scale) {
                    Image(systemName: "calendar")
                    Text(dueDate, format: .dateTime.month().day())
                }
                .font(.system(size: 10 * scale, weight: .medium))
                .foregroundStyle(dueDate < Date() ? Color.red : Color.secondary)
            }
            ForEach(topic.markers, id: \.markerId) { marker in
                markerBadge(marker.markerId)
            }
            ForEach(topic.labels, id: \.title) { label in
                Text(label.title)
                    .font(.system(size: 10 * scale, weight: .medium))
                    .foregroundStyle(depth <= 1 ? Color.white : branchColor)
                    .padding(.horizontal, 6 * scale)
                    .padding(.vertical, 1.5 * scale)
                    .background(Capsule().fill(
                        depth <= 1 ? Color.white.opacity(0.25)
                                   : branchColor.opacity(0.15)))
            }
        }
    }

    @ViewBuilder
    private func markerBadge(_ markerId: String) -> some View {
        let size = 12 * scale
        if markerId.hasPrefix("priority-") {
            let number = markerId.dropFirst("priority-".count)
            HStack(spacing: 1) {
                Image(systemName: "flag.fill")
                Text(number).font(.system(size: 9 * scale, weight: .bold))
            }
            .font(.system(size: size))
            .foregroundStyle(.red)
        } else if markerId.hasPrefix("task-") {
            Image(systemName: taskIcon(markerId))
                .font(.system(size: size))
                .foregroundStyle(.green)
        } else if markerId.hasPrefix("star") {
            Image(systemName: "star.fill")
                .font(.system(size: size))
                .foregroundStyle(.yellow)
        } else if markerId.hasPrefix("flag") {
            Image(systemName: "flag.fill")
                .font(.system(size: size))
                .foregroundStyle(.orange)
        } else {
            Image(systemName: "tag.fill")
                .font(.system(size: size))
                .foregroundStyle(.secondary)
        }
    }

    private func taskIcon(_ markerId: String) -> String {
        switch markerId {
        case "task-done": return "checkmark.circle.fill"
        case "task-half": return "circle.lefthalf.filled"
        case "task-3quar": return "circle.fill" // TODO-VERIFY marker ids
        default: return "circle"
        }
    }

    @ViewBuilder
    private var cornerIcons: some View {
        HStack(spacing: 2 * scale) {
            if topic.note != nil {
                Image(systemName: "note.text")
            }
            if topic.href != nil {
                Image(systemName: topic.topicLink != nil
                      ? "arrowshape.turn.up.right.circle" : "link")
            }
        }
        .font(.system(size: 10 * scale))
        .foregroundStyle(textColor.opacity(0.75))
        .padding(4 * scale)
    }

    private var collapseBadge: some View {
        Button {
            state.toggleCollapse(topicId: topic.id)
        } label: {
            Text(topic.collapsed ? "+\(descendantCount)" : "−")
                .font(.system(size: 10 * scale, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5 * scale)
                .frame(minWidth: 18 * scale, minHeight: 18 * scale)
                .background(Capsule().fill(branchColor))
                .overlay(Capsule().stroke(Color.white, lineWidth: 1.5 * scale))
        }
        .buttonStyle(.plain)
        .help(topic.collapsed ? "展開分支" : "摺疊分支")
    }

    private var descendantCount: Int {
        var count = 0
        topic.children.forEach { $0.walk { _ in count += 1 } }
        return count
    }

    private func commitEdit() {
        state.rename(topicId: topic.id, title: draftTitle)
        state.editingTopicId = nil
        onEditFinished()
    }

    private func cancelEdit() {
        state.editingTopicId = nil
        onEditFinished()
    }
}

struct DiamondShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}
