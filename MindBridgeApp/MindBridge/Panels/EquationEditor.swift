import MindBridgeCore
import SwiftUI

/// Write a formula in LaTeX, with a picture of it as you type.
struct EquationEditor: View {
    @ObservedObject var state: DocumentState
    let topicId: String
    @Binding var isPresented: Bool

    @State private var latex: String
    @State private var picture: (latex: String, picture: EquationRenderer.Picture)?
    @State private var problem: String?
    @State private var renderer = EquationRenderer()
    @FocusState private var isFocused: Bool
    private let isNew: Bool

    /// Stands for what is still to be filled in.
    private static let blank = "▢"
    private static let snippets: [(label: String, name: String, latex: String)] = [
        ("a⁄b", "分數", #"\frac{▢}{▢}"#), ("x²", "上標", "^{▢}"), ("x₁", "下標", "_{▢}"), ("√", "根號", #"\sqrt{▢}"#),
        ("∑", "求和", #"\sum_{▢}^{▢} "#), ("∏", "連乘", #"\prod_{▢}^{▢} "#), ("∫", "積分", #"\int_{▢}^{▢} ▢ \,dx"#),
        ("lim", "極限", #"\lim_{▢ \to ▢} "#), ("(  )", "會變高的括號", #"\left( ▢ \right)"#), ("x⃗", "向量", #"\vec{▢}"#),
        ("[⋯]", "矩陣", #"\begin{bmatrix} ▢ & ▢ \\ ▢ & ▢ \end{bmatrix}"#), ("{ ⋮", "分段函數", #"\begin{cases} ▢ & ▢ \\ ▢ & ▢ \end{cases}"#),
        ("文字", "文字", #"\text{▢}"#),
    ]
    private static let greek = ["alpha", "beta", "gamma", "delta", "epsilon", "theta", "lambda", "mu", "pi", "rho", "sigma",
                                "tau", "phi", "chi", "psi", "omega", "Gamma", "Delta", "Theta", "Lambda", "Pi", "Sigma", "Phi", "Omega"]
    private static let symbols = ["pm", "times", "div", "cdot", "leq", "geq", "neq", "approx", "equiv", "infty", "partial", "nabla",
                                  "in", "subset", "cup", "cap", "forall", "exists", "to", "Rightarrow", "Leftrightarrow", "therefore"]

    init(state: DocumentState, topicId: String, isPresented: Binding<Bool>) {
        self.state = state
        self.topicId = topicId
        _isPresented = isPresented
        let old = state.topic(topicId)?.equation
        isNew = old == nil
        _latex = State(initialValue: old ?? "")
    }

    private var isReady: Bool { picture?.latex == latex && problem == nil && !latex.contains(Self.blank) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("數學公式").font(.headline)
                Text("用 LaTeX 語法輸入，或按下方按鈕插入，再把 ▢ 換成內容。").font(.caption).foregroundStyle(.secondary)
            }
            preview
            palette
            TextEditor(text: $latex)
                .font(.system(size: 14, design: .monospaced))
                .focused($isFocused)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 84)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.15)))
                .accessibilityLabel("LaTeX 公式")
            HStack {
                if !isNew { Button("移除公式", role: .destructive) { state.removeImage(topicId: topicId); isPresented = false } }
                Spacer()
                Button("取消") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button(isNew ? "插入" : "更新") { confirm() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isReady)
                    .help("⌘Return")
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { isFocused = true }
        .task(id: latex) { await render() }
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04))
            if let picture, let image = NSImage(data: picture.picture.svg) {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
                    .frame(maxWidth: picture.picture.size.width * 1.4, maxHeight: min(picture.picture.size.height * 1.4, 120))
                    .opacity(problem == nil ? 1 : 0.3)
                    .padding(10)
                    .accessibilityLabel("公式預覽")
            }
            if let problem, !latex.isEmpty {
                Text(problem).font(.callout).foregroundStyle(.red)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.background, in: Capsule())
            }
        }
        .frame(height: 140)
    }

    private var palette: some View {
        HStack(spacing: 5) {
            ForEach(Self.snippets, id: \.name) { snippet in
                Button { insert(snippet.latex) } label: {
                    Text(snippet.label).font(.system(size: 13)).frame(maxWidth: .infinity, minHeight: 24)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(snippet.name)
                .accessibilityLabel(snippet.name)
            }
            symbolMenu("αβγ", "希臘字母", Self.greek)
            symbolMenu("±≤∞", "符號", Self.symbols)
        }
    }

    private func symbolMenu(_ label: String, _ name: String, _ commands: [String]) -> some View {
        Menu(label) {
            ForEach(commands, id: \.self) { command in
                Button("\(MathML.symbol(command) ?? "")　\\\(command)") { insert("\\\(command) ") }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(name)
        .accessibilityLabel(name)
    }

    /// At the cursor, with the first blank selected.
    private func insert(_ snippet: String) {
        guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isEditable else {
            latex += snippet
            return
        }
        let range = editor.selectedRange()
        let selected = (editor.string as NSString).substring(with: range)
        var text = snippet
        if !selected.isEmpty, let blank = text.range(of: Self.blank) { text.replaceSubrange(blank, with: selected) }
        editor.insertText(text, replacementRange: range)
        let blank = (text as NSString).range(of: Self.blank)
        if blank.location != NSNotFound { editor.setSelectedRange(NSRange(location: range.location + blank.location, length: blank.length)) }
    }

    private func render() async {
        let wanted = latex
        guard !wanted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { picture = nil; problem = nil; return }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        do {
            let new = try await renderer.render(wanted, fontSize: state.styles[topicId].fontSize * 1.25)
            guard wanted == latex else { return }
            picture = (wanted, new)
            problem = nil
        } catch is CancellationError {
        } catch {
            if wanted == latex { problem = error.localizedDescription }
        }
    }

    private func confirm() {
        guard isReady, let picture else { return }
        state.setEquation(picture.latex, picture.picture, topicId: topicId)
        isPresented = false
    }
}

extension DocumentState {
    func editEquation() {
        guard selectedTopicId != nil else { return }
        NotificationCenter.default.post(name: .mindBridgeShow, object: self, userInfo: ["sheet": DocumentSheet.equation])
    }

    func setEquation(_ latex: String, _ picture: EquationRenderer.Picture, topicId: String) {
        let name = "resources/\(Topic.makeId()).svg", index = activeSheetIndex
        mutate(topic(topicId)?.equation == nil ? "插入公式" : "編輯公式") { workbook in
            workbook.extraEntries[name] = picture.svg
            workbook.sheets[index].rootTopic.update(id: topicId) {
                $0.setEquation(latex, imageEntry: name, size: picture.size)
            }
        }
    }

    func removeImage(topicId: String) {
        mutateSheet(topic(topicId)?.equation == nil ? "移除圖片" : "移除公式") { sheet in
            sheet.rootTopic.update(id: topicId) { $0.setImage(nil) }
        }
    }
}
