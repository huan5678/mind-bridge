import MindBridgeCore
import SwiftUI

/// 範本: pick a ready-made map; it opens as a new document.
struct TemplatePickerView: View {
    let onPick: (Workbook) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var category = "全部"
    @State private var picked = MapTemplate.all[0].id

    private var shown: [MapTemplate] {
        category == "全部" ? MapTemplate.all : MapTemplate.all.filter { $0.category == category }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("範本").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            HStack(spacing: 0) {
                List(selection: Binding(get: { category }, set: { category = $0 ?? "全部" })) {
                    ForEach(["全部"] + MapTemplate.categories, id: \.self) { Text($0).tag($0) }
                }
                .listStyle(.sidebar)
                .frame(width: 130)
                Divider()
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 3),
                              spacing: 16) {
                        ForEach(shown) { card($0) }
                    }
                    .padding(16)
                }
            }
            Divider()
            HStack {
                Text("範本會開成一份新的心智圖。").foregroundStyle(.secondary)
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("建立", action: create).keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 780, height: 540)
        .onChange(of: category) { picked = shown.first?.id ?? picked }
    }

    private func card(_ template: MapTemplate) -> some View {
        let isPicked = picked == template.id
        return VStack(spacing: 6) {
            TemplatePreview(template: template)
                .frame(height: 118)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isPicked ? Color.accentColor : Color.primary.opacity(0.14),
                                  lineWidth: isPicked ? 2.5 : 1))
            Text(template.name).fontWeight(isPicked ? .semibold : .regular)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if picked == template.id, NSApp.currentEvent?.clickCount == 2 { create() }
            picked = template.id
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(template.name)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { picked = template.id }
    }

    private func create() {
        guard let template = MapTemplate.all.first(where: { $0.id == picked }) else { return }
        dismiss()
        onPick(template.makeWorkbook())
    }
}

/// The template drawn as it will open.
private struct TemplatePreview: View {
    let sheet: Sheet
    let picture: MapSnapshotView

    @MainActor private static var cache: [String: Sheet] = [:]

    init(template: MapTemplate) {
        let sheet = Self.cache[template.id] ?? template.makeSheet()
        Self.cache[template.id] = sheet
        self.sheet = sheet
        picture = MapSnapshotView(sheet: sheet, entries: [:], margin: 24)
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / picture.size.width,
                            geometry.size.height / picture.size.height)
            picture.scaleEffect(scale)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .background(MapSnapshotView.themeBackground(sheet))
    }
}
