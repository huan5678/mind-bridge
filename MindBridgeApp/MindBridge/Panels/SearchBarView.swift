import MindBridgeCore
import SwiftUI

/// 搜尋（⌘F）and 取代（⌥⌘F）: text search with stepping, and a filter by
/// labels and markers.
struct SearchBarView: View {
    @ObservedObject var state: DocumentState
    let onClose: () -> Void
    @State private var replacement = ""
    @FocusState private var focus: Field?

    private enum Field { case query, replacement }

    var body: some View {
        VStack(spacing: 6) {
            searchRow
            if state.replaces { replaceRow }
        }
        .buttonStyle(CapsuleIconButtonStyle(width: 24, height: 24))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 1)
        .onAppear { focus = .query }
        .onExitCommand(perform: onClose)
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜尋主題、備註、標籤", text: Binding(
                get: { state.searchQuery },
                set: { if $0 != state.searchQuery { state.searchQuery = $0; state.performSearch() } }))
                .textFieldStyle(.plain)
                .focused($focus, equals: .query)
                .onSubmit { state.nextHit(); focus = .query }
            if !state.searchQuery.isEmpty {
                let count = state.searchHitIds.count
                Text(count == 0 ? "找不到" : "\(state.currentHitIndex + 1) / \(count)")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
                Button { state.previousHit() } label: { Image(systemName: "chevron.up") }
                    .disabled(count == 0).help("上一個（⇧⌘G）").accessibilityLabel("上一個結果")
                Button { state.nextHit() } label: { Image(systemName: "chevron.down") }
                    .disabled(count == 0).help("下一個（⌘G）").accessibilityLabel("下一個結果")
            }
            optionMenu
            filterMenu
            Button(action: onClose) { Image(systemName: "xmark") }
                .help("關閉（Esc）").accessibilityLabel("關閉搜尋")
        }
        .frame(height: 24)
    }

    private var replaceRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
            TextField("取代為", text: $replacement)
                .textFieldStyle(.plain)
                .focused($focus, equals: .replacement)
                .onSubmit { state.replaceCurrentHit(with: replacement); focus = .replacement }
            let count = state.replaceableHitIds.count
            Group {
                Button("取代") { state.replaceCurrentHit(with: replacement) }
                    .help("取代目前這一個，並跳到下一個")
                Button("全部取代（\(count)）") { state.replaceAllHits(with: replacement) }
                    .help("取代所有主題文字；備註和標籤不會變動")
            }
            .disabled(count == 0)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(height: 24)
    }

    private var optionMenu: some View {
        Menu {
            Toggle("取代", isOn: $state.replaces)
            Divider()
            Toggle("區分大小寫", isOn: Binding(
                get: { state.searchesCase }, set: { state.searchesCase = $0; state.performSearch() }))
            Toggle("搜尋所有圖面", isOn: Binding(
                get: { state.searchesAllSheets },
                set: { state.searchesAllSheets = $0; state.performSearch() }))
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(state.searchesCase || state.searchesAllSheets || state.replaces
                         ? Color.accentColor : .primary)
        .help("搜尋選項與取代")
        .accessibilityLabel("搜尋選項")
    }

    private var filterMenu: some View {
        var labels: Set<String> = [], markers: Set<String> = []
        state.sheet.rootTopic.walk { topic in
            labels.formUnion(topic.labels.map(\.title))
            markers.formUnion(topic.markers.map(\.markerId))
        }
        return Menu {
            if labels.isEmpty && markers.isEmpty { Text("這張圖面還沒有標籤或標記") }
            if !labels.isEmpty {
                Section("標籤") {
                    ForEach(labels.sorted(), id: \.self) { item($0, $0, \.labels) }
                }
            }
            if !markers.isEmpty {
                Section("標記") {
                    ForEach(markers.sorted(), id: \.self) { item(MarkerCatalog.name($0), $0, \.markerIds) }
                }
            }
            if !state.filter.isEmpty {
                Divider()
                Toggle("要符合全部條件", isOn: $state.filter.matchAll)
                Button("清除篩選") { state.filter = TopicFilter() }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(state.filter.isEmpty ? .primary : Color.accentColor)
        .help("依標籤或標記篩選，可選多個")
        .accessibilityLabel("篩選")
    }

    private func item(_ name: String, _ value: String,
                      _ key: WritableKeyPath<TopicFilter, Set<String>>) -> some View {
        Toggle(name, isOn: Binding(
            get: { state.filter[keyPath: key].contains(value) },
            set: { isOn in
                if isOn { state.filter[keyPath: key].insert(value) }
                else { state.filter[keyPath: key].remove(value) }
            }))
    }
}
