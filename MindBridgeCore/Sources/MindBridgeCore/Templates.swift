import Foundation

/// A ready-made map: an outline (one topic per line, two spaces per
/// level) with a structure and a look.
public struct MapTemplate: Identifiable, Sendable {
    public var name: String
    public var category: String
    public var structure: StructureType
    var theme: MapTheme
    var skeleton: String
    var outline: String

    public var id: String { name }

    public static let categories = ["基本", "工作", "專案", "思考", "學習", "生活"]

    public func makeSheet() -> Sheet {
        let lines = outline.split(separator: "\n").map { line in
            (depth: line.prefix { $0 == " " }.count / 2, title: line.trimmingCharacters(in: .whitespaces))
        }
        var index = 0
        func build(depth: Int) -> [Topic] {
            var topics: [Topic] = []
            while index < lines.count, lines[index].depth >= depth {
                let title = lines[index].title
                index += 1
                topics.append(Topic(title: title, children: build(depth: depth + 1)))
            }
            return topics
        }
        var root = build(depth: 0).first ?? Topic(title: "中心主題")
        root.structure = structure
        if structure == .matrix {
            // The matrix takes its columns from labels, written "欄｜內容".
            root.updateAll { topic in
                let parts = topic.title.components(separatedBy: "｜")
                guard parts.count == 2 else { return }
                topic.labels = [Label(title: parts[0])]
                topic.title = parts[1]
            }
        }
        let sheet = theme.applied(to: Sheet(title: name, rootTopic: root))
        return MapSkeleton.all.first { $0.id == skeleton }?.applied(to: sheet) ?? sheet
    }

    public func makeWorkbook() -> Workbook { Workbook(sheets: [makeSheet()]) }

    public static let all: [MapTemplate] = [
        .init(name: "心智圖", category: "基本", structure: .mindMap, theme: Themes.classic, skeleton: "round",
              outline: "中心主題\n  分支一\n    子主題\n    子主題\n  分支二\n    子主題\n    子主題\n  分支三\n    子主題\n    子主題\n  分支四\n    子主題\n    子主題"),
        .init(name: "邏輯圖", category: "基本", structure: .logic, theme: Themes.ocean, skeleton: "capsule",
              outline: "主題\n  分類一\n    項目\n    項目\n  分類二\n    項目\n    項目\n  分類三\n    項目"),
        .init(name: "括弧圖", category: "基本", structure: .brace, theme: Themes.business, skeleton: "square",
              outline: "整體\n  部分一\n    細項\n    細項\n  部分二\n    細項\n    細項\n  部分三"),
        .init(name: "組織圖", category: "基本", structure: .orgChart, theme: Themes.business, skeleton: "round",
              outline: "執行長\n  研發部\n    前端\n    後端\n  產品部\n    產品經理\n    設計\n  營運部\n    行銷\n    客服"),
        .init(name: "樹狀圖", category: "基本", structure: .tree, theme: Themes.forest, skeleton: "square",
              outline: "根目錄\n  文件\n    規格\n    紀錄\n  素材\n    圖片\n    影片"),
        .init(name: "時間軸", category: "基本", structure: .timeline, theme: Themes.warm, skeleton: "round",
              outline: "大事紀\n  第一季\n    啟動\n    訪談\n  第二季\n    原型\n  第三季\n    測試\n    上線\n  第四季\n    檢討"),
        .init(name: "魚骨圖", category: "基本", structure: .fishbone, theme: Themes.graphite, skeleton: "capsule",
              outline: "待解決的問題\n  人員\n    訓練不足\n    人力不足\n  機器\n    設備老舊\n  材料\n    品質不穩\n    供應延遲\n  方法\n    流程不清\n  環境\n    干擾過多\n  量測\n    標準不一"),
        .init(name: "樹格圖", category: "基本", structure: .treeTable, theme: Themes.pastel, skeleton: "square",
              outline: "分類\n  類別甲\n    項目一\n      說明\n    項目二\n  類別乙\n    項目三\n    項目四"),
        .init(name: "矩陣圖", category: "基本", structure: .matrix, theme: Themes.morandi, skeleton: "square",
              outline: "方案比較\n  方案甲\n    成本｜低\n    時間｜兩週\n    風險｜中\n  方案乙\n    成本｜高\n    時間｜一週\n    風險｜低"),

        .init(name: "會議紀錄", category: "工作", structure: .logic, theme: Themes.business, skeleton: "capsule",
              outline: "會議主題\n  基本資料\n    時間與地點\n    與會者\n  討論事項\n    議題一\n    議題二\n  決議\n  待辦事項\n    誰，做什麼，何時完成\n  下次會議"),
        .init(name: "週計畫", category: "工作", structure: .orgChart, theme: Themes.sakura, skeleton: "round",
              outline: "本週計畫\n  星期一\n    待辦\n  星期二\n    待辦\n  星期三\n    待辦\n  星期四\n    待辦\n  星期五\n    待辦\n    週回顧"),
        .init(name: "週報", category: "工作", structure: .mindMap, theme: Themes.ocean, skeleton: "underline",
              outline: "週報\n  本週完成\n    成果一\n    成果二\n  進行中\n    項目與進度\n  遇到的問題\n    需要的協助\n  下週計畫\n    優先事項"),
        .init(name: "OKR", category: "工作", structure: .logic, theme: Themes.deepSea, skeleton: "round",
              outline: "本季 OKR\n  目標一\n    關鍵結果 1\n    關鍵結果 2\n    關鍵結果 3\n  目標二\n    關鍵結果 1\n    關鍵結果 2\n  目標三\n    關鍵結果 1"),
        .init(name: "商業模式", category: "工作", structure: .mindMap, theme: Themes.classic, skeleton: "round",
              outline: "商業模式\n  目標客群\n  價值主張\n  通路\n  顧客關係\n  收益來源\n  關鍵資源\n  關鍵活動\n  合作夥伴\n  成本結構"),
        .init(name: "面試準備", category: "工作", structure: .brace, theme: Themes.morandi, skeleton: "underline",
              outline: "面試準備\n  認識公司\n    產品\n    文化\n  自我介紹\n    經歷重點\n    代表作品\n  常見問題\n    優勢\n    挫折與學習\n  想問的問題"),

        .init(name: "專案規劃", category: "專案", structure: .logic, theme: Themes.classic, skeleton: "capsule",
              outline: "專案名稱\n  目標\n    主要目標\n    成功指標\n  範疇\n    包含\n    不包含\n  時程\n    啟動\n    里程碑一\n    里程碑二\n  資源\n    人力\n    預算\n  風險\n    風險與對策"),
        .init(name: "工作分解", category: "專案", structure: .orgChart, theme: Themes.ocean, skeleton: "square",
              outline: "專案\n  規劃\n    需求\n    排程\n  設計\n    架構\n    介面\n  開發\n    功能一\n    功能二\n  驗收\n    測試\n    部署"),
        .init(name: "產品路線圖", category: "專案", structure: .timeline, theme: Themes.midnight, skeleton: "round",
              outline: "產品路線圖\n  現在\n    功能一\n    功能二\n  下一步\n    功能三\n  之後\n    功能四\n    功能五\n  未來\n    願景"),
        .init(name: "風險評估", category: "專案", structure: .matrix, theme: Themes.warm, skeleton: "square",
              outline: "風險評估\n  風險一\n    可能性｜高\n    影響｜中\n    對策｜提前備援\n  風險二\n    可能性｜低\n    影響｜高\n    對策｜投保"),

        .init(name: "SWOT 分析", category: "思考", structure: .mindMap, theme: Themes.classic, skeleton: "round",
              outline: "SWOT\n  優勢\n    做得比別人好的事\n  劣勢\n    需要改善的事\n  威脅\n    外部的不利因素\n  機會\n    外部的有利因素"),
        .init(name: "5W1H", category: "思考", structure: .mindMap, theme: Themes.sakura, skeleton: "tapered",
              outline: "要釐清的事\n  為什麼\n  做什麼\n  誰來做\n  什麼時候\n  在哪裡\n  怎麼做"),
        .init(name: "決策樹", category: "思考", structure: .logic, theme: Themes.graphite, skeleton: "square",
              outline: "要做的決定\n  選項一\n    好處\n    壞處\n    最壞的情況\n  選項二\n    好處\n    壞處\n    最壞的情況\n  不做決定\n    會怎樣"),
        .init(name: "問題分析", category: "思考", structure: .fishbone, theme: Themes.business, skeleton: "capsule",
              outline: "結果\n  原因一\n    為什麼\n    證據\n  原因二\n    為什麼\n  原因三\n    為什麼\n  原因四\n    為什麼"),

        .init(name: "讀書筆記", category: "學習", structure: .logic, theme: Themes.forest, skeleton: "underline",
              outline: "書名\n  核心觀點\n  章節摘要\n    第一章\n    第二章\n  印象深刻的句子\n  我的想法\n    認同\n    疑問\n  可以怎麼用"),
        .init(name: "考試複習", category: "學習", structure: .tree, theme: Themes.pastel, skeleton: "round",
              outline: "科目\n  單元一\n    重點\n    易錯\n  單元二\n    重點\n    易錯\n  公式\n  考古題"),
        .init(name: "論文大綱", category: "學習", structure: .brace, theme: Themes.ink, skeleton: "square",
              outline: "論文題目\n  緒論\n    研究動機\n    研究問題\n  文獻回顧\n  研究方法\n    對象\n    工具\n  結果\n  討論與結論"),

        .init(name: "旅行計畫", category: "生活", structure: .mindMap, theme: Themes.ocean, skeleton: "sketch",
              outline: "旅行\n  行程\n    第一天\n    第二天\n    第三天\n  交通\n    去程\n    回程\n  住宿\n  預算\n  打包清單\n    證件\n    衣物\n    充電器"),
        .init(name: "年度目標", category: "生活", structure: .mindMap, theme: Themes.warm, skeleton: "tapered",
              outline: "今年\n  健康\n    運動\n    睡眠\n  學習\n    新技能\n  工作\n    里程碑\n  關係\n    家人\n    朋友\n  財務\n    存款目標"),
        .init(name: "採買清單", category: "生活", structure: .orgChart, theme: Themes.forest, skeleton: "round",
              outline: "採買\n  蔬果\n    青菜\n    水果\n  肉蛋\n  日用品\n    衛生紙\n    洗衣精\n  其他"),
    ]
}
