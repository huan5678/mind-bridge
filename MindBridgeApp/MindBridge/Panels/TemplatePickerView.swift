// TemplatePickerView.swift — 新建文件範本選擇（sheet 呈現）
//
// 六張卡片：空白 / 心智圖 / 邏輯圖 / 組織圖 / 魚骨圖 / 專案規劃。
// 點選卡片後按「建立」（或雙擊卡片）呼叫 onPick(Workbook) 並關閉。
//
// TODO-VERIFY（核心擴充中，以下為假設 API）：
// - Templates.workbook(for:) -> Workbook，參數型別的 case 名稱假設為
//   .blank / .mindMap / .logic / .orgChart / .fishbone / .project
//   （以 implicit member 呼叫，不假設參數型別名稱）

import SwiftUI
import MindBridgeCore

struct TemplatePickerView: View {
    let onPick: (Workbook) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedId = "mindMap"

    private struct TemplateDescriptor: Identifiable {
        let id: String
        let name: String
        let description: String
        let icon: String
        let makeWorkbook: () -> Workbook
    }

    private static let templates: [TemplateDescriptor] = [
        TemplateDescriptor(id: "blank", name: "空白",
                           description: "只有中心主題，自由發揮。",
                           icon: "doc",
                           makeWorkbook: { DocumentTemplate.blank.makeWorkbook() }),
        TemplateDescriptor(id: "mindMap", name: "心智圖",
                           description: "左右展開＋彩虹分支，通用思考。",
                           icon: "brain",
                           makeWorkbook: { DocumentTemplate.mindMap.makeWorkbook() }),
        TemplateDescriptor(id: "logic", name: "邏輯圖",
                           description: "向右展開，適合大綱與拆解。",
                           icon: "list.bullet.indent",
                           makeWorkbook: { DocumentTemplate.logic.makeWorkbook() }),
        TemplateDescriptor(id: "orgChart", name: "組織圖",
                           description: "向下階層，適合組織與分類。",
                           icon: "person.3.sequence",
                           makeWorkbook: { DocumentTemplate.orgChart.makeWorkbook() }),
        TemplateDescriptor(id: "fishbone", name: "魚骨圖",
                           description: "因果分析，分支斜向主骨。",
                           icon: "fish",
                           makeWorkbook: { DocumentTemplate.fishbone.makeWorkbook() }),
        TemplateDescriptor(id: "project", name: "專案規劃",
                           description: "預填目標 / 時程 / 資源 / 風險分支。",
                           icon: "folder.badge.gearshape",
                           makeWorkbook: { DocumentTemplate.project.makeWorkbook() }),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("新建文件")
                    .font(.title2.bold())
                Text("選擇範本開始，或從空白自由發揮。")
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                GridItem(.flexible())], spacing: 12) {
                ForEach(Self.templates) { template in
                    card(template)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("建立") { pickSelected() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 640)
    }

    private func card(_ template: TemplateDescriptor) -> some View {
        let isSelected = selectedId == template.id
        return VStack(alignment: .leading, spacing: 8) {
            miniDiagram(for: template.id)
                .frame(height: 64)
                .frame(maxWidth: .infinity)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 6) {
                Image(systemName: template.icon)
                    .foregroundStyle(Color.accentColor)
                Text(template.name)
                    .font(.headline)
            }
            Text(template.description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.15),
                          lineWidth: isSelected ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { selectedId = template.id }
        .onTapGesture(count: 2) {
            selectedId = template.id
            pickSelected()
        }
    }

    private func pickSelected() {
        guard let template = Self.templates.first(where: { $0.id == selectedId }) else { return }
        onPick(template.makeWorkbook())
        dismiss()
    }

    // MARK: - 卡片小示意圖（純形狀，不依賴核心資料）

    @ViewBuilder
    private func miniDiagram(for id: String) -> some View {
        switch id {
        case "blank":
            nodePill(width: 52, color: .purple)
        case "logic":
            HStack(spacing: 10) {
                nodePill(width: 36, color: .purple)
                VStack(alignment: .leading, spacing: 6) {
                    nodePill(width: 44, color: .blue)
                    nodePill(width: 36, color: .teal)
                    nodePill(width: 48, color: .pink)
                }
            }
        case "orgChart":
            VStack(spacing: 8) {
                nodePill(width: 44, color: .purple)
                HStack(spacing: 8) {
                    nodePill(width: 34, color: .blue)
                    nodePill(width: 34, color: .teal)
                    nodePill(width: 34, color: .orange)
                }
            }
        case "fishbone":
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: 8, y: 32))
                    path.addLine(to: CGPoint(x: 120, y: 32))
                    path.move(to: CGPoint(x: 36, y: 32))
                    path.addLine(to: CGPoint(x: 20, y: 10))
                    path.move(to: CGPoint(x: 68, y: 32))
                    path.addLine(to: CGPoint(x: 52, y: 54))
                    path.move(to: CGPoint(x: 96, y: 32))
                    path.addLine(to: CGPoint(x: 80, y: 10))
                }
                .stroke(Color.secondary, lineWidth: 2)
                nodePill(width: 40, color: .purple)
                    .offset(x: 52)
            }
            .frame(width: 150)
        case "project":
            HStack(spacing: 10) {
                nodePill(width: 40, color: .purple)
                VStack(alignment: .leading, spacing: 5) {
                    nodePill(width: 52, color: .green)
                    nodePill(width: 44, color: .orange)
                    nodePill(width: 48, color: .red)
                    nodePill(width: 38, color: .blue)
                }
            }
        default: // mindMap
            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 6) {
                    nodePill(width: 38, color: .cyan)
                    nodePill(width: 44, color: .pink)
                }
                nodePill(width: 44, color: .purple)
                VStack(alignment: .leading, spacing: 6) {
                    nodePill(width: 42, color: .orange)
                    nodePill(width: 36, color: .green)
                }
            }
        }
    }

    private func nodePill(width: CGFloat, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(color.opacity(0.75))
            .frame(width: width, height: 14)
    }
}
