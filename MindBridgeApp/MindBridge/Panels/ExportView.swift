import AppKit
import MindBridgeCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// The formats a map can be saved as.
enum ExportFormat: String, CaseIterable, Identifiable {
    case png, pdf, svg, slides, docx, xlsx, pptx, markdown, text, opml, csv, ics, xmind
    var id: String { rawValue }

    var name: String {
        switch self {
        case .png: return "PNG 圖片"
        case .pdf: return "PDF"
        case .svg: return "SVG 向量圖"
        case .slides: return "簡報 PDF"
        case .docx: return "Word"
        case .xlsx: return "Excel"
        case .pptx: return "PowerPoint"
        case .markdown: return "Markdown"
        case .text: return "純文字大綱"
        case .opml: return "OPML"
        case .csv: return "任務表 CSV"
        case .ics: return "行事曆 ICS"
        case .xmind: return "XMIND 檔"
        }
    }

    var note: String {
        switch self {
        case .png: return "適合貼進文件或訊息。"
        case .pdf: return "整張圖一頁，放大不失真。"
        case .svg: return "和畫布相同，放大不失真；文字轉成外框。"
        case .slides: return "每個分支一頁，和簡報模式相同。"
        case .docx: return "層級轉成標題樣式，可產生目錄。"
        case .xlsx: return "每一層一欄，附標籤、進度、日期與負責人。"
        case .pptx: return "每個主要分支一張投影片，可再編輯。"
        case .markdown: return "標題與清單，附連結、備註、標籤與任務。"
        case .text: return "以定位點縮排的文字。"
        case .opml: return "給其他大綱或心智圖軟體。"
        case .csv: return "只含有任務資訊的主題。"
        case .ics: return "把有日期的任務加進行事曆。"
        case .xmind: return "另存一份心智圖。"
        }
    }

    var icon: String {
        switch self {
        case .png: return "photo"
        case .pdf: return "doc.richtext"
        case .svg: return "scribble.variable"
        case .slides, .pptx: return "rectangle.on.rectangle"
        case .docx: return "doc.text"
        case .xlsx, .csv: return "tablecells"
        case .markdown: return "number"
        case .text: return "text.alignleft"
        case .opml: return "list.bullet.indent"
        case .ics: return "calendar"
        case .xmind: return "point.3.connected.trianglepath.dotted"
        }
    }

    var fileExtension: String {
        switch self {
        case .slides: return "pdf"
        case .markdown: return "md"
        case .text: return "txt"
        default: return rawValue
        }
    }

    static let groups: [(String, [ExportFormat])] = [
        ("圖像", [.png, .pdf, .svg]), ("簡報與文件", [.slides, .pptx, .docx, .xlsx]),
        ("文字與大綱", [.markdown, .text, .opml]), ("任務", [.csv, .ics]), ("心智圖", [.xmind]),
    ]
}

struct ExportView: View {
    @ObservedObject var state: DocumentState
    @Binding var isPresented: Bool

    @State private var format = ExportFormat.png
    @State private var scale = 2.0
    @State private var margin = 40.0
    @State private var isTransparent = false
    @State private var allSheets = false
    @State private var error: String?

    private var isPicture: Bool { [.png, .pdf, .svg].contains(format) }
    private var offersTransparency: Bool { format == .png || format == .svg }
    private var offersAllSheets: Bool {
        state.workbook.sheets.count > 1 && [.pdf, .markdown].contains(format)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("匯出").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            HStack(spacing: 0) {
                List(selection: Binding(get: { format }, set: { if let value = $0 { format = value } })) {
                    ForEach(ExportFormat.groups, id: \.0) { name, formats in
                        Section(name) {
                            ForEach(formats) { SwiftUI.Label($0.name, systemImage: $0.icon).tag($0) }
                        }
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 180)
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                    Text(format.note).foregroundStyle(.secondary)
                    options
                }
                .padding(16)
            }
            Divider()
            HStack {
                if isEmptyExport {
                    Text(format == .ics ? "還沒有設定日期的主題。" : "還沒有任務資訊。").foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.red).lineLimit(2) }
                Spacer()
                Button("取消", role: .cancel) { isPresented = false }.keyboardShortcut(.cancelAction)
                Button("匯出…", action: export).keyboardShortcut(.defaultAction).disabled(isEmptyExport)
            }
            .padding(12)
        }
        .frame(width: 720, height: 500)
    }

    // MARK: Preview

    @ViewBuilder private var preview: some View {
        if isPicture || format == .xmind {
            let picture = snapshot(state.sheet)
            GeometryReader { geometry in
                let fit = min(geometry.size.width / picture.size.width,
                              geometry.size.height / picture.size.height, 1)
                picture.scaleEffect(fit)
                    .frame(width: picture.size.width * fit, height: picture.size.height * fit)
                    .background { if isTransparent && offersTransparency { Checkerboard() } }
                    .overlay(Rectangle().stroke(Color.primary.opacity(0.12)))
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
            .accessibilityLabel("預覽")
        } else if let text = previewText {
            ScrollView {
                Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
        } else {
            ContentUnavailableView(format.name, systemImage: format.icon)
        }
    }

    private var previewText: String? {
        let text: String
        switch format {
        case .markdown: text = Exporter.markdown(sheet: state.sheet.asPlainOutline)
        case .text, .docx, .xlsx, .pptx, .slides: text = Exporter.plainTextOutline(sheet: state.sheet.asPlainOutline)
        case .opml: text = Exporter.opml(sheet: state.sheet.asPlainOutline)
        case .csv: text = Exporter.tasksCSV(sheet: state.sheet)
        case .ics: text = Exporter.tasksICS(sheet: state.sheet)
        default: return nil
        }
        return String(text.prefix(6000))
    }

    @ViewBuilder private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            if format == .png {
                Picker("解析度", selection: $scale) {
                    Text("1 倍").tag(1.0); Text("2 倍").tag(2.0); Text("3 倍").tag(3.0); Text("4 倍").tag(4.0)
                }
                .pickerStyle(.segmented).fixedSize()
            }
            if offersTransparency { Toggle("透明背景", isOn: $isTransparent) }
            if isPicture {
                LabeledContent("邊距") {
                    Slider(value: $margin, in: 0...120).frame(width: 180)
                    Text("\(Int(margin)) 點").monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
                .fixedSize()
            }
            if offersAllSheets { Toggle("包含所有圖面", isOn: $allSheets) }
        }
    }

    private func snapshot(_ sheet: Sheet) -> MapSnapshotView {
        MapSnapshotView(sheet: sheet, entries: state.workbook.extraEntries, margin: margin,
                        background: offersTransparency && isTransparent ? nil
                            : MapSnapshotView.themeBackground(sheet))
    }

    // MARK: Export

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .xmind ? .xmindWorkbook
                                     : UTType(filenameExtension: format.fileExtension) ?? .data]
        let name = state.sheet.rootTopic.title.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(name.prefix(60)).\(format.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data().write(to: url, options: .atomic)
            isPresented = false
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            self.error = "匯出失敗：\(error.localizedDescription)"
        }
    }

    private struct RenderError: LocalizedError {
        var errorDescription: String? { "這張圖太大，請降低解析度再試。" }
    }

    private var outlineWorkbook: Workbook {
        var copy = state.workbook
        copy.sheets = copy.sheets.map(\.asPlainOutline)
        return copy
    }

    /// Tasks formats are pointless, and an empty calendar is refused by
    /// some apps, when no topic has what they need.
    private var isEmptyExport: Bool {
        let tasks = state.sheet.allTasks()
        return format == .csv && tasks.isEmpty
            || format == .ics && !tasks.contains { $0.info.startDate != nil || $0.info.dueDate != nil }
    }

    private func data() throws -> Data {
        let sheet = state.sheet
        let sheets = allSheets && offersAllSheets ? state.workbook.sheets : [sheet]
        switch format {
        case .png:
            let renderer = ImageRenderer(content: snapshot(sheet))
            renderer.scale = scale
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw RenderError() }
            return png
        case .pdf: return try MapPrinter.pdf(sheets.map(snapshot))
        case .svg: return try Data(MapPrinter.svg(snapshot(sheet)).utf8)
        case .slides:
            guard let pdf = PitchExporter.pdf(state: state) else { throw RenderError() }
            return pdf
        case .docx: return try Exporter.docx(sheet: sheet.asPlainOutline,
                                            resources: state.workbook.extraEntries)
        case .xlsx: return try Exporter.xlsx(workbook: outlineWorkbook)
        case .pptx: return try Exporter.pptx(sheet: sheet.asPlainOutline)
        case .markdown:
            return Data(sheets.map { Exporter.markdown(sheet: $0.asPlainOutline) }.joined(separator: "\n\n---\n\n").utf8)
        case .text: return Data(Exporter.plainTextOutline(sheet: sheet.asPlainOutline).utf8)
        case .opml: return Data(Exporter.opml(workbook: outlineWorkbook).utf8)
        case .csv: return Data(Exporter.tasksCSV(sheet: sheet).utf8)
        case .ics: return Data(Exporter.tasksICS(sheet: sheet).utf8)
        case .xmind: return try XMindWriter().write(state.workbookForSaving)
        }
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            for row in 0...Int(size.height / 10) {
                for column in 0...Int(size.width / 10) where (row + column).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: column * 10, y: row * 10, width: 10, height: 10)),
                                 with: .color(.gray.opacity(0.2)))
                }
            }
        }
    }
}

@MainActor
enum MapPrinter {
    /// One vector page per picture, each as large as its map.
    static func pdf(_ pictures: [MapSnapshotView]) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for picture in pictures {
            var box = CGRect(origin: .zero, size: picture.size)
            let renderer = ImageRenderer(content: picture)
            // Emoji are the one thing that is drawn as pixels.
            renderer.scale = 4
            renderer.render { _, draw in
                context.beginPage(mediaBox: &box)
                draw(context)
                context.endPage()
            }
        }
        context.closePDF()
        return data as Data
    }

    static func svg(_ picture: MapSnapshotView) throws -> String {
        guard let provider = CGDataProvider(data: try pdf([picture]) as CFData),
              let page = CGPDFDocument(provider)?.page(at: 1) else { throw CocoaError(.fileWriteUnknown) }
        return try SVGConverter.svg(page, title: picture.sheet.title,
                                    description: Exporter.plainTextOutline(sheet: picture.sheet.asPlainOutline))
    }

    /// Print the current sheet, fitted to the paper.
    static func print(_ state: DocumentState) {
        let picture = MapSnapshotView(sheet: state.sheet, entries: state.workbook.extraEntries,
                                      margin: 20, background: MapSnapshotView.themeBackground(state.sheet))
        guard let data = try? pdf([picture]), let document = PDFDocument(data: data) else {
            NSSound.beep()
            return
        }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? .shared
        info.orientation = picture.size.width > picture.size.height ? .landscape : .portrait
        document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)?.run()
    }
}
