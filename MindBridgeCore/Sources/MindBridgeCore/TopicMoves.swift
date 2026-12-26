import Foundation

/// Moving topics while boundaries and summaries stay on the topics they
/// were drawn around. Ranges are child indices, so every move has to
/// work them out again.
extension Topic {
    /// Boundaries and summaries whose topics all move, with those topics.
    private struct CarriedMarks {
        var boundaries: [(Boundary, covered: [String])] = []
        var summaries: [(Summary, topic: Topic?, covered: [String])] = []
    }

    /// Move topics under a parent, before one of its children or, when
    /// `anchor` is nil, at the end. False, and nothing changed, when the
    /// parent goes away with them: it is in a moved branch, or in the
    /// summary of one.
    @discardableResult
    public mutating func move(ids: [String], toParent parentId: String, before anchor: String?) -> Bool {
        let original = self
        let before = find(id: parentId)?.coveredIds() ?? [:]
        let (topics, marks) = detach(ids: ids)
        let isMoved = !topics.isEmpty && update(id: parentId) { parent in
            var ranges = parent.coveredIds()
            var at = anchor.flatMap { id in parent.children.firstIndex { $0.id == id } }
                ?? parent.children.count
            for var topic in topics {
                topic.position = nil // attached from now on
                parent.children.insert(topic, at: at)
                at += 1
            }
            // Reordered within a range, also to its edge: still in it.
            for key in ranges.keys {
                guard let covered = before[key], ids.allSatisfy(covered.contains) else { continue }
                let indices = parent.children.indices.filter { covered.contains(parent.children[$0].id) }
                if let first = indices.first, let last = indices.last,
                   last - first == indices.count - 1 { ranges[key] = covered }
            }
            parent.restoreRanges(ranges)
            parent.attach(marks)
        }
        if !isMoved { self = original }
        return isMoved
    }

    /// Take topics off the map as free topics of this one, the root.
    public mutating func makeFree(ids: [String], at positions: [String: TopicPosition]) {
        let (topics, marks) = detach(ids: ids)
        for var topic in topics {
            let position = positions[topic.id] ?? TopicPosition(x: 0, y: 0)
            topic.position = position
            // Free topics have no siblings to share a range with: a
            // boundary goes around the topic itself, a summary becomes a
            // free topic beside it.
            for (boundary, covered) in marks.boundaries where covered.contains(topic.id) {
                var own = boundary
                if covered.first != topic.id { own.id = Topic.makeId() }
                own.range = RangeString.master
                topic.boundaries.append(own)
            }
            detachedChildren.append(topic)
            for (_, summary, covered) in marks.summaries where covered.first == topic.id {
                guard var summary else { continue }
                summary.position = TopicPosition(x: position.x + 240, y: position.y)
                detachedChildren.append(summary)
            }
        }
    }

    /// Put other topics in the place of one child; ranges that covered it
    /// cover them.
    public mutating func replaceChild(id: String, with topics: [Topic]) {
        guard let index = children.firstIndex(where: { $0.id == id }) else { return }
        var ranges = coveredIds()
        for (key, ids) in ranges {
            ranges[key] = ids.flatMap { $0 == id ? topics.map(\.id) : [$0] }
        }
        children.replaceSubrange(index...index, with: topics)
        restoreRanges(ranges)
    }

    /// Remove topics from wherever they are; marks around only these
    /// topics come along.
    private mutating func detach(ids: [String]) -> ([Topic], CarriedMarks) {
        let moving = Set(ids)
        var marks = CarriedMarks()
        var found: [String: Topic] = [:]
        updateAllLists { owner in
            guard owner.children.contains(where: { moving.contains($0.id) }) else {
                owner.takeOthers(moving, into: &found)
                return
            }
            let ranges = owner.coveredIds()
            for (key, covered) in ranges where !covered.isEmpty && covered.allSatisfy(moving.contains) {
                if let index = owner.boundaries.firstIndex(where: { "b" + $0.id == key }) {
                    marks.boundaries.append((owner.boundaries.remove(at: index), covered))
                } else if let index = owner.summaries.firstIndex(where: { "s" + $0.id == key }) {
                    let summary = owner.summaries.remove(at: index)
                    let at = owner.summaryTopics.firstIndex { $0.id == summary.topicId }
                    marks.summaries.append((summary, at.map { owner.summaryTopics.remove(at: $0) }, covered))
                }
            }
            for child in owner.children where moving.contains(child.id) { found[child.id] = child }
            owner.children.removeAll { moving.contains($0.id) }
            owner.restoreRanges(ranges)
            owner.takeOthers(moving, into: &found)
        }
        return (ids.compactMap { found[$0] }, marks)
    }

    private mutating func takeOthers(_ moving: Set<String>, into found: inout [String: Topic]) {
        for topic in detachedChildren + callouts + summaryTopics where moving.contains(topic.id) {
            found[topic.id] = topic
            summaries.removeAll { $0.topicId == topic.id }
        }
        detachedChildren.removeAll { moving.contains($0.id) }
        callouts.removeAll { moving.contains($0.id) }
        summaryTopics.removeAll { moving.contains($0.id) }
    }

    /// Parents before their children, so a moved branch leaves whole.
    private mutating func updateAllLists(_ change: (inout Topic) -> Void) {
        change(&self)
        _ = inChildLists { list in
            for index in list.indices { list[index].updateAllLists(change) }
            return false
        }
    }

    /// The children each boundary ("b" + id) and summary ("s" + id) covers.
    private func coveredIds() -> [String: [String]] {
        var result: [String: [String]] = [:]
        func add(_ key: String, _ range: ClosedRange<Int>?) {
            guard let range else { return }
            result[key] = children.indices.filter(range.contains).map { children[$0].id }
        }
        for boundary in boundaries { add("b" + boundary.id, boundary.childRange) }
        for summary in summaries { add("s" + summary.id, summary.childRange) }
        return result
    }

    /// From the first to the last covered child that is still here, so
    /// topics put in between are covered too. Nothing left: the mark goes.
    private mutating func restoreRanges(_ covered: [String: [String]]) {
        func range(_ key: String, _ old: String) -> String? {
            guard let ids = covered[key] else { return old }
            let indices = children.indices.filter { ids.contains(children[$0].id) }
            guard let first = indices.first, let last = indices.last else { return nil }
            return RangeString.format(first...last)
        }
        boundaries = boundaries.compactMap { boundary in
            range("b" + boundary.id, boundary.range).map { var copy = boundary; copy.range = $0; return copy }
        }
        summaries = summaries.compactMap { summary in
            range("s" + summary.id, summary.range).map { var copy = summary; copy.range = $0; return copy }
        }
        let kept = Set(summaries.map(\.topicId))
        summaryTopics.removeAll { !kept.contains($0.id) }
    }

    private mutating func attach(_ marks: CarriedMarks) {
        var ranges = coveredIds()
        for (boundary, covered) in marks.boundaries {
            boundaries.append(boundary)
            ranges["b" + boundary.id] = covered
        }
        for (summary, topic, covered) in marks.summaries {
            summaries.append(summary)
            if let topic { summaryTopics.append(topic) }
            ranges["s" + summary.id] = covered
        }
        restoreRanges(ranges)
    }
}

extension Sheet {
    /// Drop relationships that lost an end since `before`.
    public mutating func removeDanglingRelationships(since before: Sheet) {
        var old: Set<String> = [], new: Set<String> = []
        before.rootTopic.walk { old.insert($0.id) }
        rootTopic.walk { new.insert($0.id) }
        let gone = old.subtracting(new)
        relationships.removeAll { gone.contains($0.end1Id) || gone.contains($0.end2Id) }
    }
}
