import MindBridgeCore
import SwiftUI

/// Everything on the map that is not a topic: branch lines, table grids,
/// boundaries, summaries and relationships.
struct MapLines: View {
    let sheet: Sheet
    let layout: LayoutResult
    let styles: SheetStyles
    /// Topics that are faded; so is what belongs to them.
    var faded: Set<String> = []
    let scale: CGFloat
    let place: (LayoutPoint) -> CGPoint
    var selected: CanvasMark?

    var body: some View {
        Canvas { context, _ in
            var faint = context
            faint.opacity = 0.25
            let sidedTimelines = sidedTimelines
            for zone in layout.zones { draw(zone, in: context) }
            for boundary in layout.boundaries {
                draw(boundary, in: faded.contains(boundary.ownerId) ? faint : context)
            }
            drawTable(in: context)
            for connector in layout.connectors {
                draw(connector, in: faded.contains(connector.toId) ? faint : context,
                     hasDot: connector.kind == .diagonal && sidedTimelines.contains(connector.fromId))
            }
            // Relationships go behind topics, also behind unfilled ones;
            // but a table is nothing but topics, it would hide them.
            var behind = context
            behind.clip(to: Path { path in
                for (id, frame) in layout.frames where !layout.cellTopicIds.contains(id) {
                    path.addRect(rect(frame))
                }
            }, options: .inverse)
            for relationship in sheet.relationships {
                let isFaded = faded.contains(relationship.end1Id) || faded.contains(relationship.end2Id)
                behind.opacity = isFaded ? 0.25 : 1
                draw(relationship, in: behind, labels: isFaded ? faint : context)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Their branches have a dot on the axis.
    private var sidedTimelines: Set<String> {
        var ids: Set<String> = []
        sheet.rootTopic.walk { if $0.structureClass?.contains("timeline.sided") == true { ids.insert($0.id) } }
        return ids
    }

    private func rect(_ frame: LayoutRect) -> CGRect {
        CGRect(origin: place(frame.origin),
               size: CGSize(width: frame.size.width * scale, height: frame.size.height * scale))
    }

    private func color(_ hex: String?) -> Color { Color(hex: hex) ?? .secondary }

    private func stroke(_ width: Double, _ pattern: LineStyle.Pattern) -> StrokeStyle {
        StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round,
                    dash: pattern.dashes.map { $0 * max(width, 1) * scale })
    }

    // MARK: Branch lines

    private func draw(_ connector: Connector, in context: GraphicsContext, hasDot: Bool) {
        let parent = styles[connector.fromId], child = styles[connector.toId]
        if connector.kind == .summary {
            let style = sheet.summaryStyle(owner: connector.fromId, topicId: connector.toId)
            context.stroke(Path(connector, transform: place),
                           with: .color(color(style.color ?? parent.branchColor)),
                           style: stroke(style.width, .solid))
            return
        }
        if connector.kind == .callout {
            context.stroke(Path(connector, transform: place),
                           with: .color(color(child.fill ?? child.borderColor)),
                           style: stroke(1.5, .solid))
            return
        }
        // An axis or a brace belongs to the parent, not to one child.
        let isShared = connector.kind == .axisStem || connector.kind == .brace
        // The last branch paints over the others along an axis.
        let owner = connector.kind == .axisStem
            ? sheet.rootTopic.find(id: connector.fromId)?.children.last.map { styles[$0.id] } ?? parent : child
        let tint = color(owner.line.color ?? owner.branchColor)
        var context = context
        if connector.kind == .central, parent.fill == nil, let frame = layout.frames[connector.fromId] {
            context.clip(to: Path(rect(frame)), options: .inverse)
        }
        var path = Path(joined(connector, parent, child).shaped(parent.line.shape), transform: place)
        if parent.line.isHandDrawn {
            path = path.handDrawn(seed: connector.toId.stableSeed, amplitude: 1.2 * scale)
        }
        if parent.line.isTapered, connector.kind == .bezier || connector.kind == .central {
            context.fill(tapered(path, from: 9 * scale, to: parent.line.width * scale),
                         with: .color(tint))
        } else {
            context.stroke(path, with: .color(tint),
                           style: stroke(parent.line.width, parent.line.pattern))
        }
        if hasDot {
            let center = place(connector.end), radius = max(4, parent.line.width * 1.6) * scale
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                width: radius * 2, height: radius * 2)), with: .color(tint))
            let points = path.sampled(every: 3)
            if let arrow = parent.line.arrow, points.count > 3 {
                drawArrow(arrow, at: points[0], from: points[3], size: (5 + parent.line.width * 1.5) * scale, tint, context)
            }
        } else if let arrow = parent.line.arrow, !isShared, parent.line.shape != .none {
            let points = path.sampled(every: 3)
            guard points.count > 3 else { return }
            drawArrow(arrow, at: points[points.count - 1], from: points[points.count - 4],
                      size: (5 + parent.line.width * 1.5) * scale, tint, context)
        }
    }

    /// A line to or from an underlined topic runs into its underline.
    private func joined(_ connector: Connector, _ parent: ResolvedStyle, _ child: ResolvedStyle) -> Connector {
        guard connector.kind == .bezier || connector.kind == .central else { return connector }
        func drop(_ id: String, _ style: ResolvedStyle) -> Double {
            guard style.shape == .underline || style.shape == .doubleUnderline, style.borderWidth > 0,
                  let frame = layout.frames[id] else { return 0 }
            return frame.size.height / 2 - style.borderWidth / 2
        }
        var copy = connector
        let from = connector.kind == .central ? 0 : drop(connector.fromId, parent)
        let to = drop(connector.toId, child)
        copy.start.y += from; copy.control1.y += from
        copy.end.y += to; copy.control2.y += to
        return copy
    }

    private func tapered(_ path: Path, from start: CGFloat, to end: CGFloat) -> Path {
        let points = path.sampled(every: 5)
        guard points.count > 2 else { return path.strokedPath(StrokeStyle(lineWidth: end)) }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for index in points.indices {
            let before = points[max(index - 1, 0)], after = points[min(index + 1, points.count - 1)]
            let length = max(hypot(after.x - before.x, after.y - before.y), 0.001)
            let share = CGFloat(index) / CGFloat(points.count - 1)
            let half = (start + (end - start) * share) / 2
            let normal = CGPoint(x: -(after.y - before.y) / length * half,
                                 y: (after.x - before.x) / length * half)
            left.append(CGPoint(x: points[index].x + normal.x, y: points[index].y + normal.y))
            right.append(CGPoint(x: points[index].x - normal.x, y: points[index].y - normal.y))
        }
        return Path { path in
            path.addLines(left + right.reversed())
            path.closeSubpath()
        }
    }

    // MARK: Tables

    private func drawTable(in context: GraphicsContext) {
        // The title cell sets the look of the lines and the header.
        let title = layout.cellTopicIds.map { styles[$0] }.min { $0.depth < $1.depth }
        let line = GraphicsContext.Shading.color(Color(hex: title?.gridColor) ?? .secondary.opacity(0.55))
        for box in layout.tableBoxes {
            context.stroke(Path(rect(box)), with: line, lineWidth: scale)
        }
        for header in layout.tableHeaders {
            let area = rect(header.frame)
            let fill = title?.fill.flatMap { HexColor.lightened($0, towardsWhite: 0.1) }
            context.fill(Path(area), with: .color(Color(hex: fill) ?? .secondary.opacity(0.14)))
            context.stroke(Path(area), with: line, lineWidth: scale)
            context.draw(Text(header.title).font(.system(size: 12 * scale, weight: .semibold))
                .foregroundColor(fill.flatMap { Color(hex: HexColor.contrastingTextColor(forFill: $0)) } ?? textColor),
                         at: CGPoint(x: area.midX, y: area.midY))
        }
    }

    private var textColor: Color {
        sheet.themeBackgroundColor == nil ? .primary : SheetStyles.isDark(sheet) ? .white : .black
    }

    // MARK: Zones

    /// The tab above a zone, in map units; the canvas needs it for clicks.
    static func zoneTitleSize(_ zone: Zone) -> CGSize {
        let text = zoneTitle(zone) as NSString
        return CGSize(width: ceil(text.size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width) + 22,
                      height: 24)
    }

    private static func zoneTitle(_ zone: Zone) -> String {
        zone.isFolded ? "▸ \(zone.title)（\(zone.topicIds.count)）" : zone.title.isEmpty ? "專區" : zone.title
    }

    private func draw(_ zone: ZoneFrame, in context: GraphicsContext) {
        guard var model = sheet.zones.first(where: { $0.id == zone.zoneId }) else { return }
        model.isFolded = zone.isFolded
        let style = sheet.style(of: model), area = rect(zone.frame), isSelected = selected == .zone(zone.zoneId)
        let tint = Color(hex: style.color) ?? .secondary
        if !zone.isFolded {
            var path = Path(roundedRect: area, cornerRadius: 4 * scale)
            if style.isHandDrawn { path = path.handDrawn(seed: zone.zoneId.stableSeed, amplitude: 1.5 * scale) }
            if let fill = Color(hex: style.fill) { context.fill(path, with: .color(fill)) }
            if style.width > 0 { context.stroke(path, with: .color(tint), style: stroke(style.width, style.pattern)) }
            if isSelected {
                context.stroke(Path(roundedRect: area.insetBy(dx: -4, dy: -4), cornerRadius: 6), with: .color(.accentColor), lineWidth: 1.5)
            }
        }
        let size = Self.zoneTitleSize(model)
        let tab = CGRect(x: area.minX, y: area.minY - ZoneFrame.titleHeight * scale,
                         width: size.width * scale, height: size.height * scale)
        let ink: Color
        if style.width > 0 {
            context.fill(Path(roundedRect: tab, cornerRadius: 5 * scale), with: .color(tint))
            ink = Color(hex: style.textColor ?? HexColor.contrastingTextColor(forFill: style.color ?? "#8A9099")) ?? .white
        } else {
            ink = Color(hex: style.textColor) ?? textColor
        }
        if isSelected, zone.isFolded {
            context.stroke(Path(roundedRect: tab.insetBy(dx: -4, dy: -4), cornerRadius: 7), with: .color(.accentColor), lineWidth: 1.5)
        }
        context.draw(Text(Self.zoneTitle(model).transformed(style.textTransform))
            .font(.system(size: 12 * scale, weight: .medium)).foregroundColor(ink), at: CGPoint(x: tab.midX, y: tab.midY))
    }

    // MARK: Boundaries

    private func draw(_ frame: BoundaryFrame, in context: GraphicsContext) {
        guard let boundary = sheet.rootTopic.find(id: frame.ownerId)?.boundaries
            .first(where: { $0.id == frame.boundaryId }) else { return }
        let style = sheet.style(of: boundary)
        let tint = Color(hex: style.color) ?? color(styles[frame.ownerId].branchColor)
        // Beside a table, whose cells would cover it.
        let isTable = layout.cellTopicIds.contains(frame.ownerId)
        let titleHeight = boundary.title.isEmpty || isTable ? 0 : LayoutEngine.boundaryTitleHeight * scale
        var area = rect(frame.frame)
        area.origin.y += titleHeight
        area.size.height -= titleHeight
        var path = Self.boundaryPath(style.shape, in: area, scale: scale)
        if style.isHandDrawn {
            path = path.handDrawn(seed: boundary.id.stableSeed, amplitude: 1.5 * scale)
        }
        if !style.isUnfilled { context.fill(path, with: .color((Color(hex: style.fill) ?? tint).opacity(0.12))) }
        context.stroke(path, with: .color(tint), style: stroke(style.width, style.pattern))
        if selected == .boundary(ownerId: frame.ownerId, id: frame.boundaryId) {
            context.stroke(Path(area.insetBy(dx: -4, dy: -4)), with: .color(.accentColor),
                           lineWidth: 1.5)
        }
        if !boundary.title.isEmpty {
            // A tab on the upper edge.
            let ink = style.color ?? styles[frame.ownerId].branchColor
            let text = context.resolve(Text(boundary.title.transformed(style.textTransform))
                .font(.system(size: min(max(style.fontSize ?? 12, 9), 14) * scale, weight: .semibold))
                .foregroundColor(Color(hex: style.textColor ?? HexColor.contrastingTextColor(forFill: ink)) ?? .white))
            let size = text.measure(in: CGSize(width: max(area.width - 40 * scale, 1), height: 100))
            let height = isTable ? 19 * scale : titleHeight
            let tab = CGRect(x: isTable ? area.maxX : area.minX + 14 * scale, y: isTable ? area.minY : area.minY - height,
                             width: size.width + 16 * scale, height: height)
            let corner = style.shape == "rect" ? 0 : 5 * scale
            context.fill(Path(roundedRect: tab, cornerRadii: isTable
                ? RectangleCornerRadii(bottomTrailing: corner, topTrailing: corner)
                : RectangleCornerRadii(topLeading: corner, topTrailing: corner)),
                         with: .color(tint))
            context.draw(text, in: CGRect(x: tab.minX + 8 * scale, y: tab.midY - size.height / 2,
                                          width: size.width, height: size.height))
        }
    }

    static func boundaryPath(_ shape: String, in area: CGRect, scale: CGFloat) -> Path {
        switch shape {
        case "rect": return Path(area)
        case "scallops", "waves":
            return Path { path in
                let step = 18 * scale, bulge = (shape == "waves" ? 5 : 9) * scale
                let across = max(2, Int(area.width / step)), down = max(2, Int(area.height / step))
                let corners = [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY),
                               CGPoint(x: area.maxX, y: area.maxY), CGPoint(x: area.minX, y: area.maxY)]
                path.move(to: corners[0])
                for side in 0..<4 {
                    let a = corners[side], b = corners[(side + 1) % 4]
                    let count = side.isMultiple(of: 2) ? across : down
                    let outward = [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0),
                                   CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0)][side]
                    for index in 0..<count {
                        let from = CGFloat(index) / CGFloat(count), to = CGFloat(index + 1) / CGFloat(count)
                        let middle = (from + to) / 2
                        path.addQuadCurve(
                            to: CGPoint(x: a.x + (b.x - a.x) * to, y: a.y + (b.y - a.y) * to),
                            control: CGPoint(x: a.x + (b.x - a.x) * middle + outward.x * bulge,
                                             y: a.y + (b.y - a.y) * middle + outward.y * bulge))
                    }
                }
                path.closeSubpath()
            }
        default: return Path(roundedRect: area, cornerRadius: 12 * scale)
        }
    }

    // MARK: Relationships

    private func draw(_ relationship: Relationship, in context: GraphicsContext,
                      labels: GraphicsContext) {
        guard let geometry = RelationshipGeometry(relationship, sheet: sheet, layout: layout)
        else { return }
        let style = sheet.style(of: relationship)
        let tint = Color(hex: style.color) ?? Color(hex: "#D65A7E")!
        var path = geometry.path(shape: style.shape, place: place)
        if style.isHandDrawn {
            path = path.handDrawn(seed: relationship.id.stableSeed, amplitude: 1.5 * scale)
        }
        if selected == .relationship(relationship.id) {
            context.stroke(path, with: .color(.accentColor.opacity(0.3)),
                           style: StrokeStyle(lineWidth: (style.width + 7) * scale, lineCap: .round))
        }
        context.stroke(path, with: .color(tint), style: stroke(style.width, style.pattern))
        let points = path.sampled(every: 4)
        if points.count > 3 {
            let size = (6 + style.width * 2) * scale
            drawArrow(style.endArrow, at: points[points.count - 1],
                      from: points[points.count - 4], size: size, tint, context)
            drawArrow(style.beginArrow, at: points[0], from: points[3], size: size, tint, context)
        }
        if !relationship.title.isEmpty, !points.isEmpty {
            let text = context.resolve(Text(relationship.title)
                .font(.system(size: 12 * scale)).foregroundColor(Color(hex: style.textColor) ?? tint))
            let size = text.measure(in: CGSize(width: 240 * scale, height: 200 * scale))
            let middle = clearSpot(on: points, for: CGSize(width: size.width + 12,
                                                           height: size.height + 8))
            // The line stops behind its label.
            labels.fill(Path(roundedRect: CGRect(x: middle.x - size.width / 2 - 4,
                                                  y: middle.y - size.height / 2 - 2,
                                                  width: size.width + 8, height: size.height + 4),
                              cornerRadius: 4),
                         with: .color(Color(hex: sheet.themeBackgroundColor)
                                      ?? Color(nsColor: .windowBackgroundColor)))
            labels.draw(text, in: CGRect(x: middle.x - size.width / 2,
                                         y: middle.y - size.height / 2,
                                         width: size.width, height: size.height))
        }
    }

    /// The point nearest the middle of a line where a label of this size
    /// covers no topic, or else covers least.
    private func clearSpot(on points: [CGPoint], for size: CGSize) -> CGPoint {
        let topics = layout.frames.values.map(rect)
        // Branch lines should not be cut by it either.
        let extent = CGRect(x: points.map(\.x).min()!, y: points.map(\.y).min()!, width: 0, height: 0)
            .union(CGRect(x: points.map(\.x).max()!, y: points.map(\.y).max()!, width: 0, height: 0))
            .insetBy(dx: -size.width, dy: -size.height)
        let lines = layout.connectors.prefix(2_000).filter { $0.kind != .callout }.compactMap { connector -> [CGPoint]? in
            let path = Path(connector.shaped(styles[connector.fromId].line.shape), transform: place)
            return path.boundingRect.insetBy(dx: -1, dy: -1).intersects(extent) ? path.sampled(every: 6) : nil
        }
        let middle = points.count / 2
        var best = (covered: CGFloat.infinity, point: points[middle])
        for step in 0...middle {
            for index in [middle + step, middle - step] where points.indices.contains(index) {
                let label = CGRect(x: points[index].x - size.width / 2,
                                   y: points[index].y - size.height / 2,
                                   width: size.width, height: size.height)
                let covered = topics.reduce(0) { sum, topic in
                    let shared = topic.intersection(label)
                    return shared.isNull ? sum : sum + shared.width * shared.height
                } + (lines.contains { $0.contains(where: label.contains) } ? size.height : 0)
                if covered == 0 { return points[index] }
                if covered < best.covered { best = (covered, points[index]) }
            }
        }
        return best.point
    }

    private func drawArrow(_ kind: String, at tip: CGPoint, from back: CGPoint, size: CGFloat,
                           _ tint: Color, _ context: GraphicsContext) {
        guard kind != "none", !kind.isEmpty else { return }
        let angle = atan2(tip.y - back.y, tip.x - back.x)
        func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            CGPoint(x: tip.x + (cos(angle) * along - sin(angle) * across) * size,
                    y: tip.y + (sin(angle) * along + cos(angle) * across) * size)
        }
        switch kind {
        case "dot", "ring":
            let circle = Path(ellipseIn: CGRect(x: tip.x - size * 0.4, y: tip.y - size * 0.4,
                                                width: size * 0.8, height: size * 0.8))
            context.fill(circle, with: .color(tint))
        case "diamond":
            context.fill(Path { $0.addLines([point(0, 0), point(-0.5, 0.4), point(-1, 0),
                                             point(-0.5, -0.4)]) }, with: .color(tint))
        case "square":
            context.fill(Path { $0.addLines([point(0, 0.35), point(-0.7, 0.35), point(-0.7, -0.35),
                                             point(0, -0.35)]) }, with: .color(tint))
        case "normal":
            context.stroke(Path { $0.addLines([point(-0.9, 0.5), point(0, 0), point(-0.9, -0.5)]) },
                           with: .color(tint), style: stroke(2, .solid))
        default: // triangle, spearhead and the like
            context.fill(Path { $0.addLines([point(0, 0), point(-1, 0.45), point(-0.75, 0),
                                             point(-1, -0.45)]) }, with: .color(tint))
        }
    }
}

extension SheetStyles {
    static func isDark(_ sheet: Sheet) -> Bool {
        guard let hex = sheet.themeBackgroundColor, let color = NSColor(Color(hex: hex) ?? .white)
            .usingColorSpace(.sRGB) else { return false }
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent
            + 0.0722 * color.blueComponent < 0.4
    }
}

/// Where a relationship starts, ends and bends, in map coordinates.
struct RelationshipGeometry {
    var start: LayoutPoint
    var end: LayoutPoint
    var control1: LayoutPoint
    var control2: LayoutPoint

    init?(_ relationship: Relationship, sheet: Sheet, layout: LayoutResult) {
        /// The topic itself, or the nearest visible ancestor of a folded one.
        func frame(_ id: String) -> LayoutRect? {
            var id: String? = id
            while let current = id {
                if let frame = layout.frames[current] { return frame }
                id = sheet.rootTopic.parent(of: current)?.id
            }
            return nil
        }
        guard let from = frame(relationship.end1Id), let to = frame(relationship.end2Id),
              from != to else { return nil }
        let isStraight = sheet.style(of: relationship).shape == "straight"
        /// Where the line touches a topic: where the file says, or on the
        /// way to what it goes to.
        func touch(_ index: String, _ topic: LayoutRect, _ other: LayoutRect, _ control: LayoutPoint) -> LayoutPoint {
            if let point = relationship.rawFields["lineEndPoints"]?[index], let x = point["x"]?.numberValue,
               let y = point["y"]?.numberValue, x != 0 || y != 0 {
                return Self.edge(of: topic, towards: LayoutPoint(x: topic.center.x + x, y: topic.center.y + y))
            }
            return Self.edge(of: topic, towards: isStraight ? other.center : control)
        }
        let a = from.center, b = to.center
        let distance = max(((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot(), 1)
        let points = relationship.rawFields["controlPoints"]
        /// Bow to one side, more for longer lines.
        var bow = min(distance * 0.28, 120)
        func control(_ index: String, from center: LayoutPoint, share: Double) -> LayoutPoint {
            if let point = points?[index], let x = point["x"]?.numberValue,
               let y = point["y"]?.numberValue {
                return LayoutPoint(x: center.x + x, y: center.y + y)
            }
            // XMind 8: turned from the straight line, as a share of it.
            if let point = points?[index], let angle = point["angle"]?.numberValue,
               let amount = point["amount"]?.numberValue {
                let other = index == "0" ? b : a
                let dx = other.x - center.x, dy = other.y - center.y
                return LayoutPoint(x: center.x + (dx * cos(angle) - dy * sin(angle)) * amount,
                                   y: center.y + (dx * sin(angle) + dy * cos(angle)) * amount)
            }
            return LayoutPoint(x: a.x + (b.x - a.x) * share + (b.y - a.y) / distance * bow,
                               y: a.y + (b.y - a.y) * share - (b.x - a.x) / distance * bow)
        }
        control1 = control("0", from: a, share: 0.25)
        control2 = control("1", from: b, share: 0.75)
        start = touch("0", from, to, control1)
        end = touch("1", to, from, control2)
        // As long as nobody has bent it, the line goes around other
        // topics, or it would come out behind them in pieces.
        guard points == nil, sheet.style(of: relationship).shape == "curved" else { return }
        let others = layout.frames.values.filter { $0 != from && $0 != to }
        guard others.count < 1_500 else { return }
        /// What is hidden, and how far out the line swings for it.
        func cost(_ amount: Double) -> Double {
            Double(hiddenLength(behind: others)) + abs(amount) * distance / 70
        }
        let bounds = layout.bounds
        var best = (cost: cost(min(0.28, 120 / distance)), line: self)
        for amount in [-0.28, 0.5, -0.5, 0.8, -0.8] {
            bow = distance * amount
            control1 = control("0", from: a, share: 0.25)
            control2 = control("1", from: b, share: 0.75)
            start = Self.edge(of: from, towards: control1)
            end = Self.edge(of: to, towards: control2)
            // The curve reaches three quarters of the way to its controls.
            let isInside = [control1, control2].allSatisfy {
                $0.x > bounds.minX - 90 && $0.x < bounds.maxX + 90
                    && $0.y > bounds.minY - 60 && $0.y < bounds.maxY + 60
            }
            if isInside, cost(amount) < best.cost - 0.5 { best = (cost(amount), self) }
        }
        self = best.line
    }

    /// Samples of the curve, out of 32, that lie in one of the topics.
    private func hiddenLength(behind topics: [LayoutRect]) -> Int {
        (1..<32).reduce(0) { count, step in
            let t = Double(step) / 32, u = 1 - t
            let x = u * u * u * start.x + 3 * u * u * t * control1.x + 3 * u * t * t * control2.x + t * t * t * end.x
            let y = u * u * u * start.y + 3 * u * u * t * control1.y + 3 * u * t * t * control2.y + t * t * t * end.y
            return topics.contains { x > $0.minX - 3 && x < $0.maxX + 3 && y > $0.minY - 3 && y < $0.maxY + 3 }
                ? count + 1 : count
        }
    }

    /// Where the line from the centre towards a point leaves the topic,
    /// plus a small gap.
    private static func edge(of rect: LayoutRect, towards point: LayoutPoint) -> LayoutPoint {
        let center = rect.center
        let dx = point.x - center.x, dy = point.y - center.y
        guard dx != 0 || dy != 0 else { return center }
        let share = min(dx == 0 ? .infinity : (rect.size.width / 2 + 5) / abs(dx),
                        dy == 0 ? .infinity : (rect.size.height / 2 + 5) / abs(dy))
        return LayoutPoint(x: center.x + dx * min(share, 1), y: center.y + dy * min(share, 1))
    }

    func path(shape: String, place: (LayoutPoint) -> CGPoint) -> Path {
        Path { path in
            path.move(to: place(start))
            switch shape {
            case "straight": path.addLine(to: place(end))
            case "angled", "zigzag":
                path.addLine(to: place(control1))
                path.addLine(to: place(control2))
                path.addLine(to: place(end))
            default:
                path.addCurve(to: place(end), control1: place(control1), control2: place(control2))
            }
        }
    }
}

extension Relationship {
    /// Someone has given the line its curve or its ends.
    var isBent: Bool { rawFields["controlPoints"] != nil || rawFields["lineEndPoints"] != nil }

    mutating func straighten() {
        rawFields["controlPoints"] = nil
        rawFields["lineEndPoints"] = nil
    }
}
