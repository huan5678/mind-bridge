import Foundation
import SwiftUI
import AppKit
import MindBridgeCore


enum ViewMode {
    case canvas
    case outline
}

/// Central editing state for one document window. All model mutations go
/// through `mutate(_:_:)` so undo snapshots and dirty tracking stay in
/// one place. Members are internal (same module as Panels); the set below
/// is the contract Panels code against.
@MainActor
final class DocumentState: ObservableObject {
    @Published var workbook: Workbook
    @Published var activeSheetIndex: Int
    @Published var selectedTopicId: String?
    @Published var editingTopicId: String?
    @Published var scale: CGFloat = 1
    @Published var offset: CGSize = .zero
    @Published var inspectorVisible: Bool = true
    @Published var viewMode: ViewMode = .canvas
    @Published var searchQuery: String = ""
    @Published var searchHitIds: [String] = []
    @Published var currentHitIndex: Int = 0
    @Published var filterLabel: String?
    @Published var filterMarker: String?
    @Published var isDirty: Bool = false

    // Extras beyond the contract (canvas/menu plumbing).
    @Published var pendingRelationshipFromId: String?
    @Published var viewportSize: CGSize = CGSize(width: 1000, height: 700)
    var clipboardTopic: Topic?

    /// Injected by ContentView from the SwiftUI environment.
    var undoManager: UndoManager?

    private var revision = 0
    private var cachedLayout: LayoutResult?
    private var cachedRevision = -1
    private var cachedSheetIndex = -1

    init(workbook: Workbook) {
        self.workbook = workbook
        if let activeId = workbook.activeSheetId,
           let index = workbook.sheets.firstIndex(where: { $0.id == activeId }) {
            self.activeSheetIndex = index
        } else {
            self.activeSheetIndex = 0
        }
        self.selectedTopicId = workbook.sheets.first?.rootTopic.id
    }

    // MARK: Derived model

    var sheet: Sheet {
        let index = min(max(activeSheetIndex, 0), max(workbook.sheets.count - 1, 0))
        return workbook.sheets[index]
    }

    var layout: LayoutResult {
        if let cachedLayout, cachedRevision == revision,
           cachedSheetIndex == activeSheetIndex {
            return cachedLayout
        }
        let result = LayoutEngine().layout(sheet: sheet, measurer: CoreTextMeasurer())
        cachedLayout = result
        cachedRevision = revision
        cachedSheetIndex = activeSheetIndex
        return result
    }

    func topic(_ id: String) -> Topic? {
        if let found = sheet.rootTopic.find(id: id) { return found }
        for other in workbook.sheets where other.id != sheet.id {
            if let found = other.rootTopic.find(id: id) { return found }
        }
        return nil
    }

    var topicCount: Int {
        var count = 0
        sheet.rootTopic.walk { _ in count += 1 }
        return count
    }

    // MARK: Mutation + undo

    private struct Snapshot {
        var workbook: Workbook
        var activeSheetIndex: Int
        var selectedTopicId: String?
    }

    func mutate(_ label: String, _ change: (inout Workbook) -> Void) {
        let before = Snapshot(workbook: workbook,
                              activeSheetIndex: activeSheetIndex,
                              selectedTopicId: selectedTopicId)
        change(&workbook)
        revision += 1
        isDirty = true
        if let selectedTopicId, topic(selectedTopicId) == nil {
            self.selectedTopicId = sheet.rootTopic.id
        }
        registerUndo(snapshot: before, label: label)
    }

    private func registerUndo(snapshot: Snapshot, label: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.restore(snapshot, label: label)
            }
        }
        undoManager.setActionName(label)
    }

    private func restore(_ snapshot: Snapshot, label: String) {
        // Registering the inverse here is what populates the redo stack.
        let current = Snapshot(workbook: workbook,
                               activeSheetIndex: activeSheetIndex,
                               selectedTopicId: selectedTopicId)
        registerUndo(snapshot: current, label: label)
        workbook = snapshot.workbook
        activeSheetIndex = min(snapshot.activeSheetIndex,
                               max(workbook.sheets.count - 1, 0))
        selectedTopicId = snapshot.selectedTopicId
        editingTopicId = nil
        revision += 1
        isDirty = true
    }

    func undo() { undoManager?.undo() }
    func redo() { undoManager?.redo() }
    var canUndo: Bool { undoManager?.canUndo ?? false }
    var canRedo: Bool { undoManager?.canRedo ?? false }

    func markSaved() { isDirty = false }

    // MARK: Tree helpers (value-type recursion over the active sheet)

    private func updateTopic(_ topic: inout Topic, id: String,
                             _ transform: (inout Topic) -> Void) -> Bool {
        if topic.id == id { transform(&topic); return true }
        for index in topic.children.indices
        where updateTopic(&topic.children[index], id: id, transform) { return true }
        for index in topic.detachedChildren.indices
        where updateTopic(&topic.detachedChildren[index], id: id, transform) { return true }
        return false
    }

    @discardableResult
    private func removeTopic(_ topic: inout Topic, id: String) -> Topic? {
        if let index = topic.children.firstIndex(where: { $0.id == id }) {
            return topic.children.remove(at: index)
        }
        if let index = topic.detachedChildren.firstIndex(where: { $0.id == id }) {
            return topic.detachedChildren.remove(at: index)
        }
        for index in topic.children.indices {
            if let removed = removeTopic(&topic.children[index], id: id) { return removed }
        }
        for index in topic.detachedChildren.indices {
            if let removed = removeTopic(&topic.detachedChildren[index], id: id) {
                return removed
            }
        }
        return nil
    }

    private func parentId(of id: String, in topic: Topic) -> String? {
        for child in topic.children + topic.detachedChildren {
            if child.id == id { return topic.id }
            if let found = parentId(of: id, in: child) { return found }
        }
        return nil
    }

    private func withSheet(_ workbook: inout Workbook, _ change: (inout Sheet) -> Void) {
        let index = min(max(activeSheetIndex, 0), workbook.sheets.count - 1)
        change(&workbook.sheets[index])
    }

    private func freshCopy(_ topic: Topic) -> Topic {
        var copy = topic
        copy.id = Topic.makeId()
        copy.children = topic.children.map(freshCopy)
        copy.detachedChildren = topic.detachedChildren.map(freshCopy)
        copy.boundaries = topic.boundaries.map {
            Boundary(id: Topic.makeId(), title: $0.title, range: $0.range,
                     rawFields: $0.rawFields)
        }
        // Summaries reference topic ids inside the copied subtree; dropping
        // them is safer than pointing at the originals.
        copy.summaries = []
        return copy
    }

    // MARK: Topic editing

    func addChild(to id: String?) {
        let parentId = id ?? selectedTopicId ?? sheet.rootTopic.id
        let newTopic = Topic(title: "新主題")
        mutate("新增子主題") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: parentId) { parent in
                    parent.collapsed = false
                    parent.children.append(newTopic)
                }
            }
        }
        select(topicId: newTopic.id)
        editingTopicId = newTopic.id
    }

    func addSibling(to id: String?) {
        let targetId = id ?? selectedTopicId ?? sheet.rootTopic.id
        guard let parent = parentId(of: targetId, in: sheet.rootTopic) else {
            addChild(to: sheet.rootTopic.id) // Enter on the root adds a child.
            return
        }
        let newTopic = Topic(title: "新主題")
        mutate("新增同級主題") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: parent) { parentTopic in
                    if let index = parentTopic.children.firstIndex(where: { $0.id == targetId }) {
                        parentTopic.children.insert(newTopic, at: index + 1)
                    } else if let index = parentTopic.detachedChildren
                        .firstIndex(where: { $0.id == targetId }) {
                        parentTopic.detachedChildren.insert(newTopic, at: index + 1)
                    } else {
                        parentTopic.children.append(newTopic)
                    }
                }
            }
        }
        select(topicId: newTopic.id)
        editingTopicId = newTopic.id
    }

    func deleteSelected() {
        guard let id = selectedTopicId, id != sheet.rootTopic.id else { return }
        let parent = parentId(of: id, in: sheet.rootTopic)
        var removedIds: Set<String> = []
        topic(id)?.walk { removedIds.insert($0.id) }
        mutate("刪除主題") { wb in
            withSheet(&wb) { sheet in
                _ = removeTopic(&sheet.rootTopic, id: id)
                sheet.relationships.removeAll {
                    removedIds.contains($0.end1Id) || removedIds.contains($0.end2Id)
                }
            }
        }
        select(topicId: parent ?? sheet.rootTopic.id)
    }

    func duplicateSelected() {
        guard let id = selectedTopicId, id != sheet.rootTopic.id,
              let original = topic(id),
              let parent = parentId(of: id, in: sheet.rootTopic) else { return }
        let copy = freshCopy(original)
        mutate("複製主題") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: parent) { parentTopic in
                    if let index = parentTopic.children.firstIndex(where: { $0.id == id }) {
                        parentTopic.children.insert(copy, at: index + 1)
                    } else {
                        parentTopic.detachedChildren.append(copy)
                    }
                }
            }
        }
        select(topicId: copy.id)
    }

    func copySelected() {
        guard let id = selectedTopicId, let target = topic(id) else { return }
        clipboardTopic = target
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(target.title, forType: .string)
    }

    func pasteAsChild() {
        guard let clipboardTopic else { return }
        let parentId = selectedTopicId ?? sheet.rootTopic.id
        var copy = freshCopy(clipboardTopic)
        copy.position = nil
        mutate("貼上主題") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: parentId) { parent in
                    parent.collapsed = false
                    parent.children.append(copy)
                }
            }
        }
        select(topicId: copy.id)
    }

    func rename(topicId: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard topic(topicId)?.title != trimmed else { return }
        mutate("重新命名主題") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: topicId) {
                    $0.title = trimmed.isEmpty ? "未命名主題" : trimmed
                }
            }
        }
    }

    func toggleCollapse(topicId: String) {
        guard let target = topic(topicId), !target.children.isEmpty else { return }
        mutate(target.collapsed ? "展開分支" : "摺疊分支") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: topicId) {
                    $0.collapsed.toggle()
                }
            }
        }
    }

    func move(topicId: String, toParent parentId: String) {
        guard topicId != sheet.rootTopic.id, topicId != parentId,
              let moving = topic(topicId),
              moving.find(id: parentId) == nil, // not into own subtree
              self.parentId(of: topicId, in: sheet.rootTopic) != parentId
        else { return }
        var detached = moving
        detached.position = nil // becomes an attached branch again
        mutate("移動主題") { wb in
            withSheet(&wb) { sheet in
                _ = removeTopic(&sheet.rootTopic, id: topicId)
                _ = updateTopic(&sheet.rootTopic, id: parentId) { parent in
                    parent.collapsed = false
                    parent.children.append(detached)
                }
            }
        }
        select(topicId: topicId)
    }

    /// Reposition a free topic after dragging it on the canvas.
    func moveFreeTopic(topicId: String, to point: CGPoint) {
        mutate("移動自由主題") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: topicId) {
                    $0.position = TopicPosition(x: Double(point.x), y: Double(point.y))
                }
            }
        }
    }

    func addFreeTopic(at point: CGPoint) {
        let newTopic = Topic(title: "自由主題",
                             position: TopicPosition(x: Double(point.x),
                                                     y: Double(point.y)))
        mutate("新增自由主題") { wb in
            withSheet(&wb) { sheet in
                sheet.rootTopic.detachedChildren.append(newTopic)
            }
        }
        select(topicId: newTopic.id)
        editingTopicId = newTopic.id
    }

    func addRelationship(from: String, to: String) {
        guard from != to,
              !sheet.relationships.contains(where: {
                  ($0.end1Id == from && $0.end2Id == to)
                      || ($0.end1Id == to && $0.end2Id == from)
              }) else { return }
        let relationship = Relationship(id: Topic.makeId(), end1Id: from, end2Id: to)
        mutate("新增關聯線") { wb in
            withSheet(&wb) { $0.relationships.append(relationship) }
        }
    }

    /// Boundary covering the topic's children; for a leaf, covering the
    /// topic itself within its parent (XMind behaviour).
    func addBoundary(topicId: String) {
        guard let target = topic(topicId) else { return }
        if !target.children.isEmpty {
            let boundary = Boundary(id: Topic.makeId(), title: "外框",
                                    range: RangeString.format(0...(target.children.count - 1)))
            mutate("新增外框") { wb in
                withSheet(&wb) { sheet in
                    _ = updateTopic(&sheet.rootTopic, id: topicId) {
                        $0.boundaries.append(boundary)
                    }
                }
            }
        } else if let parent = parentId(of: topicId, in: sheet.rootTopic),
                  let parentTopic = topic(parent),
                  let index = parentTopic.children.firstIndex(where: { $0.id == topicId }) {
            let boundary = Boundary(id: Topic.makeId(), title: "外框",
                                    range: RangeString.format(index...index))
            mutate("新增外框") { wb in
                withSheet(&wb) { sheet in
                    _ = updateTopic(&sheet.rootTopic, id: parent) {
                        $0.boundaries.append(boundary)
                    }
                }
            }
        }
    }

    func addSummary(topicId: String) {
        guard let target = topic(topicId) else { return }
        // The summary topic floats beside the bracket; park it as a free
        // topic near the owner's current frame.
        let frame = layout.frames[topicId]
        let position = TopicPosition(x: (frame?.maxX ?? 0) + 90,
                                     y: frame?.origin.y ?? 0)
        let summaryTopic = Topic(title: "概要", position: position)
        let ownerId: String
        let range: ClosedRange<Int>
        if !target.children.isEmpty {
            ownerId = topicId
            range = 0...(target.children.count - 1)
        } else if let parent = parentId(of: topicId, in: sheet.rootTopic),
                  let parentTopic = topic(parent),
                  let index = parentTopic.children.firstIndex(where: { $0.id == topicId }) {
            ownerId = parent
            range = index...index
        } else {
            return
        }
        let summary = Summary(id: Topic.makeId(),
                              range: RangeString.format(range),
                              topicId: summaryTopic.id)
        mutate("新增概要") { wb in
            withSheet(&wb) { sheet in
                sheet.rootTopic.detachedChildren.append(summaryTopic)
                _ = updateTopic(&sheet.rootTopic, id: ownerId) {
                    $0.summaries.append(summary)
                }
            }
        }
        select(topicId: summaryTopic.id)
        editingTopicId = summaryTopic.id
    }

    func setStructure(topicId: String, _ type: StructureType) {
        mutate("變更結構") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: topicId) {
                    $0.structure = type
                }
            }
        }
    }

    func applyTheme(_ theme: MapTheme) {
        mutate("套用主題 \(theme.name)") { wb in
            let index = min(max(activeSheetIndex, 0), wb.sheets.count - 1)
            wb.sheets[index] = theme.applied(to: wb.sheets[index])
        }
    }

    func addLabel(topicId: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        mutate("新增標籤") { wb in
            withSheet(&wb) { sheet in
                _ = updateTopic(&sheet.rootTopic, id: topicId) { topic in
                    if !topic.labels.contains(where: { $0.title == trimmed }) {
                        topic.labels.append(Label(title: trimmed))
                    }
                }
            }
        }
    }

    // MARK: Selection / navigation

    func select(topicId: String?) {
        selectedTopicId = topicId
        if editingTopicId != topicId { editingTopicId = nil }
    }

    /// Expand collapsed ancestors, select, and centre the topic.
    func reveal(topicId: String) {
        var path: [String] = []
        func findPath(_ topic: Topic) -> Bool {
            if topic.id == topicId { return true }
            for child in topic.children + topic.detachedChildren where findPath(child) {
                path.append(topic.id)
                return true
            }
            return false
        }
        _ = findPath(sheet.rootTopic)
        let collapsedAncestors = path.filter { topic($0)?.collapsed == true }
        if !collapsedAncestors.isEmpty {
            mutate("展開分支") { wb in
                withSheet(&wb) { sheet in
                    for ancestorId in collapsedAncestors {
                        _ = updateTopic(&sheet.rootTopic, id: ancestorId) {
                            $0.collapsed = false
                        }
                    }
                }
            }
        }
        select(topicId: topicId)
        center(on: topicId)
    }

    func center(on topicId: String) {
        guard let frame = layout.frames[topicId] else { return }
        // Screen = viewportCentre + offset + world * scale.
        offset = CGSize(width: CGFloat(-frame.center.x) * scale,
                        height: CGFloat(-frame.center.y) * scale)
    }

    func fitToView() {
        let bounds = layout.bounds
        guard bounds.size.width > 0, bounds.size.height > 0 else { return }
        let fitScale = min(viewportSize.width / CGFloat(bounds.size.width + 80),
                           viewportSize.height / CGFloat(bounds.size.height + 80))
        scale = min(max(fitScale, 0.1), 2)
        offset = CGSize(width: CGFloat(-bounds.center.x) * scale,
                        height: CGFloat(-bounds.center.y) * scale)
    }

    func zoom(by factor: CGFloat) {
        scale = min(max(scale * factor, 0.1), 4)
    }

    func setScale(_ newScale: CGFloat) {
        scale = min(max(newScale, 0.1), 4)
    }

    // MARK: Search

    func performSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            searchHitIds = []
            currentHitIndex = 0
            return
        }
        var hits: [String] = []
        sheet.rootTopic.walk { topic in
            let inTitle = topic.title.localizedCaseInsensitiveContains(query)
            let inLabels = topic.labels.contains {
                $0.title.localizedCaseInsensitiveContains(query)
            }
            let inNote = topic.note?.plainText
                .localizedCaseInsensitiveContains(query) ?? false
            if inTitle || inLabels || inNote { hits.append(topic.id) }
        }
        searchHitIds = hits
        currentHitIndex = 0
        if let first = hits.first { reveal(topicId: first) }
    }

    func nextHit() {
        guard !searchHitIds.isEmpty else { return }
        currentHitIndex = (currentHitIndex + 1) % searchHitIds.count
        reveal(topicId: searchHitIds[currentHitIndex])
    }

    func previousHit() {
        guard !searchHitIds.isEmpty else { return }
        currentHitIndex = (currentHitIndex - 1 + searchHitIds.count) % searchHitIds.count
        reveal(topicId: searchHitIds[currentHitIndex])
    }

    // MARK: Sheets

    func switchSheet(index: Int) {
        guard workbook.sheets.indices.contains(index) else { return }
        activeSheetIndex = index
        workbook.activeSheetId = workbook.sheets[index].id
        selectedTopicId = sheet.rootTopic.id
        editingTopicId = nil
        searchHitIds = []
        offset = .zero
        scale = 1
    }

    func addSheet() {
        let newSheet = Sheet(title: "Sheet \(workbook.sheets.count + 1)",
                             rootTopic: Topic(title: "中心主題"))
        mutate("新增 Sheet") { wb in
            wb.sheets.append(newSheet)
            wb.activeSheetId = newSheet.id
        }
        activeSheetIndex = workbook.sheets.count - 1
        selectedTopicId = newSheet.rootTopic.id
        offset = .zero
        scale = 1
    }

    func renameSheet(index: Int, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard workbook.sheets.indices.contains(index), !trimmed.isEmpty else { return }
        mutate("重新命名 Sheet") { wb in
            wb.sheets[index].title = trimmed
        }
    }

    func duplicateSheet(index: Int) {
        guard workbook.sheets.indices.contains(index) else { return }
        var copy = workbook.sheets[index]
        copy.id = Topic.makeId()
        copy.title += " 副本"
        // Topic ids are kept: they only need to be unique within a sheet,
        // and relationships/boundaries keep pointing at the right topics.
        mutate("複製 Sheet") { wb in
            wb.sheets.insert(copy, at: index + 1)
        }
    }

    func deleteSheet(index: Int) {
        guard workbook.sheets.count > 1,
              workbook.sheets.indices.contains(index) else { return }
        mutate("刪除 Sheet") { wb in
            wb.sheets.remove(at: index)
            wb.activeSheetId = wb.sheets.first?.id
        }
        activeSheetIndex = min(activeSheetIndex, workbook.sheets.count - 1)
        selectedTopicId = sheet.rootTopic.id
    }
}
