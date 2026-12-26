import MindBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Names a style of the user's own.
struct StyleNameView: View {
    let style: MapStyle
    /// nil when cancelled.
    let done: (MapStyle?) -> Void
    @State private var name: String
    @FocusState private var isFocused: Bool

    init(style: MapStyle, done: @escaping (MapStyle?) -> Void) {
        self.style = style
        self.done = done
        _name = State(initialValue: style.name)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("自己的風格").font(.headline)
                Text("外形、線條、字型和配色都會存起來，之後每份檔案都能用。").font(.caption).foregroundStyle(.secondary)
            }
            LookPreview(theme: nil, structure: .logic) { style.applied(to: $0) }
                .frame(maxWidth: .infinity).frame(height: 130)
                .background(Color(hex: style.applied(to: Sheet(title: "", rootTopic: Topic(title: ""))).themeBackgroundColor)
                            ?? Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
            TextField("名稱", text: $name).textFieldStyle(.roundedBorder).focused($isFocused)
            HStack {
                Spacer()
                Button("取消") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("儲存") {
                    var named = style
                    named.name = trimmed
                    done(named)
                }
                .keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { isFocused = true }
    }
}

/// Styles go to and come from Xmind in its .xtheme files.
@MainActor
enum StyleFiles {
    private static let types = [UTType(filenameExtension: "xtheme") ?? .data]

    static func importStyles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.message = "選擇 MindBridge 或 Xmind 匯出的風格檔案（.xtheme）"
        panel.prompt = "匯入"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { add(try MapStyle.read(Data(contentsOf: url))) } catch { NSAlert(error: error).runModal() }
    }

    /// One that is already there is replaced.
    static func add(_ styles: [MapStyle]) {
        Prefs.customStyles = Prefs.customStyles.filter { old in !styles.contains { $0.id == old.id } } + styles
    }

    static func export(_ styles: [MapStyle]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = types
        panel.nameFieldStringValue = styles.count == 1 ? styles[0].name : "我的風格"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try MapStyle.file(styles).write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
}
