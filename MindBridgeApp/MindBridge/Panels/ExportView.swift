// ExportView.swift — 匯出對話框（PNG / PDF / Markdown / OPML / SVG / .xmind / 列印）
//
// PNG / PDF / 列印：以 ExportCanvasView 依核心 LayoutResult 重繪節點圖，
// 經 ImageRenderer 產出點陣 / 向量 PDF；列印走 NSPrintOperation。
// Markdown / OPML / SVG：呼叫核心 Exporter。存檔用 NSSavePanel；
// 「全部 Sheet」的 PNG / SVG 改選資料夾逐張輸出，PDF 合成多頁，
// Markdown 合併為單檔，OPML / .xmind 本來就是整份文件。
//
// TODO-VERIFY（核心擴充中，以下為假設 API）：
// - Exporter.markdown(sheet: Sheet) -> String
// - Exporter.opml(workbook: Workbook) -> String
// - Exporter.svg(sheet: Sheet, measurer: any TopicMeasuring) -> String
// - Support：CoreTextMeasurer() 可直接初始化且 conform TopicMeasuring
// - Support：Color(hex: String) -> Color?
// 已確認：XMindWriter().write(_ workbook: Workbook) throws -> Data（核心現有）
// v1 渲染不含外框 / 概要 / 標籤文字；關聯線以虛線 + 標籤呈現。

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MindBridgeCore

struct ExportView: View {
    @ObservedObject var state: DocumentState
    @Binding var isPresented: Bool

    private enum Format: String, CaseIterable, Identifiable {
        case png = "PNG 圖片"
        case pdf = "PDF"
        case markdown = "Markdown 大綱"
        case opml = "OPML"
        case svg = "SVG"
        case xmind = ".xmind 檔案"
        case print = "列印…"
        var id: String { rawValue }

        var fileExtension: String {
            switch self {
            case .png: return "png"
            case .pdf: return "pdf"
            case .markdown: return "md"
            case .opml: return "opml"
            case .svg: return "svg"
            case .xmind: return "xmind"
            case .print: return "pdf"
            }
        }
        var usesScale: Bool { self == .png }
        var usesBackground: Bool { self == .png || self == .pdf || self == .print }
        var usesMargin: Bool { self == .png || self == .pdf || self == .print }
        /// OPML / .xmind 恆為整份文件，不受範圍影響。
        var usesScope: Bool { self != .opml && self != .xmind }
        var isFolderExport: Bool { self == .png || self == .svg }
    }

    private enum Scope: String, CaseIterable {
        case currentSheet = "目前 Sheet"
        case allSheets = "全部 Sheet"
    }

    private enum Background: String, CaseIterable {
        case white = "白色"
        case transparent = "透明"
        case dots = "點陣"
    }

    @State private var format: Format = .png
    @State private var scope: Scope = .currentSheet
    @State private var scale: Double = 2
    @State private var background: Background = .white
    @State private var margin: Double = 40
    @State private var errorMessage = ""
    @State private var showError = false

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            preview
            controls
        }
        .padding(20)
        .frame(width: 720)
        .alert("匯出失敗", isPresented: $showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }

    // MARK: - 預覽

    private var preview: some View {
        let canvas = ExportCanvasView(sheet: state.sheet, layout: state.layout,
                                      margin: margin, background: backgroundKind)
        let size = canvas.pixelSize
        let fit = min(380 / max(size.width, 1), 320 / max(size.height, 1), 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("預覽 · \(state.sheet.title.isEmpty ? "未命名" : state.sheet.title)")
                .font(.caption)
                .foregroundStyle(.secondary)
            ZStack {
                if background == .transparent {
                    Checkerboard()
                }
                canvas
                    .scaleEffect(fit, anchor: .topLeading)
                    .frame(width: size.width * fit, height: size.height * fit,
                           alignment: .topLeading)
                    .clipped()
            }
            .frame(width: 380, height: 320)
            .background(Color.primary.opacity(0.04))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(0.15)))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(previewCaption(size: size))
                .font(.caption)
                .foregroundStyle(.secondary)
            if scope == .allSheets && format.usesScope {
                Text("預覽僅顯示目前 Sheet，匯出將包含全部 \(state.workbook.sheets.count) 張。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func previewCaption(size: CGSize) -> String {
        switch format {
        case .png:
            return "\(baseName).png · \(Int(size.width * scale)) × \(Int(size.height * scale)) px（\(Int(scale))x）"
        case .pdf, .print:
            return "\(Int(size.width)) × \(Int(size.height)) pt"
        case .markdown, .opml, .svg, .xmind:
            return "\(baseName).\(format.fileExtension)"
        }
    }

    // MARK: - 控制項

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("匯出")
                .font(.title3.bold())

            Picker("格式", selection: $format) {
                ForEach(Format.allCases) { format in
                    Text(format.rawValue).tag(format)
                }
            }

            Picker("範圍", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!format.usesScope)
            if !format.usesScope {
                Text("此格式恆包含整份文件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if format.usesScale {
                Picker("倍率", selection: $scale) {
                    Text("1x").tag(1.0)
                    Text("2x").tag(2.0)
                    Text("3x").tag(3.0)
                }
                .pickerStyle(.segmented)
            }

            if format.usesBackground {
                Picker("背景", selection: $background) {
                    ForEach(Background.allCases, id: \.self) { background in
                        Text(background.rawValue).tag(background)
                    }
                }
                .pickerStyle(.segmented)
            }

            if format.usesMargin {
                HStack {
                    Text("邊距")
                    Slider(value: $margin, in: 0...120, step: 4)
                    Text("\(Int(margin)) px")
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                }
            }

            Spacer()

            HStack {
                Spacer()
                Button("取消") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button(format == .print ? "列印…" : "匯出…") { performExport() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 300)
    }

    private var backgroundKind: ExportCanvasView.BackgroundKind {
        switch background {
        case .white: return .white
        case .transparent: return .transparent
        case .dots: return .dots
        }
    }

    private var baseName: String {
        let title = state.sheet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? "MindBridge" : title
        return name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
    }

    private var sheetsToExport: [Sheet] {
        scope == .allSheets ? state.workbook.sheets : [state.sheet]
    }

    // MARK: - 匯出動作

    @MainActor
    private func performExport() {
        do {
            switch format {
            case .print:
                printSheets()
            case .png, .svg:
                if scope == .allSheets && state.workbook.sheets.count > 1 {
                    try exportToFolder()
                } else {
                    try exportSingleFile()
                }
            case .pdf, .markdown, .opml, .xmind:
                try exportSingleFile()
            }
            isPresented = false
        } catch ExportError.cancelled {
            // 使用者取消存檔面板：留在對話框
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }

    private enum ExportError: LocalizedError {
        case cancelled
        case renderFailed(String)
        var errorDescription: String? {
            switch self {
            case .cancelled: return "已取消"
            case .renderFailed(let detail): return detail
            }
        }
    }

    @MainActor
    private func exportSingleFile() throws {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(baseName).\(format.fileExtension)"
        if let type = UTType(filenameExtension: format.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
            throw ExportError.cancelled
        }
        let data = try makeData()
        try data.write(to: url, options: .atomic)
    }

    @MainActor
    private func exportToFolder() throws {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "匯出到此資料夾"
        panel.message = "選擇匯出資料夾（每張 Sheet 一個檔案）"
        guard panel.runModal() == .OK, let folder = panel.url else {
            throw ExportError.cancelled
        }
        var written: [URL] = []
        for sheet in sheetsToExport {
            let name = sheet.title.isEmpty ? "未命名" : sheet.title
            let url = folder.appendingPathComponent(
                "\(name.replacingOccurrences(of: "/", with: "-")).\(format.fileExtension)")
            let data = format == .png
                ? try pngData(for: sheet)
                : Data(Exporter.svg(sheet: sheet, measurer: CoreTextMeasurer()).utf8)
            try data.write(to: url, options: .atomic)
            written.append(url)
        }
        NSWorkspace.shared.activateFileViewerSelecting(written)
    }

    @MainActor
    private func makeData() throws -> Data {
        switch format {
        case .png:
            return try pngData(for: state.sheet)
        case .pdf:
            return try pdfData(for: sheetsToExport)
        case .markdown:
            let text = sheetsToExport
                .map { Exporter.markdown(sheet: $0) }
                .joined(separator: "\n\n---\n\n")
            return Data(text.utf8)
        case .opml:
            return Data(Exporter.opml(workbook: state.workbook).utf8)
        case .svg:
            return Data(Exporter.svg(sheet: state.sheet,
                                     measurer: CoreTextMeasurer()).utf8)
        case .xmind:
            return try XMindWriter().write(state.workbook)
        case .print:
            throw ExportError.renderFailed("列印不經由檔案匯出")
        }
    }

    // MARK: PNG / PDF 渲染

    @MainActor
    private func canvasView(for sheet: Sheet) -> ExportCanvasView {
        let layout = sheet.id == state.sheet.id
            ? state.layout
            : LayoutEngine().layout(sheet: sheet, measurer: CoreTextMeasurer())
        return ExportCanvasView(sheet: sheet, layout: layout,
                                margin: margin, background: backgroundKind)
    }

    @MainActor
    private func pngData(for sheet: Sheet) throws -> Data {
        let renderer = ImageRenderer(content: canvasView(for: sheet))
        renderer.scale = scale
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw ExportError.renderFailed("PNG 渲染失敗")
        }
        return data
    }

    @MainActor
    private func pdfData(for sheets: [Sheet]) throws -> Data {
        let mutableData = NSMutableData()
        guard let consumer = CGDataConsumer(data: mutableData as CFMutableData) else {
            throw ExportError.renderFailed("PDF 建立失敗")
        }
        var mediaBox = CGRect.zero
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ExportError.renderFailed("PDF 建立失敗")
        }
        for sheet in sheets {
            let canvas = canvasView(for: sheet)
            var pageBox = CGRect(origin: .zero, size: canvas.pixelSize)
            let pageInfo = [kCGPDFContextMediaBox as String:
                                NSData(bytes: &pageBox,
                                       length: MemoryLayout<CGRect>.size)] as CFDictionary
            context.beginPDFPage(pageInfo)
            let renderer = ImageRenderer(content: canvas)
            renderer.render { _, renderInContext in
                renderInContext(context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return mutableData as Data
    }

    @MainActor
    private func printSheets() {
        let sheets = sheetsToExport
        let canvases = sheets.map { canvasView(for: $0) }
        let width = canvases.map(\.pixelSize.width).max() ?? 800
        let height = canvases.reduce(0) { $0 + $1.pixelSize.height }
            + CGFloat(max(0, canvases.count - 1)) * 24

        let printView = VStack(spacing: 24) {
            ForEach(Array(canvases.enumerated()), id: \.offset) { _, canvas in
                canvas
            }
        }
        let hostingView = NSHostingView(rootView: printView)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hostingView.layoutSubtreeIfNeeded()

        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
        printInfo.orientation = .landscape
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .fit
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = true
        printInfo.topMargin = 36
        printInfo.bottomMargin = 36
        printInfo.leftMargin = 36
        printInfo.rightMargin = 36

        let operation = NSPrintOperation(view: hostingView, printInfo: printInfo)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }
}

// MARK: - 節點圖渲染（預覽 / PNG / PDF / 列印共用）

struct ExportCanvasView: View {
    enum BackgroundKind {
        case white, transparent, dots
    }

    let sheet: Sheet
    let layout: LayoutResult
    let margin: Double
    let background: BackgroundKind

    var pixelSize: CGSize {
        CGSize(width: layout.bounds.size.width + margin * 2,
               height: layout.bounds.size.height + margin * 2)
    }

    private var topicsById: [String: Topic] {
        var map: [String: Topic] = [:]
        sheet.rootTopic.walk { map[$0.id] = $0 }
        return map
    }

    private var depthById: [String: Int] {
        var map: [String: Int] = [:]
        func visit(_ topic: Topic, depth: Int) {
            map[topic.id] = depth
            topic.children.forEach { visit($0, depth: depth + 1) }
            topic.detachedChildren.forEach { visit($0, depth: 0) }
        }
        visit(sheet.rootTopic, depth: 0)
        return map
    }

    private func point(_ layoutPoint: LayoutPoint) -> CGPoint {
        CGPoint(x: layoutPoint.x - layout.bounds.minX + margin,
                y: layoutPoint.y - layout.bounds.minY + margin)
    }

    private func rect(_ layoutRect: LayoutRect) -> CGRect {
        CGRect(x: layoutRect.minX - layout.bounds.minX + margin,
               y: layoutRect.minY - layout.bounds.minY + margin,
               width: layoutRect.size.width,
               height: layoutRect.size.height)
    }

    var body: some View {
        let topics = topicsById
        let depths = depthById
        ZStack(alignment: .topLeading) {
            backgroundView

            // 分支連線
            ForEach(Array(layout.connectors.enumerated()), id: \.offset) { _, connector in
                Path { path in
                    path.move(to: point(connector.start))
                    path.addCurve(to: point(connector.end),
                                  control1: point(connector.control1),
                                  control2: point(connector.control2))
                }
                .stroke(Color.gray.opacity(0.7), lineWidth: 1.5)
            }

            // 關聯線（虛線）
            ForEach(sheet.relationships, id: \.id) { relationship in
                if let from = layout.frames[relationship.end1Id],
                   let to = layout.frames[relationship.end2Id] {
                    relationshipView(relationship, from: from, to: to)
                }
            }

            // 節點
            ForEach(Array(layout.frames).sorted { $0.key < $1.key }, id: \.key) { id, frame in
                if let topic = topics[id] {
                    nodeView(topic: topic, frame: frame, depth: depths[id] ?? 1)
                }
            }
        }
        .frame(width: pixelSize.width, height: pixelSize.height)
    }

    @ViewBuilder
    private var backgroundView: some View {
        switch background {
        case .white:
            Color.white
        case .transparent:
            Color.clear
        case .dots:
            ZStack {
                Color.white
                Canvas { context, size in
                    let spacing: CGFloat = 24
                    var x = spacing
                    while x < size.width {
                        var y = spacing
                        while y < size.height {
                            context.fill(
                                Path(ellipseIn: CGRect(x: x - 1.2, y: y - 1.2,
                                                       width: 2.4, height: 2.4)),
                                with: .color(.gray.opacity(0.35)))
                            y += spacing
                        }
                        x += spacing
                    }
                }
            }
        }
    }

    private func relationshipView(_ relationship: Relationship,
                                  from: LayoutRect, to: LayoutRect) -> some View {
        let start = point(from.center)
        let end = point(to.center)
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        return ZStack {
            Path { path in
                path.move(to: start)
                path.addQuadCurve(to: end,
                                  control: CGPoint(x: mid.x, y: min(start.y, end.y) - 32))
            }
            .stroke(Color.orange.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            if !relationship.title.isEmpty {
                Text(relationship.title)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 4)
                    .background(Color.white.opacity(0.85), in: Capsule())
                    .position(mid)
            }
        }
    }

    private static let branchPalette = [
        "#EDE9FE", "#E0F2FE", "#FCE7F3", "#FFEDD5", "#D1FAE5", "#FEF3C7",
    ]

    private func nodeView(topic: Topic, frame: LayoutRect, depth: Int) -> some View {
        let nodeRect = rect(frame)
        let fill: Color = topic.style?.fillColor.flatMap { Color(hex: $0) }
            ?? (depth == 0
                ? Color(hex: "#7C3AED") ?? .purple
                : Color(hex: Self.branchPalette[depth % Self.branchPalette.count]) ?? .gray)
        let textColor: Color = topic.style?.textColor.flatMap { Color(hex: $0) }
            ?? (depth == 0 && topic.style?.fillColor == nil ? .white : .black)
        let fontSize = topic.style?.fontSize ?? (depth == 0 ? 18 : 14)
        let font: Font = topic.style?.fontFamily.map { Font.custom($0, size: fontSize) }
            ?? .system(size: fontSize,
                       weight: (topic.style?.isBold ?? false) || depth == 0 ? .bold : .regular)
        let shapeClass = topic.style?.shapeClass ?? ""

        return ZStack {
            nodeShape(shapeClass: shapeClass)
                .fill(fill)
            nodeShape(shapeClass: shapeClass)
                .stroke(Color.black.opacity(0.12), lineWidth: 1)
            Text(topic.title)
                .font(font)
                .foregroundStyle(textColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
        }
        .frame(width: nodeRect.width, height: nodeRect.height)
        .position(x: nodeRect.midX, y: nodeRect.midY)
    }

    private func nodeShape(shapeClass: String) -> AnyShape {
        if shapeClass.contains("ellipse") {
            return AnyShape(Ellipse())
        }
        if shapeClass.contains("diamond") {
            return AnyShape(DiamondShape())
        }
        if shapeClass.contains("underline") || shapeClass.contains("none") {
            return AnyShape(Rectangle())
        }
        if shapeClass.contains(".rect") {
            return AnyShape(RoundedRectangle(cornerRadius: 2))
        }
        return AnyShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct DiamondShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

/// 透明背景預覽用的棋盤格。
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 12
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var col = 0
                var x: CGFloat = 0
                while x < size.width {
                    if (row + col) % 2 == 0 {
                        context.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)),
                                     with: .color(.gray.opacity(0.18)))
                    }
                    x += cell
                    col += 1
                }
                y += cell
                row += 1
            }
        }
    }
}
