import MindBridgeCore
import SwiftUI

/// Task fields of a topic; the Gantt chart shows the same data.
struct TaskPanel: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var state: DocumentState
    let topic: Topic
    @State private var isChoosing = false
    @AppStorage(Prefs.showsTaskCard.key) private var showsTaskCard = Prefs.showsTaskCard.defaultValue

    private var info: TaskInfo { topic.taskInfo }

    private func change(_ label: String, _ change: @escaping (inout TaskInfo) -> Void) {
        state.updateSelected(label, for: topic.id) { topic in
            var info = topic.taskInfo
            change(&info)
            topic.taskInfo = info
        }
    }

    var body: some View {
        InspectorSection("狀態") {
            InspectorRow("優先級") {
                Picker("優先級", selection: Binding(
                    get: { info.priority }, set: { value in change("變更優先級") { $0.priority = value } })) {
                    Text("無").tag(Int?.none)
                    ForEach(1...9, id: \.self) { Text("\($0)").tag(Optional($0)) }
                }
                .labelsHidden().frame(width: 84)
            }
            InspectorRow("進度") {
                CommitSlider("進度", value: Double(info.progress ?? 0), in: 0...100, step: 5, unit: "%") {
                    value in change("變更進度") { $0.progress = Int(value) }
                }
            }
            Toggle("里程碑", isOn: Binding(
                get: { info.isMilestone }, set: { value in change("變更里程碑") { $0.isMilestone = value } }))
                .toggleStyle(.checkbox)
        }
        InspectorSection("時間") {
            date("開始", \.startDate)
            date("截止", \.dueDate)
            if let days = info.durationInDays() {
                InspectorRow("工期") { Text("\(days) 天").foregroundStyle(.secondary) }
            }
        }
        Toggle("在主題上顯示日期、進度與負責人", isOn: Binding(
            get: { showsTaskCard }, set: { showsTaskCard = $0; state.relayout() }))
            .toggleStyle(.checkbox)
        InspectorSection("負責人") {
            CommittedField("名字", text: info.assignee ?? "") { name in
                let name = name.trimmingCharacters(in: .whitespaces)
                change("變更負責人") { $0.assignee = name.isEmpty ? nil : name }
            }
            let others = assignees
            if !others.isEmpty {
                FlowLayout {
                    ForEach(others, id: \.self) { name in
                        Button(name) { change("變更負責人") { $0.assignee = name } }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
        InspectorSection("前置任務") {
            ForEach(info.dependencies, id: \.self) { dependency in
                InspectorRow(state.topic(dependency.topicId)?.title ?? "已刪除的主題") {
                    Button("移除") { change("移除前置任務") { $0.dependencies.removeAll { $0 == dependency } } }
                }
                .lineLimit(1)
            }
            Button("加入前置任務…") { isChoosing = true }
        }
        .sheet(isPresented: $isChoosing) {
            TopicChooser(state: state, excluding: topic.id) { id in
                // Not onto itself, twice, or in a circle.
                let schedule = TaskSchedule(sheet: state.sheet)
                let targets = Set(state.selection.filter { schedule.canLink(from: id, to: $0) })
                guard !targets.isEmpty else { NSSound.beep(); return }
                state.updateSelected("加入前置任務") {
                    if targets.contains($0.id) { $0.taskInfo.dependencies.append(TaskDependency(topicId: id)) }
                }
            }
            .preferredColorScheme(scheme)
        }
        HStack {
            Button("在甘特圖中顯示") { state.viewMode = .gantt }
            Spacer()
            Button("清除任務資訊") { change("清除任務資訊") { $0 = TaskInfo() } }.disabled(info.isEmpty)
        }
    }

    private var assignees: [String] {
        var names: Set<String> = []
        state.sheet.rootTopic.walk { if let name = $0.taskInfo.assignee { names.insert(name) } }
        return Array(names.subtracting([info.assignee ?? ""]).sorted().prefix(6))
    }

    private func date(_ title: String, _ key: WritableKeyPath<TaskInfo, Date?>) -> some View {
        InspectorRow(title) {
            if let value = info[keyPath: key] {
                DatePicker(title, selection: Binding(
                    get: { value },
                    set: { date in set(key, date) }), displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.field)
                Button { set(key, nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清除\(title)日期")
            } else {
                Button("設定日期") { set(key, info.startDate ?? info.dueDate ?? .now) }
            }
        }
    }

    /// Whole days; a start after the due date moves the due date along.
    private func set(_ key: WritableKeyPath<TaskInfo, Date?>, _ date: Date?) {
        let calendar = TaskCalendar()
        let isDue = key == \TaskInfo.dueDate
        let day = date.map(calendar.day(of:))
        change("變更\(isDue ? "截止" : "開始")日期") { info in
            info[keyPath: key] = day.map { isDue ? calendar.endDate(of: $0) : calendar.startDate(of: $0) }
            if let start = info.startDate, let due = info.dueDate, start > due, let day {
                if isDue { info.startDate = calendar.startDate(of: day) }
                else { info.dueDate = calendar.endDate(of: day) }
            }
        }
    }
}
