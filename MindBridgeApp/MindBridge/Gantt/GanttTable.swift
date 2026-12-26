import SwiftUI
import MindBridgeCore

/// Columns of the table that fit a width; the name takes what is left.
struct GanttColumns {
    let assignee: CGFloat
    let dates: CGFloat
    let progress: CGFloat = 44

    init(tableWidth: CGFloat) {
        assignee = tableWidth >= 300 ? 60 : 0
        dates = tableWidth >= 240 ? 48 : 0
    }
}

struct GanttTableHeader: View {
    let columns: GanttColumns

    var body: some View {
        HStack(spacing: 0) {
            Text("主題")
                .padding(.leading, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            if columns.assignee > 0 { title("負責人", columns.assignee, .leading) }
            if columns.dates > 0 {
                title("開始", columns.dates, .trailing)
                title("截止", columns.dates, .trailing)
            }
            title("進度", columns.progress, .trailing)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.trailing, 8)
        // In line with the lower row of the timeline header.
        .frame(height: GanttStyle.headerHeight / 2)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func title(_ text: String, _ width: CGFloat, _ alignment: Alignment) -> some View {
        Text(text).padding(.horizontal, 4).frame(width: width, alignment: alignment)
    }
}

struct GanttTableRow: View {
    let row: GanttRow
    let data: GanttTaskData
    let editor: GanttEditor
    let columns: GanttColumns
    let today: Int
    let isSelected: Bool
    let isRenaming: Bool
    let toggle: () -> Void
    let focus: () -> Void

    private enum Field { case assignee, start, due, progress }
    @State private var editing: Field?

    private var info: TaskInfo { data.info }
    private var span: TaskSpan? { data.span }
    private var isSummary: Bool { data.isSummary }

    var body: some View {
        HStack(spacing: 0) {
            nameCell
            if columns.assignee > 0 { assigneeCell }
            if columns.dates > 0 {
                dateCell(.start, title: "開始日期", day: span?.start)
                dateCell(.due, title: "截止日期", day: span?.due)
            }
            progressCell
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.trailing, 8)
        .frame(height: GanttStyle.rowHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select() {
        editor.state.select(topicId: row.id)
        focus()
    }

    private var summary: String {
        var parts = [row.displayTitle]
        if let span {
            parts.append("\(GanttDates.long(span.start))到\(GanttDates.long(span.due))")
        } else {
            parts.append("沒有日期")
        }
        if let progress = data.progress { parts.append("進度 \(progress)%") }
        if !info.assigneeText.isEmpty { parts.append("負責人 \(info.assigneeText)") }
        return parts.joined(separator: "，")
    }

    // MARK: Cells

    private var nameCell: some View {
        HStack(spacing: 4) {
            Group {
                if row.hasChildren {
                    Button(action: toggle) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(row.isCollapsed ? 0 : 90))
                            .frame(width: 16, height: GanttStyle.rowHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(row.isCollapsed ? "展開分支" : "摺疊分支")
                } else {
                    Color.clear.frame(width: 16, height: 1)
                }
            }
            nameContent
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 8 + CGFloat(min(row.depth, 8)) * 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    @ViewBuilder
    private var nameContent: some View {
        if isRenaming {
            GanttTextEditor(label: "主題名稱", text: row.title) { text in
                if let text { editor.rename(row.id, text) }
                if editor.state.editingTopicId == row.id {
                    editor.state.editingTopicId = nil
                }
                focus()
            }
        } else {
            HStack(spacing: 4) {
                if info.isMilestone {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(row.color)
                        .help("里程碑")
                        .accessibilityLabel("里程碑")
                }
                Text(row.displayTitle)
                    .fontWeight(row.depth == 0 || isSummary ? .semibold : .regular)
                    .foregroundStyle(row.title.isEmpty ? .secondary : .primary)
                    .truncationMode(.tail)
                    .help(row.displayTitle)
            }
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { editor.state.editingTopicId = row.id }
            .simultaneousGesture(TapGesture().onEnded(select))
            .accessibilityAction(named: "重新命名") {
                editor.state.editingTopicId = row.id
            }
        }
    }

    private var assigneeCell: some View {
        cell(.assignee, label: "負責人", value: info.assigneeText, width: columns.assignee,
             alignment: .leading, isEditable: true) {
            GanttTextEditor(label: "負責人", text: info.assignee ?? "") { text in
                if let text { editor.setAssignee(row.id, text) }
                endEditing()
            }
        }
    }

    private var progressCell: some View {
        let progress = data.progress
        return cell(.progress, label: "進度", value: progress.map { "\($0)%" } ?? "",
                    width: columns.progress, alignment: .trailing, isEditable: !isSummary) {
            GanttTextEditor(label: "進度", text: progress.map(String.init) ?? "") { text in
                if let text { editor.setProgress(row.id, text) }
                endEditing()
            }
        }
    }

    private func dateCell(_ field: Field, title: String, day: Int?) -> some View {
        let isOverdue = field == .due && !isSummary && (day ?? today) < today
            && info.effectiveProgress < 100
        return cell(field, label: title,
                    value: day.map { GanttDates.short($0, today: today) } ?? "",
                    width: columns.dates, alignment: .trailing, isEditable: !isSummary,
                    tint: isOverdue ? .red : nil,
                    help: isOverdue ? "已逾期" : day.map(GanttDates.long)) { EmptyView() }
            .popover(isPresented: Binding(
                get: { editing == field }, set: { if !$0 { endEditing() } })) {
                GanttDatePopover(title: title, day: day ?? today, canClear: day != nil) { day in
                    if let day {
                        editor.setDate(day, isDue: field == .due, row.id)
                    } else {
                        editor.clearDates(row.id)
                    }
                    endEditing()
                }
            }
    }

    private func endEditing() {
        editing = nil
        focus()
    }

    /// The first click selects the row and the next one opens the editor, the
    /// way Finder and other tables behave.
    @ViewBuilder
    private func cell<Editor: View>(_ field: Field, label: String, value: String,
                                    width: CGFloat, alignment: Alignment, isEditable: Bool,
                                    tint: Color? = nil, help: String? = nil,
                                    @ViewBuilder editor content: () -> Editor) -> some View {
        if editing == field, field == .assignee || field == .progress {
            content().frame(width: width)
        } else {
            GanttValueCell(value: value, alignment: alignment, tint: tint,
                           isDimmed: !isEditable, showsHint: isEditable && isSelected)
                .frame(width: width)
                .contentShape(Rectangle())
                .onTapGesture {
                    if isEditable, isSelected { editing = field } else { select() }
                }
                .help(help ?? (isEditable ? "按一下以編輯\(label)" : value))
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityValue(value.isEmpty ? "未設定" : value)
                .accessibilityAddTraits(isEditable ? .isButton : [])
                .accessibilityActions {
                    if isEditable { Button("編輯\(label)") { editing = field } }
                }
        }
    }
}

private struct GanttValueCell: View {
    let value: String
    let alignment: Alignment
    let tint: Color?
    let isDimmed: Bool
    let showsHint: Bool
    @State private var isHovered = false

    var body: some View {
        Text(value.isEmpty && showsHint ? "–" : value)
            .monospacedDigit()
            .font(.system(size: 11))
            .foregroundStyle(tint.map(AnyShapeStyle.init)
                ?? AnyShapeStyle(isDimmed || value.isEmpty ? .secondary : .primary))
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .background {
                if isHovered, showsHint {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(.quaternary)
                        .padding(.vertical, 4)
                }
            }
            .onHover { isHovered = $0 }
    }
}

/// Inline text field: Return or leaving it commits, Esc gives nil.
private struct GanttTextEditor: View {
    let label: String
    let text: String
    let onEnd: (String?) -> Void
    @State private var draft = ""
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $draft)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 4)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor))
            .focused($isFocused)
            .onAppear {
                draft = text
                DispatchQueue.main.async { isFocused = true }
            }
            .onSubmit { end(draft) }
            .onExitCommand { end(nil) }
            .onChange(of: isFocused) { _, focused in if !focused { end(draft) } }
            // Selecting another row or scrolling away removes the field first.
            .onDisappear { end(draft) }
            .accessibilityLabel(label)
    }

    private func end(_ result: String?) {
        guard !isDone else { return }
        isDone = true
        onEnd(result)
    }
}

private struct GanttDatePopover: View {
    let title: String
    let day: Int
    let canClear: Bool
    /// nil clears the dates.
    let onPick: (Int?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            DatePicker(title, selection: Binding(
                get: { TaskCalendar().startDate(of: day) },
                set: { onPick(TaskCalendar().day(of: $0)) }
            ), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .environment(\.locale, Locale(identifier: "zh_TW"))
            if canClear {
                Button("清除日期") { onPick(nil) }
            }
        }
        .padding(12)
    }
}
