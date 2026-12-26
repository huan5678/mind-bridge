import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MindBridgeCore

/// Lets the app delegate reopen the home window (dock-icon reopen with
/// no visible windows). HomeView registers its `openWindow` action on
/// appear; before that there is nothing to reopen anyway.
enum HomeWindowOpener {
    static var open: (() -> Void)?

    /// Bring the existing home window forward if there is one,
    /// otherwise ask SwiftUI to create it. WindowGroup would happily
    /// stack duplicates, so dedupe by window identifier.
    static var window: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == HomeView.windowIdentifier }
    }

    static func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            open?()
        }
    }
}

struct HomeView: View {
    static let windowIdentifier = "mindbridge.home"

    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme
    @State private var recents: [RecentItem] = []
    @State private var showTemplates = false
    @State private var showGenerate = false
    @AppStorage(Prefs.recentDocumentLimit.key)
    private var recentLimit = Prefs.recentDocumentLimit.defaultValue

    private struct RecentItem: Identifiable, Equatable {
        let url: URL
        let exists: Bool
        let modified: Date?
        var id: URL { url }
        var displayName: String { url.deletingPathExtension().lastPathComponent }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
            Divider()
            mainArea
        }
        .frame(minWidth: 860, minHeight: 560)
        .background(WindowIdentifierSetter(identifier: Self.windowIdentifier))
        .onAppear {
            HomeWindowOpener.open = { openWindow(id: "home") }
            reloadRecents()
        }
        // The system fills recentDocumentURLs shortly after launch and
        // posts nothing when it does, so look again a few times.
        .task {
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
                reloadRecents()
            }
        }
        // Refresh when any window becomes key (e.g. returning from a
        // document window after saving) or the app reactivates.
        .onReceive(NotificationCenter.default.publisher(
            for: NSWindow.didBecomeKeyNotification)) { _ in reloadRecents() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in reloadRecents() }
        .sheet(isPresented: $showTemplates) {
            TemplatePickerView { workbook in
                showTemplates = false
                openNewDocument(workbook)
            }
            .preferredColorScheme(scheme)
        }
        .sheet(isPresented: $showGenerate) {
            AIGenerateView(onCreate: { openNewDocument($0) }, isPresented: $showGenerate)
                .preferredColorScheme(scheme)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MindBridge")
                        .font(.headline)
                    Text("心智圖")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            .padding(.bottom, 18)

            sidebarRow(icon: "clock", title: "最近使用", isSelected: true) {
                reloadRecents()
            }
            sidebarRow(icon: "folder", title: "開啟電腦檔案") {
                openFilePanel()
            }
            .keyboardShortcut("o", modifiers: .command)
            sidebarRow(icon: "square.grid.2x2", title: "更多範本") {
                showTemplates = true
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            if AIAssistant.isOffered {
                sidebarRow(icon: "text.badge.plus", title: "用 AI 產生") { showGenerate = true }
            }
            sidebarRow(icon: "square.and.arrow.down", title: "匯入其他格式") {
                ImportHelper.importAsNewDocument()
            }

            Spacer()

            SettingsLink {
                sidebarLabel(icon: "gearshape", title: "設定", isSelected: false)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 8)
        .background(Color.primary.opacity(0.04))
    }

    private func sidebarRow(icon: String, title: String,
                            isSelected: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            sidebarLabel(icon: icon, title: title, isSelected: isSelected)
        }
        .buttonStyle(.plain)
    }

    private func sidebarLabel(icon: String, title: String,
                              isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .frame(width: 18)
            Text(title)
            Spacer()
        }
        .font(.body)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isSelected ? Color.primary.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    // MARK: - Main area

    private var mainArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("最近使用")
                    .font(.largeTitle.bold())

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 280),
                                              spacing: 20)],
                          alignment: .leading, spacing: 24) {
                    newDocumentCard
                    ForEach(recents) { item in
                        recentCard(item)
                    }
                }

                if recents.isEmpty {
                    emptyState
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var newDocumentCard: some View {
        Button {
            NSDocumentController.shared.newDocument(nil)
        } label: {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(nsColor: .textBackgroundColor))
                    Image(systemName: "plus")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(.secondary)
                }
                .frame(height: 160)
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.10)))
                Text("新建心智圖")
                    .foregroundStyle(.primary)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut("n", modifiers: .command)
        .help("新建心智圖（⌘N）")
    }

    private func recentCard(_ item: RecentItem) -> some View {
        Button {
            openRecent(item)
        } label: {
            VStack(spacing: 10) {
                RecentThumbnailView(url: item.url, modified: item.modified,
                                    exists: item.exists)
                    .frame(height: 160)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .textBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.primary.opacity(0.10)))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(spacing: 2) {
                    Text(item.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(item.exists ? .primary : .secondary)
                    Text(item.exists ? item.modified.map(Self.ago) ?? " " : "檔案不存在")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .opacity(item.exists ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .help(item.url.path)
        .contextMenu {
            Button("開啟") { openRecent(item) }
                .disabled(!item.exists)
            Button("在 Finder 中顯示") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            .disabled(!item.exists)
            Divider()
            Button("從最近使用移除", role: .destructive) {
                removeRecent(item)
            }
        }
    }

    private static func ago(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? "今天 \(date.formatted(date: .omitted, time: .shortened))"
            : date.formatted(.dateTime.year().month().day())
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "brain")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("尚無最近使用的檔案")
                .font(.headline)
            Text("新建一張心智圖，或開啟電腦裡既有的 .xmind 檔案。")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("新建心智圖") {
                    NSDocumentController.shared.newDocument(nil)
                }
                .buttonStyle(.borderedProminent)
                Button("開啟電腦檔案") { openFilePanel() }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    // MARK: - Actions

    private func reloadRecents() {
        let urls = NSDocumentController.shared.recentDocumentURLs
        var seen = Set<URL>()
        recents = urls.prefix(recentLimit).compactMap { url in
            guard seen.insert(url).inserted else { return nil }
            let values = try? url.resourceValues(
                forKeys: [.contentModificationDateKey])
            return RecentItem(
                url: url,
                exists: FileManager.default.fileExists(atPath: url.path),
                modified: values?.contentModificationDate)
        }
    }

    private func openRecent(_ item: RecentItem) {
        guard item.exists else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "檔案不存在"
            alert.informativeText = "「\(item.displayName)」可能已被移動或刪除。"
            alert.addButton(withTitle: "從最近使用移除")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                removeRecent(item)
            }
            return
        }
        NSDocumentController.shared.openDocument(
            withContentsOf: item.url, display: true) { _, _, error in
            if let error {
                DispatchQueue.main.async {
                    NSAlert(error: error).runModal()
                }
            }
        }
    }

    private func removeRecent(_ item: RecentItem) {
        // NSDocumentController has no single-item removal API; clear
        // the list and re-note the survivors in reverse order (each
        // note puts its URL at the front), preserving their order.
        let survivors = NSDocumentController.shared.recentDocumentURLs
            .filter { $0 != item.url }
        let controller = NSDocumentController.shared
        controller.clearRecentDocuments(nil)
        for url in survivors.reversed() {
            controller.noteNewRecentDocumentURL(url)
        }
        reloadRecents()
    }

    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.xmindWorkbook]
        panel.message = "選擇要開啟的 .xmind 檔案"
        panel.prompt = "開啟"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            NSDocumentController.shared.openDocument(
                withContentsOf: url, display: true) { _, _, error in
                if let error {
                    DispatchQueue.main.async {
                        NSAlert(error: error).runModal()
                    }
                }
            }
        }
    }
}

// MARK: - Thumbnail

/// Loads Thumbnails/thumbnail.png from the .xmind package off the main
/// thread. Falls back to a placeholder icon when the file is missing,
/// has no thumbnail, or only carries the writer's 1×1 placeholder.
private struct RecentThumbnailView: View {
    let url: URL
    let modified: Date?
    let exists: Bool
    @State private var image: NSImage?
    @State private var isLocked = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
            } else {
                Image(systemName: isLocked ? "lock.fill" : exists ? "brain" : "questionmark.folder")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)") {
            (image, isLocked) = await Self.loadThumbnail(at: url)
        }
    }

    /// The picture stored in the file, or, for files saved without one,
    /// the first sheet drawn now. A file with a password shows a lock.
    private static func loadThumbnail(at url: URL) async -> (image: NSImage?, isLocked: Bool) {
        let loaded = await Task.detached(priority: .utility) { () -> (image: NSImage?, workbook: Workbook?, isLocked: Bool) in
            guard let data = try? Data(contentsOf: url) else { return (nil, nil, false) }
            if let png = XMindPackage.thumbnailData(fromPackageData: data),
               let image = NSImage(data: png), image.size.width > 2 { return (image, nil, false) }
            do {
                return (nil, try XMindParser().parse(data: data), false)
            } catch {
                if case XMindParseError.encrypted = error { return (nil, nil, true) }
                return (nil, nil, false)
            }
        }.value
        guard let workbook = loaded.workbook, let sheet = workbook.sheets.first else { return (loaded.image, loaded.isLocked) }
        let png = ThumbnailRenderer.render(
            sheet: sheet, layout: LayoutEngine().layout(sheet: sheet, measurer: CoreTextMeasurer(sheet: sheet)),
            entries: workbook.extraEntries, maxSide: 560)
        return (png.flatMap(NSImage.init(data:)), false)
    }
}

// MARK: - Window identifier

/// Tags the hosting NSWindow so HomeWindowOpener can find and focus
/// the existing home window instead of stacking duplicates.
private struct WindowIdentifierSetter: NSViewRepresentable {
    let identifier: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.identifier = NSUserInterfaceItemIdentifier(identifier)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            nsView.window?.identifier = NSUserInterfaceItemIdentifier(identifier)
        }
    }
}
