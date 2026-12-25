import Foundation

public enum NavigationDirection: Equatable, Sendable {
    case up, down, left, right
}

/// Pure value-type tree editing. Every function takes a root `Topic`
/// (usually `sheet.rootTopic`) and returns a new root, or `nil` when
/// the operation is not valid (unknown id, deleting/moving the root,
/// moving a topic into its own subtree, indenting with no previous
/// sibling, …). The App layer assigns the result back and snapshots the
/// old value for undo. Free topics (detached children) participate:
/// they can be deleted, duplicated, moved under a normal topic, and
/// receive children/siblings within their detached list.
public enum TreeEditing {

    // MARK: Lookup

    /// Root-to-topic chain (inclusive), or nil when not found.
    public static func path(to topicId: String, in root: Topic) -> [Topic]? {
        if root.id == topicId { return [root] }
        for child in root.children + root.detachedChildren {
            if let sub = path(to: topicId, in: child) {
                return [root] + sub
            }
        }
        return nil
    }

    public static func parent(of topicId: String, in root: Topic) -> Topic? {
        guard let path = path(to: topicId, in: root), path.count >= 2 else {
            return nil
        }
        return path[path.count - 2]
    }

    public static func parentId(of topicId: String, in root: Topic) -> String? {
        parent(of: topicId, in: root)?.id
    }

    /// Depth-first pre-order of visible topics (collapsed branches show
    /// the collapsed topic but not its descendants). This is the order
    /// up/down arrow keys walk. Detached subtrees are excluded unless
    /// `includeDetached` is set, in which case each free topic's visible
    /// subtree follows the main tree.
    public static func visibleOrder(in root: Topic,
                                    includeDetached: Bool = false) -> [String] {
        var order: [String] = []
        func visit(_ topic: Topic) {
            order.append(topic.id)
            guard !topic.collapsed else { return }
            topic.children.forEach(visit)
        }
        visit(root)
        if includeDetached {
            root.detachedChildren.forEach(visit)
        }
        return order
    }

    /// Arrow-key neighbour, tree-semantically:
    /// - down/up: next/previous topic in `visibleOrder`;
    /// - right: first child (returned even when collapsed, so the UI can
    ///   expand the branch and select it);
    /// - left: parent topic.
    /// Returns nil at the edges / for unknown ids. In a mind map the UI
    /// may swap left/right for branches on the left side.
    public static func neighbor(of topicId: String,
                                direction: NavigationDirection,
                                in root: Topic) -> String? {
        switch direction {
        case .down, .up:
            let order = visibleOrder(in: root, includeDetached: true)
            guard let index = order.firstIndex(of: topicId) else { return nil }
            let target = direction == .down ? index + 1 : index - 1
            guard order.indices.contains(target) else { return nil }
            return order[target]
        case .right:
            return root.find(id: topicId)?.children.first?.id
        case .left:
            return parentId(of: topicId, in: root)
        }
    }

    // MARK: Insert

    /// Insert `child` under `parentId` (index clamped; nil appends).
    /// Inserting under a collapsed topic expands it so the new topic is
    /// visible.
    public static func insertingChild(_ child: Topic, under parentId: String,
                                      at index: Int? = nil,
                                      in root: Topic) -> Topic? {
        updating(parentId, in: root) { parent in
            let clamped = min(max(index ?? parent.children.count, 0),
                              parent.children.count)
            parent.children.insert(child, at: clamped)
            parent.collapsed = false
        }
    }

    /// Insert `sibling` immediately after (`after: true`, default) or
    /// before the given topic, in whichever list (attached/detached)
    /// contains it. The root has no siblings: returns nil.
    public static func insertingSibling(_ sibling: Topic,
                                        relativeTo topicId: String,
                                        after: Bool = true,
                                        in root: Topic) -> Topic? {
        guard root.id != topicId else { return nil }
        func recurse(_ node: Topic) -> Topic? {
            var node = node
            for list in [\Topic.children,
                         \Topic.detachedChildren] {
                if let index = node[keyPath: list].firstIndex(where: { $0.id == topicId }) {
                    node[keyPath: list].insert(sibling,
                                               at: after ? index + 1 : index)
                    return node
                }
            }
            for index in node.children.indices {
                if let updated = recurse(node.children[index]) {
                    node.children[index] = updated
                    return node
                }
            }
            for index in node.detachedChildren.indices {
                if let updated = recurse(node.detachedChildren[index]) {
                    node.detachedChildren[index] = updated
                    return node
                }
            }
            return nil
        }
        return recurse(root)
    }

    // MARK: Delete / move / indent / outdent / duplicate

    /// Remove a topic and its subtree. Deleting the root returns nil.
    public static func deleting(_ topicId: String, in root: Topic) -> Topic? {
        guard root.id != topicId else { return nil }
        return removing(topicId, from: root).root
    }

    /// Reparent a topic under `newParentId` (index clamped; nil appends).
    /// Moving the root, moving into itself or into its own descendant,
    /// and unknown ids return nil. Moving a free topic under a normal
    /// topic attaches it.
    public static func moving(_ topicId: String, toParent newParentId: String,
                              at index: Int? = nil, in root: Topic) -> Topic? {
        guard root.id != topicId, topicId != newParentId,
              let moving = root.find(id: topicId),
              moving.find(id: newParentId) == nil,
              root.find(id: newParentId) != nil,
              let without = deleting(topicId, in: root) else {
            return nil
        }
        return insertingChild(moving, under: newParentId, at: index, in: without)
    }

    /// Make a topic the last child of its previous sibling.
    /// Nil for the root, first siblings, and unknown ids.
    public static func indenting(_ topicId: String, in root: Topic) -> Topic? {
        guard let path = path(to: topicId, in: root), path.count >= 2 else {
            return nil
        }
        let parent = path[path.count - 2]
        // Previous sibling in whichever list holds the topic.
        let siblings = parent.children.contains(where: { $0.id == topicId })
            ? parent.children : parent.detachedChildren
        guard let index = siblings.firstIndex(where: { $0.id == topicId }),
              index > 0 else {
            return nil
        }
        return moving(topicId, toParent: siblings[index - 1].id, in: root)
    }

    /// Promote a topic to sit immediately after its parent.
    /// Nil when the parent is the root (already top level), for the
    /// root itself, and for unknown ids.
    public static func outdenting(_ topicId: String, in root: Topic) -> Topic? {
        guard let path = path(to: topicId, in: root), path.count >= 3,
              let topic = root.find(id: topicId),
              let without = deleting(topicId, in: root) else {
            return nil
        }
        let parentId = path[path.count - 2].id
        return insertingSibling(topic, relativeTo: parentId, after: true,
                                in: without)
    }

    /// Deep copy of a subtree with fresh ids everywhere (topic links and
    /// summary references pointing inside the copy are remapped).
    public static func duplicatedTopic(_ topic: Topic) -> Topic {
        var idMap: [String: String] = [:]
        func copy(_ node: Topic) -> Topic {
            var result = node
            result.id = Topic.makeId()
            idMap[node.id] = result.id
            result.children = node.children.map(copy)
            result.detachedChildren = node.detachedChildren.map(copy)
            result.boundaries = node.boundaries.map { boundary in
                var boundary = boundary
                boundary.id = Topic.makeId()
                return boundary
            }
            result.summaries = node.summaries.map { summary in
                var summary = summary
                summary.id = Topic.makeId()
                return summary
            }
            return result
        }
        var result = copy(topic)
        // Second pass: remap internal references now that all ids exist.
        func remap(_ node: inout Topic) {
            if let link = node.topicLink, let newTarget = idMap[link.targetTopicId] {
                node.topicLink = TopicLink(targetTopicId: newTarget)
            }
            node.summaries = node.summaries.map { summary in
                var summary = summary
                if let newTarget = idMap[summary.topicId] {
                    summary.topicId = newTarget
                }
                return summary
            }
            for index in node.children.indices { remap(&node.children[index]) }
            for index in node.detachedChildren.indices {
                remap(&node.detachedChildren[index])
            }
        }
        remap(&result)
        return result
    }

    /// Duplicate a topic in place, inserted right after the original.
    /// Returns the new root and the duplicate's id; nil for the root.
    public static func duplicating(_ topicId: String, in root: Topic)
        -> (root: Topic, duplicateId: String)? {
        guard root.id != topicId, let topic = root.find(id: topicId) else {
            return nil
        }
        let copy = duplicatedTopic(topic)
        guard let newRoot = insertingSibling(copy, relativeTo: topicId,
                                             after: true, in: root) else {
            return nil
        }
        return (root: newRoot, duplicateId: copy.id)
    }

    // MARK: Generic update

    /// Apply a mutation to the topic with `topicId`; nil when not found.
    /// The building block for rename / style / label edits in the App.
    public static func updating(_ topicId: String, in root: Topic,
                                _ transform: (inout Topic) -> Void) -> Topic? {
        if root.id == topicId {
            var root = root
            transform(&root)
            return root
        }
        var root = root
        for index in root.children.indices {
            if let updated = updating(topicId, in: root.children[index], transform) {
                root.children[index] = updated
                return root
            }
        }
        for index in root.detachedChildren.indices {
            if let updated = updating(topicId, in: root.detachedChildren[index],
                                      transform) {
                root.detachedChildren[index] = updated
                return root
            }
        }
        return nil
    }

    // MARK: Internals

    private static func removing(_ topicId: String, from root: Topic)
        -> (root: Topic?, removed: Topic?) {
        var root = root
        for list in [\Topic.children,
                     \Topic.detachedChildren] {
            if let index = root[keyPath: list].firstIndex(where: { $0.id == topicId }) {
                let removed = root[keyPath: list].remove(at: index)
                return (root, removed)
            }
        }
        for index in root.children.indices {
            let result = removing(topicId, from: root.children[index])
            if let updated = result.root {
                root.children[index] = updated
                return (root, result.removed)
            }
        }
        for index in root.detachedChildren.indices {
            let result = removing(topicId, from: root.detachedChildren[index])
            if let updated = result.root {
                root.detachedChildren[index] = updated
                return (root, result.removed)
            }
        }
        return (nil, nil)
    }
}
