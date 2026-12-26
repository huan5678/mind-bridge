import Foundation

private extension String {
    var xmlEscaped: String { MindBridgeCore.xmlEscaped(self) }
}

/// LaTeX formulas, as far as mind maps need them, as MathML for WebKit to
/// set. What is not known is an error with the name of the culprit, never
/// a formula with something missing.
public enum MathML {
    public struct Problem: LocalizedError, Equatable {
        public let message: String
        public init(message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    public static func convert(latex: String) throws -> String {
        var parser = Parser(latex)
        let body = try parser.row(until: [])
        guard parser.isAtEnd else { throw Problem(message: "多了一個「\(parser.peek ?? "")」") }
        guard !body.isEmpty else { throw Problem(message: "還沒有內容") }
        return "<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\"><mrow>\(body)</mrow></math>"
    }

    /// What a command such as "alpha" or "leq" looks like.
    public static func symbol(_ command: String) -> String? { letters[command] ?? operators[command] }

    // MARK: Symbols

    private static func table(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        for index in stride(from: 0, to: parts.count - 1, by: 2) { result[parts[index]] = parts[index + 1] }
        return result
    }

    /// Set as identifiers.
    static let letters = table("""
        alpha α beta β gamma γ delta δ epsilon ϵ varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ lambda λ
        mu μ nu ν xi ξ pi π varpi ϖ rho ρ varrho ϱ sigma σ varsigma ς tau τ upsilon υ phi ϕ varphi φ chi χ psi ψ omega ω
        Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ Omega Ω
        infty ∞ partial ∂ nabla ∇ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ emptyset ∅ varnothing ∅ imath ı jmath ȷ wp ℘
        angle ∠ triangle △ square □ degree ° prime ′ top ⊤ bot ⊥ dagger †
        """)

    /// Set as operators.
    static let operators = table("""
        times × div ÷ cdot ⋅ pm ± mp ∓ ast ∗ star ⋆ circ ∘ bullet ∙ oplus ⊕ ominus ⊖ otimes ⊗ odot ⊙ wedge ∧ vee ∨ land ∧ lor ∨
        neg ¬ lnot ¬ cap ∩ cup ∪ setminus ∖ leq ≤ le ≤ geq ≥ ge ≥ neq ≠ ne ≠ ll ≪ gg ≫ approx ≈ equiv ≡ cong ≅ sim ∼ simeq ≃
        propto ∝ in ∈ notin ∉ ni ∋ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ forall ∀ exists ∃ nexists ∄ perp ⊥ parallel ∥ mid ∣
        to → rightarrow → leftarrow ← gets ← leftrightarrow ↔ Rightarrow ⇒ Leftarrow ⇐ Leftrightarrow ⇔ iff ⟺ implies ⟹
        longrightarrow ⟶ longleftarrow ⟵ mapsto ↦ uparrow ↑ downarrow ↓ updownarrow ↕ rightleftharpoons ⇌ hookrightarrow ↪
        therefore ∴ because ∵ cdots ⋯ ldots … dots … vdots ⋮ ddots ⋱ colon : vdash ⊢ models ⊨
        langle ⟨ rangle ⟩ lfloor ⌊ rfloor ⌋ lceil ⌈ rceil ⌉ lbrace { rbrace } lbrack [ rbrack ] vert | Vert ‖ backslash \\
        """)

    /// With limits above and below.
    private static let bigOperators = table("""
        sum ∑ prod ∏ coprod ∐ bigcup ⋃ bigcap ⋂ bigoplus ⨁ bigotimes ⨂ bigvee ⋁ bigwedge ⋀
        """)
    private static let integrals = table("int ∫ iint ∬ iiint ∭ oint ∮")
    private static let functions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "log", "ln", "lg",
        "exp", "deg", "dim", "ker", "hom", "arg",
    ]
    private static let limitFunctions = ["lim": "lim", "limsup": "lim sup", "liminf": "lim inf", "max": "max", "min": "min",
                                         "sup": "sup", "inf": "inf", "det": "det", "gcd": "gcd", "Pr": "Pr"]
    private static let accents = table("""
        hat ^ widehat ^ bar ¯ overline ¯ vec → overrightarrow → overleftarrow ← tilde ~ widetilde ~ dot ˙ ddot ¨ overbrace ⏞
        """)
    private static let underAccents = table("underline _ underbrace ⏟")
    private static let spaces = [",": "0.167em", ":": "0.222em", ">": "0.222em", ";": "0.278em", "!": "-0.167em", " ": "0.25em",
                                 "quad": "1em", "qquad": "2em"]
    private static let fences = ["matrix": ("", ""), "smallmatrix": ("", ""), "pmatrix": ("(", ")"), "bmatrix": ("[", "]"),
                                 "Bmatrix": ("{", "}"), "vmatrix": ("|", "|"), "Vmatrix": ("‖", "‖"), "cases": ("{", ""),
                                 "aligned": ("", ""), "align": ("", ""), "align*": ("", ""), "array": ("", ""), "gathered": ("", "")]

    /// The letters of another alphabet, from Unicode's mathematical ones.
    private static func styled(_ text: String, _ style: String) -> String {
        let (upper, lower, digit, holes): (UInt32, UInt32?, UInt32?, [Character: Character]) = switch style {
        case "mathbf", "boldsymbol", "bm": (0x1D400, 0x1D41A, 0x1D7CE, [:])
        case "mathbb": (0x1D538, 0x1D552, 0x1D7D8, ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"])
        case "mathcal", "mathscr": (0x1D49C, 0x1D4B6, nil, ["B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ",
                                                            "M": "ℳ", "R": "ℛ", "e": "ℯ", "g": "ℊ", "o": "ℴ"])
        default: (0x1D504, 0x1D51E, nil, ["C": "ℭ", "H": "ℌ", "I": "ℑ", "R": "ℜ", "Z": "ℨ"]) // mathfrak
        }
        return String(text.map { character -> Character in
            if let hole = holes[character] { return hole }
            guard let ascii = character.asciiValue else { return character }
            let base: UInt32? = switch character {
            case "A"..."Z": upper + UInt32(ascii - 65)
            case "a"..."z": lower.map { $0 + UInt32(ascii - 97) }
            case "0"..."9": digit.map { $0 + UInt32(ascii - 48) }
            default: nil
            }
            return base.flatMap(Unicode.Scalar.init).map(Character.init) ?? character
        })
    }

    // MARK: Parser

    private struct Parser {
        /// "\frac", "{", "x", " " …
        private let tokens: [String]
        private var index = 0
        private var depth = 0

        init(_ text: String) {
            var tokens: [String] = []
            var rest = Substring(text)
            while let first = rest.first {
                rest.removeFirst()
                guard first == "\\" else { tokens.append(first.isWhitespace ? " " : String(first)); continue }
                let name = rest.prefix { $0.isASCII && $0.isLetter }
                if name.isEmpty {
                    tokens.append("\\" + (rest.first.map { $0.isWhitespace ? " " : String($0) } ?? ""))
                    rest = rest.dropFirst()
                } else {
                    tokens.append("\\" + name)
                    rest = rest.dropFirst(name.count)
                }
            }
            self.tokens = tokens
        }

        var isAtEnd: Bool { mutating get { skipSpaces(); return index >= tokens.count } }
        var peek: String? { index < tokens.count ? tokens[index] : nil }

        private mutating func skipSpaces() { while peek == " " { index += 1 } }

        private mutating func next() -> String? {
            skipSpaces()
            defer { index += 1 }
            return peek
        }

        private mutating func take(_ token: String) -> Bool {
            skipSpaces()
            guard peek == token else { return false }
            index += 1
            return true
        }

        /// Everything up to one of the tokens, which stays.
        mutating func row(until ends: Set<String>) throws -> String {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { throw Problem(message: "公式的層次太深") }
            var result = ""
            while true {
                skipSpaces()
                guard let token = peek, !ends.contains(token), token != "}", token != "&", token != "\\\\",
                      token != "\\right", token != "\\end" else { return result }
                result += try scripted()
            }
        }

        /// One thing with its sub- and superscripts.
        private mutating func scripted() throws -> String {
            var hasLimits = false
            var base = try atom(&hasLimits)
            var lower: String?, upper: String?
            while true {
                if take("\\limits") { hasLimits = true; continue }
                if take("\\nolimits") { hasLimits = false; continue }
                if take("_") {
                    guard lower == nil else { throw Problem(message: "下標重複了，請用 { } 括起來") }
                    lower = try argument("_"); continue
                }
                if take("^") {
                    guard upper == nil else { throw Problem(message: "上標重複了，請用 { } 括起來") }
                    upper = try argument("^"); continue
                }
                if peek == "'" {
                    var primes = ""
                    while take("'") { primes += "′" }
                    if upper == nil { upper = "<mo>\(primes)</mo>" } else { base = "<msup>\(base)<mo>\(primes)</mo></msup>" }
                    continue
                }
                break
            }
            let (under, over, both) = hasLimits ? ("munder", "mover", "munderover") : ("msub", "msup", "msubsup")
            switch (lower, upper) {
            case (let lower?, let upper?): return "<\(both)>\(base)\(lower)\(upper)</\(both)>"
            case (let lower?, nil): return "<\(under)>\(base)\(lower)</\(under)>"
            case (nil, let upper?): return "<\(over)>\(base)\(upper)</\(over)>"
            case (nil, nil): return base
            }
        }

        /// `{…}` or the next single thing.
        private mutating func argument(_ owner: String) throws -> String {
            skipSpaces()
            guard let token = peek, token != "}" else { throw Problem(message: "「\(owner)」後面少了內容") }
            if token == "{" { return try group() }
            // x^23 is x² and a 3.
            if token.count == 1, token.first!.isASCII, token.first!.isNumber { index += 1; return "<mn>\(token)</mn>" }
            var ignored = false
            return try atom(&ignored)
        }

        private mutating func group() throws -> String {
            guard take("{") else { throw Problem(message: "少了「{」") }
            let inside = try row(until: [])
            guard take("}") else { throw Problem(message: "少了「}」") }
            return "<mrow>\(inside)</mrow>"
        }

        /// The characters between braces as they are.
        private mutating func plain(_ owner: String) throws -> String {
            guard take("{") else { throw Problem(message: "「\(owner)」後面要用 { } 括起來") }
            var text = "", open = 1
            while let token = peek {
                index += 1
                if token == "{" { open += 1 } else if token == "}" { open -= 1 }
                if open == 0 { return text }
                text += token.hasPrefix("\\") ? String(token.dropFirst()) : token
            }
            throw Problem(message: "少了「}」")
        }

        private mutating func delimiter(_ owner: String) throws -> String {
            guard let token = next() else { throw Problem(message: "「\(owner)」後面少了括號") }
            switch token {
            case ".": return ""
            case "\\{": return "{"
            case "\\}": return "}"
            case "\\|": return "‖"
            case "<": return "⟨"
            case ">": return "⟩"
            case "(", ")", "[", "]", "|", "/": return token
            default:
                if token.hasPrefix("\\"), let symbol = operators[String(token.dropFirst())] { return symbol }
                throw Problem(message: "「\(token)」不能當作括號")
            }
        }

        private mutating func atom(_ hasLimits: inout Bool) throws -> String {
            guard let token = next() else { throw Problem(message: "公式還沒寫完") }
            if token == "{" { index -= 1; return try group() }
            if token.hasPrefix("\\"), token.count > 1 { return try command(String(token.dropFirst()), &hasLimits) }
            let character = token.first!
            if character.isNumber && character.isASCII || token == "." {
                var number = token
                while let more = peek, more.count == 1, more.first!.isASCII, more.first!.isNumber || more == "." { number += more; index += 1 }
                return number == "." ? "<mo>.</mo>" : "<mn>\(number)</mn>"
            }
            if character == "^" || character == "_" { throw Problem(message: "「\(token)」前面少了內容") }
            if character == "~" { return "<mspace width=\"0.25em\"/>" }
            if character.isLetter {
                return character.isASCII || letters.values.contains(token) ? "<mi>\(token)</mi>" : "<mtext>\(token.xmlEscaped)</mtext>"
            }
            if "()[]|".contains(character) { return "<mo stretchy=\"false\">\(token)</mo>" }
            return "<mo>\((token == "-" ? "−" : token == "*" ? "∗" : token).xmlEscaped)</mo>"
        }

        private mutating func command(_ name: String, _ hasLimits: inout Bool) throws -> String {
            if let letter = letters[name] { return "<mi>\(letter)</mi>" }
            if let symbol = operators[name] { return "<mo stretchy=\"false\">\(symbol.xmlEscaped)</mo>" }
            if let symbol = bigOperators[name] { hasLimits = true; return "<mo largeop=\"true\">\(symbol)</mo>" }
            if let symbol = integrals[name] { return "<mo largeop=\"true\">\(symbol)</mo>" }
            if functions.contains(name) { return "<mi>\(name)</mi><mspace width=\"0.167em\"/>" }
            if let text = limitFunctions[name] { hasLimits = true; return "<mo movablelimits=\"false\">\(text)</mo>" }
            if let width = spaces[name] { return "<mspace width=\"\(width)\"/>" }
            if let accent = accents[name] {
                hasLimits = name == "overbrace"
                return "<mover accent=\"true\">\(try argument("\\" + name))<mo lspace=\"0\" rspace=\"0\" stretchy=\"\(name.count > 5 || accent == "¯")\">\(accent)</mo></mover>"
            }
            if let accent = underAccents[name] {
                hasLimits = name == "underbrace"
                return "<munder>\(try argument("\\" + name))<mo stretchy=\"true\">\(accent)</mo></munder>"
            }
            switch name {
            case "frac", "dfrac", "tfrac", "cfrac":
                let top = try argument("\\" + name)
                return "<mfrac>\(top)\(try argument("\\" + name))</mfrac>"
            case "binom":
                let top = try argument("\\binom")
                return "<mrow><mo>(</mo><mfrac linethickness=\"0\">\(top)\(try argument("\\binom"))</mfrac><mo>)</mo></mrow>"
            case "sqrt":
                guard take("[") else { return "<msqrt>\(try argument("\\sqrt"))</msqrt>" }
                let degree = try row(until: ["]"])
                guard take("]") else { throw Problem(message: "「\\sqrt[」少了「]」") }
                return "<mroot>\(try argument("\\sqrt"))<mrow>\(degree)</mrow></mroot>"
            case "stackrel", "overset":
                let top = try argument("\\" + name)
                return "<mover>\(try argument("\\" + name))\(top)</mover>"
            case "underset":
                let bottom = try argument("\\underset")
                return "<munder>\(try argument("\\underset"))\(bottom)</munder>"
            case "text", "mathrm", "textrm", "mbox", "textbf":
                let text = try plain("\\" + name).xmlEscaped.replacingOccurrences(of: " ", with: "&#xA0;")
                return name == "textbf" ? "<mtext style=\"font-weight:bold\">\(text)</mtext>" : "<mtext>\(text)</mtext>"
            case "operatorname": return "<mi mathvariant=\"normal\">\(try plain("\\operatorname").xmlEscaped)</mi><mo>&#x2061;</mo>"
            case "mathit": return "<mi>\(try plain("\\mathit").xmlEscaped)</mi>"
            case "mathbf", "boldsymbol", "bm", "mathbb", "mathcal", "mathscr", "mathfrak":
                skipSpaces()
                let text = peek == "{" ? try plain("\\" + name) : next() ?? ""
                return "<mi mathvariant=\"normal\">\(styled(text, name).xmlEscaped)</mi>"
            case "left":
                let open = try delimiter("\\left")
                let inside = try row(until: [])
                guard take("\\right") else { throw Problem(message: "「\\left」少了對應的「\\right」") }
                return fenced(open, inside, try delimiter("\\right"))
            case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "middle":
                return "<mo stretchy=\"true\">\(try delimiter("\\" + name).xmlEscaped)</mo>"
            case "begin": return try environment()
            case "not":
                guard let token = next() else { throw Problem(message: "「\\not」後面少了內容") }
                let symbol = token.hasPrefix("\\") ? operators[String(token.dropFirst())] ?? token : token
                return "<mo>\((symbol + "\u{338}").precomposedStringWithCanonicalMapping.xmlEscaped)</mo>"
            case "displaystyle", "textstyle", "scriptstyle", "nonumber", "notag": return ""
            case "{", "}", "%", "$", "#", "&", "_": return "<mo stretchy=\"false\">\(name.xmlEscaped)</mo>"
            case "|": return "<mo stretchy=\"false\">‖</mo>"
            default: throw Problem(message: "不支援「\\\(name)」")
            }
        }

        private func fenced(_ open: String, _ inside: String, _ close: String) -> String {
            func fence(_ text: String) -> String { text.isEmpty ? "" : "<mo stretchy=\"true\" fence=\"true\">\(text.xmlEscaped)</mo>" }
            return "<mrow>\(fence(open))\(inside)\(fence(close))</mrow>"
        }

        private mutating func environment() throws -> String {
            let name = try plain("\\begin")
            guard let fence = fences[name] else { throw Problem(message: "不支援「\\begin{\(name)}」") }
            if name == "array" { _ = try plain("\\begin{array}") } // the alignment of its columns
            var rows: [[String]] = [[]]
            while true {
                rows[rows.count - 1].append("<mtd>\(try row(until: []))</mtd>")
                if take("&") { continue }
                if take("\\\\") { rows.append([]); continue }
                guard take("\\end"), try plain("\\end") == name else { throw Problem(message: "「\\begin{\(name)}」少了對應的「\\end{\(name)}」") }
                break
            }
            if rows.count > 1, rows.last == ["<mtd></mtd>"] { rows.removeLast() }
            let align = name == "cases" ? " columnalign=\"left\" class=\"left\"" : name.hasPrefix("align") ? " displaystyle=\"true\" class=\"align\"" : ""
            let table = "<mtable\(align)>" + rows.map { "<mtr>\($0.joined())</mtr>" }.joined() + "</mtable>"
            return fenced(fence.0, table, fence.1)
        }
    }
}

extension Topic {
    private static let equationProvider = "org.xmind.ui.mathJax"

    /// LaTeX of a formula. Its picture is the topic's image; both apps
    /// need that, Xmind to fall back on.
    public var equation: String? {
        guard image != nil else { return nil }
        return self[extension: Self.equationProvider]?["content"]?.stringValue
    }

    public mutating func setEquation(_ latex: String, imageEntry: String, size: LayoutSize) {
        var picture = TopicImage(src: "xap:" + imageEntry, rawFields: ["isMathJaxImage": .bool(true)])
        picture.align = image?.align
        picture.naturalSize = size
        image = picture
        self[extension: Self.equationProvider] = .object(["content": .string(latex)])
    }

    /// Another picture, or none, in place of a formula.
    public mutating func setImage(_ new: TopicImage?) {
        image = new
        self[extension: Self.equationProvider] = nil
    }

    /// Pictures without a size in the file are as large as they are.
    mutating func readImageSizes(from entries: [String: Data]) {
        updateAll { topic in
            guard let image = topic.image, image.width == nil, image.height == nil else { return }
            topic.image?.naturalSize = image.entryName.flatMap { entries[$0] }.flatMap(TopicImage.naturalSize(of:))
        }
    }
}
