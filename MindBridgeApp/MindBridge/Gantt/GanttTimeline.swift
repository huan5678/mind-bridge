import SwiftUI
import AppKit
import MindBridgeCore

enum GanttColors {
    static let selection = Color.accentColor.opacity(0.16)
    static let hover = Color.primary.opacity(0.04)
    static let weekend = Color.primary.opacity(0.045)
    static let rowLine = Color.primary.opacity(0.07)
    static let dayLine = Color.primary.opacity(0.06)
    static let unitLine = Color.primary.opacity(0.14)
}

/// Where days and rows are in the visible part of the timeline.
struct GanttGeometry {
    let model: GanttModel
    let schedule: TaskSchedule
    let leadingDay: Double
    let top: CGFloat
    let dayWidth: CGFloat
    let size: CGSize

    func x(_ day: Int) -> CGFloat { CGFloat(Double(day) - leadingDay) * dayWidth }
    func rowTop(_ index: Int) -> CGFloat { CGFloat(index) * GanttStyle.rowHeight - top }
    func day(at x: CGFloat) -> Int {
        Int((leadingDay + Double(x / dayWidth)).rounded(.down))
    }

    var visibleDays: ClosedRange<Int> { day(at: 0)...max(day(at: 0), day(at: size.width)) }

    var visibleRows: ArraySlice<GanttRow> {
        let count = model.rows.count
        let first = min(max(Int(top / GanttStyle.rowHeight), 0), count)
        let last = min(max(Int(((top + size.height) / GanttStyle.rowHeight).rounded(.up)), first),
                       count)
        return model.rows[first..<last]
    }

    /// The bar, bracket or diamond of a listed topic; nil without dates.
    func barFrame(_ id: String) -> CGRect? {
        guard let row = model.rowIndex[id], let span = schedule.span(of: id) else { return nil }
        let isSummary = schedule.isSummary(id)
        let middle = rowTop(row) + GanttStyle.rowHeight / 2
        if !isSummary, schedule.info(of: id)?.isMilestone == true {
            let side = GanttStyle.milestoneSize * 1.414
            let center = x(span.start) + dayWidth / 2
            return CGRect(x: center - side / 2, y: middle - side / 2, width: side, height: side)
        }
        let height = isSummary ? GanttStyle.summaryHeight : GanttStyle.barHeight
        let inset: CGFloat = dayWidth > 10 ? 1 : 0
        return CGRect(x: x(span.start) + inset, y: middle - height / 2,
                      width: max(CGFloat(span.days) * dayWidth - inset * 2, 4), height: height)
    }
}

// MARK: - Header

struct GanttHeader: View {
    let zoom: GanttZoom
    let today: Int
    let leadingDay: Double

    var body: some View {
        Canvas { context, size in
            let half = size.height / 2
            let first = Int(leadingDay.rounded(.down))
            let last = first + Int(size.width / zoom.dayWidth) + 1
            func x(_ day: Int) -> CGFloat { CGFloat(Double(day) - leadingDay) * zoom.dayWidth }
            func line(_ x: CGFloat, from top: CGFloat, to bottom: CGFloat? = nil) {
                context.fill(Path(CGRect(x: x, y: top, width: 0.5,
                                         height: (bottom ?? size.height) - top)),
                             with: .color(GanttColors.unitLine))
            }
            /// Upper label, kept in view while any of its span is.
            func upper(_ text: String, _ start: Int, _ end: Int) {
                let label = context.resolve(Text(text)
                    .font(.system(size: 11, weight: .semibold)).foregroundColor(.primary))
                let width = label.measure(in: size).width
                let position = min(max(x(start), 0) + 8, x(end) - width - 8)
                context.draw(label, at: CGPoint(x: position, y: half / 2 + 1), anchor: .leading)
                // Months begin in the middle of a week.
                line(x(start), from: 0, to: zoom == .week ? half : nil)
            }

            if zoom == .month {
                var year = GanttDates.parts(first).year
                while GanttDates.day(year: year, month: 1, day: 1) <= last {
                    upper("\(year)年", GanttDates.day(year: year, month: 1, day: 1),
                          GanttDates.day(year: year + 1, month: 1, day: 1))
                    year += 1
                }
                var month = GanttDates.monthStart(first)
                while month <= last {
                    let next = GanttDates.monthStart(month, offset: 1)
                    let isCurrent = (month..<next).contains(today)
                    line(x(month), from: half)
                    context.draw(lower("\(GanttDates.parts(month).month)月", isToday: isCurrent),
                                 at: CGPoint(x: x(month) + 8, y: half * 1.5), anchor: .leading)
                    month = next
                }
                return
            }

            var month = GanttDates.monthStart(first)
            while month <= last {
                let next = GanttDates.monthStart(month, offset: 1)
                let parts = GanttDates.parts(month)
                upper("\(parts.year)年\(parts.month)月", month, next)
                month = next
            }
            for day in (first - 6)...last {
                let weekday = TaskCalendar.weekday(of: day)
                if zoom == .week {
                    guard weekday == 0 else { continue }
                    let monday = GanttDates.parts(day), sunday = GanttDates.parts(day + 6)
                    line(x(day), from: half)
                    context.draw(lower("\(monday.month)/\(monday.day) – \(sunday.month)/\(sunday.day)",
                                       isToday: (day..<(day + 7)).contains(today)),
                                 at: CGPoint(x: x(day) + 6, y: half * 1.5), anchor: .leading)
                } else {
                    let center = CGPoint(x: x(day) + zoom.dayWidth / 2, y: half * 1.5)
                    if day == today {
                        let pill = CGRect(x: center.x - 17, y: center.y - 8, width: 34, height: 16)
                        context.fill(Path(roundedRect: pill, cornerRadius: 8), with: .color(.red))
                    }
                    let text = Text("\(GanttDates.parts(day).day)")
                        .font(.system(size: 11, weight: day == today ? .semibold : .regular))
                        .foregroundColor(day == today ? .white
                            : weekday >= 5 ? .secondary : .primary)
                        + Text(" \(GanttDates.weekdays[weekday])").font(.system(size: 9))
                        .foregroundColor(day == today ? .white : .secondary)
                    context.draw(text, at: center)
                    if weekday == 0 { line(x(day), from: half) }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func lower(_ text: String, isToday: Bool) -> Text {
        Text(text).font(.system(size: 11, weight: isToday ? .semibold : .regular))
            .monospacedDigit()
            .foregroundColor(isToday ? .red : .secondary)
    }
}

// MARK: - Grid

struct GanttGrid: View {
    let geo: GanttGeometry
    let zoom: GanttZoom
    let today: Int
    let selectedRow: Int?
    let hoveredRow: Int?

    var body: some View {
        Canvas { context, size in
            func column(_ x: CGFloat, _ width: CGFloat, _ color: Color) {
                context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)),
                             with: .color(color))
            }
            for day in geo.visibleDays {
                let weekday = TaskCalendar.weekday(of: day)
                if weekday >= 5, zoom != .month {
                    column(geo.x(day), geo.dayWidth, GanttColors.weekend)
                }
                switch zoom {
                case .day:
                    column(geo.x(day), 0.5, weekday == 0 ? GanttColors.unitLine
                        : GanttColors.dayLine)
                case .week:
                    if weekday == 0 { column(geo.x(day), 0.5, GanttColors.unitLine) }
                case .month:
                    if GanttDates.parts(day).day == 1 {
                        column(geo.x(day), 0.5, GanttColors.unitLine)
                    }
                }
            }
            func fillRow(_ index: Int, _ color: Color) {
                context.fill(Path(CGRect(x: 0, y: geo.rowTop(index), width: size.width,
                                         height: GanttStyle.rowHeight)), with: .color(color))
            }
            if let hoveredRow, hoveredRow != selectedRow {
                fillRow(hoveredRow, GanttColors.hover)
            }
            if let selectedRow { fillRow(selectedRow, GanttColors.selection) }
            for row in geo.visibleRows {
                let y = geo.rowTop(row.index + 1) - 0.5
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)),
                             with: .color(GanttColors.rowLine))
            }
            let now = geo.x(today) + geo.dayWidth / 2
            column(now - 0.5, 1, .red.opacity(0.7))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Dependency arrows

struct GanttArrows: View {
    let geo: GanttGeometry
    let selectedId: String?

    var body: some View {
        Canvas { context, size in
            let viewport = CGRect(origin: .zero, size: size).insetBy(dx: -20, dy: -20)
            for row in geo.model.rows {
                guard let info = geo.schedule.info(of: row.id), !info.dependencies.isEmpty,
                      let target = geo.barFrame(row.id) else { continue }
                for item in info.dependencies {
                    // Folded and filtered-out topics have no row to start from.
                    guard let source = geo.barFrame(item.topicId),
                          source.union(target).insetBy(dx: -20, dy: 0).intersects(viewport)
                    else { continue }
                    let color: Color
                    if !geo.schedule.isSatisfied(item, by: row.id) {
                        color = .orange
                    } else if selectedId == row.id || selectedId == item.topicId {
                        color = .accentColor
                    } else {
                        color = Color(nsColor: .systemGray)
                    }
                    let points = Self.route(from: source, to: target, type: item.type)
                    context.stroke(Self.rounded(points), with: .color(color), lineWidth: 1.2)
                    context.fill(Self.head(points), with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Right-angled way between two bars. It leaves its own row at once, so
    /// it does not run through the label beside the predecessor.
    static func route(from source: CGRect, to target: CGRect,
                      type: TaskDependencyType) -> [CGPoint] {
        let leavesEnd = type == .finishToStart || type == .finishToFinish
        let entersStart = type == .finishToStart || type == .startToStart
        let goesDown = target.midY > source.midY
        let start = CGPoint(x: leavesEnd ? source.maxX : source.minX, y: source.midY)
        let end = CGPoint(x: entersStart ? target.minX : target.maxX, y: target.midY)
        let exit = start.x + (leavesEnd ? 7 : -7)
        let entry = end.x + (entersStart ? -10 : 10)

        // The next task starts right below: drop straight onto its bar, or
        // onto the tip of a diamond.
        let isPoint = target.width == target.height
        if type == .finishToStart, exit > end.x - 4,
           isPoint ? start.x < target.midX - 3 : exit < target.maxX - 3 {
            let x = isPoint ? target.midX : max(exit, end.x + 4)
            return [start, CGPoint(x: x, y: start.y),
                    CGPoint(x: x, y: goesDown ? target.minY : target.maxY)]
        }
        let isDirect = entersStart ? exit <= entry + 4 : exit >= entry - 4
        if isDirect {
            return [start, CGPoint(x: exit, y: start.y), CGPoint(x: exit, y: end.y), end]
        }
        if leavesEnd != entersStart { // same side: go around the further one
            let gap = start.y + (goesDown ? 1 : -1) * GanttStyle.rowHeight / 2
            if leavesEnd, entry > exit {
                return [start, CGPoint(x: exit, y: start.y), CGPoint(x: exit, y: gap),
                        CGPoint(x: entry, y: gap), CGPoint(x: entry, y: end.y), end]
            }
            let x = leavesEnd ? exit : min(exit, entry)
            return [start, CGPoint(x: x, y: start.y), CGPoint(x: x, y: end.y), end]
        }
        let between = end.y + (goesDown ? -1 : 1) * GanttStyle.rowHeight / 2
        return [start, CGPoint(x: exit, y: start.y), CGPoint(x: exit, y: between),
                CGPoint(x: entry, y: between), CGPoint(x: entry, y: end.y), end]
    }

    static func rounded(_ points: [CGPoint]) -> Path {
        Path { path in
            path.move(to: points[0])
            for index in points.indices.dropFirst().dropLast() {
                let before = points[index - 1], corner = points[index], after = points[index + 1]
                let room = min(hypot(corner.x - before.x, corner.y - before.y),
                               hypot(after.x - corner.x, after.y - corner.y)) / 2
                path.addArc(tangent1End: corner, tangent2End: after, radius: min(4, room))
            }
            path.addLine(to: points[points.count - 1])
        }
    }

    static func head(_ points: [CGPoint]) -> Path {
        let tip = points[points.count - 1], before = points[points.count - 2]
        let length = max(hypot(tip.x - before.x, tip.y - before.y), 0.001)
        let dx = (tip.x - before.x) / length, dy = (tip.y - before.y) / length
        return Path { path in
            path.move(to: tip)
            path.addLine(to: CGPoint(x: tip.x - dx * 6 - dy * 3.5, y: tip.y - dy * 6 + dx * 3.5))
            path.addLine(to: CGPoint(x: tip.x - dx * 6 + dy * 3.5, y: tip.y - dy * 6 - dx * 3.5))
            path.closeSubpath()
        }
    }
}

// MARK: - Bars

struct GanttBar: View {
    typealias Drag = AnyGesture<DragGesture.Value>

    let row: GanttRow
    let key: GanttCellKey
    let calendar: TaskCalendar
    let move: Drag
    let start: Drag
    let due: Drag
    let progressDrag: Drag
    let link: Drag
    let select: () -> Void

    private var info: TaskInfo { key.data.info }
    private var isSummary: Bool { key.data.isSummary }
    private var isMilestone: Bool { info.isMilestone && !isSummary }
    private var isResizable: Bool { !isMilestone && !isSummary }
    private var progress: Int { key.data.progress ?? 0 }
    private var fraction: CGFloat { CGFloat(progress) / 100 }
    private var width: CGFloat { key.size.width }
    private var height: CGFloat { key.size.height }
    private var top: CGFloat { (GanttStyle.rowHeight - height) / 2 }
    /// The handles only show on the bar at hand.
    private var isActive: Bool { !key.isDragging && (key.isHovered || key.isSelected) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            shape
                .frame(width: width, height: height)
                .overlay {
                    if key.isLinkTarget {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .padding(-3)
                    }
                }
                // Thin brackets stay easy to grab.
                .padding(.vertical, isSummary ? 6 : 0)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded(select))
                .gesture(move)
                .help(tooltip)
                .accessibilityElement()
                .accessibilityLabel(row.displayTitle)
                .accessibilityValue(tooltip)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, select)
                .offset(y: top - (isSummary ? 6 : 0))
            label
            if isResizable {
                edge(at: 0, start)
                edge(at: width - edgeWidth, due)
                if isActive, width >= 36 { progressHandle }
            }
            if isActive { linkDot }
        }
    }

    private var tooltip: String {
        var lines = [row.displayTitle]
        if let span = key.data.span {
            lines.append(isMilestone ? "里程碑 · \(GanttDates.long(span.start))"
                : GanttDates.range(span, calendar: calendar))
        }
        if !isMilestone { lines.append("進度 \(progress)%") }
        if !info.assigneeText.isEmpty { lines.append("負責人 \(info.assigneeText)") }
        if let conflict = key.conflict { lines.append(conflict) }
        return lines.joined(separator: "\n")
    }

    // MARK: Shapes

    @ViewBuilder
    private var shape: some View {
        if isMilestone {
            Rectangle()
                .fill(row.color)
                .frame(width: GanttStyle.milestoneSize, height: GanttStyle.milestoneSize)
                .rotationEffect(.degrees(45))
        } else if isSummary {
            ZStack(alignment: .leading) {
                GanttBracket().fill(row.color.opacity(0.4))
                GanttBracket().fill(row.color)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: width * fraction)
                    }
            }
        } else {
            let shape = RoundedRectangle(cornerRadius: min(4, width / 3))
            ZStack(alignment: .leading) {
                // Opaque, so that lines passing behind stay behind.
                shape.fill(Color(nsColor: .textBackgroundColor))
                shape.fill(row.color.opacity(0.22))
                Rectangle().fill(row.color.opacity(0.5))
                    .frame(width: width * fraction)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(row.color.opacity(0.9), lineWidth: 1))
        }
    }

    // MARK: Label

    /// Inside the bar when it fits what is visible of it, else beside it.
    @ViewBuilder
    private var label: some View {
        let insideX = key.pinned + 8
        let fitsInside = isResizable
            && insideX + Self.width(of: row.displayTitle) + 8 <= width
        let text = Text(row.displayTitle)
            .font(.system(size: 11, weight: isSummary ? .semibold : .regular))
            .foregroundStyle(.primary)
            .fixedSize()
        Group {
            if fitsInside {
                text.offset(x: insideX)
            } else {
                text
                    .padding(.horizontal, 3)
                    // Lines passing behind must not cut through the text.
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 3)
                        shape.fill(Color(nsColor: .textBackgroundColor))
                            .overlay(shape.fill(key.isSelected ? GanttColors.selection : .clear))
                            .opacity(key.isSelected ? 1 : 0.85)
                    }
                    .offset(x: width + (isActive ? 18 : 10))
            }
        }
        .frame(height: GanttStyle.rowHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: GanttStyle.labelFont]).width.rounded(.up)
    }

    // MARK: Handles

    private var edgeWidth: CGFloat { min(7, width / 4) }

    private func edge(at x: CGFloat, _ gesture: Drag) -> some View {
        Color.clear
            .frame(width: edgeWidth, height: height)
            .overlay {
                if isActive, width >= 24 {
                    Capsule().fill(row.color).frame(width: 2, height: 8)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active = phase { NSCursor.resizeLeftRight.set() }
                else { NSCursor.arrow.set() }
            }
            .gesture(gesture)
            .offset(x: x, y: top)
            .accessibilityHidden(true)
    }

    private var progressHandle: some View {
        GanttTriangle()
            .fill(row.color)
            .overlay(GanttTriangle().stroke(Color(nsColor: .textBackgroundColor), lineWidth: 1))
            .frame(width: 10, height: 7)
            .padding(4)
            .contentShape(Rectangle())
            .gesture(progressDrag)
            .help("拖曳以調整進度（\(progress)%）")
            .offset(x: width * fraction - 9, y: top + height - 6)
            .accessibilityHidden(true)
    }

    private var linkDot: some View {
        Circle()
            .fill(Color(nsColor: .textBackgroundColor))
            .overlay(Circle().strokeBorder(row.color, lineWidth: 1.5))
            .frame(width: 8, height: 8)
            .padding(4)
            .contentShape(Rectangle())
            .gesture(link)
            .help("拖曳到另一個任務以建立相依關係")
            .offset(x: width, y: GanttStyle.rowHeight / 2 - 8)
            .accessibilityHidden(true)
    }
}

/// Bar with a downward tip at both ends.
private struct GanttBracket: Shape {
    func path(in rect: CGRect) -> Path {
        let bar = rect.height * 0.45
        let tip = min(rect.height * 0.6, rect.width / 2)
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX - tip, y: rect.minY + bar))
            path.addLine(to: CGPoint(x: rect.minX + tip, y: rect.minY + bar))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

private struct GanttTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
