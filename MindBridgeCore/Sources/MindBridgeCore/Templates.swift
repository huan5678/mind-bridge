import Foundation

/// New-document templates. `makeWorkbook()` returns a one-sheet
/// workbook whose root carries the template's structure; placeholder
/// titles are meant to be renamed in place. Templates are unstyled —
/// apply a `MapTheme` afterwards if wanted.
public enum DocumentTemplate: String, CaseIterable, Equatable, Sendable {
    case blank       // 空白
    case mindMap     // 心智圖
    case logic       // 邏輯圖
    case orgChart    // 組織圖
    case fishbone    // 魚骨圖
    case project     // 專案規劃

    public var name: String {
        switch self {
        case .blank: return "空白"
        case .mindMap: return "心智圖"
        case .logic: return "邏輯圖"
        case .orgChart: return "組織圖"
        case .fishbone: return "魚骨圖"
        case .project: return "專案規劃"
        }
    }

    public var structure: StructureType {
        switch self {
        case .blank, .mindMap: return .mindMap
        case .logic, .project: return .logic
        case .orgChart: return .orgChart
        case .fishbone: return .fishbone
        }
    }

    public func makeSheet(title: String? = nil) -> Sheet {
        Sheet(title: title ?? name, rootTopic: makeRootTopic())
    }

    public func makeWorkbook(title: String? = nil) -> Workbook {
        Workbook(sheets: [makeSheet(title: title)])
    }

    private func makeRootTopic() -> Topic {
        func topic(_ title: String, _ children: [Topic] = []) -> Topic {
            Topic(title: title, children: children)
        }
        func branch(_ title: String, _ leaves: [String]) -> Topic {
            topic(title, leaves.map { topic($0) })
        }
        var root: Topic
        switch self {
        case .blank:
            root = topic("中心主題")
        case .mindMap:
            root = topic("中心主題", [
                branch("分支一", ["子主題", "子主題"]),
                branch("分支二", ["子主題", "子主題"]),
                branch("分支三", ["子主題", "子主題"]),
                branch("分支四", ["子主題", "子主題"]),
            ])
        case .logic:
            root = topic("主題", [
                branch("分類一", ["項目", "項目"]),
                branch("分類二", ["項目", "項目"]),
                branch("分類三", ["項目", "項目"]),
            ])
        case .orgChart:
            root = topic("執行長", [
                branch("研發部", ["前端", "後端"]),
                branch("產品部", ["產品經理", "設計"]),
                branch("營運部", ["行銷", "客服"]),
            ])
        case .fishbone:
            root = topic("待解決的問題", [
                branch("人員", ["訓練不足", "人力不足"]),
                branch("機器", ["設備老舊", "維護不及時"]),
                branch("材料", ["品質不穩", "供應延遲"]),
                branch("方法", ["流程不清", "標準不一"]),
                branch("環境", ["空間不足", "干擾過多"]),
            ])
        case .project:
            var kickoff = topic("啟動會議")
            kickoff.taskInfo = TaskInfo(priority: 1, progress: 0)
            var milestone = topic("里程碑一")
            milestone.taskInfo = TaskInfo(priority: 2, progress: 0)
            root = topic("專案名稱", [
                branch("目標", ["主要目標", "成功指標"]),
                branch("範疇", ["包含", "不包含"]),
                topic("時程", [kickoff, milestone]),
                branch("資源", ["人力", "預算"]),
                branch("風險", ["風險一", "因應對策"]),
            ])
        }
        root.structure = structure
        return root
    }
}

/// Convenience namespace mirroring the other feature enums.
public enum Templates {
    public static let all: [DocumentTemplate] = DocumentTemplate.allCases

    public static func makeWorkbook(_ template: DocumentTemplate,
                                    title: String? = nil) -> Workbook {
        template.makeWorkbook(title: title)
    }
}
