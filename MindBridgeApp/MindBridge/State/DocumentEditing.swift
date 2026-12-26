import AppKit
import MindBridgeCore
import UniformTypeIdentifiers

/// The editing commands. They work on the selection unless given an id.
extension DocumentState {
    // MARK: Adding topics

    /// The kind of list a new topic joins follows from where its sibling is.
    private static let newTitle = "新主題"

    func addChild(to id: String?) {
        let parentId = id ?? selectedTopicId ?? visibleRootId
        var new = Topic(title: Self.newTitle)
        new.numbering = topic(parentId)?.childNumbering
        mutateSheet("新增子主題") { [new] sheet in
            sheet.rootTopic.update(id: parentId) { parent in
                parent.collapsed = false
                parent.insertChild(new, at: parent.children.count)
            }
        }
        setTopicSelectionAfterInsert([new.id], edit: true)
    }

    func addSibling(to id: String?, before: Bool = false) {
        let targetId = id ?? selectedTopicId ?? visibleRootId
        guard targetId != visibleRootId,
              let parent = sheet.rootTopic.parent(of: targetId) else {
            addChild(to: visibleRootId) // Enter on the root adds a child.
            return
        }
        guard let index = parent.children.firstIndex(where: { $0.id == targetId }) else {
            // Beside a free topic, another free topic; beside a summary
            // or callout there is nothing to add.
            if let frame = layout.frames[targetId],
               parent.detachedChildren.contains(where: { $0.id == targetId }) {
                addFreeTopic(at: CGPoint(x: frame.center.x, y: frame.maxY + 40))
            }
            return
        }
        var new = Topic(title: Self.newTitle)
        new.numbering = parent.children[index].numbering
        mutateSheet("新增同級主題") { [new] sheet in
            sheet.rootTopic.update(id: parent.id) {
                $0.insertChild(new, at: before ? index : index + 1)
            }
        }
        setTopicSelectionAfterInsert([new.id], edit: true)
    }

    /// Put a new topic between the selected one and its parent.
    func addParent(to id: String?) {
        guard let id = id ?? selectedTopicId, id != visibleRootId,
              let parent = sheet.rootTopic.parent(of: id),
              let index = parent.children.firstIndex(where: { $0.id == id }) else { return }
        var new = Topic(title: Self.newTitle)
        new.children = [parent.children[index]]
        mutateSheet("新增父主題") { sheet in
            // Replaced in place, so ranges around it stay as they are.
            sheet.rootTopic.update(id: parent.id) { $0.children[index] = new }
        }
        setTopicSelectionAfterInsert([new.id], edit: true)
    }

    /// Not while only one branch is shown: it would not be on screen.
    var canAddFreeTopic: Bool { focusedBranchId == nil }

    func addFreeTopic(at point: CGPoint) {
        guard canAddFreeTopic else { NSSound.beep(); return }
        let new = Topic(title: "自由主題",
                        position: TopicPosition(x: Double(point.x), y: Double(point.y)))
        mutateSheet("新增自由主題") { sheet in
            sheet.rootTopic.detachedChildren.append(new)
            sheet.assignZones(to: [new.id], centers: [new.id: LayoutPoint(x: Double(point.x), y: Double(point.y))])
        }
        setTopicSelectionAfterInsert([new.id], edit: true)
    }

    func addCallout(to id: String?) {
        guard let id = id ?? selectedTopicId else { return }
        let new = Topic(title: "標註")
        mutateSheet("新增標註") { sheet in
            sheet.rootTopic.update(id: id) { $0.callouts.append(new) }
        }
        setTopicSelectionAfterInsert([new.id], edit: true)
    }

    /// Owner and range for a boundary or summary around the selection:
    /// the selected siblings, else the selected topic.
    private func rangeOfSelection() -> (ownerId: String, range: ClosedRange<Int>)? {
        // Around the only branch shown it would be out of sight.
        let ids = selection.filter { $0 != sheet.rootTopic.id && $0 != visibleRootId }
        guard let first = ids.first, let parent = sheet.rootTopic.parent(of: first) else {
            return nil
        }
        let indices = parent.children.indices.filter { ids.contains(parent.children[$0].id) }
        guard let low = indices.first, let high = indices.last else { return nil }
        return (parent.id, low...high)
    }

    func addBoundary() {
        guard let (ownerId, range) = rangeOfSelection() else { return }
        let boundary = Boundary(id: Topic.makeId(), range: RangeString.format(range))
        mutateSheet("新增外框") { sheet in
            sheet.rootTopic.update(id: ownerId) { $0.boundaries.append(boundary) }
        }
        select(mark: .boundary(ownerId: ownerId, id: boundary.id))
    }

    func addSummary() {
        guard let (ownerId, range) = rangeOfSelection() else { return }
        let new = Topic(title: "概要")
        mutateSheet("新增概要") { sheet in
            sheet.rootTopic.update(id: ownerId) { owner in
                owner.summaryTopics.append(new)
                owner.summaries.append(Summary(id: Topic.makeId(),
                                               range: RangeString.format(range),
                                               topicId: new.id))
            }
        }
        setTopicSelectionAfterInsert([new.id], edit: true)
    }

    var canAddRange: Bool { rangeOfSelection() != nil }

    /// The topic a summary topic belongs to, and which children it covers.
    func summary(ofTopic id: String) -> (owner: Topic, summary: Summary)? {
        guard let owner = sheet.rootTopic.parent(of: id),
              let summary = owner.summaries.first(where: { $0.topicId == id }) else { return nil }
        return (owner, summary)
    }

    func setSummaryRange(ofTopic id: String, _ range: ClosedRange<Int>) {
        guard let owner = summary(ofTopic: id)?.owner else { return }
        mutateSheet("調整概要範圍") { sheet in
            sheet.rootTopic.update(id: owner.id) { owner in
                for index in owner.summaries.indices where owner.summaries[index].topicId == id {
                    owner.summaries[index].range = RangeString.format(range)
                }
            }
        }
    }

    func updateBoundary(ownerId: String, id: String, _ label: String = "編輯外框",
                        _ change: (inout Boundary) -> Void) {
        mutateSheet(label) { sheet in
            sheet.rootTopic.update(id: ownerId) { owner in
                guard let index = owner.boundaries.firstIndex(where: { $0.id == id })
                else { return }
                change(&owner.boundaries[index])
            }
        }
    }

    // MARK: Relationships

    func addRelationship(from: String, to: String) {
        guard from != to, !sheet.relationships.contains(where: {
            Set([$0.end1Id, $0.end2Id]) == [from, to]
        }) else { return }
        let new = Relationship(id: Topic.makeId(), end1Id: from, end2Id: to)
        mutateSheet("新增關聯線") { $0.relationships.append(new) }
        select(mark: .relationship(new.id))
    }

    /// With two topics selected, link them; otherwise wait for a click on
    /// the other end.
    func startRelationship() {
        let ids = selection
        if ids.count == 2 {
            addRelationship(from: ids[0], to: ids[1])
        } else {
            pendingRelationshipFromId = selectedTopicId
        }
    }

    func updateRelationship(id: String, _ label: String = "編輯關聯線",
                            _ change: (inout Relationship) -> Void) {
        mutateSheet(label) { sheet in
            guard let index = sheet.relationships.firstIndex(where: { $0.id == id })
            else { return }
            change(&sheet.relationships[index])
        }
    }

    // MARK: Deleting

    /// Delete the selected mark or topics, asking first when that is the
    /// preference and a branch would go.
    func deleteSelected() {
        switch selectedMark {
        case .relationship(let id):
            let from = sheet.relationships.first { $0.id == id }?.end1Id
            mutateSheet("刪除關聯線") { $0.relationships.removeAll { $0.id == id } }
            select(topicId: from.flatMap { layout.frames[$0] == nil ? nil : $0 } ?? visibleRootId)
            return
        case .boundary(let owner, let id):
            let topic = topic(owner)
            let first = topic?.boundaries.first { $0.id == id }?.childRange?.lowerBound
            mutateSheet("刪除外框") { sheet in
                sheet.rootTopic.update(id: owner) { $0.boundaries.removeAll { $0.id == id } }
            }
            select(topicId: first.flatMap { topic!.children.indices.contains($0) ? topic!.children[$0].id : nil }
                   ?? owner)
            return
        case .zone(let id):
            // What lies in it stays.
            let inside = sheet.zones.first { $0.id == id }?.topicIds ?? []
            mutateSheet("刪除專區") { $0.zones.removeAll { $0.id == id } }
            select(topicIds: inside.isEmpty ? [visibleRootId] : inside)
            return
        case nil: break
        }
        let branches = selectedBranches.filter { $0.id != visibleRootId }
        guard !branches.isEmpty else { NSSound.beep(); return }
        if Prefs.confirmBeforeDelete.value, branches.contains(where: { !$0.children.isEmpty }) {
            let alert = NSAlert()
            alert.messageText = branches.count == 1
                ? "要刪除「\(branches[0].title)」和它的子主題嗎？"
                : "要刪除選取的 \(branches.count) 個分支嗎？"
            alert.informativeText = "刪除後可以用「復原」還原。"
            alert.addButton(withTitle: "刪除")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        remove(branches, label: "刪除主題")
    }

    private func remove(_ branches: [Topic], label: String) {
        // Continue from the next sibling, else the previous, else the parent.
        let ids = Set(branches.map(\.id))
        var next = visibleRootId
        if let last = branches.last, let parent = sheet.rootTopic.parent(of: last.id) {
            next = parent.id
            if let index = parent.children.firstIndex(where: { $0.id == last.id }) {
                let siblings = parent.children[(index + 1)...]
                    + parent.children[..<index].reversed()
                next = siblings.first { !ids.contains($0.id) }?.id ?? parent.id
            }
        }
        mutateSheet(label) { sheet in
            let before = sheet
            for id in ids { sheet.rootTopic.remove(id: id) }
            sheet.removeDanglingRelationships(since: before)
        }
        select(topicId: next)
    }

    /// Delete the topic but keep its children in its place.
    func deleteKeepingChildren() {
        guard let id = selectedTopicId, id != visibleRootId, let topic = topic(id),
              let parent = sheet.rootTopic.parent(of: id),
              parent.children.contains(where: { $0.id == id }) else { NSSound.beep(); return }
        mutateSheet("僅刪除選取主題") { sheet in
            let before = sheet
            sheet.rootTopic.update(id: parent.id) { $0.replaceChild(id: id, with: topic.children) }
            sheet.removeDanglingRelationships(since: before)
        }
        select(topicIds: topic.children.isEmpty ? [parent.id] : topic.children.map(\.id))
    }

    // MARK: Moving

    func duplicateSelected() {
        let branches = selectedBranches
        guard !branches.isEmpty else { return }
        var newIds: [String] = []
        mutateSheet("複製主題") { sheet in
            for branch in branches {
                guard let parent = sheet.rootTopic.parent(of: branch.id) else { continue }
                var copy = branch.withFreshIds()
                newIds.append(copy.id)
                if let index = parent.children.firstIndex(where: { $0.id == branch.id }) {
                    sheet.rootTopic.update(id: parent.id) { $0.insertChild(copy, at: index + 1) }
                } else {
                    let origin = branch.position ?? TopicPosition(x: 0, y: 0)
                    copy.position = TopicPosition(x: origin.x + 30, y: origin.y + 40)
                    sheet.rootTopic.detachedChildren.append(copy)
                }
            }
        }
        setTopicSelectionAfterInsert(newIds, edit: false)
    }

    func canMove(_ id: String, under parentId: String) -> Bool {
        guard id != sheet.rootTopic.id, id != parentId, let moving = topic(id) else { return false }
        return moving.find(id: parentId) == nil
    }

    /// Move branches under a parent, at an index of its children (counted
    /// before the move) or at the end.
    func move(topicIds: [String], toParent parentId: String, at index: Int? = nil) {
        let ids = topicIds.filter { canMove($0, under: parentId) }
        guard !ids.isEmpty else { return }
        mutateSheet("移動主題") { sheet in
            guard let parent = sheet.rootTopic.find(id: parentId) else { return }
            let anchor = index.flatMap { index in
                parent.children.dropFirst(index).first { !ids.contains($0.id) }?.id
            }
            guard sheet.rootTopic.move(ids: ids, toParent: parentId, before: anchor) else { return }
            sheet.rootTopic.update(id: parentId) { $0.collapsed = false }
        }
        select(topicIds: ids)
    }

    func move(topicId: String, toParent parentId: String) {
        move(topicIds: [topicId], toParent: parentId)
    }

    /// To the first or last place among the siblings.
    func moveSelectedToEnd(top: Bool) {
        guard let id = selectedTopicId, id != visibleRootId, let parent = sheet.rootTopic.parent(of: id),
              parent.children.contains(where: { $0.id == id }) else { return }
        let anchor = top ? parent.children.first { $0.id != id }?.id : nil
        mutateSheet("調整順序") { $0.rootTopic.move(ids: [id], toParent: parent.id, before: anchor) }
    }

    /// Unfold everything, or fold to the main branches when it is.
    func toggleAllBranches() {
        var hasFolded = false
        sheet.rootTopic.walk { if $0.collapsed { hasFolded = true } }
        unfold(toLevel: hasFolded ? nil : 1)
    }

    /// A map running clockwise (or the other way) lists the branches of
    /// its second side from the bottom up.
    func runsBackwards(_ id: String, in parent: Topic) -> Bool {
        guard sheet.effectiveStructure(of: parent.id) == .mindMap, let name = Optional(parent.structureClass ?? ""),
              let frame = layout.frames[id], let center = layout.frames[parent.id]
        else { return false }
        return (frame.center.x < center.center.x) != name.hasSuffix(".anticlockwise")
    }

    /// Change places with the next sibling on that side of the topic, as
    /// it looks on the map.
    func moveSelected(_ direction: LayoutResult.Direction) {
        guard let id = selectedTopicId, id != visibleRootId, let parent = sheet.rootTopic.parent(of: id),
              let index = parent.children.firstIndex(where: { $0.id == id }),
              let frame = layout.frames[id], let center = layout.frames[parent.id]?.center else { return }
        let isMap = sheet.effectiveStructure(of: parent.id) == .mindMap
        var best: (index: Int, distance: Double)?
        for (other, sibling) in parent.children.enumerated() where other != index {
            guard let place = layout.frames[sibling.id],
                  !isMap || (place.center.x < center.x) == (frame.center.x < center.x) else { continue }
            let dx = place.center.x - frame.center.x, dy = place.center.y - frame.center.y
            let (ahead, aside) = switch direction {
            case .up: (-dy, abs(dx))
            case .down: (dy, abs(dx))
            case .left: (-dx, abs(dy))
            case .right: (dx, abs(dy))
            }
            // Beside, not merely a little further on.
            guard ahead > 1, ahead > aside * 0.5 else { continue }
            if ahead < best?.distance ?? .infinity { best = (other, ahead) }
        }
        guard let target = best?.index else { return }
        let next = target > index ? target + 1 : target
        let anchor = parent.children.indices.contains(next) ? parent.children[next].id : nil
        mutateSheet("調整順序") { $0.rootTopic.move(ids: [id], toParent: parent.id, before: anchor) }
    }

    /// Up or down among the siblings.
    func reorderSelected(by step: Int) {
        guard let id = selectedTopicId, id != visibleRootId, let parent = sheet.rootTopic.parent(of: id),
              let index = parent.children.firstIndex(where: { $0.id == id }),
              parent.children.indices.contains(index + step) else { return }
        let next = index + (step > 0 ? step + 1 : step)
        let anchor = parent.children.indices.contains(next) ? parent.children[next].id : nil
        mutateSheet("調整順序") { $0.rootTopic.move(ids: [id], toParent: parent.id, before: anchor) }
    }

    /// Free topics move; attached branches come off and become free.
    func place(topicIds: [String], translatedBy delta: CGSize) {
        guard canAddFreeTopic else { NSSound.beep(); return }
        var positions: [String: TopicPosition] = [:]
        for id in topicIds where id != sheet.rootTopic.id {
            guard let center = layout.frames[id]?.center else { continue }
            positions[id] = TopicPosition(x: center.x + delta.width, y: center.y + delta.height)
        }
        mutateSheet("移動主題") { sheet in
            let free = Set(sheet.rootTopic.detachedChildren.map(\.id))
            for (id, position) in positions where free.contains(id) {
                sheet.rootTopic.update(id: id) { $0.position = position }
            }
            sheet.rootTopic.makeFree(ids: topicIds.filter { positions[$0] != nil && !free.contains($0) },
                                     at: positions)
            sheet.assignZones(to: Set(positions.keys),
                              centers: positions.mapValues { LayoutPoint(x: $0.x, y: $0.y) })
        }
    }

    // MARK: Clipboard

    static let pasteboardType = NSPasteboard.PasteboardType("com.mindbridge.topics")

    func copySelected() {
        let branches = selectedBranches.isEmpty
            ? [selectedTopicId.flatMap(topic)].compactMap { $0 } : selectedBranches
        guard !branches.isEmpty else { return }
        let clipboard = TopicClipboard(topics: branches, from: workbook)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(clipboard.data, forType: Self.pasteboardType)
        pasteboard.setString(clipboard.plainText, forType: .string)
    }

    func cutSelected() {
        guard !selectedBranches.isEmpty else { NSSound.beep(); return }
        copySelected()
        remove(selectedBranches, label: "剪下主題")
    }

    /// Topics, an image, a file, or text (one topic per line, nested by
    /// indentation) become children of the selected topic.
    func paste() {
        let pasteboard = NSPasteboard.general
        let parentId = selectedTopicId ?? visibleRootId
        if let data = pasteboard.data(forType: Self.pasteboardType),
           let clipboard = TopicClipboard(data: data) {
            insert(clipboard.topics.map { $0.withFreshIds() }, under: parentId,
                   resources: clipboard.resources, label: "貼上主題")
        } else if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
                  !urls.isEmpty {
            attach(files: urls, to: parentId)
        } else if pasteboard.string(forType: .string) == nil,
                  let image = NSImage(pasteboard: pasteboard) {
            // Spreadsheets offer cells as text and as a picture of them.
            setImage(image, topicId: parentId)
        } else if let text = pasteboard.string(forType: .string) {
            let lines = QuickEntryView.parse(text)
            let topics = QuickEntryView.buildTopics(from: lines).map(Self.linked)
            insert(topics, under: parentId, label: "貼上文字")
        }
    }

    /// A pasted web address becomes a link.
    private static func linked(_ topic: Topic) -> Topic {
        guard let url = URL(string: topic.title), ["http", "https"].contains(url.scheme),
              let host = url.host() else { return topic }
        var copy = topic
        copy.href = topic.title
        copy.title = host
        return copy
    }

    func insert(_ topics: [Topic], under parentId: String,
                resources: [String: Data] = [:], label: String) {
        guard !topics.isEmpty else { return }
        let index = activeSheetIndex
        mutate(label) { workbook in
            workbook.extraEntries.merge(resources) { old, _ in old }
            workbook.sheets[index].rootTopic.update(id: parentId) { parent in
                parent.collapsed = false
                for var topic in topics {
                    topic.position = nil
                    parent.insertChild(topic, at: parent.children.count)
                }
            }
        }
        setTopicSelectionAfterInsert(topics.map(\.id), edit: false)
    }

    // MARK: Text, folding, structure

    func rename(topicId: String, title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateSheet("編輯文字") { sheet in
            sheet.rootTopic.update(id: topicId) { topic in
                topic.setTitle(title)
            }
        }
    }

    func toggleCollapse(topicId: String) {
        guard let target = topic(topicId), !target.children.isEmpty else { return }
        keepingInPlace(topicId) {
            if endPeek(at: topicId) { return }
            mutateSheet(target.collapsed ? "展開分支" : "摺疊分支") { sheet in
                sheet.rootTopic.update(id: topicId) { $0.collapsed.toggle() }
            }
        }
    }

    /// Unfold down to `level` (1 = main branches); nil unfolds everything.
    func unfold(toLevel level: Int?) {
        endPeeking()
        mutateSheet("展開至層級") { sheet in
            func visit(_ topic: inout Topic, depth: Int) {
                topic.collapsed = level.map { depth >= $0 } ?? false && !topic.children.isEmpty
                for index in topic.children.indices {
                    visit(&topic.children[index], depth: depth + 1)
                }
            }
            visit(&sheet.rootTopic, depth: 0)
        }
        showWholeMap()
    }

    func setStructure(topicId: String, _ type: StructureType) {
        setStructure(topicId: topicId, structureClass: type.defaultStructureClass)
    }

    func setStructure(topicId: String, structureClass: String) {
        let change = {
            self.mutateSheet("變更結構") { sheet in
                self.changeStructure(of: topicId, in: &sheet, to: structureClass)
            }
        }
        if topicId == visibleRootId {
            change()
            showWholeMap()
        } else {
            keepingInPlace(topicId, change)
        }
    }

    // MARK: Style

    /// Change every selected topic. A field that hands over its text late,
    /// when it loses the focus or goes away, names the topic it was for:
    /// by then another topic, or another sheet, may be the selected one.
    func updateSelected(_ label: String, for topicId: String? = nil, _ change: (inout Topic) -> Void) {
        let ids = topicId.map { isSelected($0) ? selection : [$0] } ?? selection
        mutate(label) { workbook in
            for id in ids {
                for index in workbook.sheets.indices
                where workbook.sheets[index].rootTopic.update(id: id, change) { break }
            }
        }
    }

    /// nil removes the property, so the theme's value shows again.
    /// On whichever sheet the topic is: the note is saved a moment after
    /// typing, when another one may be shown.
    func updateNote(of topicId: String, _ note: Note?) {
        mutate("編輯備註") { workbook in
            for index in workbook.sheets.indices
            where workbook.sheets[index].rootTopic.update(id: topicId, { $0.note = note }) { break }
        }
    }

    func setStyle(_ values: [String: String?], for topicId: String? = nil) {
        if topicId == nil || topicId == editingTopicId, titleEditor?.format(values) == true { return }
        updateSelected("變更樣式", for: topicId) { topic in
            topic.clearTitleFormatting(values.keys)
            var style = topic.style ?? TopicStyle()
            for (key, value) in values { style.properties[key] = value.map(JSONValue.string) }
            // A colour shows only with a pattern to fill with; the theme
            // may say there is none.
            if case let fill?? = values["svg:fill"], !values.keys.contains("fill-pattern") {
                style.properties["fill-pattern"] = fill == "none" ? nil : .string("solid")
            }
            topic.style = style.properties.isEmpty && style.rawFields.isEmpty ? nil : style
        }
    }

    func clearStyle() { updateSelected("清除樣式") { $0.style = nil; $0.titleRuns = [] } }

    func copyStyle() {
        guard let id = selectedTopicId else { return }
        copiedStyle = topic(id)?.style ?? TopicStyle()
    }

    func pasteStyle() {
        guard let copiedStyle else { return }
        updateSelected("貼上樣式") { topic in
            topic.style = copiedStyle.properties.isEmpty ? nil
                : TopicStyle(properties: copiedStyle.properties)
        }
    }

    /// Give the selected topic's own style to its siblings or descendants.
    func spreadStyle(toDescendants: Bool) {
        guard let id = selectedTopicId, let source = topic(id) else { return }
        let style = source.style.map { TopicStyle(properties: $0.properties) }
        mutateSheet(toDescendants ? "套用樣式到子主題" : "套用樣式到同級主題") { sheet in
            if toDescendants {
                sheet.rootTopic.update(id: id) { $0.updateAll { $0.style = style } }
            } else if let parent = sheet.rootTopic.parent(of: id) {
                sheet.rootTopic.update(id: parent.id) { parent in
                    for index in parent.children.indices { parent.children[index].style = style }
                }
            }
        }
    }

    func applyTheme(_ theme: MapTheme, resettingTopics: Bool = false) {
        mutateSheet("套用配色「\(theme.name)」") {
            $0 = theme.applied(to: $0, resettingTopics: resettingTopics)
        }
        refit()
    }

    func applySkeleton(_ skeleton: MapSkeleton) {
        mutateSheet("套用風格「\(skeleton.name)」") { $0 = skeleton.applied(to: $0) }
        refit()
    }

    func applyStyle(_ style: MapStyle, resettingTopics: Bool = false) {
        mutateSheet("套用風格「\(style.name)」") { $0 = style.applied(to: $0, resettingTopics: resettingTopics) }
        refit()
    }

    /// Change properties of one class of the sheet theme ("map", …).
    func setThemeProperties(_ topicClass: String, _ label: String, _ values: [String: String?]) {
        mutateSheet(label) { sheet in
            if !sheet.hasTheme { sheet = Prefs.styled(sheet) }
            sheet.setTheme(topicClass, values)
        }
    }

    /// Change a setting of the sheet that may change the map's size.
    func setUpSheet(_ label: String, _ change: (inout Sheet) -> Void) {
        mutateSheet(label, change)
        refit()
    }

    /// Picture for the watermark.
    func chooseWatermarkImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) else { return }
        setWatermark(image: image)
    }

    func setWatermark(image: NSImage) {
        guard image.size.width > 0, image.size.height > 0, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            NSSound.beep()
            return
        }
        let name = "resources/\(Topic.makeId()).png", index = activeSheetIndex
        mutate("變更浮水印") { workbook in
            workbook.extraEntries[name] = png
            workbook.sheets[index].watermark = Watermark(
                imageSource: "xap:" + name, width: image.size.width, height: image.size.height)
        }
    }

    // MARK: Labels, markers

    func addLabel(topicId: String, title: String) {
        let title = title.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        updateSelected("新增標籤") { topic in
            if !topic.labels.contains(where: { $0.title == title }) {
                topic.labels.append(MindBridgeCore.Label(title: title))
            }
        }
    }

    /// Markers of one group exclude each other; clicking a set one clears it.
    func toggleMarker(_ id: String) {
        let group = id.split(separator: "-").first.map(String.init) ?? id
        updateSelected("變更標記") { topic in
            let had = topic.markers.contains { $0.markerId == id }
            topic.markers.removeAll { $0.markerId.hasPrefix(group + "-") }
            if !had { topic.markers.append(Marker(markerId: id)) }
            // A scheduled task keeps these two as fields as well.
            guard topic[extension: "org.xmind.ui.task"] != nil else { return }
            let markers = topic.markers
            if group == "priority" {
                topic.taskInfo.priority = had ? nil : Int(id.dropFirst("priority-".count))
            } else if group == "task" {
                topic.taskInfo.progress = had ? nil
                    : MarkerCatalog.progress.firstIndex(of: id).map { Int(Double($0) * 12.5) }
            }
            topic.markers = markers
        }
    }

    func setPriority(_ priority: Int) { toggleMarker("priority-\(priority)") }

    /// Make the topics to-dos, or ordinary topics again.
    func toggleTodo() {
        guard let id = selectedTopicId, let first = topic(id) else { return }
        let had = first.markers.contains { $0.markerId.hasPrefix("task-") }
        updateSelected(had ? "取消待辦" : "設為待辦") { topic in
            topic.markers.removeAll { $0.markerId.hasPrefix("task-") }
            if had {
                topic.taskInfo.progress = nil
                topic.markers.removeAll { $0.markerId.hasPrefix("task-") }
            } else {
                topic.markers.append(Marker(markerId: "task-start"))
            }
        }
    }

    func changeFontSize(by step: Int) {
        guard let id = selectedTopicId else { return }
        setStyle(["fo:font-size": "\(min(max(Int(styles[id].fontSize) + step, 8), 96))pt"])
    }

    enum SelectionScope: String, CaseIterable {
        case siblings = "同級主題", level = "同一層的主題", descendants = "所有子主題", free = "自由主題"
    }

    func select(_ scope: SelectionScope) {
        guard let id = selectedTopicId else { return }
        var ids: [String] = []
        switch scope {
        case .siblings: ids = sheet.rootTopic.parent(of: id)?.children.map(\.id) ?? []
        case .descendants: topic(id)?.walk { ids.append($0.id) }
        case .free: ids = sheet.freeTopics.map(\.id)
        case .level:
            let depth = styles[id].depth
            func visit(_ topic: Topic) {
                if styles[topic.id].depth == depth { ids.append(topic.id) }
                topic.children.forEach(visit)
            }
            visit(sheet.rootTopic)
        }
        ids = ids.filter { layout.frames[$0] != nil }
        if ids.isEmpty { NSSound.beep() } else { select(topicIds: ids) }
    }

    // MARK: Images and attachments

    func setImage(_ image: NSImage, topicId: String, maxSide: Double = 240) {
        guard image.size.width > 0, image.size.height > 0,
              let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            NSSound.beep()
            return
        }
        let name = "resources/\(Topic.makeId()).png"
        let ratio = min(1, maxSide / max(image.size.width, image.size.height))
        let index = activeSheetIndex
        mutate("插入圖片") { workbook in
            workbook.extraEntries[name] = png
            workbook.sheets[index].rootTopic.update(id: topicId) {
                $0.setImage(TopicImage(entryName: name,
                                       width: (image.size.width * ratio).rounded(),
                                       height: (image.size.height * ratio).rounded()))
            }
        }
    }

    /// Images go into the topic itself; other files become attachments,
    /// each on a topic of its own.
    func attach(files: [URL], to topicId: String) {
        for url in files {
            if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
               let image = NSImage(contentsOf: url) {
                setImage(image, topicId: topicId)
                continue
            }
            guard let data = try? Data(contentsOf: url) else { NSSound.beep(); continue }
            let suffix = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
            let name = "resources/\(Topic.makeId())\(suffix)"
            var topic = Topic(title: url.lastPathComponent)
            topic.href = "xap:" + name
            insert([topic], under: topicId, resources: [name: data], label: "加入附件")
        }
    }

    func chooseImage() {
        guard let id = selectedTopicId else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "選擇要放進主題的圖片"
        panel.prompt = "插入"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = NSImage(contentsOf: url) else { NSSound.beep(); return }
        setImage(image, topicId: id)
    }

    func chooseAttachment() {
        guard let id = selectedTopicId else { return }
        let panel = NSOpenPanel()
        panel.message = "選擇要附加的檔案，內容會存進心智圖"
        panel.prompt = "附加"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attach(files: [url], to: id)
    }

    /// Open a topic's link: another topic, a web page or an attachment.
    func openLink(of topicId: String) {
        guard let topic = topic(topicId), let href = topic.href else { return }
        if let target = topic.topicLink?.targetTopicId {
            if self.topic(target) == nil { NSSound.beep() } else { reveal(topicId: target) }
        } else if let name = TopicImage.entryName(for: href) {
            guard let data = workbook.extraEntries[name] else { NSSound.beep(); return }
            // Shown as a copy; its own folder keeps the readable name.
            // Title, id and entry name come from the file, so none of
            // them may lead out of that folder.
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "MindBridge/\(UUID().uuidString)")
            let entry = (name as NSString).lastPathComponent
            var fileName = topic.title.components(separatedBy: CharacterSet(charactersIn: "/:")
                .union(.controlCharacters).union(.newlines)).joined(separator: "-")
            if !fileName.contains(".") || fileName.hasPrefix(".") { fileName = entry }
            if fileName.isEmpty || fileName.hasPrefix(".") { fileName = "附件" }
            let file = folder.appending(path: String(fileName.suffix(120)))
            do {
                try FileManager.default.createDirectory(at: folder,
                                                        withIntermediateDirectories: true)
                try data.write(to: file)
                // Shown, not opened: it may come from anyone.
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } catch {
                NSAlert(error: error).runModal()
            }
        } else if let url = URL(string: href),
                  ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
        } else {
            NSSound.beep()
        }
    }
}

// MARK: - Replace

extension DocumentState {
    /// Replace in the current hit and go on to the next; when the current
    /// one only has the text in its note or labels, just go on.
    func replaceCurrentHit(with text: String) {
        guard searchHitIds.indices.contains(currentHitIndex), !replaceableHitIds.isEmpty else { return }
        let current = searchHitIds[currentHitIndex]
        let order = searchHitIds[(currentHitIndex + 1)...] + searchHitIds[...currentHitIndex]
        if replaceableHitIds.contains(current) {
            replace(in: [current], with: text)
            performSearch(reveals: false)
        }
        guard let next = order.first(where: replaceableHitIds.contains),
              let index = searchHitIds.firstIndex(of: next) else { return }
        currentHitIndex = index
        reveal(topicId: next)
    }

    func replaceAllHits(with text: String) {
        replace(in: replaceableHitIds, with: text)
        performSearch(reveals: false)
    }

    private func replace(in ids: Set<String>, with text: String) {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = searchesCase ? [] : .caseInsensitive
        guard !query.isEmpty, !ids.isEmpty else { return }
        mutate("取代文字") { workbook in
            for index in workbook.sheets.indices {
                workbook.sheets[index].rootTopic.updateAll { topic in
                    guard ids.contains(topic.id) else { return }
                    // One by one from the end, so that the formatting of
                    // what is between them stays.
                    var end = topic.title.endIndex
                    while let range = topic.title.range(of: query, options: options.union(.backwards),
                                                        range: topic.title.startIndex..<end) {
                        let offset = topic.title.distance(from: topic.title.startIndex, to: range.lowerBound)
                        topic.setTitle(topic.title.replacingCharacters(in: range, with: text))
                        end = topic.title.index(topic.title.startIndex, offsetBy: offset,
                                                limitedBy: topic.title.endIndex) ?? topic.title.endIndex
                    }
                }
            }
        }
    }
}

// MARK: - Modes

extension DocumentState {
    /// A free topic in the middle of what is on screen.
    func addFreeTopicInView() {
        addFreeTopic(at: CGPoint(x: -offset.width / scale, y: -offset.height / scale + 80))
    }

    func startPitch() {
        PitchPresenter.start(state: self, fromTopicId: focusedBranchId)
    }

    func toggleZen() {
        ZenModeController.toggle(window: NSApp.keyWindow, state: self)
    }
}
