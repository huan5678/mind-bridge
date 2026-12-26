import Foundation

extension LayoutResult {
    public enum Direction: Sendable { case up, down, left, right }

    /// Topic an arrow key goes to: along the tree first (siblings,
    /// children, parent), by position only where the tree has nothing.
    public func neighbor(of id: String, _ direction: Direction, in sheet: Sheet) -> String? {
        guard let current = frames[id], let topic = sheet.rootTopic.find(id: id) else { return nil }
        let parent = sheet.rootTopic.parent(of: id)
        let isVertical = direction == .up || direction == .down

        /// Gap in the direction, and offset across it; nil when not there.
        func distance(to frame: LayoutRect, slack: Double = 1) -> (along: Double, aside: Double)? {
            let along: Double = switch direction {
            case .up: current.minY - frame.maxY
            case .down: frame.minY - current.maxY
            case .left: current.minX - frame.maxX
            case .right: frame.minX - current.maxX
            }
            guard along > -slack else { return nil }
            return (max(along, 0), isVertical ? abs(frame.center.x - current.center.x)
                                              : abs(frame.center.y - current.center.y))
        }
        func nearest(_ ids: [String], asideWeight: Double) -> String? {
            ids.compactMap { other -> (String, Double)? in
                guard other != id, let frame = frames[other], let d = distance(to: frame) else { return nil }
                return (other, d.along + d.aside * asideWeight)
            }.min { $0.1 < $1.1 }?.0
        }

        let siblings = parent?.children.map(\.id).contains(id) == true ? parent!.children.map(\.id) : []
        let above = parent.map { sheet.effectiveStructure(of: $0.id) }
        let below = sheet.effectiveStructure(of: id)
        let sideways: Set<StructureType> = [.orgChart, .timeline, .fishbone]
        let children = topic.children.map(\.id)

        // Between siblings, on the same side of the parent.
        if let above, sideways.contains(above) != isVertical, let parentFrame = frames[parent!.id] {
            let sameSide = siblings.filter { sibling in
                guard above == .mindMap, let frame = frames[sibling] else { return true }
                return (frame.center.x < parentFrame.center.x) == (current.center.x < parentFrame.center.x)
            }
            // Down from a topic whose children hang below it: into them.
            if below == .tree, direction == .down, !topic.collapsed, let first = children.first {
                return first
            }
            if let next = nearest(sameSide, asideWeight: 0) { return next }
            if above == .tree, direction == .up, siblings.first == id { return parent!.id }
        }

        if isVertical {
            let related = (below == .mindMap || below == .logic || below == .brace ? [] : children)
                + (above == .mindMap || above == .logic || above == .brace ? [] : [parent?.id].compactMap { $0 })
            if let next = nearest(related, asideWeight: 1) { return next }
            // The next column over is not "below": stay on this level.
            var levels: [String: Int] = [:]
            func visit(_ topic: Topic, _ level: Int) {
                levels[topic.id] = level
                topic.allChildren.forEach { visit($0, level + 1) }
            }
            visit(sheet.rootTopic, 0)
            let sameLevel = frames.keys.sorted().filter { levels[$0] == levels[id] }
            let side = current.center.x < 0
            return nearest(sameLevel.filter { (frames[$0]!.center.x < 0) == side }, asideWeight: 0.2)
                ?? nearest(frames.keys.sorted(), asideWeight: 2)
        }

        // Towards the children or back to the parent. Hanging children
        // start below their parent, so compare the near edges.
        func isTowards(_ frame: LayoutRect) -> Bool {
            direction == .right ? frame.minX > current.minX + 4 && frame.maxX > current.maxX - 4
                : frame.maxX < current.maxX - 4 && frame.minX < current.minX + 4
        }
        if below != .orgChart, !topic.collapsed {
            let ahead = children.filter { frames[$0].map(isTowards) ?? false }
            if let next = ahead.min(by: {
                abs(frames[$0]!.center.y - current.center.y) < abs(frames[$1]!.center.y - current.center.y)
            }) { return next }
        }
        if let parent {
            // A summary faces the topics it covers, and they it.
            if let summary = parent.summaries.first(where: { $0.topicId == id }), let range = summary.childRange,
               let next = nearest(parent.children.indices.filter(range.contains).map { parent.children[$0].id },
                                  asideWeight: 1) { return next }
            if above != .orgChart, frames[parent.id].map(isTowards) == true { return parent.id }
            if let index = siblings.firstIndex(of: id),
               let next = nearest(parent.summaries.filter { $0.childRange?.contains(index) == true }
                                    .map(\.topicId), asideWeight: 1) { return next }
        }
        // The centre and free topics can go anywhere.
        return parent == nil || topic.isFreeTopic ? nearest(frames.keys.sorted(), asideWeight: 2) : nil
    }
}

extension Topic {
    /// Topics from this one down to the one with the id, both included.
    public func path(to id: String) -> [Topic]? {
        if self.id == id { return [self] }
        for child in allChildren {
            if let rest = child.path(to: id) { return [self] + rest }
        }
        return nil
    }
}
