import AppKit
import CoreText
import MindBridgeCore

/// Turns a PDF page written by Quartz into SVG.
///
/// The PDF export already is the map exactly as the canvas draws it, so
/// converting it keeps every shape, symbol and line without a second way
/// to draw a map. Text becomes outlines: the PDF does not name its
/// characters reliably (一 comes back as the radical ⼀, Korean not at
/// all) and the fonts are rarely on the reader's device.
///
/// Only what Quartz writes for a map is understood. Anything else throws,
/// rather than leaving a hole in the picture.
final class SVGConverter {
    struct Unsupported: LocalizedError {
        let what: String
        var errorDescription: String? { "圖中有無法轉成 SVG 的內容（\(what)）。" }
    }

    private struct Paint {
        var space = CGColorSpaceCreateDeviceGray()
        var color = "#000000"
        var alpha: CGFloat = 1
    }

    private struct State {
        var matrix: CGAffineTransform
        var fill = Paint(), stroke = Paint()
        var lineWidth: CGFloat = 1, cap: CGFloat = 0, join: CGFloat = 0, miter: CGFloat = 10
        var dash: [CGFloat] = [], dashPhase: CGFloat = 0
        var clip: CGPath?
        /// Id of its definition.
        var mask: String?
        var font: EmbeddedFont?
        var fontSize: CGFloat = 1, spacing: CGFloat = 0
    }

    private let size: CGSize
    private var state: State
    private var saved: [State] = []
    /// The path being built, in SVG coordinates.
    private var path = CGMutablePath()
    private var newClip: CGPathFillRule?
    private var textMatrix = CGAffineTransform.identity
    /// Where the current line of text started.
    private var lineMatrix = CGAffineTransform.identity
    /// By name: subsets have a tag of their own, while the objects of a
    /// document move about in memory.
    private var fonts: [String: EmbeddedFont] = [:]
    /// Definition and extent of every glyph used so far.
    private var glyphs: [String: (id: String, bounds: CGRect)] = [:]
    private var output = ""
    private var definitions = ""
    /// By what they contain: equal masks and clips are written once.
    private var definitionIds: [String: String] = [:]
    private var failure: String?

    /// `title` and `description` keep the map's text searchable.
    static func svg(_ page: CGPDFPage, title: String, description: String) throws -> String {
        let converter = SVGConverter(page.getBoxRect(.mediaBox))
        let content = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(content) }
        converter.run(content)
        if let failure = converter.failure { throw Unsupported(what: failure) }
        let width = number(converter.size.width), height = number(converter.size.height)
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" \
            width="\(width)" height="\(height)" viewBox="0 0 \(width) \(height)">
            <title>\(xmlEscaped(title))</title>
            <desc>\(xmlEscaped(description))</desc>
            <defs>
            \(converter.definitions)</defs>
            \(converter.output)</svg>

            """
    }

    private init(_ box: CGRect) {
        size = box.size
        // PDF counts from the bottom of the page, SVG from the top.
        state = State(matrix: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -box.minX, ty: box.maxY))
    }

    private func fail(_ what: String) { failure = failure ?? what }

    // MARK: Operators

    private static let table: CGPDFOperatorTableRef = {
        let table = CGPDFOperatorTableCreate()!
        func on(_ name: String, _ callback: @escaping CGPDFOperatorCallback) {
            CGPDFOperatorTableSetCallback(table, name, callback)
        }
        on("q") { _, info in converter(info).save() }
        on("Q") { _, info in converter(info).restore() }
        on("cm") { scanner, info in
            let this = converter(info)
            this.state.matrix = matrix(scanner).concatenating(this.state.matrix)
        }
        on("w") { scanner, info in converter(info).state.lineWidth = numbers(scanner, 1)[0] }
        on("J") { scanner, info in converter(info).state.cap = numbers(scanner, 1)[0] }
        on("j") { scanner, info in converter(info).state.join = numbers(scanner, 1)[0] }
        on("M") { scanner, info in converter(info).state.miter = numbers(scanner, 1)[0] }
        on("d") { scanner, info in
            converter(info).state.dashPhase = numbers(scanner, 1)[0]
            var array: CGPDFArrayRef?
            CGPDFScannerPopArray(scanner, &array)
            converter(info).state.dash = PDFValue.numbers(array)
        }
        on("gs") { scanner, info in
            converter(info).setGraphicsState(resource(scanner, "ExtGState"),
                                             in: CGPDFScannerGetContentStream(scanner))
        }

        on("cs") { scanner, info in converter(info).setSpace(resource(scanner, "ColorSpace"), \.fill) }
        on("CS") { scanner, info in converter(info).setSpace(resource(scanner, "ColorSpace"), \.stroke) }
        on("sc") { scanner, info in converter(info).setColor(scanner, \.fill) }
        on("SC") { scanner, info in converter(info).setColor(scanner, \.stroke) }

        on("m") { scanner, info in converter(info).path.move(to: converter(info).points(scanner, 1)[0]) }
        on("l") { scanner, info in converter(info).path.addLine(to: converter(info).points(scanner, 1)[0]) }
        on("c") { scanner, info in
            let points = converter(info).points(scanner, 3)
            converter(info).path.addCurve(to: points[2], control1: points[0], control2: points[1])
        }
        on("h") { _, info in converter(info).path.closeSubpath() }
        on("re") { scanner, info in
            let n = numbers(scanner, 4)
            converter(info).path.addRect(CGRect(x: n[0], y: n[1], width: n[2], height: n[3]),
                                         transform: converter(info).state.matrix)
        }
        on("W") { _, info in converter(info).newClip = .winding }
        on("W*") { _, info in converter(info).newClip = .evenOdd }
        on("n") { _, info in converter(info).paint() }
        on("f") { _, info in converter(info).paint(fill: .winding) }
        on("f*") { _, info in converter(info).paint(fill: .evenOdd) }
        on("S") { _, info in converter(info).paint(stroke: true) }
        on("B") { _, info in converter(info).paint(fill: .winding, stroke: true) }
        on("B*") { _, info in converter(info).paint(fill: .evenOdd, stroke: true) }

        on("BT") { _, info in converter(info).startLine(.identity) }
        on("Tm") { scanner, info in converter(info).startLine(matrix(scanner)) }
        on("Td") { scanner, info in
            let offset = numbers(scanner, 2)
            converter(info).startLine(converter(info).lineMatrix.translatedBy(x: offset[0], y: offset[1]))
        }
        on("Tc") { scanner, info in converter(info).state.spacing = numbers(scanner, 1)[0] }
        on("Tf") { scanner, info in
            converter(info).state.fontSize = numbers(scanner, 1)[0]
            converter(info).setFont(resource(scanner, "Font"))
        }
        on("Tj") { scanner, info in
            var string: CGPDFStringRef?
            CGPDFScannerPopString(scanner, &string)
            converter(info).show([string.map(PDFValue.string) ?? .other])
        }
        on("TJ") { scanner, info in
            var array: CGPDFArrayRef?
            CGPDFScannerPopArray(scanner, &array)
            converter(info).show(PDFValue.items(array))
        }
        on("Do") { scanner, info in
            guard case .stream(let stream)? = resource(scanner, "XObject") else {
                return converter(info).fail("Do")
            }
            converter(info).draw(stream, in: CGPDFScannerGetContentStream(scanner))
        }
        // A scanner passes over operators without a callback in silence.
        // `ri`, `i` and marked content may be: they change nothing visible.
        for name in ["sh", "scn", "SCN", "g", "G", "rg", "RG", "k", "K", "v", "y", "s",
                     "b", "b*", "EI", "TD", "T*", "'", "\"", "Tw", "Tz", "Ts", "Tr"] {
            on(name) { _, info in converter(info).fail("PDF") }
        }
        return table
    }()

    private static func converter(_ info: UnsafeMutableRawPointer?) -> SVGConverter {
        Unmanaged<SVGConverter>.fromOpaque(info!).takeUnretainedValue()
    }

    /// Operands come off the scanner last one first.
    private static func numbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat] {
        var numbers = [CGFloat](repeating: 0, count: count)
        for index in numbers.indices.reversed() { CGPDFScannerPopNumber(scanner, &numbers[index]) }
        return numbers
    }

    private static func matrix(_ scanner: CGPDFScannerRef) -> CGAffineTransform {
        CGAffineTransform(numbers(scanner, 6))
    }

    private func points(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGPoint] {
        let numbers = Self.numbers(scanner, count * 2)
        return (0..<count).map {
            CGPoint(x: numbers[$0 * 2], y: numbers[$0 * 2 + 1]).applying(state.matrix)
        }
    }

    private static func resource(_ scanner: CGPDFScannerRef, _ category: String) -> PDFValue? {
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &name), let name else { return nil }
        return CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), category, name)
            .map(PDFValue.init) ?? .name(String(cString: name))
    }

    private func run(_ content: CGPDFContentStreamRef) {
        let scanner = CGPDFScannerCreate(content, Self.table, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        if !CGPDFScannerScan(scanner) { fail("PDF") }
    }

    // MARK: State

    private func save() { saved.append(state) }
    private func restore() { if let last = saved.popLast() { state = last } }

    private func setSpace(_ value: PDFValue?, _ paint: WritableKeyPath<State, Paint>) {
        guard let space = value?.colorSpace else { return fail("ColorSpace") }
        state[keyPath: paint].space = space
        state[keyPath: paint].color = "#000000"
    }

    private func setColor(_ scanner: CGPDFScannerRef, _ paint: WritableKeyPath<State, Paint>) {
        let space = state[keyPath: paint].space
        let components = Self.numbers(scanner, space.numberOfComponents) + [1]
        guard let color = CGColor(colorSpace: space, components: components)?
            .converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?
            .components else { return fail("Color") }
        state[keyPath: paint].color = "#" + color.prefix(3).map {
            String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded()))
        }.joined()
    }

    private func setGraphicsState(_ value: PDFValue?, in content: CGPDFContentStreamRef) {
        guard case .dictionary(let values)? = value else { return fail("gs") }
        if let alpha = values["ca"]?.number { state.fill.alpha = alpha }
        if let alpha = values["CA"]?.number { state.stroke.alpha = alpha }
        if case .name(let mode)? = values["BM"], mode != "Normal" { fail(mode) }
        switch values["SMask"] {
        case nil: break
        case .dictionary(let mask)?:
            guard case .name("Luminosity")? = mask["S"], case .stream(let group)? = mask["G"] else {
                return fail("SMask")
            }
            var backdrop: CGPDFArrayRef?
            if case .array(let color)? = mask["BC"] { backdrop = color }
            let isWhite = !PDFValue.numbers(backdrop).isEmpty && PDFValue.numbers(backdrop).allSatisfy { $0 == 1 }
            let area = "x=\"0\" y=\"0\" width=\"\(Self.number(size.width))\" height=\"\(Self.number(size.height))\""
            save()
            state = State(matrix: state.matrix)
            let shape = recorded { draw(group, in: content) }
            restore()
            state.mask = define("mask", " maskUnits=\"userSpaceOnUse\" \(area)",
                                (isWhite ? "<rect \(area) fill=\"#FFFFFF\"/>\n" : "") + shape)
        default: state.mask = nil
        }
    }

    // MARK: Drawing

    /// End the current path, painting it first if asked to.
    private func paint(fill: CGPathFillRule? = nil, stroke: Bool = false) {
        // Fully transparent shapes only catch clicks on the canvas.
        let fills = fill != nil && state.fill.alpha > 0.004
        let strokes = stroke && state.stroke.alpha > 0.004
        if fills || strokes, !path.isEmpty {
            let scale = sqrt(abs(state.matrix.a * state.matrix.d - state.matrix.b * state.matrix.c))
            var attributes = fills ? Self.paint("fill", state.fill) : " fill=\"none\""
            if fills, fill == .evenOdd { attributes += " fill-rule=\"evenodd\"" }
            if strokes {
                attributes += Self.paint("stroke", state.stroke)
                    + " stroke-width=\"\(Self.number(state.lineWidth * scale))\""
                if state.cap > 0 { attributes += " stroke-linecap=\"\(state.cap == 1 ? "round" : "square")\"" }
                if state.join > 0 {
                    attributes += " stroke-linejoin=\"\(state.join == 1 ? "round" : "bevel")\""
                } else {
                    attributes += " stroke-miterlimit=\"\(Self.number(state.miter))\""
                }
                if !state.dash.isEmpty {
                    attributes += " stroke-dasharray=\"\(state.dash.map { Self.number($0 * scale) }.joined(separator: " "))\""
                    if state.dashPhase != 0 {
                        attributes += " stroke-dashoffset=\"\(Self.number(state.dashPhase * scale))\""
                    }
                }
            }
            let reach = strokes ? state.lineWidth * scale * max(state.join == 0 ? state.miter : 1, 1.5) / 2 : 0
            emit("<path d=\"\(Self.data(path, isStroked: strokes))\"\(attributes)/>",
                 covering: path.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach))
        }
        if let rule = newClip {
            let area = rule == .evenOdd ? path.normalized(using: .evenOdd) : path
            state.clip = state.clip?.clipped(to: area) ?? area.copy()
            newClip = nil
        }
        path = CGMutablePath()
    }

    private static func paint(_ name: String, _ paint: Paint) -> String {
        " \(name)=\"\(paint.color)\"" + (paint.alpha < 1 ? " \(name)-opacity=\"\(number(paint.alpha, places: 3))\"" : "")
    }

    private func emit(_ element: String, covering bounds: CGRect) {
        var element = element
        if let clip = state.clip {
            guard clip.boundingBoxOfPath.intersects(bounds) else { return }
            var rect = CGRect.null
            if !clip.isRect(&rect) || !rect.insetBy(dx: -0.01, dy: -0.01).contains(bounds) {
                let id = define("clipPath", "", "<path d=\"\(Self.data(clip))\"/>")
                element = "<g clip-path=\"url(#\(id))\">\(element)</g>"
            }
        }
        if let mask = state.mask { element = "<g mask=\"url(#\(mask))\">\(element)</g>" }
        output += element + "\n"
    }

    /// Id of a definition with this content.
    private func define(_ element: String, _ attributes: String, _ content: String) -> String {
        let xml = "\(attributes)>\(content)</\(element)>\n"
        if let id = definitionIds[element + xml] { return id }
        let id = "d\(definitionIds.count + 1)"
        definitionIds[element + xml] = id
        definitions += "<\(element) id=\"\(id)\"\(xml)"
        return id
    }

    private func recorded(_ draw: () -> Void) -> String {
        let before = output
        defer { output = before }
        output = ""
        draw()
        return output
    }

    private func draw(_ stream: CGPDFStreamRef, in parent: CGPDFContentStreamRef) {
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { return fail("Do") }
        let values = PDFDictionary(dictionary)
        if case .name("Image")? = values["Subtype"] { return draw(image: stream) }
        guard case .name("Form")? = values["Subtype"] else { return fail("XObject") }

        save()
        defer { restore() }
        // A group is composed on its own, then blended as one.
        let alpha = state.fill.alpha, mask = state.mask
        let isBlended = values["Group"] != nil && (alpha < 1 || mask != nil)
        if isBlended {
            state.fill.alpha = 1
            state.stroke.alpha = 1
            state.mask = nil
        }
        if case .array(let matrix)? = values["Matrix"] {
            state.matrix = CGAffineTransform(PDFValue.numbers(matrix)).concatenating(state.matrix)
        }
        if case .array(let box)? = values["BBox"] {
            let n = PDFValue.numbers(box)
            path.addRect(CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]),
                         transform: state.matrix)
            newClip = .winding
            paint()
        }
        var resources: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
        let content = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, parent)
        defer { CGPDFContentStreamRelease(content) }
        guard isBlended else { return run(content) }
        let group = recorded { run(content) }
        guard !group.isEmpty, alpha > 0.004 else { return }
        state.mask = mask
        // Its content is clipped already.
        state.clip = nil
        emit("<g opacity=\"\(Self.number(alpha, places: 3))\">\n\(group)</g>", covering: .null)
    }

    private func draw(image stream: CGPDFStreamRef) {
        guard let (type, data) = PDFImage.file(stream) else { return fail("Image") }
        // An image fills the unit square.
        let frame = CGRect(x: 0, y: 0, width: 1, height: 1).applying(state.matrix)
        emit("<image x=\"\(Self.number(frame.minX))\" y=\"\(Self.number(frame.minY))\" "
             + "width=\"\(Self.number(frame.width))\" height=\"\(Self.number(frame.height))\" "
             + "preserveAspectRatio=\"none\""
             + (state.fill.alpha < 1 ? " opacity=\"\(Self.number(state.fill.alpha, places: 3))\"" : "")
             + " xlink:href=\"data:image/\(type);base64,\(data.base64EncodedString())\"/>", covering: frame)
    }

    // MARK: Text

    private func setFont(_ value: PDFValue?) {
        guard case .dictionary(let values)? = value, case .name(let name)? = values["BaseFont"] else {
            return fail("Font")
        }
        if fonts[name] == nil { fonts[name] = EmbeddedFont(values, name: name) }
        state.font = fonts[name]
        if state.font == nil { fail(name) }
    }

    private func startLine(_ matrix: CGAffineTransform) {
        lineMatrix = matrix
        textMatrix = matrix
    }

    private func show(_ items: [PDFValue]) {
        guard state.fill.alpha > 0.004, let font = state.font else { return }
        // Widths, gaps and outlines are in thousandths of the font size.
        let scale = state.fontSize / 1000
        let placement = textMatrix.scaledBy(x: scale, y: scale).concatenating(state.matrix)
        var offset: CGFloat = 0, uses = "", bounds = CGRect.null
        for item in items {
            switch item {
            case .number(let gap): offset -= gap
            case .string(let string):
                for code in font.codes(in: string) {
                    guard let index = font.glyphs[code] else { return fail(font.name) }
                    if let glyph = glyph(index, of: font) {
                        uses += "<use xlink:href=\"#\(glyph.id)\" x=\"\(Self.number(offset, places: 1))\"/>"
                        bounds = bounds.union(glyph.bounds.offsetBy(dx: offset, dy: 0))
                    }
                    offset += font.width(of: code) + state.spacing / scale
                }
            default: return fail("TJ")
            }
        }
        textMatrix = textMatrix.translatedBy(x: offset * scale, y: 0)
        guard !uses.isEmpty else { return }
        let matrix = [placement.a, placement.b, placement.c, placement.d, placement.tx, placement.ty]
            .map { Self.number($0, places: 6) }.joined(separator: " ")
        emit("<g\(Self.paint("fill", state.fill)) transform=\"matrix(\(matrix))\">\(uses)</g>",
             covering: bounds.applying(placement))
    }

    /// nil for a glyph without an outline, such as a space.
    private func glyph(_ index: CGGlyph, of font: EmbeddedFont) -> (id: String, bounds: CGRect)? {
        let key = "\(font.name) \(index)"
        if let known = glyphs[key] { return known }
        guard let outline = CTFontCreatePathForGlyph(font.outlines, index, nil), !outline.isEmpty else { return nil }
        let glyph = (define("path", " d=\"\(Self.data(outline, places: 1))\"", ""), outline.boundingBoxOfPath)
        glyphs[key] = glyph
        return glyph
    }

    // MARK: Writing

    private static func data(_ path: CGPath, isStroked: Bool = false, places: Int = 2) -> String {
        var data = "", last = CGPoint.zero
        path.applyWithBlock { element in
            let points = element.pointee.points
            /// Sketched lines have a curve of no length at every joint,
            /// where Safari draws a spike.
            func isSpeck(_ end: CGPoint) -> Bool {
                isStroked && abs(end.x - last.x) < 0.02 && abs(end.y - last.y) < 0.02
            }
            func add(_ command: String, _ count: Int) {
                last = points[count - 1]
                data += command
                for index in 0..<count {
                    if index > 0 { data += " " }
                    data += number(points[index].x, places: places) + " " + number(points[index].y, places: places)
                }
            }
            switch element.pointee.type {
            case .moveToPoint: add("M", 1)
            case .addLineToPoint: add("L", 1)
            case .addQuadCurveToPoint: if !isSpeck(points[1]) { add("Q", 2) }
            case .addCurveToPoint: if !isSpeck(points[2]) { add("C", 3) }
            case .closeSubpath: data += "Z"
            @unknown default: break
            }
        }
        return data
    }

    /// `String(format:)` takes most of the time on a large map.
    private static func number(_ value: CGFloat, places: Int = 2) -> String {
        let unit = [1, 10, 100, 1_000, 10_000, 100_000, 1_000_000][places]
        let scaled = Int((value * CGFloat(unit)).rounded())
        let digits = String(abs(scaled) % unit + unit).dropFirst()
        let decimals = digits.reversed().drop { $0 == "0" }.reversed()
        return (scaled < 0 ? "-" : "") + String(abs(scaled) / unit) + (decimals.isEmpty ? "" : "." + String(decimals))
    }
}

private extension CGAffineTransform {
    init(_ n: [CGFloat]) {
        self = n.count == 6 ? CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]) : .identity
    }
}

private extension CGPath {
    func clipped(to other: CGPath) -> CGPath {
        var a = CGRect.null, b = CGRect.null
        if isRect(&a), other.isRect(&b) { return CGPath(rect: a.intersection(b), transform: nil) }
        return intersection(other)
    }
}

// MARK: - PDF objects

private struct PDFDictionary {
    let reference: CGPDFDictionaryRef
    init(_ reference: CGPDFDictionaryRef) { self.reference = reference }

    subscript(key: String) -> PDFValue? {
        var object: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(reference, key, &object) ? object.map(PDFValue.init) : nil
    }
}

private enum PDFValue {
    case number(CGFloat), name(String), string(CGPDFStringRef), array(CGPDFArrayRef)
    case dictionary(PDFDictionary), stream(CGPDFStreamRef), other

    init(_ object: CGPDFObjectRef) {
        self = .other
        switch CGPDFObjectGetType(object) {
        case .integer, .real:
            var value: CGPDFReal = 0
            if CGPDFObjectGetValue(object, .real, &value) { self = .number(value) }
        case .name:
            var value: UnsafePointer<CChar>?
            if CGPDFObjectGetValue(object, .name, &value), let value { self = .name(String(cString: value)) }
        case .string:
            var value: CGPDFStringRef?
            if CGPDFObjectGetValue(object, .string, &value), let value { self = .string(value) }
        case .array:
            var value: CGPDFArrayRef?
            if CGPDFObjectGetValue(object, .array, &value), let value { self = .array(value) }
        case .dictionary:
            var value: CGPDFDictionaryRef?
            if CGPDFObjectGetValue(object, .dictionary, &value), let value { self = .dictionary(PDFDictionary(value)) }
        case .stream:
            var value: CGPDFStreamRef?
            if CGPDFObjectGetValue(object, .stream, &value), let value { self = .stream(value) }
        default: break
        }
    }

    static func items(_ array: CGPDFArrayRef?) -> [PDFValue] {
        guard let array else { return [] }
        return (0..<CGPDFArrayGetCount(array)).map { index in
            var object: CGPDFObjectRef?
            return CGPDFArrayGetObject(array, index, &object) ? object.map(PDFValue.init) ?? .other : .other
        }
    }

    static func data(_ stream: CGPDFStreamRef) -> CFData? {
        var format = CGPDFDataFormat.raw
        return CGPDFStreamCopyData(stream, &format)
    }

    static func numbers(_ array: CGPDFArrayRef?) -> [CGFloat] { items(array).compactMap(\.number) }

    var number: CGFloat? { if case .number(let value) = self { value } else { nil } }

    var colorSpace: CGColorSpace? {
        switch self {
        case .name("DeviceGray"): return CGColorSpaceCreateDeviceGray()
        case .name("DeviceRGB"): return CGColorSpace(name: CGColorSpace.sRGB)
        case .array(let array):
            let items = PDFValue.items(array)
            guard items.count == 2, case .name("ICCBased") = items[0], case .stream(let profile) = items[1],
                  let data = PDFValue.data(profile) else { return nil }
            return CGColorSpace(iccData: data)
        default: return nil
        }
    }
}

private enum PDFImage {
    /// The picture as a JPEG or PNG file.
    static func file(_ stream: CGPDFStreamRef) -> (type: String, data: Data)? {
        guard let dictionary = CGPDFStreamGetDictionary(stream).map(PDFDictionary.init) else { return nil }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format) else { return nil }
        if format == .jpegEncoded, dictionary["SMask"] == nil { return ("jpeg", data as Data) }
        guard var image = image(stream) else { return nil }
        if case .stream(let mask)? = dictionary["SMask"] {
            guard let mask = self.image(mask), let masked = image.masking(mask) else { return nil }
            image = masked
        }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
            .flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            .map { ("png", $0) }
    }

    private static func image(_ stream: CGPDFStreamRef) -> CGImage? {
        guard let dictionary = CGPDFStreamGetDictionary(stream).map(PDFDictionary.init),
              let width = dictionary["Width"]?.number, let height = dictionary["Height"]?.number,
              let bits = dictionary["BitsPerComponent"]?.number, dictionary["Decode"] == nil,
              let space = dictionary["ColorSpace"]?.colorSpace else { return nil }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format), let provider = CGDataProvider(data: data) else {
            return nil
        }
        if format == .jpegEncoded {
            return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                           intent: .defaultIntent)
        }
        let bitsPerPixel = Int(bits) * space.numberOfComponents
        guard format == .raw else { return nil }
        return CGImage(width: Int(width), height: Int(height), bitsPerComponent: Int(bits),
                       bitsPerPixel: bitsPerPixel, bytesPerRow: (Int(width) * bitsPerPixel + 7) / 8,
                       space: space, bitmapInfo: [], provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// A font as Quartz puts it into a PDF: a subset with its own encoding.
private struct EmbeddedFont {
    let name: String
    /// At 1000 points, the unit of the widths.
    let outlines: CTFont
    let glyphs: [Int: CGGlyph]
    private let widths: [Int: CGFloat]
    private let defaultWidth: CGFloat
    private let bytesPerCode: Int

    init?(_ dictionary: PDFDictionary, name: String) {
        self.name = name
        var dictionary = dictionary
        let encoding = dictionary["Encoding"]
        bytesPerCode = if case .name("Type0")? = dictionary["Subtype"] { 2 } else { 1 }
        if case .array(let descendants)? = dictionary["DescendantFonts"],
           case .dictionary(let descendant)? = PDFValue.items(descendants).first { dictionary = descendant }
        guard case .dictionary(let descriptor)? = dictionary["FontDescriptor"],
              case .stream(let file)? = descriptor["FontFile"] ?? descriptor["FontFile2"] ?? descriptor["FontFile3"],
              let data = PDFValue.data(file), let provider = CGDataProvider(data: data),
              let font = CGFont(provider) else { return nil }
        widths = Self.widths(dictionary)
        defaultWidth = dictionary["DW"]?.number ?? (bytesPerCode == 2 ? 1000 : 0)
        outlines = CTFontCreateWithGraphicsFont(font, 1000, nil, nil)

        if bytesPerCode == 2 {
            glyphs = Self.characterIdentifiers(Array(data as Data))
        } else if case .dictionary(let encoding)? = encoding, case .array(let names)? = encoding["Differences"] {
            var glyphs: [Int: CGGlyph] = [:], code = 0
            for item in PDFValue.items(names) {
                if case .number(let next) = item { code = Int(next); continue }
                if case .name(let name) = item { glyphs[code] = font.getGlyphWithGlyphName(name: name as CFString) }
                code += 1
            }
            self.glyphs = glyphs
        } else if descriptor["FontFile2"] == nil, case .name("MacRomanEncoding")? = encoding {
            glyphs = Self.macRomanNames.compactMapValues { name in
                let glyph = font.getGlyphWithGlyphName(name: name as CFString)
                return glyph == 0 ? nil : glyph
            }
        } else {
            glyphs = Self.characterMap(Array(data as Data))
        }
    }

    /// PostScript fonts know their glyphs by name only; Helvetica tells the
    /// standard name of every character.
    private static let macRomanNames: [Int: String] = {
        let helvetica = CTFontCreateWithName("Helvetica" as CFString, 1, nil)
        var names: [Int: String] = [:]
        for code in UInt8(32)...255 {
            var glyph: CGGlyph = 0
            guard var character = String(bytes: [code], encoding: .macOSRoman)?.utf16.first,
                  CTFontGetGlyphsForCharacters(helvetica, &character, &glyph, 1) else { continue }
            names[Int(code)] = CTFontCopyNameForGlyph(helvetica, glyph) as String?
        }
        names[0xBD] = "Omega"
        names[0xCA] = "space"
        return names
    }()

    func codes(in string: CGPDFStringRef) -> [Int] {
        let bytes = UnsafeBufferPointer(start: CGPDFStringGetBytePtr(string), count: CGPDFStringGetLength(string))
        return stride(from: 0, to: bytes.count - bytesPerCode + 1, by: bytesPerCode).map { index in
            bytes[index..<index + bytesPerCode].reduce(0) { $0 << 8 | Int($1) }
        }
    }

    /// The font file's own widths are not always the ones in use.
    func width(of code: Int) -> CGFloat { widths[code] ?? defaultWidth }

    private static func widths(_ dictionary: PDFDictionary) -> [Int: CGFloat] {
        var widths: [Int: CGFloat] = [:]
        func add(_ values: [CGFloat], from first: CGFloat) {
            for (index, value) in values.enumerated() { widths[Int(first) + index] = value }
        }
        if case .array(let values)? = dictionary["Widths"] {
            add(PDFValue.numbers(values), from: dictionary["FirstChar"]?.number ?? 0)
        }
        // "first [width …]" or "first last width".
        var pending: [CGFloat] = []
        if case .array(let runs)? = dictionary["W"] {
            for item in PDFValue.items(runs) {
                if case .array(let values) = item, let first = pending.first {
                    add(PDFValue.numbers(values), from: first)
                    pending = []
                } else if let number = item.number {
                    pending.append(number)
                    if pending.count == 3 {
                        add(Array(repeating: number, count: max(0, Int(pending[1] - pending[0]) + 1)), from: pending[0])
                        pending = []
                    }
                }
            }
        }
        return widths
    }

    private static func integer(_ bytes: [UInt8], _ offset: Int, _ size: Int = 2) -> Int {
        guard offset >= 0, offset + size <= bytes.count else { return 0 }
        return bytes[offset..<offset + size].reduce(0) { $0 << 8 | Int($1) }
    }

    /// The `cmap` of a TrueType font, where Quartz writes one table of
    /// format 6. (`CGFont.table(for:)` may answer for an earlier font whose
    /// data was in the same place in memory.)
    private static func characterMap(_ font: [UInt8]) -> [Int: CGGlyph] {
        let entries = (0..<integer(font, 4)).map { 12 + $0 * 16 }
        guard let entry = entries.first(where: { integer(font, $0, 4) == 0x636D_6170 }) else { return [:] }
        let table = integer(font, entry + 8, 4)
        let start = table + integer(font, table + 8, 4)
        guard integer(font, start) == 6 else { return [:] }
        let first = integer(font, start + 6)
        return Dictionary(uniqueKeysWithValues: (0..<integer(font, start + 8)).map {
            (first + $0, CGGlyph(integer(font, start + 10 + $0 * 2)))
        })
    }

    /// The `charset` of a CFF font: the character identifier of every glyph.
    private static func characterIdentifiers(_ font: [UInt8]) -> [Int: CGGlyph] {
        /// Where the first object of an index starts, and where the index ends.
        func index(at start: Int) -> (count: Int, first: Int, end: Int) {
            let count = integer(font, start), width = integer(font, start + 2, 1)
            guard count > 0 else { return (0, start + 2, start + 2) }
            let data = start + 2 + (count + 1) * width
            return (count, data + 1, data + integer(font, start + 3 + count * width, width))
        }
        let top = index(at: index(at: integer(font, 2, 1)).end)
        var charset = 0, charStrings = 0, operand = 0, at = top.first
        while at < top.end {
            let byte = Int(font[at])
            switch byte {
            case 12: at += 2
            case 0...21:
                if byte == 15 { charset = operand } else if byte == 17 { charStrings = operand }
                at += 1
            case 28: operand = integer(font, at + 1); at += 3
            case 29: operand = integer(font, at + 1, 4); at += 5
            case 30:
                repeat { at += 1 } while at < top.end && font[at] & 0x0F != 0x0F && font[at] >> 4 != 0x0F
                at += 1
            case 32...246: operand = byte - 139; at += 1
            case 247...250: operand = (byte - 247) * 256 + integer(font, at + 1, 1) + 108; at += 2
            default: at += byte > 250 ? 2 : 1
            }
        }
        let count = index(at: charStrings).count
        // Offsets 0 to 2 are predefined charsets, which subsets never use.
        guard charset > 2 else { return [:] }
        let format = integer(font, charset, 1)
        var glyphs: [Int: CGGlyph] = [0: 0], glyph = 1
        at = charset + 1
        while glyph < count, at < font.count {
            let first = integer(font, at)
            let more = format == 0 ? 0 : integer(font, at + 2, format)
            for offset in 0...more where glyph < count {
                glyphs[first + offset] = CGGlyph(glyph)
                glyph += 1
            }
            at += 2 + format
        }
        return glyphs
    }
}
