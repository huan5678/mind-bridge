import SwiftUI
import MindBridgeCore

/// Context menu of a row, the same in the table and on the timeline.
struct GanttRowMenu: View {
    let id: String
    let editor: GanttEditor
    /// Where new dates start; asked when the command is chosen.
    let day: () -> Int
    let newTaskLength: Int

    private var schedule: TaskSchedule { editor.model.schedule }

    var body: some View {
        let info = schedule.info(of: id) ?? TaskInfo()
        let isSummary = schedule.isSummary(id)
        let hasDates = schedule.span(of: id) != nil
        if hasDates {
            Button("提前一天") { editor.move(id, by: -1) }
            Button("延後一天") { editor.move(id, by: 1) }
        } else {
            Button("加入日期") { editor.addDates(id, from: day(), length: newTaskLength) }
        }
        if !isSummary {
            Divider()
            Button(info.isMilestone ? "取消里程碑" : "設為里程碑") {
                editor.setMilestone(!info.isMilestone, id)
            }
            Menu("進度") {
                ForEach([0, 25, 50, 75, 100], id: \.self) { value in
                    Button("\(value)%") { editor.setProgress(id, "\(value)") }
                }
            }
        }
        if !info.dependencies.isEmpty {
            Divider()
            Menu("前置任務") {
                ForEach(info.dependencies, id: \.topicId) { item in
                    Menu(editor.model.title(of: item.topicId)) { dependencyMenu(item) }
                }
            }
            Button("移除所有相依關係") {
                editor.edit("移除相依關係") { schedule in
                    for item in info.dependencies {
                        schedule.unlink(from: item.topicId, to: id)
                    }
                }
            }
        }
        if hasDates {
            Divider()
            Button(isSummary ? "清除整個分支的日期" : "清除日期") { editor.clearDates(id) }
        }
    }

    @ViewBuilder
    private func dependencyMenu(_ item: TaskDependency) -> some View {
        Picker("相依類型", selection: Binding(
            get: { item.type },
            set: { type in
                editor.edit("變更相依類型") {
                    $0.setLinkType(type, from: item.topicId, to: id)
                }
            })) {
            ForEach(TaskDependencyType.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        Button("移除相依關係") {
            editor.edit("移除相依關係") { $0.unlink(from: item.topicId, to: id) }
        }
    }
}
