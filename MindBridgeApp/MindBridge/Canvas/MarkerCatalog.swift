import MindBridgeCore
import SwiftUI

/// The markers the picker offers and how each Xmind marker id is drawn.
enum MarkerCatalog {
    struct Group: Identifiable {
        let name: String
        let ids: [String]
        var id: String { name }
    }

    private static let colors: [(String, Color)] = [
        ("red", Color(hex: "#E5484D")!), ("orange", Color(hex: "#F08C2E")!),
        ("yellow", Color(hex: "#E8B400")!), ("green", Color(hex: "#3FA66A")!),
        ("blue", Color(hex: "#3B82F6")!), ("purple", Color(hex: "#8E5BD0")!),
        ("gray", Color(hex: "#8A9099")!),
    ]

    static let priorityColors = ["#D64545", "#F08C2E", "#4F7DF3", "#3FA66A", "#8E5BD0",
                                 "#2FA7A0", "#D6568C", "#8A5A2B", "#6B7280"]
    static let progress = ["task-start", "task-oct", "task-quarter", "task-3oct", "task-half",
                           "task-5oct", "task-3quar", "task-7oct", "task-done"]
    private static let symbols: [(id: String, icon: String, color: String, name: String)] = [
        ("symbol-plus", "plus", "green", "加"), ("symbol-minus", "minus", "red", "減"),
        ("symbol-question", "questionmark", "blue", "疑問"),
        ("symbol-exclam", "exclamationmark", "orange", "驚嘆"),
        ("symbol-info", "info", "blue", "資訊"), ("symbol-right", "checkmark", "green", "正確"),
        ("symbol-wrong", "xmark", "red", "錯誤"), ("symbol-pause", "pause.fill", "orange", "暫停"),
        ("symbol-idea", "lightbulb.fill", "yellow", "點子"),
        ("symbol-money", "dollarsign", "green", "金額"),
        ("symbol-heart", "heart.fill", "red", "喜歡"), ("symbol-pin", "pin.fill", "red", "釘選"),
        ("symbol-lock", "lock.fill", "gray", "鎖定"), ("symbol-clock", "clock.fill", "blue", "時間"),
        ("symbol-phone", "phone.fill", "green", "電話"),
        ("symbol-mail", "envelope.fill", "blue", "郵件"),
    ]
    private static let arrows = ["up": "上", "up-right": "右上", "right": "右", "down-right": "右下",
                                 "down": "下", "down-left": "左下", "left": "左", "up-left": "左上"]

    static let groups: [Group] = [
        Group(name: "優先級", ids: (1...9).map { "priority-\($0)" }),
        Group(name: "進度", ids: progress),
        Group(name: "旗幟", ids: colors.map { "flag-\($0.0)" }),
        Group(name: "星號", ids: colors.map { "star-\($0.0)" }),
        Group(name: "人物", ids: colors.map { "people-\($0.0)" }),
        Group(name: "箭頭", ids: ["up", "up-right", "right", "down-right", "down", "down-left",
                                "left", "up-left"].map { "arrow-\($0)" }),
        Group(name: "符號", ids: symbols.map(\.id)),
        Group(name: "星期", ids: ["mon", "tue", "wed", "thu", "fri", "sat", "sun"].map { "week-\($0)" }),
        Group(name: "月份", ids: ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep",
                                "oct", "nov", "dec"].map { "month-\($0)" }),
    ]

    static func color(_ name: String) -> Color {
        let name = name.replacingOccurrences(of: "dark-", with: "")
        return colors.first { $0.0 == name }?.1 ?? colors[4].1
    }

    static func name(_ id: String) -> String {
        let parts = id.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return id }
        let colorNames = ["red": "紅", "orange": "橘", "yellow": "黃", "green": "綠",
                          "blue": "藍", "purple": "紫", "gray": "灰"]
        switch parts[0] {
        case "priority": return "優先級 \(parts[1])"
        case "todo": return parts[1].hasSuffix("done") ? "待辦，已完成" : "待辦，未完成"
        case "task":
            return progress.firstIndex(of: id).map { "進度 \(Int(Double($0) * 12.5))%" } ?? "進度"
        case "flag": return (colorNames[parts[1]] ?? "") + "色旗幟"
        case "star": return (colorNames[parts[1]] ?? "") + "色星號"
        case "people": return (colorNames[parts[1]] ?? "") + "色人物"
        case "arrow": return "向\(arrows[parts[1]] ?? "")箭頭"
        case "week", "month": return badgeText(id) ?? id
        default: return symbols.first { $0.id == id }?.name ?? id
        }
    }

    static func symbol(_ id: String) -> (icon: String, color: String)? {
        symbols.first { $0.id == id }.map { ($0.icon, $0.color) }
    }

    static func badgeText(_ id: String) -> String? {
        let weeks = ["mon": "一", "tue": "二", "wed": "三", "thu": "四", "fri": "五",
                     "sat": "六", "sun": "日"]
        if id.hasPrefix("week-") { return weeks[String(id.dropFirst(5))] }
        if id.hasPrefix("month-"),
           let group = groups.last, let index = group.ids.firstIndex(of: id) {
            return "\(index + 1)月"
        }
        return nil
    }
}

/// One marker, drawn at any size.
struct MarkerBadge: View {
    let id: String
    var size: CGFloat = 16

    var body: some View {
        content
            .frame(width: size, height: size)
            .accessibilityLabel(MarkerCatalog.name(id))
    }

    @ViewBuilder private var content: some View {
        let parts = id.split(separator: "-", maxSplits: 1).map(String.init)
        let detail = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "priority":
            Circle().fill(Color(hex: MarkerCatalog.priorityColors[min(max((Int(detail) ?? 1) - 1, 0), 8)])!)
                .overlay {
                Text(detail).font(.system(size: size * 0.62, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
        case "task":
            ProgressPie(share: MarkerCatalog.progress.firstIndex(of: id).map { Double($0) / 8 } ?? 0)
        case "todo":
            Image(systemName: ["open": "square", "done": "checkmark.square.fill", "group-open": "circle",
                               "group-partly": "circle.lefthalf.filled"][detail] ?? "checkmark.circle.fill")
                .font(.system(size: size * 0.85))
        case "flag":
            icon("flag.fill", MarkerCatalog.color(detail))
        case "star":
            icon("star.fill", MarkerCatalog.color(detail))
        case "people":
            icon("person.fill", MarkerCatalog.color(detail))
        case "arrow":
            disc("blue") {
                Image(systemName: "arrow." + detail.replacingOccurrences(of: "-", with: "."))
                    .font(.system(size: size * 0.5, weight: .bold))
            }
        case "week", "month":
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(MarkerCatalog.color(parts[0] == "week" ? "blue" : "green"))
                .overlay {
                    Text(MarkerCatalog.badgeText(id) ?? "")
                        .font(.system(size: size * (parts[0] == "week" ? 0.62 : 0.4), weight: .bold))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.5)
                }
        default:
            if let symbol = MarkerCatalog.symbol(id) {
                disc(symbol.color) {
                    Image(systemName: symbol.icon).font(.system(size: size * 0.5, weight: .bold))
                }
            } else {
                // A marker of Xmind's that has no drawing here is still kept.
                icon("tag.fill", MarkerCatalog.color("gray"))
            }
        }
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        // Set off in white, or a yellow star gets lost on an orange topic.
        Image(systemName: name).resizable().scaledToFit().padding(size * 0.12).foregroundStyle(color)
            .background {
                Image(systemName: name).resizable().scaledToFit().padding(size * 0.02).foregroundStyle(.white)
            }
    }

    private func disc<Content: View>(_ color: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        Circle().fill(MarkerCatalog.color(color))
            .overlay { content().foregroundStyle(.white) }
    }

    private struct ProgressPie: View {
        let share: Double

        var body: some View {
            let color = MarkerCatalog.color("green")
            GeometryReader { geometry in
                let side = min(geometry.size.width, geometry.size.height)
                if share >= 1 {
                    Image(systemName: "checkmark.circle.fill").resizable()
                        .foregroundStyle(.white, color)
                } else {
                    Circle().strokeBorder(color, lineWidth: max(1, side * 0.11))
                    Path { path in
                        let center = CGPoint(x: side / 2, y: side / 2)
                        path.move(to: center)
                        path.addArc(center: center, radius: side * 0.33, startAngle: .degrees(-90),
                                    endAngle: .degrees(-90 + 360 * share), clockwise: false)
                    }
                    .fill(color)
                }
            }
        }
    }
}
