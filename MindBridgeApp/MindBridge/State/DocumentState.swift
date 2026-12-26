import AppKit
import MindBridgeCore
import SwiftUI

enum ViewMode: CaseIterable {
    case canvas, outline, gantt
}

enum InspectorTab: String, CaseIterable {
    case style = "樣式", content = "內容", task = "任務", ai = "AI", sheet = "圖面"

    @MainActor static let offered = allCases.filter { $0 != .ai || AIAssistant.isOffered }
}

/// Fields of the inspector that a command can go straight to.
enum ContentField { case label, note, link }

/// Something on the canvas that is not a topic.
enum CanvasMark: Equatable {
    case relationship(String)
    case boundary(ownerId: String, id: String)
    case zone(String)
}

/// Central editing state of one document window. Every change to the
/// workbook goes through `mutate(_:_:)`, which records undo and
/// invalidates the layout. The editing commands are in DocumentEditing.
@MainActor
final class DocumentState: ObservableObject {
    @Published private(set) var workbook: Workbook { didSet { document?.update(workbookForSaving) } }
    @Published private(set) var activeSheetIndex: Int { didSet { document?.update(workbookForSaving) } }
    /// The topic the inspector shows and commands start from.
    @Published private(set) var selectedTopicId: String? {
        didSet { if (oldValue == nil) != (selectedTopicId == nil) { followSelection() } }
    }
    /// Further topics of a multiple selection.
    @Published private(set) var extraSelection: Set<String> = []
    @Published private(set) var selectedMark: CanvasMark? {
        didSet { if (oldValue == nil) != (selectedMark == nil) { followSelection() } }
    }
    @Published var editingTopicId: String?
    @Published var scale: CGFloat = 1 { didSet { if scale != oldValue { fitLimit = nil } } }
    @Published var offset: CGSize = .zero { didSet { if offset != oldValue { fitLimit = nil } } }
    /// Largest zoom of the fit in effect; nil once the user moved the map.
    private var fitLimit: CGFloat?
    @Published var inspectorVisible = true
    /// Follows the selection: 圖面 is there while nothing is selected.
    @Published private(set) var inspectorTab = InspectorTab.style
    /// Field to put the cursor in; the content panel takes it from here.
    @Published var wantedField: ContentField?
    /// The selected topic was clicked rather than reached by keyboard.
    @Published var showsQuickBar = false
    @Published var viewMode: ViewMode = .canvas {
        willSet { if newValue != viewMode { finishEditing() } }
    }
    @Published var isZen = false
    /// Only this branch is shown (僅顯示此分支).
    @Published private(set) var focusedBranchId: String?
    @Published var isSearching = false
    @Published var searchQuery = ""
    @Published var searchHitIds: [String] = []
    /// Hits whose title has the text; notes and labels are only found.
    @Published private(set) var replaceableHitIds: Set<String> = []
    @Published var currentHitIndex = 0
    @Published var replaces = false
    @Published var searchesCase = false
    @Published var searchesAllSheets = false
    @Published var filter = TopicFilter()
    @Published var pendingRelationshipFromId: String?
    @Published var viewportSize = CGSize(width: 1000, height: 700)
    /// Style picked up by 複製樣式.
    @Published var copiedStyle: TopicStyle?

    /// Last topic reached with ⇧ and an arrow key.
    var extensionHead: String?
    /// The key press that started editing a topic, for its text field.
    var keyForEditor: NSEvent?
    /// Text view of the title being edited; it takes formatting of a part.
    weak var titleEditor: TitleTextView?
    /// Width being dragged, shown before it is stored.
    private var draftWidth: (id: String, width: Double)?
    /// A zone being dragged, likewise.
    private var draftZone: ((inout Sheet) -> Void)?

    /// Told about every change; see MindBridgeDocument.
    weak var document: MindBridgeDocument?
    /// Injected by ContentView from the SwiftUI environment.
    var undoManager: UndoManager?

    private(set) var revision = 0
    /// Goes up with every undo and redo: a title editor closed by one must
    /// not write its text over what came back.
    private(set) var restoreCount = 0
    /// Folded branches opened to show a search hit or link target. Only
    /// on screen: looking for something must not change the file.
    @Published private(set) var peeked: Set<String> = []
    private var splits: [String: MindMapSplit] = [:]
    private var cached: (revision: Int, sheetIndex: Int, focus: String?, background: String?, peeked: Set<String>,
                         layout: LayoutResult, styles: SheetStyles, sheet: Sheet)?
    /// Background chosen in ZEN mode, over the theme's.
    @Published var zenBackground: String?

    init(workbook: Workbook) {
        self.workbook = workbook
        activeSheetIndex = workbook.sheets.firstIndex { $0.id == workbook.activeSheetId } ?? 0
        selectedTopicId = workbook.sheets[activeSheetIndex].rootTopic.id
    }

    // MARK: Derived model

    var sheet: Sheet { workbook.sheets[activeSheetIndex] }

    private func derived() -> (layout: LayoutResult, styles: SheetStyles, sheet: Sheet) {
        let background = isZen ? zenBackground : nil
        if let cached, cached.revision == revision, cached.sheetIndex == activeSheetIndex,
           cached.focus == focusedBranchId, cached.background == background, cached.peeked == peeked {
            return (cached.layout, cached.styles, cached.sheet)
        }
        var shown = background.map(sheet.withBackground) ?? sheet
        for id in peeked { shown.rootTopic.update(id: id) { $0.collapsed = false } }
        for index in shown.zones.indices where peeked.contains(shown.zones[index].id) { shown.zones[index].isFolded = false }
        let styles = SheetStyles(sheet: shown)
        var visible = shown
        if let focusedBranchId, let branch = shown.rootTopic.find(id: focusedBranchId) {
            visible.rootTopic = branch
            visible.rootTopic.collapsed = false
            visible.zones = []
            visible.rootTopic.structureClass = branch.structureClass
                ?? sheet.effectiveStructure(of: branch.id).defaultStructureClass
        }
        draftZone?(&visible)
        if let draftWidth {
            visible.rootTopic.update(id: draftWidth.id) {
                $0.rawFields["customWidth"] = .number(draftWidth.width)
            }
        }
        let layout = LayoutEngine(keeping: splits).layout(
            sheet: visible, measurer: CoreTextMeasurer(styles: styles))
        splits.merge(layout.splits) { _, new in new }
        cached = (revision, activeSheetIndex, focusedBranchId, background, peeked, layout, styles, shown)
        return (layout, styles, shown)
    }

    var layout: LayoutResult { derived().layout }

    /// Measure again after a display setting changed.
    func relayout() {
        revision += 1
        objectWillChange.send()
    }
    var styles: SheetStyles { derived().styles }
    /// The sheet with the colours it is shown in.
    var shownSheet: Sheet { derived().sheet }

    /// The topic drawn in the middle: the sheet's root, or the root of
    /// the branch being focused on.
    var visibleRootId: String { focusedBranchId ?? sheet.rootTopic.id }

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
        var extraSelection: Set<String>
        var focusedBranchId: String?
    }

    private var snapshot: Snapshot {
        Snapshot(workbook: workbook, activeSheetIndex: activeSheetIndex,
                 selectedTopicId: selectedTopicId, extraSelection: extraSelection,
                 focusedBranchId: focusedBranchId)
    }

    func mutate(_ label: String, _ change: (inout Workbook) -> Void) {
        let before = snapshot
        var changed = workbook
        change(&changed)
        guard changed != before.workbook else { return }
        keepSides(&changed)
        workbook = changed
        // Deeper than files can be read again (see JSONCodec).
        if workbook.sheets.contains(where: { $0.rootTopic.isDeeper(than: Topic.maxDepth) }),
           !before.workbook.sheets.contains(where: { $0.rootTopic.isDeeper(than: Topic.maxDepth) }) {
            workbook = before.workbook
            NSSound.beep()
            return
        }
        revision += 1
        dropStaleSelection()
        registerUndo(before, label: label)
    }

    /// In an unbalanced map branches stay on their side when others come
    /// and go; the file says how many are on the right.
    private func keepSides(_ workbook: inout Workbook) {
        guard let index = workbook.sheets.firstIndex(where: { $0.id == sheet.id }) else { return }
        let root = workbook.sheets[index].rootTopic, ids = root.children.map(\.id)
        guard root.isUnbalancedMap, let split = splits[root.id], split.childIds != ids else { return }
        workbook.sheets[index].rootTopic.storedRightNumber = split.updated(for: ids)
    }

    /// Structure of a map; how its branches are divided goes along only
    /// into an unbalanced one, the others work it out themselves.
    func changeStructure(of topicId: String, in sheet: inout Sheet, to structureClass: String) {
        sheet.rootTopic.update(id: topicId) {
            $0.structureClass = structureClass
            if $0.isUnbalancedMap, let split = splits[topicId] { $0.storedRightNumber = split.count }
        }
        splits[topicId] = nil
    }

    /// Change the active sheet as one undo step.
    func mutateSheet(_ label: String, _ change: (inout Sheet) -> Void) {
        let index = activeSheetIndex
        mutate(label) {
            change(&$0.sheets[index])
            $0.sheets[index].tidyZones()
        }
    }

    /// Finish the last step with what only the layout could tell.
    func amendSheet(_ change: (inout Sheet) -> Void) {
        change(&workbook.sheets[activeSheetIndex])
        revision += 1
    }

    private func registerUndo(_ snapshot: Snapshot, label: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.restore(snapshot, label: label) }
        }
        undoManager.setActionName(label)
    }

    private func restore(_ snapshot: Snapshot, label: String) {
        restoreCount += 1
        // Registering the inverse here is what fills the redo stack.
        registerUndo(self.snapshot, label: label)
        workbook = snapshot.workbook
        activeSheetIndex = snapshot.activeSheetIndex
        focusedBranchId = snapshot.focusedBranchId
        selectedTopicId = snapshot.selectedTopicId
        extraSelection = snapshot.extraSelection
        editingTopicId = nil
        revision += 1
        dropStaleSelection()
        if !searchQuery.isEmpty { performSearch(reveals: false) }
    }

    private func dropStaleSelection() {
        activeSheetIndex = min(activeSheetIndex, workbook.sheets.count - 1)
        if let id = focusedBranchId, sheet.rootTopic.find(id: id) == nil { focusedBranchId = nil }
        if let id = selectedTopicId, sheet.rootTopic.find(id: id) == nil {
            selectedTopicId = visibleRootId
        }
        extraSelection = extraSelection.filter { sheet.rootTopic.find(id: $0) != nil }
        switch selectedMark {
        case .relationship(let id) where !sheet.relationships.contains { $0.id == id }:
            selectedMark = nil
        case .boundary(let owner, let id)
            where sheet.rootTopic.find(id: owner)?.boundaries.contains { $0.id == id } != true:
            selectedMark = nil
        case .zone(let id) where !sheet.zones.contains { $0.id == id }:
            selectedMark = nil
        default: break
        }
    }

    func undo() { undoManager?.undo() }
    func redo() { undoManager?.redo() }
    var canUndo: Bool { undoManager?.canUndo ?? false }
    var canRedo: Bool { undoManager?.canRedo ?? false }

    // MARK: Selection

    /// Before the view with the text field goes away: keep its text.
    private func finishEditing() {
        // Also for the inspector's fields, which are about to go as well.
        NotificationCenter.default.post(name: .mindBridgeCommitEditing, object: nil)
        if editingTopicId != nil { editingTopicId = nil }
    }

    /// Something got selected: its style. Nothing is any more: the sheet.
    private func followSelection() {
        if selectedMark != nil {
            inspectorTab = .style
        } else if selectedTopicId == nil {
            inspectorTab = .sheet
        } else if inspectorTab == .sheet {
            inspectorTab = viewMode == .gantt ? .task : .style
        }
    }

    func select(topicId: String?) {
        selectedTopicId = topicId
        showsQuickBar = false
        extraSelection = []
        extensionHead = nil
        selectedMark = nil
        if editingTopicId != topicId { editingTopicId = nil }
    }

    func select(mark: CanvasMark) {
        select(topicId: nil)
        selectedMark = mark
    }

    /// ⌘- or ⇧-click.
    func toggleSelection(of id: String) {
        selectedMark = nil
        editingTopicId = nil
        if id == selectedTopicId {
            selectedTopicId = extraSelection.popFirst()
        } else if extraSelection.remove(id) == nil {
            if selectedTopicId == nil { selectedTopicId = id } else { extraSelection.insert(id) }
        }
    }

    /// ⇧-arrow: take one more topic along, or give back the last one when
    /// going the other way.
    func extendSelection(to id: String) {
        let head = extensionHead ?? selectedTopicId
        if isSelected(id), let head { toggleSelection(of: head) } else { toggleSelection(of: id) }
        extensionHead = id
    }

    func select(topicIds ids: [String]) {
        select(topicId: ids.first)
        extraSelection = Set(ids.dropFirst())
    }

    func isSelected(_ id: String) -> Bool {
        id == selectedTopicId || extraSelection.contains(id)
    }

    /// All selected topics in document order.
    var selection: [String] {
        guard !extraSelection.isEmpty else { return selectedTopicId.map { [$0] } ?? [] }
        var ids: [String] = []
        sheet.rootTopic.walk { if isSelected($0.id) { ids.append($0.id) } }
        return ids
    }

    /// The selection without topics whose ancestor is selected too, and
    /// without the root: what can be moved, copied or deleted.
    var selectedBranches: [Topic] {
        var result: [Topic] = []
        func visit(_ topic: Topic) {
            // While one branch is shown, it is the root.
            if isSelected(topic.id), topic.id != sheet.rootTopic.id, topic.id != visibleRootId {
                result.append(topic)
            } else {
                topic.allChildren.forEach(visit)
            }
        }
        visit(sheet.rootTopic)
        return result
    }

    // MARK: Viewport

    func controlScheme(app: ColorScheme) -> ColorScheme {
        guard shownSheet.themeBackgroundColor != nil else { return app }
        return SheetStyles.isDark(shownSheet) ? .dark : .light
    }

    /// Expand collapsed ancestors, select, and centre the topic.
    func reveal(topicId: String) {
        if let index = workbook.sheets.firstIndex(where: {
            $0.rootTopic.find(id: topicId) != nil
        }), sheet.rootTopic.find(id: topicId) == nil {
            switchSheet(index: index)
        }
        if let focusedBranchId, topic(focusedBranchId)?.find(id: topicId) == nil {
            focus(on: nil)
        }
        var collapsed: [String] = []
        var parent = sheet.rootTopic.parent(of: topicId)
        while let topic = parent {
            if topic.collapsed { collapsed.append(topic.id) }
            parent = sheet.rootTopic.parent(of: topic.id)
        }
        if let zone = foldedZone(of: topicId) { collapsed.append(zone.id) }
        if !peeked.isSuperset(of: collapsed) { peeked.formUnion(collapsed) }
        select(topicId: topicId)
        if !isOnScreen(topicId) { center(on: topicId) }
    }

    /// In full, and clear of the toolbar and search bar.
    private func isOnScreen(_ topicId: String) -> Bool {
        guard let frame = layout.frames[topicId] else { return false }
        let left = offset.width + frame.minX * scale, right = offset.width + frame.maxX * scale
        let top = offset.height + frame.minY * scale, bottom = offset.height + frame.maxY * scale
        return left > -viewportSize.width / 2 && right < viewportSize.width / 2
            && top > -viewportSize.height / 2 + Self.toolbarInset + 80 && bottom < viewportSize.height / 2
    }

    func center(on topicId: String) {
        guard let frame = layout.frames[topicId] else { return }
        offset = CGSize(width: -frame.center.x * scale, height: -frame.center.y * scale)
    }

    /// Scroll just enough to bring a topic into view (after keyboard moves).
    func scrollIntoView(topicId: String) {
        guard let frame = layout.frames[topicId] else { return }
        let margin: CGFloat = 24
        func shift(_ center: CGFloat, _ length: CGFloat, offset: CGFloat,
                   low: CGFloat, high: CGFloat) -> CGFloat {
            let start = offset + center * scale - length * scale / 2
            let end = start + length * scale
            if start < low { return low - start }
            if end > high { return max(high - end, low - start) }
            return 0
        }
        offset.width += shift(frame.center.x, frame.size.width, offset: offset.width,
                              low: -viewportSize.width / 2 + margin,
                              high: viewportSize.width / 2 - margin)
        offset.height += shift(frame.center.y, frame.size.height, offset: offset.height,
                               low: -viewportSize.height / 2 + Self.toolbarInset + margin,
                               high: viewportSize.height / 2 - margin)
    }

    /// Height at the top of the canvas covered by the floating toolbar.
    static let toolbarInset: CGFloat = 60
    /// And at the bottom, by the zoom controls.
    static let zoomBarInset: CGFloat = 40

    /// What the bars hanging below the toolbar take up as well.
    var topInset: CGFloat {
        Self.toolbarInset + (isSearching ? replaces ? 74 : 44 : 0) + (filter.isEmpty ? 0 : 40)
    }

    /// Zoom at which the whole map is visible below the toolbar.
    private var fittingScale: CGFloat {
        let bounds = layout.bounds.size
        return min(viewportSize.width / CGFloat(bounds.width + 80),
                   (viewportSize.height - Self.toolbarInset - Self.zoomBarInset) / CGFloat(bounds.height + 60))
    }

    private func fit(limit: CGFloat) {
        scale = max(min(limit, fittingScale), 0.1)
        let center = layout.bounds.center
        offset = CGSize(width: -center.x * scale,
                        height: -center.y * scale + (Self.toolbarInset - Self.zoomBarInset) / 2)
        fitLimit = limit
    }

    func fitToView() { fit(limit: 2) }

    /// Centre the map at the current zoom, zooming out only when it
    /// would not fit.
    func showWholeMap() { fit(limit: scale) }

    /// The canvas changed size: a map that was fitted stays fitted.
    func viewportChanged(to size: CGSize) {
        viewportSize = size
        refit()
    }

    /// After a change of the map's size as a whole.
    func refit() { if let fitLimit { fit(limit: fitLimit) } }

    /// Zoom keeping `anchor` (relative to the viewport centre) in place.
    func zoom(by factor: CGFloat, around anchor: CGPoint = .zero) {
        let newScale = min(max(scale * factor, 0.1), 4)
        let ratio = newScale / scale
        offset = CGSize(width: anchor.x - (anchor.x - offset.width) * ratio,
                        height: anchor.y - (anchor.y - offset.height) * ratio)
        scale = newScale
    }

    func setScale(_ newScale: CGFloat) { zoom(by: newScale / scale) }

    /// Run a change that moves topics about, keeping one where it is on
    /// screen.
    func keepingInPlace(_ topicId: String, _ change: () -> Void) {
        let before = layout.frames[topicId]?.center
        change()
        guard let before, let after = layout.frames[topicId]?.center else { return }
        offset.width += (before.x - after.x) * scale
        offset.height += (before.y - after.y) * scale
    }

    func previewWidth(topicId: String, _ width: Double) {
        draftWidth = (topicId, min(max(width, 40), 1200).rounded())
        revision += 1
        objectWillChange.send()
    }

    func previewZone(_ change: ((inout Sheet) -> Void)?) {
        draftZone = change
        revision += 1
        objectWillChange.send()
    }

    func commitWidth(topicId: String) {
        guard let width = draftWidth?.width else { return }
        draftWidth = nil
        mutateSheet("調整寬度") { sheet in
            sheet.rootTopic.update(id: topicId) { $0.rawFields["customWidth"] = .number(width) }
            // One width for the level: the last one set.
            guard sheet.alignsWidths else { return }
            for id in sheet.level(of: topicId) {
                sheet.rootTopic.update(id: id) {
                    if $0.rawFields["customWidth"] != nil { $0.rawFields["customWidth"] = .number(width) }
                }
            }
        }
    }

    func resetWidth(topicId: String) {
        mutateSheet("恢復自動寬度") { sheet in
            for id in sheet.alignsWidths ? sheet.level(of: topicId) + [topicId] : [topicId] {
                sheet.rootTopic.update(id: id) { $0.rawFields["customWidth"] = nil }
            }
        }
    }

    /// Show only one branch; nil goes back to the whole map.
    func focus(on branchId: String?) {
        finishEditing()
        let previous = focusedBranchId
        focusedBranchId = branchId == sheet.rootTopic.id ? nil : branchId
        select(topicId: branchId ?? previous ?? selectedTopicId)
        scale = 1
        showWholeMap()
    }

    /// Close a branch that was only opened to look at.
    func endPeek(at id: String) -> Bool { peeked.remove(id) != nil }
    func endPeeking() { if !peeked.isEmpty { peeked = [] } }

    /// Put the cursor in a field of the inspector's content page.
    func show(field: ContentField) {
        guard selectedTopicId != nil else { NSSound.beep(); return }
        open(tab: .content)
        wantedField = field
        showsQuickBar = false
    }

    /// Whether a page has anything to show for the selection.
    func offers(tab: InspectorTab) -> Bool {
        switch tab {
        case .style: selectedTopicId != nil || selectedMark != nil
        case .content, .task: selectedTopicId != nil
        case .sheet, .ai: true
        }
    }

    func open(tab: InspectorTab) {
        guard offers(tab: tab) else { NSSound.beep(); return }
        inspectorVisible = true
        // The sheet's settings belong to "nothing selected".
        if tab == .sheet { select(topicId: nil) }
        inspectorTab = tab
    }

    /// Open a page; a second time puts the inspector away again.
    func toggle(tab: InspectorTab) {
        if inspectorVisible, inspectorTab == tab { inspectorVisible = false } else { open(tab: tab) }
    }

    // MARK: Search

    func performSearch(reveals: Bool = true) {
        currentHitIndex = 0
        let options = SearchOptions(caseSensitive: searchesCase)
        let hits = searchesAllSheets ? TopicSearch.search(searchQuery, in: workbook, options: options)
            : TopicSearch.search(searchQuery, in: sheet, options: options)
        searchHitIds = hits.map(\.topicId)
        replaceableHitIds = Set(hits.filter { $0.matchedFields.contains(.title) }.map(\.topicId))
        if searchesAllSheets,
           let index = searchHitIds.firstIndex(where: { sheet.rootTopic.find(id: $0) != nil }) {
            currentHitIndex = index // start on the sheet being looked at
        }
        if reveals, searchHitIds.indices.contains(currentHitIndex) {
            reveal(topicId: searchHitIds[currentHitIndex])
        }
    }

    func nextHit() { stepHit(1) }
    func previousHit() { stepHit(-1) }

    private func stepHit(_ step: Int) {
        guard !searchHitIds.isEmpty else { return }
        currentHitIndex = (currentHitIndex + step + searchHitIds.count) % searchHitIds.count
        reveal(topicId: searchHitIds[currentHitIndex])
    }

    // MARK: Sheets

    func switchSheet(index: Int) {
        guard workbook.sheets.indices.contains(index), index != activeSheetIndex else { return }
        finishEditing()
        activeSheetIndex = index
        focusedBranchId = nil
        endPeeking()
        filter = TopicFilter() // its labels are those of the other sheet
        // Going through the sheets' settings goes on in the next one.
        select(topicId: inspectorTab == .sheet ? nil : sheet.rootTopic.id)
        if !searchesAllSheets { performSearch(reveals: false) }
        scale = 1
        showWholeMap()
    }

    /// The workbook as it should be saved.
    var workbookForSaving: Workbook {
        var copy = workbook
        // Between a sheet's removal and the index following it, there may
        // be no such sheet.
        if workbook.sheets.indices.contains(activeSheetIndex) { copy.activeSheetId = sheet.id }
        return copy
    }

    func addSheet() {
        let newSheet = Prefs.styled(Sheet(title: "圖面 \(workbook.sheets.count + 1)",
                                          rootTopic: Topic(title: "中心主題")))
        mutate("新增圖面") { $0.sheets.append(newSheet) }
        switchSheet(index: workbook.sheets.count - 1)
    }

    /// Open a branch as a sheet of its own (從主題新增圖面).
    func addSheet(from topic: Topic) {
        var root = topic.withFreshIds()
        root.position = nil
        var newSheet = Sheet(title: topic.title, rootTopic: root)
        newSheet.theme = sheet.theme
        mutate("從主題新增圖面") { $0.sheets.append(newSheet) }
        switchSheet(index: workbook.sheets.count - 1)
    }

    func renameSheet(index: Int, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard workbook.sheets.indices.contains(index), !trimmed.isEmpty else { return }
        mutate("重新命名圖面") { $0.sheets[index].title = trimmed }
    }

    func duplicateSheet(index: Int) {
        guard workbook.sheets.indices.contains(index) else { return }
        var copy = workbook.sheets[index].withFreshIds()
        copy.title += " 副本"
        mutate("複製圖面") { $0.sheets.insert(copy, at: index + 1) }
        switchSheet(index: index + 1)
    }

    func deleteSheet(index: Int) {
        guard workbook.sheets.count > 1, workbook.sheets.indices.contains(index) else { return }
        let shown = sheet.id
        mutate("刪除圖面") { $0.sheets.remove(at: index) }
        activeSheetIndex = workbook.sheets.firstIndex { $0.id == shown }
            ?? min(index, workbook.sheets.count - 1)
        focusedBranchId = nil
        select(topicId: sheet.rootTopic.id)
        showWholeMap()
    }

    func moveSheet(from index: Int, by step: Int) { moveSheet(from: index, to: index + step) }

    func moveSheet(from index: Int, to target: Int) {
        guard workbook.sheets.indices.contains(index), index != target,
              workbook.sheets.indices.contains(target) else { return }
        let shown = sheet.id
        mutate("移動圖面") { $0.sheets.insert($0.sheets.remove(at: index), at: target) }
        activeSheetIndex = workbook.sheets.firstIndex { $0.id == shown } ?? activeSheetIndex
    }

    /// Replace everything (template, import), as one undo step.
    func replaceWorkbook(_ label: String, with newWorkbook: Workbook) {
        mutate(label) { $0 = newWorkbook }
        activeSheetIndex = 0
        focusedBranchId = nil
        select(topicId: sheet.rootTopic.id)
        scale = 1
        showWholeMap()
    }

    func setTopicSelectionAfterInsert(_ ids: [String], edit: Bool) {
        select(topicIds: ids)
        if edit, Prefs.editAfterCreate.value, let id = ids.first { editingTopicId = id }
        if let id = ids.first { scrollIntoView(topicId: id) }
    }
}
