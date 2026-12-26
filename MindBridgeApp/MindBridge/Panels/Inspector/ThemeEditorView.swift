import MindBridgeCore
import SwiftUI

/// Dialog for a colour theme of one's own, kept for all documents.
struct ThemeEditorView: View {
    @State var theme: MapTheme
    /// nil: cancelled.
    let onClose: (MapTheme?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("自己的配色").font(.title2.bold())
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    LabeledContent("名稱") { TextField("名稱", text: $theme.name).labelsHidden().frame(width: 190) }
                    LabeledContent("背景") { well("背景", color(\.backgroundColor)) }
                    LabeledContent("中心主題") { well("中心主題", color(\.centralColor)) }
                    LabeledContent("分支顏色") {
                        Stepper("\(theme.branchColors.count) 種", value: Binding(
                            get: { theme.branchColors.count },
                            set: { count in
                                let more = Themes.classic.branchColors
                                while theme.branchColors.count < count {
                                    theme.branchColors.append(more[theme.branchColors.count % more.count])
                                }
                                theme.branchColors.removeLast(theme.branchColors.count - count)
                            }), in: 2...10)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                        ForEach(theme.branchColors.indices, id: \.self) { index in
                            well("第 \(index + 1) 個分支", Binding(
                                get: { Color(hex: theme.branchColors[index]) ?? .gray },
                                set: { theme.branchColors[index] = $0.hexString ?? theme.branchColors[index] }))
                        }
                    }
                }
                .frame(width: 280)
                LookPreview(theme: nil) { theme.applied(to: $0) }
                    .frame(width: 280, height: 190)
                    .background(Color(hex: theme.backgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.14)))
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { onClose(nil) }.keyboardShortcut(.cancelAction)
                Button("儲存並套用") {
                    theme.name = theme.name.trimmingCharacters(in: .whitespaces)
                    theme.centralTextColor = HexColor.contrastingTextColor(forFill: theme.centralColor)
                    onClose(theme)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(theme.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func well(_ name: String, _ color: Binding<Color>) -> some View {
        ColorPicker(name, selection: color, supportsOpacity: false).labelsHidden()
    }

    private func color(_ path: WritableKeyPath<MapTheme, String>) -> Binding<Color> {
        Binding(get: { Color(hex: theme[keyPath: path]) ?? .white },
                set: { theme[keyPath: path] = $0.hexString ?? theme[keyPath: path] })
    }
}
