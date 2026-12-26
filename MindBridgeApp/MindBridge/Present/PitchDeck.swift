import Foundation
import CoreGraphics
import MindBridgeCore

// MARK: - Slide model

/// Text weight, independent of AppKit so the deck stays a pure value.
enum PitchWeight { case regular, medium, semibold, bold }

/// Colour by role. The theme turns a role into a real colour when the
/// slide is drawn, so switching theme never rebuilds the deck.
enum PitchInk: Equatable {
    case ink
    case secondary
    case hairline
    /// Title of a cover / section slide.
    case featureTitle
    /// Branch colour, adjusted until it is readable on the background.
    case accent(String)
    /// Branch colour mixed into the background (card and cell fills).
    case tint(String)
    /// Branch colour as it is on the map.
    case raw(String)
}

struct PitchText: Equatable {
    enum Vertical { case top, middle, bottom }
    var string: String
    var rect: CGRect
    var size: CGFloat
    var weight: PitchWeight = .regular
    var ink: PitchInk = .ink
    var vertical: Vertical = .top
    var trailing = false
}

/// Everything on a slide, positioned in `PitchDeck.canvas` coordinates
/// (top-left origin).
enum PitchElement: Equatable {
    case text(PitchText)
    case box(CGRect, radius: CGFloat, fill: PitchInk)
    case line(CGPoint, CGPoint, width: CGFloat, ink: PitchInk)
    case dot(CGPoint, radius: CGFloat, ink: PitchInk)
    /// Package entry name of the picture, fitted into the rect.
    case image(CGRect, entry: String)
    /// The whole mind map, fitted into the rect.
    case map(CGRect)
}

struct PitchNote: Equatable {
    var title: String
    var text: String
}

struct PitchSlide: Identifiable, Equatable {
    enum Layout: String {
        case cover, agenda, section, cards, list, twoLevel, timeline, table
        case quote, body, image, overview
    }
    var id: Int
    var layout: Layout
    var title: String
    /// Topic the slide is about.
    var topicId: String
    /// Every topic whose text is on the slide.
    var shownTopicIds: [String]
    var sectionIndex: Int?
    /// Branch colour (#RRGGBB).
    var accent: String
    var elements: [PitchElement]
    var notes: [PitchNote]

    /// Cover and section slides may be filled with the branch colour.
    var isFeature: Bool { layout == .cover || layout == .section }

    /// The slide's text in reading order, for VoiceOver.
    var spokenText: String {
        elements.compactMap { element -> String? in
            if case .text(let text) = element { return text.string }
            return nil
        }.joined(separator: "，")
    }
}

/// Measures wrapped text the way the renderer draws it.
protocol PitchMeasuring {
    func height(_ text: String, size: CGFloat, weight: PitchWeight, width: CGFloat) -> CGFloat
}

// MARK: - Deck

/// A sheet as slides: cover, agenda, a section per main branch with
/// content slides for everything below it, and an overview of the map.
/// Pure: the same sheet and measurer always give the same slides.
struct PitchDeck {
    static let canvas = CGSize(width: 1600, height: 900)

    /// The presented sheet with every branch expanded.
    let sheet: Sheet
    let slides: [PitchSlide]

    /// Nothing but the central topic: there is only a cover.
    var isEmptyMap: Bool { sheet.rootTopic.children.isEmpty }

    /// `branchColors` / `rootColor` are what the canvas uses for topics
    /// without a style of their own.
    init(sheet: Sheet, branchColors: [String], rootColor: String,
         measurer: PitchMeasuring) {
        var expanded = sheet
        expanded.rootTopic = Self.expanded(sheet.rootTopic)
        self.sheet = expanded
        var builder = PitchDeckBuilder(root: expanded.rootTopic, branchColors: branchColors,
                                       rootColor: rootColor, measurer: measurer)
        slides = builder.build()
    }

    /// The slide a presentation started from this topic opens on.
    func slideIndex(forTopic id: String?) -> Int {
        guard let id else { return 0 }
        if let own = slides.firstIndex(where: { $0.topicId == id && $0.layout != .agenda }) {
            return own
        }
        if let shown = slides.firstIndex(where: {
            $0.shownTopicIds.contains(id) && $0.layout != .agenda && $0.layout != .overview
        }) { return shown }
        // Free topics are only on the overview.
        return slides.lastIndex { $0.layout == .overview } ?? 0
    }

    /// Package entry name of a topic's picture (`image.src` is
    /// "xap:resources/<file>" in an .xmind file).
    static func imageEntry(of topic: Topic) -> String? {
        guard let source = topic.image?.src else { return nil }
        return source.hasPrefix("xap:") ? String(source.dropFirst(4)) : source
    }

    private static func expanded(_ topic: Topic) -> Topic {
        var copy = topic
        copy.collapsed = false
        copy.children = topic.children.map(expanded)
        copy.detachedChildren = topic.detachedChildren.map(expanded)
        return copy
    }
}

// MARK: - Builder

private struct PitchDeckBuilder {
    let root: Topic
    let branchColors: [String]
    let rootColor: String
    let measurer: PitchMeasuring

    private var slides: [PitchSlide] = []
    private var sectionIndex: Int?

    // 1600 x 900 canvas, 8 pt grid.
    private let left: CGFloat = 96
    private let right: CGFloat = 1504
    private let contentBottom: CGFloat = 820
    private var contentWidth: CGFloat { right - left }

    init(root: Topic, branchColors: [String], rootColor: String, measurer: PitchMeasuring) {
        self.root = root
        self.branchColors = branchColors.isEmpty ? [rootColor] : branchColors
        self.rootColor = rootColor
        self.measurer = measurer
    }

    // MARK: Text helpers

    private func title(_ topic: Topic) -> String {
        let text = topic.title
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return text.isEmpty ? "未命名主題" : text
    }

    private func note(_ topic: Topic) -> String? {
        let text = topic.note?.plainText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// A note short enough to sit under its topic; longer notes get a
    /// slide of their own.
    private func shortNote(_ topic: Topic) -> String? {
        guard let note = note(topic), note.count <= 40, !note.contains(where: \.isNewline)
        else { return nil }
        return note
    }

    private func detail(_ topic: Topic) -> String? {
        if let short = shortNote(topic) { return short }
        let labels = topic.labels.map(\.title).filter { !$0.isEmpty }
        return labels.isEmpty ? nil : labels.joined(separator: "、")
    }

    private func height(_ text: String, _ size: CGFloat, _ weight: PitchWeight,
                        _ width: CGFloat) -> CGFloat {
        measurer.height(wrapped(text, size, weight, width), size: size, weight: weight, width: width)
    }

    /// Largest of `sizes` at which the text fits, going below the last
    /// one only for extreme text.
    private func fit(_ text: String, sizes: [CGFloat], weight: PitchWeight,
                     width: CGFloat, height limit: CGFloat) -> CGFloat {
        for size in sizes where height(text, size, weight, width) <= limit { return size }
        var size = (sizes.last ?? 20) * 0.85
        while size > 9, height(text, size, weight, width) > limit { size *= 0.85 }
        return size
    }

    /// Headings with their line breaks put between words, in lines of
    /// similar length. The system breaks Chinese after any character,
    /// which splits words (策／略) and leaves single characters behind.
    /// Regular text is returned as it is.
    private func wrapped(_ text: String, _ size: CGFloat, _ weight: PitchWeight,
                         _ width: CGFloat) -> String {
        guard weight != .regular, !text.contains("\n") else { return text }
        let key = WrapCache.Key(text: text, size: size, weight: weight, width: width)
        if let known = wraps.lines[key] { return known }
        let oneLine = measurer.height("一", size: size, weight: weight, width: width) * 1.2
        func fits(_ line: String, _ limit: CGFloat) -> Bool {
            measurer.height(line, size: size, weight: weight, width: limit) <= oneLine
        }
        var result = text
        if !fits(text, width) {
            let words = Self.words(text)
            /// Greedy lines, or nil when a single word is too wide.
            func lines(_ limit: CGFloat) -> [String]? {
                var lines = [""]
                for word in words {
                    let longer = lines[lines.count - 1] + word
                    if fits(longer.trimmingCharacters(in: .whitespaces), limit) {
                        lines[lines.count - 1] = longer
                    } else {
                        guard fits(word.trimmingCharacters(in: .whitespaces), limit) else { return nil }
                        lines.append(word)
                    }
                }
                return lines.map { $0.trimmingCharacters(in: .whitespaces) }
            }
            if var best = lines(width) {
                if weight != .medium, best.count <= 4 {
                    var low = width * 0.5, high = width
                    for _ in 0..<6 {
                        let middle = (low + high) / 2
                        if let narrower = lines(middle), narrower.count == best.count {
                            (best, high) = (narrower, middle)
                        } else {
                            low = middle
                        }
                    }
                }
                result = best.joined(separator: "\n")
            }
        }
        wraps.lines[key] = result
        return result
    }

    private final class WrapCache {
        struct Key: Hashable {
            var text: String, size: CGFloat, weight: PitchWeight, width: CGFloat
        }
        var lines: [Key: String] = [:]
    }
    private let wraps = WrapCache()

    /// Words with the punctuation and spaces that follow them, and
    /// opening brackets with the word they belong to.
    private static func words(_ text: String) -> [String] {
        let source = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, source, CFRange(location: 0, length: source.length),
            kCFStringTokenizerUnitWordBoundary, Locale(identifier: "zh-Hant") as CFLocale)
        var result: [String] = []
        var prefix = ""
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let token = source.substring(with: NSRange(location: range.location, length: range.length))
            if token.allSatisfy({ "「『（([〔【《〈“‘".contains($0) }) {
                prefix += token
            } else if token.allSatisfy({ !$0.isLetter && !$0.isNumber }), prefix.isEmpty, !result.isEmpty {
                result[result.count - 1] += token
            } else {
                result.append(prefix + token)
                prefix = ""
            }
        }
        if !prefix.isEmpty { result.append(prefix) }
        return result.joined() == text ? result : [text]
    }

    private func color(of topic: Topic, fallback: String) -> String {
        guard let fill = topic.style?.fillColor, PitchRGB(hex: fill) != nil else { return fallback }
        return fill
    }

    private func branchColor(_ index: Int) -> String {
        color(of: root.children[index], fallback: branchColors[index % branchColors.count])
    }

    // MARK: Slide assembly

    private struct Page {
        var elements: [PitchElement]
        var shown: [Topic]
    }

    private mutating func add(_ layout: PitchSlide.Layout, title: String, topic: Topic,
                              shown: [Topic], accent: String, elements: [PitchElement]) {
        var noted: Set<String> = []
        let notes = ([topic] + shown).compactMap { source -> PitchNote? in
            guard noted.insert(source.id).inserted, let text = note(source) else { return nil }
            return PitchNote(title: self.title(source), text: text)
        }
        slides.append(PitchSlide(
            id: slides.count, layout: layout, title: title, topicId: topic.id,
            shownTopicIds: shown.map(\.id), sectionIndex: sectionIndex, accent: accent,
            elements: elements, notes: notes))
    }

    /// Slide heading. Returns the elements and where the content starts.
    private func header(_ text: String, crumb: String?, page: Int, of pages: Int)
        -> (elements: [PitchElement], top: CGFloat) {
        var elements: [PitchElement] = []
        var y: CGFloat = 72
        if let crumb {
            let crumb = crumb.count > 56 ? String(crumb.prefix(55)) + "…" : crumb
            let size = fit(crumb, sizes: [24, 22, 20, 18], weight: .regular,
                           width: contentWidth, height: 32)
            elements.append(.text(PitchText(
                string: crumb, rect: CGRect(x: left, y: 56, width: contentWidth, height: 32),
                size: size, ink: .secondary)))
            y = 96
        }
        let suffixWidth: CGFloat = pages > 1 ? 120 : 0
        let width = contentWidth - suffixWidth
        let size = fit(text, sizes: [52, 48, 44, 40, 36, 32, 28], weight: .bold,
                       width: width, height: 124)
        let textHeight = height(text, size, .bold, width)
        elements.append(.text(PitchText(
            string: wrapped(text, size, .bold, width),
            rect: CGRect(x: left, y: y, width: width, height: textHeight),
            size: size, weight: .bold)))
        if pages > 1 {
            elements.append(.text(PitchText(
                string: "\(page) / \(pages)",
                rect: CGRect(x: right - suffixWidth, y: y + 14, width: suffixWidth, height: 40),
                size: 26, ink: .secondary, trailing: true)))
        }
        return (elements, y + textHeight + 48)
    }

    /// Content top for pagination, before the page count is known.
    private func contentTop(_ text: String, crumb: String?) -> CGFloat {
        max(header(text, crumb: crumb, page: 1, of: 2).top,
            header(text, crumb: crumb, page: 1, of: 1).top)
    }

    private mutating func addPages(_ layout: PitchSlide.Layout, topic: Topic, crumb: String?,
                                   heading: String? = nil, accent: String, pages: [Page]) {
        let text = heading ?? title(topic)
        for (index, page) in pages.enumerated() {
            let head = header(text, crumb: crumb, page: index + 1, of: pages.count)
            add(layout, title: text, topic: topic, shown: page.shown, accent: accent,
                elements: head.elements + page.elements)
        }
    }

    // MARK: Deck outline

    mutating func build() -> [PitchSlide] {
        addCover()
        let branches = root.children
        guard !branches.isEmpty else { return slides }
        let onlyTitles = branches.allSatisfy {
            $0.children.isEmpty && note($0) == nil && PitchDeck.imageEntry(of: $0) == nil
        }
        if onlyTitles {
            // Sections would all be empty: the branches are the content.
            expand(root, crumb: nil, accent: rootColor, structure: root.structure ?? .mindMap,
                   itemColors: branches.indices.map(branchColor))
        } else {
            if branches.count > 1 { addAgenda() }
            let inherited = (root.structure ?? .mindMap).childStructure
            for (index, branch) in branches.enumerated() {
                sectionIndex = index
                addSection(branch, index: index)
                expand(branch, crumb: nil, accent: branchColor(index),
                       structure: branch.structure ?? inherited)
            }
            sectionIndex = nil
        }
        addOverview()
        return slides
    }

    private mutating func addCover() {
        let text = title(root)
        let size = fit(text, sizes: [112, 104, 96, 88, 80, 72, 64, 56, 48, 40, 32], weight: .bold,
                       width: contentWidth, height: 400)
        var elements: [PitchElement] = [.text(PitchText(
            string: wrapped(text, size, .bold, contentWidth),
            rect: CGRect(x: left, y: 144, width: contentWidth, height: 416),
            size: size, weight: .bold, ink: .featureTitle, vertical: .bottom))]
        let rootNote = note(root)
        let subtitle = rootNote.flatMap { $0.count <= 160 ? $0 : nil }
        if let subtitle {
            let noteSize = fit(subtitle, sizes: [34, 32, 30, 28, 26, 24, 22], weight: .regular,
                               width: 1120, height: 176)
            elements.append(.text(PitchText(
                string: subtitle, rect: CGRect(x: left, y: 600, width: 1120, height: 184),
                size: noteSize, ink: .secondary)))
        }
        // The map in one line: a segment per branch, as long as its share
        // of the topics.
        let counts = root.children.map { branch -> CGFloat in
            var count: CGFloat = 0
            branch.walk { _ in count += 1 }
            return count
        }
        let total = counts.reduce(0, +)
        var x: CGFloat = 0
        for (index, count) in counts.enumerated() {
            let segment = PitchDeck.canvas.width * count / total
            elements.append(.box(CGRect(x: x, y: 880, width: segment, height: 20),
                                 radius: 0, fill: .raw(branchColor(index))))
            x += segment
        }
        add(.cover, title: text, topic: root, shown: [root], accent: color(of: root, fallback: rootColor),
            elements: elements)
        if let rootNote, subtitle == nil {
            addNote(rootNote, topic: root, crumb: nil, accent: color(of: root, fallback: rootColor))
        }
        addPicture(root, crumb: nil, accent: color(of: root, fallback: rootColor))
    }

    private mutating func addAgenda() {
        let accent = color(of: root, fallback: rootColor)
        let colors = root.children.indices.map(branchColor)
        let top = contentTop("目錄", crumb: nil)
        let pages = root.structure == .timeline
            ? timelinePages(root.children, colors: colors, top: top, withDetails: false).pages
            : listPages(root.children, colors: colors, top: top, numbered: true)
        addPages(.agenda, topic: root, crumb: nil, heading: "目錄", accent: accent, pages: pages)
    }

    private mutating func addSection(_ branch: Topic, index: Int) {
        let accent = branchColor(index)
        let text = title(branch)
        let size = fit(text, sizes: [96, 88, 80, 72, 64, 56, 48, 40, 32], weight: .bold,
                       width: contentWidth, height: 360)
        var elements: [PitchElement] = [
            .text(PitchText(string: "\(index + 1) / \(root.children.count)",
                            rect: CGRect(x: left, y: 72, width: 400, height: 40),
                            size: 28, weight: .medium, ink: .secondary)),
            .text(PitchText(string: wrapped(text, size, .bold, contentWidth),
                            rect: CGRect(x: left, y: 152, width: contentWidth, height: 376),
                            size: size, weight: .bold, ink: .featureTitle, vertical: .bottom)),
        ]
        // A branch without children says its note on the next slide.
        if !branch.children.isEmpty {
            let preview = shortNote(branch)
                ?? branch.children.map { title($0) }.joined(separator: "　")
            // Only a taste of what follows: whole titles, two lines.
            var words = preview.components(separatedBy: "　")
            var line = preview
            while words.count > 1, height(line, 30, .regular, 1200) > 100 {
                words.removeLast()
                line = words.joined(separator: "　") + "　…"
            }
            let lineSize = fit(line, sizes: [30, 28, 26, 24, 22], weight: .regular,
                               width: 1200, height: 100)
            elements.append(.text(PitchText(
                string: line, rect: CGRect(x: left, y: 568, width: 1200, height: 108),
                size: lineSize, ink: .secondary)))
        }
        add(.section, title: text, topic: branch, shown: [branch], accent: accent,
            elements: elements)
        addExtras(branch, crumb: nil, accent: accent)
    }

    private mutating func addOverview() {
        let accent = color(of: root, fallback: rootColor)
        let heading = PitchElement.text(PitchText(
            string: "全圖總覽", rect: CGRect(x: left, y: 64, width: 240, height: 48),
            size: 36, weight: .bold))
        var shown: [Topic] = []
        root.walk { shown.append($0) }
        // Notes belong to the slides they came from, not to the overview.
        slides.append(PitchSlide(
            id: slides.count, layout: .overview, title: "全圖總覽", topicId: root.id,
            shownTopicIds: shown.map(\.id), sectionIndex: nil, accent: accent,
            elements: [heading, .map(CGRect(x: 48, y: 136, width: 1504, height: 700))],
            notes: []))
    }

    // MARK: Content

    /// Slides for a topic's children (and grandchildren, when the layout
    /// shows two levels), then whatever is deeper.
    private mutating func expand(_ topic: Topic, crumb: String?, accent: String,
                                 structure: StructureType, itemColors: [String]? = nil) {
        let kids = topic.children
        guard !kids.isEmpty else { return }
        let colors = itemColors ?? kids.map { color(of: $0, fallback: accent) }
        let top = contentTop(title(topic), crumb: crumb)
        var shownDepth = 1
        var overflowing: Set<String> = []

        if structure == .timeline || Self.looksLikeDates(kids.map(title)) {
            let result = timelinePages(kids, colors: colors, top: top, withDetails: true)
            addPages(.timeline, topic: topic, crumb: crumb, accent: accent, pages: result.pages)
            overflowing = result.overflowing
            shownDepth = 2
        } else if structure == .matrix || structure == .treeTable {
            let rows = kids.map { tableRow($0, deep: true, aligned: structure == .matrix) }
            addPages(.table, topic: topic, crumb: crumb, accent: accent,
                     pages: rowPages(rows, colors: colors, top: top, filled: true))
            shownDepth = 3
        } else if kids.allSatisfy(\.children.isEmpty) {
            if let page = cardsPage(kids, colors: colors, top: top) {
                addPages(.cards, topic: topic, crumb: crumb, accent: accent, pages: [page])
            } else {
                addPages(.list, topic: topic, crumb: crumb, accent: accent,
                         pages: listPages(kids, colors: colors, top: top, numbered: false))
            }
        } else {
            let pages = columnsPage(kids, colors: colors, top: top).map { [$0] }
                ?? rowPages(kids.map { tableRow($0, deep: false, aligned: false) }, colors: colors,
                            top: top, filled: false)
            addPages(.twoLevel, topic: topic, crumb: crumb, accent: accent, pages: pages)
            shownDepth = 2
        }
        follow(topic, depth: shownDepth, overflowing: overflowing, accent: accent,
               inherited: structure.childStructure)
    }

    /// Long notes, pictures and deeper levels of what was just shown.
    private mutating func follow(_ topic: Topic, depth: Int, overflowing: Set<String>,
                                 accent: String, inherited: StructureType) {
        for kid in topic.children {
            let kidAccent = color(of: kid, fallback: accent)
            let structure = kid.structure ?? inherited
            addExtras(kid, crumb: title(topic), accent: kidAccent)
            if depth > 1, !overflowing.contains(kid.id) {
                follow(kid, depth: depth - 1, overflowing: [], accent: kidAccent,
                       inherited: structure.childStructure)
            } else {
                expand(kid, crumb: title(topic), accent: kidAccent, structure: structure)
            }
        }
    }

    private mutating func addExtras(_ topic: Topic, crumb: String?, accent: String) {
        let hasPicture = addPicture(topic, crumb: crumb, accent: accent)
        guard let text = note(topic) else { return }
        // Short notes are already next to their topic, or the caption of
        // its picture, unless the topic is a main branch without children.
        if shortNote(topic) == nil || (crumb == nil && topic.children.isEmpty && !hasPicture) {
            addNote(text, topic: topic, crumb: crumb, accent: accent)
        }
    }

    @discardableResult
    private mutating func addPicture(_ topic: Topic, crumb: String?, accent: String) -> Bool {
        guard let entry = PitchDeck.imageEntry(of: topic) else { return false }
        let top = contentTop(title(topic), crumb: crumb) - 8
        let caption = shortNote(topic)
        let bottom = contentBottom - (caption == nil ? 0 : 52)
        var elements: [PitchElement] = [
            .image(CGRect(x: left, y: top, width: contentWidth, height: bottom - top), entry: entry)]
        if let caption {
            elements.append(.text(PitchText(
                string: caption, rect: CGRect(x: left, y: contentBottom - 36, width: contentWidth,
                                              height: 36),
                size: fit(caption, sizes: [28], weight: .regular, width: contentWidth, height: 36),
                ink: .secondary)))
        }
        addPages(.image, topic: topic, crumb: crumb, accent: accent,
                 pages: [Page(elements: elements, shown: [topic])])
        return true
    }

    private mutating func addNote(_ text: String, topic: Topic, crumb: String?, accent: String) {
        let top = contentTop(title(topic), crumb: crumb)
        let area = contentBottom - top
        if text.count <= 70, !text.contains(where: \.isNewline) {
            let size = fit(text, sizes: [64, 60, 56, 52, 48, 44, 40], weight: .semibold,
                           width: 1200, height: area * 0.8)
            addPages(.quote, topic: topic, crumb: crumb, accent: accent, pages: [Page(
                elements: [.text(PitchText(
                    string: wrapped(text, size, .semibold, 1200),
                    rect: CGRect(x: left, y: top, width: 1200, height: area * 0.8),
                    size: size, weight: .semibold, vertical: .middle))],
                shown: [topic])])
            return
        }
        // About 38 full-width characters per line stay readable.
        let width: CGFloat = 1200
        let size = [34, 32, 30].first { height(text, $0, .regular, width) <= area } ?? 30
        let pages = split(text, size: size, width: width, limit: area).map { part in
            Page(elements: [.text(PitchText(
                string: part, rect: CGRect(x: left, y: top, width: width, height: area),
                size: size))], shown: [topic])
        }
        addPages(.body, topic: topic, crumb: crumb, accent: accent, pages: pages)
    }

    /// Cut text into parts that fit, preferably at a sentence end.
    private func split(_ text: String, size: CGFloat, width: CGFloat, limit: CGFloat) -> [String] {
        var parts: [String] = []
        var rest = Array(text)
        while !rest.isEmpty {
            if height(String(rest), size, .regular, width) <= limit {
                parts.append(String(rest))
                break
            }
            var low = 1, high = rest.count
            while low < high {
                let middle = (low + high + 1) / 2
                if height(String(rest[..<middle]), size, .regular, width) <= limit {
                    low = middle
                } else {
                    high = middle - 1
                }
            }
            var cut = low
            let earliest = low * 6 / 10
            for marks in ["\n", "。！？.!?", "；，、;, "] {
                if let end = rest[earliest..<low].lastIndex(where: { marks.contains($0) }) {
                    cut = end + 1
                    break
                }
            }
            let part = String(rest[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { parts.append(part) }
            rest = Array(String(rest[cut...]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parts
    }

    // MARK: Cards

    /// Two to six short topics, or nil when a list suits them better.
    private func cardsPage(_ topics: [Topic], colors: [String], top: CGFloat) -> Page? {
        guard (2...6).contains(topics.count) else { return nil }
        let columns = topics.count == 4 ? 2 : min(topics.count, 3)
        let rows = (topics.count + columns - 1) / columns
        let gap: CGFloat = 24, padding: CGFloat = 32
        let cardWidth = (contentWidth - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let available = contentBottom - top
        let tallest = min((available - gap * CGFloat(rows - 1)) / CGFloat(rows), 320)
        let textWidth = cardWidth - padding * 2
        let detailSize: CGFloat = 26

        func textHeight(_ topic: Topic, _ size: CGFloat) -> CGFloat {
            height(title(topic), size, .semibold, textWidth)
                + (detail(topic).map { 12 + height($0, detailSize, .regular, textWidth) } ?? 0)
        }
        // At most three lines, and only one at the largest sizes: beyond
        // that these are sentences, which read better as a list.
        guard let size = [56, 52, 48, 44, 40, 36, 32].first(where: { size in
            topics.allSatisfy {
                height(title($0), size, .semibold, textWidth) <= size * (size > 44 ? 1.5 : 3.9)
                    && textHeight($0, size) <= tallest - padding * 2
            }
        }) else { return nil }
        // As high as the fullest card needs, but never a thin strip.
        let needed = (topics.map { textHeight($0, size) }.max() ?? 0) + padding * 2
        let cardHeight = min(max(needed, 208), tallest)

        let blockHeight = cardHeight * CGFloat(rows) + gap * CGFloat(rows - 1)
        let y0 = top + max(0, available - blockHeight) * 0.3
        var elements: [PitchElement] = []
        for (index, topic) in topics.enumerated() {
            let frame = CGRect(x: left + CGFloat(index % columns) * (cardWidth + gap),
                               y: y0 + CGFloat(index / columns) * (cardHeight + gap),
                               width: cardWidth, height: cardHeight)
            elements.append(.box(frame, radius: 12, fill: .tint(colors[index])))
            let text = title(topic)
            let titleHeight = height(text, size, .semibold, textWidth)
            elements.append(.text(PitchText(
                string: wrapped(text, size, .semibold, textWidth),
                rect: CGRect(x: frame.minX + padding, y: frame.minY + padding,
                             width: textWidth, height: titleHeight),
                size: size, weight: .semibold)))
            if let detail = detail(topic) {
                let y = frame.minY + padding + titleHeight + 12
                elements.append(.text(PitchText(
                    string: detail, rect: CGRect(x: frame.minX + padding, y: y, width: textWidth,
                                                 height: frame.maxY - padding - y),
                    size: detailSize, ink: .secondary)))
            }
        }
        return Page(elements: elements, shown: topics)
    }

    // MARK: List

    private func listPages(_ topics: [Topic], colors: [String], top: CGFloat,
                           numbered: Bool) -> [Page] {
        let available = contentBottom - top
        let columnGap: CGFloat = 64

        // The agenda is titles only.
        func detail(_ topic: Topic) -> String? { numbered ? nil : self.detail(topic) }
        func indent(_ size: CGFloat) -> CGFloat { numbered ? size * 1.9 : size * 1.1 }
        func rowHeight(_ topic: Topic, _ size: CGFloat, _ width: CGFloat) -> CGFloat {
            let textWidth = width - indent(size)
            return height(title(topic), size, .medium, textWidth)
                + (detail(topic).map { 4 + height($0, size * 0.72, .regular, textWidth) } ?? 0)
        }
        func gap(_ size: CGFloat) -> CGFloat { size * 0.72 }
        /// Fill columns top to bottom; nil when `limit` columns are not enough.
        func columns(_ size: CGFloat, _ width: CGFloat, limit: Int?) -> [[Int]]? {
            var result: [[Int]] = [[]]
            var y: CGFloat = 0
            for (index, topic) in topics.enumerated() {
                let row = rowHeight(topic, size, width)
                if y > 0, y + row > available {
                    if let limit, result.count == limit { return nil }
                    result.append([])
                    y = 0
                }
                result[result.count - 1].append(index)
                y += row + gap(size)
            }
            return result
        }

        let half = (contentWidth - columnGap) / 2
        var size: CGFloat = 28, width = half, perPage = 2
        var filled: [[Int]]?
        let single: [CGFloat] = topics.count == 1 ? [56, 48, 40, 36] : [44, 40, 36, 34]
        for candidate in single where filled == nil {
            if topics.allSatisfy({ rowHeight($0, candidate, contentWidth) <= available }),
               let one = columns(candidate, contentWidth, limit: 1) {
                (filled, size, width, perPage) = (one, candidate, contentWidth, 1)
            }
        }
        for candidate in [40, 36, 34, 32, 30, 28] as [CGFloat] where filled == nil {
            if let two = columns(candidate, half, limit: 2) {
                (filled, size) = (two, candidate)
            }
        }
        if filled?.count == 2 {
            // Even columns read better than one full and one short.
            let first = (topics.count + 1) / 2
            let split = [Array(0..<first), Array(first..<topics.count)]
            let even = split.allSatisfy { part in
                part.reduce(-gap(size)) { $0 + rowHeight(topics[$1], size, width) + gap(size) } <= available
            }
            if even { filled = split }
        }
        let allColumns = filled ?? columns(size, width, limit: nil) ?? []

        return stride(from: 0, to: allColumns.count, by: perPage).map { start in
            var elements: [PitchElement] = []
            var shown: [Topic] = []
            let pageColumns = allColumns[start..<min(start + perPage, allColumns.count)]
            for (columnIndex, column) in pageColumns.enumerated() {
                let x = left + CGFloat(columnIndex) * (width + columnGap)
                var y = top
                for index in column {
                    let topic = topics[index]
                    let text = title(topic)
                    let textX = x + indent(size)
                    let textWidth = width - indent(size)
                    // A single entry longer than a whole page.
                    let limit = available - (y - top)
                    let own = rowHeight(topic, size, width) <= limit ? size
                        : fit(text, sizes: [size], weight: .medium, width: textWidth, height: limit * 0.8)
                    let titleHeight = height(text, own, .medium, textWidth)
                    if numbered {
                        elements.append(.text(PitchText(
                            string: "\(index + 1)",
                            rect: CGRect(x: x, y: y, width: indent(size) - 16,
                                         height: height("1", own, .semibold, 200)),
                            size: own, weight: .semibold, ink: .accent(colors[index]))))
                    } else {
                        elements.append(.dot(CGPoint(x: x + size * 0.25, y: y + own * 0.62),
                                             radius: size * 0.15, ink: .accent(colors[index])))
                    }
                    elements.append(.text(PitchText(
                        string: wrapped(text, own, .medium, textWidth),
                        rect: CGRect(x: textX, y: y, width: textWidth, height: titleHeight),
                        size: own, weight: .medium)))
                    y += titleHeight
                    if let detail = detail(topic) {
                        let detailHeight = height(detail, own * 0.72, .regular, textWidth)
                        elements.append(.text(PitchText(
                            string: detail, rect: CGRect(x: textX, y: y + 4, width: textWidth,
                                                         height: detailHeight),
                            size: own * 0.72, ink: .secondary)))
                        y += 4 + detailHeight
                    }
                    y += gap(size)
                    shown.append(topic)
                }
            }
            return Page(elements: elements, shown: shown)
        }
    }

    // MARK: Two levels side by side

    /// Two to four groups in columns, or nil when they do not fit.
    private func columnsPage(_ groups: [Topic], colors: [String], top: CGFloat) -> Page? {
        guard (2...4).contains(groups.count),
              groups.allSatisfy({ !$0.children.isEmpty }) else { return nil }
        let gap: CGFloat = 48
        let width = (contentWidth - gap * CGFloat(groups.count - 1)) / CGFloat(groups.count)
        let titleSize: CGFloat = groups.count == 4 ? 32 : 40
        let titleHeight = groups.map { height(title($0), titleSize, .semibold, width) }.max() ?? 0
        guard titleHeight <= 140 else { return nil }
        let itemsTop = top + titleHeight + 40
        let available = contentBottom - itemsTop

        func rowHeight(_ topic: Topic, _ size: CGFloat) -> CGFloat {
            height(title(topic), size, .regular, width - size)
                + (detail(topic).map { 2 + height($0, size * 0.78, .regular, width - size) } ?? 0)
        }
        guard let size = [36, 34, 32, 30, 28, 26, 24].first(where: { size in
            groups.allSatisfy { group in
                group.children.reduce(0) { $0 + rowHeight($1, size) + size * 0.6 } - size * 0.6 <= available
            }
        }) else { return nil }

        var elements: [PitchElement] = []
        var shown: [Topic] = []
        for (index, group) in groups.enumerated() {
            let x = left + CGFloat(index) * (width + gap)
            elements.append(.text(PitchText(
                string: wrapped(title(group), titleSize, .semibold, width),
                rect: CGRect(x: x, y: top, width: width, height: titleHeight),
                size: titleSize, weight: .semibold, vertical: .bottom)))
            let ruleY = top + titleHeight + 16
            elements.append(.line(CGPoint(x: x, y: ruleY), CGPoint(x: x + width, y: ruleY),
                                  width: 3, ink: .accent(colors[index])))
            shown.append(group)
            var y = itemsTop
            for item in group.children {
                let text = title(item)
                let textHeight = height(text, size, .regular, width - size)
                elements.append(.dot(CGPoint(x: x + 5, y: y + size * 0.62), radius: 4,
                                     ink: .accent(colors[index])))
                elements.append(.text(PitchText(
                    string: text, rect: CGRect(x: x + size, y: y, width: width - size,
                                               height: textHeight), size: size)))
                y += textHeight
                if let detail = detail(item) {
                    let detailHeight = height(detail, size * 0.78, .regular, width - size)
                    elements.append(.text(PitchText(
                        string: detail, rect: CGRect(x: x + size, y: y + 2, width: width - size,
                                                     height: detailHeight),
                        size: size * 0.78, ink: .secondary)))
                    y += 2 + detailHeight
                }
                y += size * 0.6
                shown.append(item)
            }
        }
        return Page(elements: elements, shown: shown)
    }

    // MARK: Rows (tables, and two levels with many groups)

    private struct Row {
        var topic: Topic
        /// Lines of cells to the right of the row's title.
        var lines: [[String]]
        var shown: [Topic]
    }

    /// `deep` adds the grandchildren as a second cell; `aligned` puts the
    /// children next to each other as columns instead of on lines.
    private func tableRow(_ topic: Topic, deep: Bool, aligned: Bool) -> Row {
        let kids = topic.children
        var shown = [topic] + kids
        if aligned, (1...5).contains(kids.count), kids.allSatisfy(\.children.isEmpty) {
            return Row(topic: topic, lines: [kids.map(title)], shown: shown)
        }
        guard deep, kids.contains(where: { !$0.children.isEmpty }) else {
            return Row(topic: topic, lines: kids.map { [title($0)] }, shown: shown)
        }
        kids.forEach { shown += $0.children }
        return Row(topic: topic, lines: kids.map {
            [title($0), $0.children.map(title).joined(separator: "、")]
        }, shown: shown)
    }

    private func rowPages(_ source: [Row], colors: [String], top: CGFloat,
                          filled: Bool) -> [Page] {
        // Cells only line up into columns when every row agrees.
        var rows = source
        let counts = Set(rows.compactMap { row in row.lines.first?.count })
        if counts.count > 1 {
            rows = rows.map { row in
                var row = row
                if row.lines.count == 1 { row.lines = row.lines[0].map { [$0] } }
                let widest = row.lines.map(\.count).max() ?? 1
                if widest > 1 { row.lines = row.lines.map { [$0.filter { !$0.isEmpty }.joined(separator: "：")] } }
                return row
            }
        }
        if !filled, rows.contains(where: { $0.lines.count > 5 }) {
            // Many short items: side by side instead of one long column.
            let space = right - (left + 384 + 32)
            let items = rows.flatMap(\.lines).flatMap { $0 }
            let oneLine = height("一", 28, .regular, space)
            if let count = [3, 2].first(where: { count in
                let width = (space - 32 * CGFloat(count - 1)) / CGFloat(count)
                return items.allSatisfy { height($0, 28, .regular, width) <= oneLine }
            }) {
                for index in rows.indices {
                    let cells = rows[index].lines.flatMap { $0 }
                    rows[index].lines = stride(from: 0, to: cells.count, by: count).map {
                        Array(cells[$0..<min($0 + count, cells.count)])
                    }
                }
            }
        }
        let columnCount = max(1, rows.flatMap(\.lines).map(\.count).max() ?? 1)
        let labelWidth: CGFloat = columnCount >= 4 ? 280 : 384
        let cellGap: CGFloat = 32
        let cellsX = left + labelWidth + cellGap
        let cellWidth = (right - cellsX - cellGap * CGFloat(columnCount - 1) - (filled ? 16 : 0))
            / CGFloat(columnCount)
        let labelInset: CGFloat = filled ? 24 : 0
        let padding: CGFloat = 20
        let available = contentBottom - top

        func lineHeight(_ line: [String], _ size: CGFloat) -> CGFloat {
            line.map { height($0, size, .regular, cellWidth) }.max() ?? 0
        }
        func labelHeight(_ row: Row, _ size: CGFloat) -> CGFloat {
            height(title(row.topic), size, .semibold,
                   row.lines.isEmpty && !filled ? contentWidth : labelWidth - labelInset * 2)
        }
        func rowHeight(_ row: Row, _ size: CGFloat) -> CGFloat {
            let lines = row.lines.reduce(0) { $0 + lineHeight($1, size) + 10 } - 10
            return max(lines, labelHeight(row, size)) + padding * 2
        }

        let size = ([36, 34, 32, 30, 28, 26, 24] as [CGFloat]).first { size in
            rows.reduce(0) { $0 + rowHeight($1, size) } <= available
        } ?? 26

        // Greedy pages; a row taller than the rest of the page is cut
        // between its lines and continues with its title repeated.
        struct Piece { var row: Row; var index: Int; var continued: Bool; var height: CGFloat }
        var pages: [[Piece]] = [[]]
        var y: CGFloat = 0
        for (index, row) in rows.enumerated() {
            var rest = row
            var continued = false
            while true {
                let needed = rowHeight(rest, size)
                if y + needed <= available || (rest.lines.count <= 1 && y == 0) {
                    pages[pages.count - 1].append(Piece(row: rest, index: index, continued: continued,
                                                        height: min(needed, available)))
                    y += needed
                    break
                }
                var part = rest
                part.lines = []
                while part.lines.count < rest.lines.count - 1 {
                    var longer = part
                    longer.lines.append(rest.lines[part.lines.count])
                    if y + rowHeight(longer, size) > available { break }
                    part = longer
                }
                // Not worth splitting off a single line of a longer row.
                if part.lines.count >= 2 || (y == 0 && !part.lines.isEmpty) {
                    pages[pages.count - 1].append(Piece(row: part, index: index, continued: continued,
                                                        height: rowHeight(part, size)))
                    rest.lines.removeFirst(part.lines.count)
                    continued = true
                } else if y == 0 {
                    // A line taller than the page gets one to itself and is
                    // scaled down below.
                    part.lines = [rest.lines.removeFirst()]
                    pages[pages.count - 1].append(Piece(row: part, index: index, continued: continued,
                                                        height: available))
                    continued = true
                }
                pages.append([])
                y = 0
            }
        }

        return pages.filter { !$0.isEmpty }.map { pieces in
            var elements: [PitchElement] = []
            var shown: [Topic] = []
            var y = top
            for (position, piece) in pieces.enumerated() {
                let row = piece.row
                let color = colors[piece.index]
                if filled {
                    elements.append(.box(CGRect(x: left, y: y, width: labelWidth, height: piece.height),
                                         radius: 0, fill: .tint(color)))
                }
                if position > 0 || filled {
                    elements.append(.line(CGPoint(x: left, y: y), CGPoint(x: right, y: y),
                                          width: 1.5, ink: .hairline))
                }
                let label = title(row.topic) + (piece.continued ? "（續）" : "")
                let labelTextWidth = row.lines.isEmpty && !filled ? contentWidth
                    : labelWidth - labelInset * 2
                let inner = piece.height - padding * 2
                let labelSize = fit(label, sizes: [size], weight: .semibold,
                                    width: labelTextWidth, height: inner)
                elements.append(.text(PitchText(
                    string: wrapped(label, labelSize, .semibold, labelTextWidth),
                    rect: CGRect(x: left + labelInset, y: y + padding,
                                 width: labelTextWidth, height: inner),
                    size: labelSize, weight: .semibold,
                    ink: filled ? .ink : .accent(color))))
                var lineY = y + padding
                for line in row.lines {
                    let rest = y + padding + inner - lineY
                    let wanted = lineHeight(line, size)
                    for (column, cell) in line.enumerated() where !cell.isEmpty {
                        let cellSize = fit(cell, sizes: [size], weight: .regular,
                                           width: cellWidth, height: rest)
                        elements.append(.text(PitchText(
                            string: cell,
                            rect: CGRect(x: cellsX + CGFloat(column) * (cellWidth + cellGap), y: lineY,
                                         width: cellWidth, height: min(wanted, rest)),
                            size: cellSize)))
                    }
                    lineY += wanted + 10
                }
                y += piece.height
                shown += piece.continued ? row.shown.dropFirst(1) : row.shown[...]
            }
            if filled {
                elements.append(.line(CGPoint(x: left, y: y), CGPoint(x: right, y: y),
                                      width: 1.5, ink: .hairline))
            }
            return Page(elements: elements, shown: shown)
        }
    }

    // MARK: Timeline

    /// Up to five stops per slide on a horizontal axis. `overflowing`
    /// holds stops whose children were too many to show in full.
    private func timelinePages(_ topics: [Topic], colors: [String], top: CGFloat,
                               withDetails: Bool) -> (pages: [Page], overflowing: Set<String>) {
        let pageCount = (topics.count + 4) / 5
        // Spread evenly: 6 stops become 3 + 3, not 5 + 1.
        var ranges: [Range<Int>] = []
        var start = 0
        for page in 0..<pageCount {
            let count = (topics.count - start + pageCount - page - 1) / (pageCount - page)
            ranges.append(start..<(start + count))
            start += count
        }
        let slots = max(ranges.map(\.count).max() ?? 1, 2)
        let slotWidth = contentWidth / CGFloat(slots)
        let textWidth = slotWidth - 32
        let titleLimit: CGFloat = 168
        let titleSize = topics.map {
            fit(title($0), sizes: [44, 40, 36, 34, 32, 30, 28, 26, 24], weight: .semibold,
                width: textWidth, height: titleLimit)
        }.min() ?? 28
        let titleHeight = topics.map { height(title($0), titleSize, .semibold, textWidth) }.max() ?? 0

        func lines(_ topic: Topic) -> [String] {
            guard withDetails else { return [] }
            return (detail(topic).map { [$0] } ?? []) + topic.children.map(title)
        }
        let detailLimit = contentBottom - top - titleHeight - 80
        func body(_ lines: [String]) -> String { lines.joined(separator: "\n") }
        let bodies = topics.map { body(lines($0)) }
        let detailSize = ([32, 30, 28, 26, 24, 22] as [CGFloat]).first { size in
            bodies.allSatisfy { height($0, size, .regular, textWidth) <= detailLimit }
        } ?? 22

        var overflowing: Set<String> = []
        let texts = topics.map { topic -> String in
            var shown = lines(topic)
            guard height(body(shown), detailSize, .regular, textWidth) > detailLimit else {
                return body(shown)
            }
            overflowing.insert(topic.id)
            let total = shown.count
            while shown.count > 1,
                  height(body(shown + ["另有 \(total - shown.count) 項"]), detailSize,
                         .regular, textWidth) > detailLimit {
                shown.removeLast()
            }
            return total == shown.count ? body(shown) : body(shown + ["另有 \(total - shown.count) 項"])
        }
        let tallest = texts.map { $0.isEmpty ? 0 : height($0, detailSize, .regular, textWidth) }.max() ?? 0
        let blockHeight = titleHeight + 80 + min(tallest, detailLimit)
        let y0 = top + max(0, contentBottom - top - blockHeight) * 0.3
        let axisY = y0 + titleHeight + 36

        let pages = ranges.enumerated().map { page, range -> Page in
            // The axis runs off the slide where the timeline continues.
            var elements: [PitchElement] = [.line(
                CGPoint(x: page > 0 ? 0 : left, y: axisY),
                CGPoint(x: page < ranges.count - 1 ? PitchDeck.canvas.width : right, y: axisY),
                width: 4, ink: .hairline)]
            for (slot, index) in range.enumerated() {
                let x = left + CGFloat(slot) * slotWidth
                let text = title(topics[index])
                elements.append(.dot(CGPoint(x: x + 10, y: axisY), radius: 10,
                                     ink: .accent(colors[index])))
                elements.append(.text(PitchText(
                    string: wrapped(text, titleSize, .semibold, textWidth),
                    rect: CGRect(x: x, y: y0, width: textWidth, height: titleHeight),
                    size: titleSize, weight: .semibold, vertical: .bottom)))
                if !texts[index].isEmpty {
                    let size = fit(texts[index], sizes: [detailSize], weight: .regular,
                                   width: textWidth, height: detailLimit)
                    elements.append(.text(PitchText(
                        string: texts[index],
                        rect: CGRect(x: x, y: axisY + 40, width: textWidth,
                                     height: height(texts[index], size, .regular, textWidth)),
                        size: size, ink: .secondary)))
                }
            }
            let shown = range.flatMap { index in
                withDetails ? [topics[index]] + topics[index].children : [topics[index]]
            }
            return Page(elements: elements, shown: shown)
        }
        return (pages, overflowing)
    }

    /// Three or more topics that all start with a date, quarter or time.
    private static func looksLikeDates(_ titles: [String]) -> Bool {
        guard titles.count >= 3 else { return false }
        let pattern = #"^(第?\s*[0-9一二三四五六七八九十]{1,4}\s*(年|月|季|週|周|天|日|階段)|[Qq][1-4]\b|[0-9]{1,4}[/\-.][0-9]{1,2}\b|[0-9]{1,2}:[0-9]{2}|(19|20)[0-9]{2}\b)"#
        return titles.allSatisfy { $0.range(of: pattern, options: .regularExpression) != nil }
    }
}
