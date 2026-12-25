import SwiftUI
import MindBridgeCore

extension Notification.Name {
    static let mindBridgeShowExport = Notification.Name("mindBridgeShowExport")
    static let mindBridgeShowTemplates = Notification.Name("mindBridgeShowTemplates")
    static let mindBridgeShowQuickEntry = Notification.Name("mindBridgeShowQuickEntry")
    static let mindBridgeShowSearch = Notification.Name("mindBridgeShowSearch")
}

/// Window assembly (wireframe mix): floating tool capsule over the
/// canvas/outline, right inspector (⌘\), bottom sheet bar, search bar.
/// Owns DocumentState and syncs it back into the FileDocument binding,
/// including the package thumbnail.
struct ContentView: View {
    @Binding var document: MindBridgeDocument
    @StateObject private var state: DocumentState
    @Environment(\.undoManager) private var undoManager

    @State private var showSearch = false
    @State private var showQuickEntry = false
    @State private var showTemplates = false
    @State private var thumbnailTask: Task<Void, Never>?

    init(document: Binding<MindBridgeDocument>) {
        _document = document
        _state = StateObject(wrappedValue: DocumentState(
            workbook: document.wrappedValue.workbook))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                canvasArea
                if state.inspectorVisible {
                    Divider()
                    InspectorView(state: state)
                        .frame(width: 300)
                }
            }
            SheetBar(state: state)
        }
        .frame(minWidth: 900, minHeight: 600)
        .focusedObject(state)
        .onAppear { state.undoManager = undoManager }
        .onChange(of: state.workbook) { _, newWorkbook in
            document.workbook = newWorkbook
            scheduleThumbnail()
        }
        .sheet(isPresented: $showQuickEntry) {
            QuickEntryView(state: state, isPresented: $showQuickEntry)
        }
        .sheet(isPresented: $showTemplates) {
            TemplatePickerView { workbook in
                state.mutate("套用範本") { $0 = workbook }
                state.activeSheetIndex = 0
                state.selectedTopicId = state.sheet.rootTopic.id
                state.fitToView()
                showTemplates = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .mindBridgeShowTemplates)) { _ in showTemplates = true }
        .onReceive(NotificationCenter.default.publisher(
            for: .mindBridgeShowQuickEntry)) { _ in showQuickEntry = true }
        .onReceive(NotificationCenter.default.publisher(
            for: .mindBridgeShowSearch)) { _ in showSearch = true }
    }

    private var canvasArea: some View {
        ZStack(alignment: .top) {
            switch state.viewMode {
            case .canvas:
                CanvasView(state: state)
            case .outline:
                OutlineView(state: state)
            }
            VStack(spacing: 8) {
                HStack(alignment: .top) {
                    Spacer()
                    FloatingToolbar(state: state)
                    Spacer()
                    viewControls
                }
                if showSearch {
                    SearchBarView(state: state)
                        .frame(maxWidth: 520)
                }
            }
            .padding(.top, 12)
            .padding(.horizontal, 12)
        }
    }

    private var viewControls: some View {
        HStack(spacing: 4) {
            Picker("檢視模式", selection: $state.viewMode) {
                Image(systemName: "rectangle.3.group")
                    .tag(ViewMode.canvas)
                    .help("畫布")
                Image(systemName: "list.bullet.indent")
                    .tag(ViewMode.outline)
                    .help("大綱")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button {
                showSearch.toggle()
                if !showSearch {
                    state.searchQuery = ""
                    state.performSearch()
                }
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .help("搜尋（⌘F）")
            Button {
                withAnimation { state.inspectorVisible.toggle() }
            } label: {
                Image(systemName: "sidebar.right")
            }
            .help("檢視器（⌘\\）")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(.regularMaterial))
    }

    /// Debounced: refresh Thumbnails/thumbnail.png in the document and
    /// clear the dirty flag once the model is synced into the binding
    /// (DocumentGroup autosaves from there).
    private func scheduleThumbnail() {
        thumbnailTask?.cancel()
        thumbnailTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            document.thumbnailData = ThumbnailRenderer.render(
                workbook: state.workbook,
                layout: state.layout,
                sheetIndex: state.activeSheetIndex)
            state.markSaved()
        }
    }
}
