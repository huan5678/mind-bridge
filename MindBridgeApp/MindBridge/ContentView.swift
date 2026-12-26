import MindBridgeCore
import SwiftUI

/// Dialogs of a document window.
enum DocumentSheet: String, Identifiable {
    case export, quickEntry, brainstorm, templates, generate, equation, password
    var id: String { rawValue }
}

extension Notification.Name {
    /// Menu command to a window; `object` is its DocumentState,
    /// `userInfo["sheet"]` the DocumentSheet, or nothing for search.
    static let mindBridgeShow = Notification.Name("mindBridgeShow")
}

/// A document window: the map, once the file's password has been entered
/// if it has one.
struct DocumentView: View {
    @ObservedObject var document: MindBridgeDocument

    var body: some View {
        if document.isLocked { UnlockView(document: document) } else { ContentView(document: document) }
    }
}

/// One document window: tool capsule over canvas, outline or Gantt chart,
/// inspector on the right, sheets at the bottom. Owns DocumentState,
/// which hands every change to the document for saving.
struct ContentView: View {
    let document: MindBridgeDocument
    @StateObject private var state: DocumentState
    @Environment(\.undoManager) private var undoManager
    @State private var appIsDark = NSApp.effectiveAppearance.isDark

    @State private var sheet: DocumentSheet?
    @State private var width: CGFloat = 1200

    init(document: MindBridgeDocument) {
        self.document = document
        _state = StateObject(wrappedValue: DocumentState(workbook: document.original))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                mainArea
                if state.inspectorVisible, !state.isZen {
                    Divider()
                    InspectorView(state: state).frame(width: 300)
                }
            }
            if !state.isZen { SheetBar(state: state) }
        }
        .frame(minWidth: 900, minHeight: 540)
        // A dark map in a white frame glares; the window goes along. It
        // always gets a definite scheme, as nil does not undo an earlier one,
        // and through SwiftUI, which undoes what is set on the window itself.
        .preferredColorScheme(scheme)
        .environment(\.colorScheme, scheme)
        .onReceive(NSApp.publisher(for: \.effectiveAppearance)) { appIsDark = $0.isDark }
        .toolbarBackground(Color(hex: state.sheet.themeBackgroundColor) ?? Color(nsColor: .windowBackgroundColor), for: .windowToolbar)
        .toolbarBackground(state.sheet.themeBackgroundColor == nil ? .automatic : .visible, for: .windowToolbar)
        .toolbarColorScheme(scheme, for: .windowToolbar)
        .focusedSceneObject(state)
        .onChange(of: state.viewMode) { _, mode in
            // Lines and boundaries only exist on the map.
            if mode != .canvas, state.selectedMark != nil { state.select(topicId: state.visibleRootId) }
        }
        .onAppear {
            state.document = document
            state.undoManager = undoManager
        }
        .onChange(of: undoManager) { _, manager in state.undoManager = manager }
        .task(id: state.revision) {
            // The file's thumbnail, once editing pauses.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, state.revision > 0 else { return }
            let first = state.workbook.sheets[0]
            document.update(thumbnail: ThumbnailRenderer.render(
                sheet: first,
                layout: LayoutEngine().layout(sheet: first, measurer: CoreTextMeasurer(sheet: first)),
                entries: state.workbook.extraEntries))
        }
        // Every dialog is told its window's scheme: left to itself, it can
        // come in that of another window that is open.
        .sheet(item: $sheet) { dialog($0).preferredColorScheme(scheme) }
        .onReceive(NotificationCenter.default.publisher(for: .mindBridgeShow, object: state)) { note in
            if let wanted = note.userInfo?["sheet"] as? DocumentSheet { sheet = wanted }
            else {
                if note.userInfo?["replaces"] != nil { state.replaces = true }
                state.isSearching = true
            }
        }
    }

    private var isDarkMap: Bool { SheetStyles.isDark(state.shownSheet) }

    private var scheme: ColorScheme {
        if isDarkMap { return .dark }
        if state.isZen, ZenBackground.stored != .map { return .light }
        return appIsDark ? .dark : .light
    }

    private var mainArea: some View {
        ZStack(alignment: .top) {
            switch state.viewMode {
            case .canvas: CanvasView(state: state)
            case .outline: OutlineView(state: state)
            case .gantt: GanttView(state: state)
            }
            if state.isZen {
                ZenOverlay(state: state)
            } else {
                VStack(spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Spacer(minLength: 0)
                        FloatingToolbar(state: state, present: { sheet = $0 }, showsLabels: width > 760)
                        Spacer(minLength: 0)
                        viewControls
                    }
                    if state.isSearching {
                        SearchBarView(state: state) {
                            state.isSearching = false
                            state.replaces = false
                            state.searchQuery = ""
                            state.performSearch()
                            NotificationCenter.default.post(name: .mindBridgeFocusMap, object: nil)
                        }
                        .frame(maxWidth: 560)
                    }
                    if !state.filter.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
                            Text("篩選中")
                            Button("清除") { state.filter = TopicFilter() }
                        }
                        .font(.callout)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
                    }
                }
                .padding(.top, 8)
                .padding(.horizontal, 10)
                .environment(\.colorScheme, controlScheme)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    /// Controls over a dark map are dark too, whatever the app's
    /// appearance; only the canvas shows the map's background.
    private var controlScheme: ColorScheme {
        state.viewMode == .canvas ? state.controlScheme(app: scheme) : scheme
    }

    private var viewControls: some View {
        HStack(spacing: 2) {
            ForEach([(ViewMode.canvas, "point.3.connected.trianglepath.dotted", "心智圖"),
                     (.outline, "list.bullet.indent", "大綱"),
                     (.gantt, "chart.bar.xaxis", "甘特圖")], id: \.0) { mode, icon, name in
                Button { state.viewMode = mode } label: { Image(systemName: icon) }
                    .foregroundStyle(state.viewMode == mode ? Color.accentColor : .primary)
                    .background(state.viewMode == mode ? Color.accentColor.opacity(0.13) : .clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .help(name)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(state.viewMode == mode ? .isSelected : [])
            }
            Divider().frame(height: 18).padding(.horizontal, 3)
            Button { state.isSearching.toggle() } label: { Image(systemName: "magnifyingglass") }
                .help("搜尋（⌘F）").accessibilityLabel("搜尋")
            Button { state.inspectorVisible.toggle() } label: { Image(systemName: "sidebar.right") }
                .help("檢視器（⌘]）").accessibilityLabel("檢視器")
        }
        .buttonStyle(CapsuleIconButtonStyle(width: 28, height: 28))
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 1)
    }

    @ViewBuilder private func dialog(_ sheet: DocumentSheet) -> some View {
        let isPresented = Binding(get: { self.sheet != nil }, set: { if !$0 { self.sheet = nil } })
        switch sheet {
        case .export: ExportView(state: state, isPresented: isPresented)
        case .quickEntry: QuickEntryView(state: state, isPresented: isPresented)
        case .brainstorm: BrainstormView(state: state, isPresented: isPresented)
        case .equation: EquationEditor(state: state, topicId: state.selectedTopicId ?? state.visibleRootId, isPresented: isPresented)
        case .password: PasswordView(state: state, isPresented: isPresented)
        case .generate:
            AIGenerateView(onCreate: { openNewDocument($0) }, isPresented: isPresented)
        case .templates:
            TemplatePickerView { workbook in
                self.sheet = nil
                openNewDocument(workbook)
            }
        }
    }
}

private extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// Open a workbook as a new untitled document. SwiftUI has no way to give
/// a new document contents, so they wait where its initialiser looks.
@MainActor
func openNewDocument(_ workbook: Workbook) {
    guard !workbook.sheets.contains(where: { $0.rootTopic.isDeeper(than: Topic.maxDepth) }) else {
        let alert = NSAlert()
        alert.messageText = "內容的層數太多"
        alert.informativeText = "一張心智圖最多 \(Topic.maxDepth) 層。"
        alert.runModal()
        return
    }
    MindBridgeDocument.queueTemplateForNextNewDocument(workbook)
    // After the dialog that asked for it has closed.
    DispatchQueue.main.async { NSDocumentController.shared.newDocument(nil) }
}
