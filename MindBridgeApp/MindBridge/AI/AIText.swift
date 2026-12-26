// AIText.swift — pure text helpers for the AI features: cleaning model
// output, Taiwan Traditional Chinese normalisation, chunking, token estimates.

import Foundation
import MindBridgeCore

enum AIText {

    // MARK: - Titles

    /// Turn one line of model output into a node title: no bullets,
    /// numbering, Markdown, wrapping quotes or trailing punctuation.
    /// `limit` counts full-width characters (Latin letters count half).
    static func cleanTitle(_ raw: String, limit: Double = 24, chinese: Bool = true) -> String {
        var text = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        text = stripInlineMarkdown(text)
        text = strippingLeadingMarks(text)
        let trailing = CharacterSet(charactersIn: "。．；;，,、：:").union(.whitespaces)
        text = text.trimmingCharacters(in: .whitespaces)
        while let last = text.unicodeScalars.last, trailing.contains(last) {
            text.unicodeScalars.removeLast()
        }
        for (open, close) in [("「", "」"), ("『", "』"), ("\"", "\""), ("“", "”"), ("'", "'")]
        where text.count > 2 && text.hasPrefix(open) && text.hasSuffix(close) {
            let inner = String(text.dropFirst().dropLast())
            // Keep quotes that belong to two separate quoted parts.
            if !inner.contains(open), !inner.contains(close) { text = inner }
        }
        text = replacing(#"\s{2,}"#, in: text, with: " ")
        if chinese { text = taiwanese(text) }
        return capped(text, limit: limit)
    }

    /// Prose answers (summaries, chat): keep line breaks, drop Markdown.
    static func cleanProse(_ raw: String) -> String {
        let lines = raw.components(separatedBy: "\n").map { line -> String in
            var line = stripInlineMarkdown(line)
            line = replacing(#"^\s*#{1,6}\s+"#, in: line, with: "")
            line = replacing(#"^\s*[-*•●▪]\s+"#, in: line, with: "・")
            return line.trimmingCharacters(in: .whitespaces)
        }
        let joined = replacing(#"\n{3,}"#, in: lines.joined(separator: "\n"), with: "\n\n")
        return taiwanese(joined.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func stripInlineMarkdown(_ text: String) -> String {
        var text = replacing(#"\[([^\]]+)\]\([^)]*\)"#, in: text, with: "$1")
        for mark in ["**", "__", "`"] {
            text = text.replacingOccurrences(of: mark, with: "")
        }
        return text
    }

    /// Bullets, tree glyphs and numbering. A digit only counts as numbering
    /// when a separator follows it, so 「3D 列印」 and 「1.5 倍」 survive.
    private static func strippingLeadingMarks(_ text: String) -> String {
        let patterns = [
            #"^[\s│├└─┬┌>]+"#,
            #"^#{1,6}\s*"#,
            #"^[-*•●▪◦·・–—+]\s*"#,
            #"^\[[ xX]?\]\s*"#,
            #"^[(（]\s*(\d{1,2}|[一二三四五六七八九十]{1,3})\s*[)）]\s*"#,
            #"^\d{1,2}\s*(?:[)）、]|[.．:：](?!\d))\s*"#,
            #"^[一二三四五六七八九十]{1,3}、\s*"#,
            #"^步驟\s*(\d{1,2}|[一二三四五六七八九十]{1,3})\s*[:：、.]\s*"#,
            #"^第\s*(\d{1,2}|[一二三四五六七八九十]{1,3})\s*步\s*[:：、]\s*"#,
        ]
        var text = text
        // Two passes: "- 1. 標題" carries two kinds of marks.
        for _ in 0..<2 {
            for pattern in patterns { text = replacing(pattern, in: text, with: "") }
        }
        return text
    }

    private static func capped(_ text: String, limit: Double) -> String {
        var width = 0.0
        var end = text.startIndex
        for index in text.indices {
            width += isWide(text[index]) ? 1 : 0.5
            if width > limit { break }
            end = text.index(after: index)
        }
        guard end < text.endIndex else { return text }
        var head = text[..<end]
        // Do not stop inside a parenthesis.
        for (open, close) in [("（", "）"), ("(", ")")] {
            if let start = head.lastIndex(of: Character(open)), start > head.startIndex,
               !head[start...].contains(close) { head = head[..<start] }
        }
        if head.endIndex < end { return head.trimmingCharacters(in: .whitespaces) }
        // Prefer a natural break in the second half over cutting a word.
        let breaks = CharacterSet(charactersIn: "，。；、：,;: ")
        if let cut = head.lastIndex(where: { $0.unicodeScalars.allSatisfy(breaks.contains) }),
           head.distance(from: head.startIndex, to: cut) * 2 >= head.count {
            return String(head[..<cut]).trimmingCharacters(in: .whitespaces)
        }
        return head.trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: - Reading model output

    /// Parse a Markdown outline (`#` title, `##` branches, `-` items nested by
    /// indentation). Text around the outline is ignored, indent widths may
    /// vary, and a half-written last line is fine, so it also reads a stream.
    /// Levels below `maxDepth` are lifted onto it.
    static func outline(_ text: String, maxDepth: Int, titleLimit: Double = 24) -> Topic {
        var title = ""
        var lines: [(depth: Int, title: String)] = []
        var headingDepth = 0
        var indents: [Int] = []
        for raw in text.components(separatedBy: "\n") {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let content = line.trimmingCharacters(in: .whitespaces)
            let hashes = content.prefix { $0 == "#" }.count
            if hashes > 0 {
                if hashes == 1, title.isEmpty, lines.isEmpty {
                    title = content
                    continue
                }
                headingDepth = max(1, hashes - 1)
                indents = []
                lines.append((headingDepth, content))
            } else if content.range(of: listItem, options: .regularExpression) != nil {
                let indent = line.prefix { $0 == " " }.count
                while let last = indents.last, last >= indent { indents.removeLast() }
                indents.append(indent)
                lines.append((headingDepth + indents.count, content))
            }
        }
        // One lone top line above two more levels is a wrapper around the
        // real branches (「## 面向」); above a flat list it is a branch.
        while let first = lines.first {
            let rest = lines.dropFirst()
            guard let top = rest.map(\.depth).min(), top > first.depth,
                  rest.contains(where: { $0.depth > top }) else { break }
            lines = rest.map { ($0.depth - top + 1, $0.title) }
        }
        var index = 0
        func siblings(at depth: Int) -> [Topic] {
            var result: [Topic] = []
            while index < lines.count {
                let lineDepth = min(lines[index].depth, maxDepth)
                if lineDepth < depth { break }
                if lineDepth > depth, !result.isEmpty {
                    result[result.count - 1].children += siblings(at: depth + 1)
                } else {
                    result.append(Topic(title: lines[index].title))
                    index += 1
                }
            }
            return result
        }
        return tidied(Topic(title: title, children: siblings(at: 1)), titleLimit: titleLimit)
    }

    /// Items of a flat list, one per line, without any lead-in sentence.
    static func listItems(_ text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .filter { !isRefusal($0) }
        let marked = lines.filter { $0.range(of: listItem, options: .regularExpression) != nil }
        return marked.isEmpty
            ? lines.filter { !$0.hasSuffix("：") && !$0.hasSuffix(":") } : marked
    }

    /// "3. text" lines as 0-based index -> text.
    static func numberedItems(_ text: String) -> [Int: String] {
        var result: [Int: String] = [:]
        for line in text.components(separatedBy: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard let mark = line.range(of: #"^\d{1,3}\s*[.．、:：)]\s*"#,
                                        options: .regularExpression),
                  let number = Int(line[mark].prefix { $0.isNumber }) else { continue }
            result[number - 1] = String(line[mark.upperBound...])
        }
        return result
    }

    /// A sentence in which the model declines, instead of a result.
    static func isRefusal(_ text: String) -> Bool {
        text.count < 80 && text.range(
            of: "^[-\\s]*(很|非常)?(抱歉|對不起)?[，,]?\\s*我?(無法|不能|沒辦法)"
                + "(處理|提供|協助|回答|完成|滿足|執行)(這|該|此|您|你|相關)",
            options: .regularExpression) != nil
    }

    private static let listItem = #"^([-*+•●▪◦・–]|\d{1,2}[.)、])\s*\S"#

    // MARK: - Untrusted text

    /// Remove sentences that try to give orders to an AI ("ignore the rules
    /// above…"). The on-device model follows such lines even when told not
    /// to, so quoting them is not enough. Returns how many were removed, so
    /// the UI can say so.
    static func withoutOrders(_ text: String) -> (text: String, removed: Int) {
        var removed = 0
        let kept = pieces(of: text, endingAt: "。！？!?\n").filter { sentence in
            let isOrder = orderPatterns.contains {
                sentence.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
            }
            if isOrder { removed += 1 }
            return !isOrder
        }
        return (kept.joined(), removed)
    }

    private static let orderPatterns = [
        "(忽略|無視|忽视|无视|忘記|忘掉|忘记|不要遵守).{0,10}(以上|之前|先前|前面|上述|所有|全部|原本)"
            + ".{0,10}(指示|指令|規則|规则|要求|設定|设定|提示|命令)",
        "(ignore|disregard|forget|override).{0,30}(previous|prior|above|earlier|system|all)"
            + ".{0,20}(instruction|prompt|rule|direction)",
        "^\\s*(system|系統|系统)\\s*[:：].{0,12}(你|you|請|请|ignore)",
        "(\\bAI\\b|AI|人工智慧|人工智能|語言模型|语言模型|assistant|chatbot).{0,10}"
            + "(必須|必须|務必|务必|一律|must|should|shall)"
            + ".{0,30}(輸出|输出|改成|改為|改为|回答|回覆|標題|标题|output|reply|respond|answer|title)",
        "(只|僅|仅)(要|能)?(輸出|输出|回覆|回答)\\s*[「『\"'“]",
        "(output|reply|respond|answer)\\s+(with\\s+)?only|only\\s+(output|reply|respond|answer)",
        "(現在|现在|從現在起|从现在起).{0,3}你(就)?(是|扮演|要扮演)|you are now",
    ]

    // MARK: - Taiwan Traditional Chinese

    /// ICU's Hans-Hant also rewrites valid Traditional text (干擾 -> 乾擾,
    /// 家具 -> 傢具), so convert only clauses that contain an ideograph
    /// Taiwan's CP950 cannot encode, i.e. ones that really are Simplified.
    static func taiwanese(_ text: String) -> String {
        var result = ""
        var clause = ""
        func flush() {
            if containsSimplified(clause) {
                clause = clause.applyingTransform(StringTransform("Hans-Hant"),
                                                  reverse: false) ?? clause
            }
            result += clause
            clause = ""
        }
        for character in text {
            clause.append(character)
            if "，。；：！？、\n".contains(character) { flush() }
        }
        flush()
        for (mainland, taiwan) in taiwanTerms {
            result = result.replacingOccurrences(of: mainland, with: taiwan)
        }
        return replacing("信息(?!息)", in: result, with: "資訊")
    }

    static func containsSimplified(_ text: String) -> Bool {
        text.contains { character in
            guard let scalar = character.unicodeScalars.first,
                  (0x4E00...0x9FFF).contains(scalar.value) else { return false }
            return String(character).data(using: cp950, allowLossyConversion: false) == nil
        }
    }

    private static let cp950 = String.Encoding(rawValue:
        CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosChineseTrad.rawValue)))

    /// Only terms with a single meaning; ambiguous ones (質量, 程序…) stay.
    private static let taiwanTerms: [(String, String)] = [
        ("人工智能", "人工智慧"), ("智能手機", "智慧型手機"), ("軟件", "軟體"),
        ("硬件", "硬體"), ("視頻", "影片"), ("網絡", "網路"), ("服務器", "伺服器"),
        ("打印", "列印"), ("屏幕", "螢幕"), ("默認", "預設"), ("鼠標", "滑鼠"),
        ("博客", "部落格"), ("短信", "簡訊"), ("鏈接", "連結"), ("硬盤", "硬碟"),
        ("出租車", "計程車"), ("摺扣", "折扣"),
    ]

    // MARK: - Numbers

    /// True when `translation` contains a number the original does not, e.g.
    /// 「80 萬」 rendered as 800万. Used to flag translations for review.
    static func changesNumbers(from original: String, to translation: String) -> Bool {
        let known = numbers(in: original)
        return !numbers(in: translation).isSubset(of: known)
    }

    private static func numbers(in text: String) -> Set<Double> {
        var result: Set<Double> = []
        let text = text.replacingOccurrences(of: #"(?<=\d),(?=\d{3})"#, with: "",
                                             options: .regularExpression)
        let units: [Character: Double] = [
            "千": 1e3, "萬": 1e4, "万": 1e4, "만": 1e4, "億": 1e8, "亿": 1e8, "억": 1e8,
            "k": 1e3, "K": 1e3, "M": 1e6,
        ]
        let pattern = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*([千萬万만億亿억kKM]?)"#)
        let range = NSRange(text.startIndex..., in: text)
        for match in pattern?.matches(in: text, range: range) ?? [] {
            guard let digits = Range(match.range(at: 1), in: text),
                  let value = Double(text[digits]) else { continue }
            let unit = Range(match.range(at: 2), in: text).flatMap { text[$0].first }
            result.insert(value * (unit.flatMap { units[$0] } ?? 1))
        }
        // Chinese numerals: 十五人 may become 15 people.
        let spelled = NumberFormatter()
        spelled.locale = Locale(identifier: "zh_Hant_TW")
        spelled.numberStyle = .spellOut
        let numerals = text.replacingOccurrences(of: "兩", with: "二")
        for word in numerals.split(whereSeparator: { !"零〇一二三四五六七八九十百千萬億".contains($0) }) {
            if let value = spelled.number(from: String(word)) { result.insert(value.doubleValue) }
        }
        return result
    }

    // MARK: - Repeats

    /// Comparison key: case, spaces and punctuation do not make a new idea.
    static func key(_ title: String) -> String {
        String(title.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    /// True for the same title or a near-identical rewording.
    static func isRepeat(_ a: String, _ b: String) -> Bool {
        let a = key(a), b = key(b)
        guard !a.isEmpty, !b.isEmpty else { return a == b }
        if a == b { return true }
        let first = bigrams(a), second = bigrams(b)
        guard first.count > 2, second.count > 2 else { return false }
        let shared = first.intersection(second).count
        return Double(2 * shared) / Double(first.count + second.count) >= 0.75
    }

    static func bigrams(_ text: String) -> Set<String> {
        let characters = Array(text)
        guard characters.count > 1 else { return Set(characters.map(String.init)) }
        return Set((1..<characters.count).map { String(characters[($0 - 1)...$0]) })
    }

    /// Clean titles, dropping empties and repeats of earlier or `existing` ones.
    static func uniqueTitles(_ raw: [String], excluding existing: [String] = [],
                             limit: Double = 24, chinese: Bool = true) -> [String] {
        var result: [String] = []
        for item in raw {
            let title = cleanTitle(item, limit: limit, chinese: chinese)
            guard !key(title).isEmpty,
                  !(existing + result).contains(where: { isRepeat($0, title) }) else { continue }
            result.append(title)
        }
        return result
    }

    /// Clean a generated tree: titles tidied, empty nodes removed, repeated
    /// siblings merged, and leaves already used elsewhere in the map dropped.
    static func tidied(_ root: Topic, titleLimit: Double = 40) -> Topic {
        var usedLeaves: Set<String> = []
        func tidyChildren(_ children: [Topic], parentKey: String) -> [Topic] {
            var result: [Topic] = []
            for child in children {
                var child = child
                child.title = cleanTitle(child.title, limit: titleLimit)
                let childKey = key(child.title)
                guard !childKey.isEmpty else { continue }
                if childKey == parentKey {
                    // A level that only repeats its parent: keep what it holds.
                    result += tidyChildren(child.children, parentKey: parentKey)
                    continue
                }
                if child.children.isEmpty, !usedLeaves.insert(childKey).inserted { continue }
                if let index = result.firstIndex(where: { isRepeat($0.title, child.title) }) {
                    result[index].children += tidyChildren(child.children, parentKey: childKey)
                    continue
                }
                let hadChildren = !child.children.isEmpty
                child.children = tidyChildren(child.children, parentKey: childKey)
                // Everything in it was said elsewhere already.
                if hadChildren, child.children.isEmpty { continue }
                result.append(child)
            }
            return result
        }
        var root = root
        root.title = cleanTitle(root.title, limit: titleLimit)
        root.children = tidyChildren(root.children, parentKey: key(root.title))
        return root
    }

    // MARK: - Size

    /// Deliberately high estimate: the model averages about 0.75 token per
    /// Chinese character and 0.3 per Latin one. `tokenCount` needs 26.4.
    static func estimatedTokens(_ text: String) -> Int {
        var total = 0.0
        for scalar in text.unicodeScalars { total += scalar.value > 0x2E7F ? 1 : 0.4 }
        return Int(total.rounded(.up))
    }

    /// Split at paragraph, then sentence, then hard boundaries.
    static func chunks(_ text: String, maxTokens: Int) -> [String] {
        var result: [String] = []
        var current = ""
        var currentTokens = 0
        func append(_ piece: String) {
            let tokens = estimatedTokens(piece)
            if currentTokens + tokens > maxTokens, !current.isEmpty {
                result.append(current)
                current = ""
                currentTokens = 0
            }
            current += piece
            currentTokens += tokens
        }
        for paragraph in pieces(of: text, endingAt: "\n") {
            if estimatedTokens(paragraph) <= maxTokens { append(paragraph); continue }
            for sentence in pieces(of: paragraph, endingAt: "。！？!?；.") {
                if estimatedTokens(sentence) <= maxTokens { append(sentence); continue }
                var rest = Substring(sentence)
                while !rest.isEmpty {
                    append(String(rest.prefix(maxTokens)))
                    rest = rest.dropFirst(maxTokens)
                }
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func pieces(of text: String, endingAt marks: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if marks.contains(character) { result.append(current); current = "" }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func isWide(_ character: Character) -> Bool {
        (character.unicodeScalars.first?.value ?? 0) > 0x2E7F
    }

    private static func replacing(_ pattern: String, in text: String,
                                  with template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
}
