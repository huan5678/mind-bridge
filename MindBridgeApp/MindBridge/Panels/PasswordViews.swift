import MindBridgeCore
import SwiftUI

/// Stands in a document window until the file's password is entered.
struct UnlockView: View {
    let document: MindBridgeDocument
    @State private var password = ""
    @State private var problem: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 36)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("這個檔案有密碼保護").font(.title3.weight(.semibold))
            if !document.passwordHint.isEmpty {
                Text("提示：\(document.passwordHint)").foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing: 8) {
                SecureField("密碼", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                    .focused($isFocused)
                    .onSubmit(unlock)
                    .onChange(of: password) { problem = nil }
                Button("打開", action: unlock).keyboardShortcut(.defaultAction).disabled(password.isEmpty)
            }
            .controlSize(.large)
            // Always there, so that nothing jumps.
            Text(problem ?? " ").font(.callout).foregroundStyle(.red)
        }
        .padding(40)
        .frame(minWidth: 900, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { isFocused = true }
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        do {
            try document.unlock(password: password)
        } catch {
            password = ""
            // Clearing the field also clears the message.
            DispatchQueue.main.async { problem = error.localizedDescription; isFocused = true }
        }
    }
}

/// Sets, changes or removes the password of the open file.
struct PasswordView: View {
    @ObservedObject var state: DocumentState
    @Binding var isPresented: Bool
    @State private var password = ""
    @State private var again = ""
    @State private var hint: String
    @FocusState private var isFocused: Bool

    init(state: DocumentState, isPresented: Binding<Bool>) {
        self.state = state
        _isPresented = isPresented
        _hint = State(initialValue: state.workbook.protection?.hint ?? "")
    }

    private var isProtected: Bool { state.workbook.protection != nil }
    private var isReady: Bool { !password.isEmpty && password == again && !revealsPassword }
    private var revealsPassword: Bool { !password.isEmpty && hint.localizedCaseInsensitiveContains(password) }

    private var remark: (text: String, isProblem: Bool) {
        if revealsPassword { return ("提示不能包含密碼，因為不用密碼就看得到提示。", true) }
        if !again.isEmpty, password != again { return ("兩次輸入的密碼不一樣。", true) }
        return ("忘記密碼就打不開這個檔案，沒有辦法救回。", false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isProtected ? "變更密碼" : "設定密碼").font(.headline)
                Text("下次存檔時加密，之後在 MindBridge 或 Xmind 打開都要輸入密碼。").font(.caption).foregroundStyle(.secondary)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow { Text(isProtected ? "新密碼" : "密碼"); SecureField("", text: $password).focused($isFocused).accessibilityLabel("密碼") }
                GridRow { Text("再輸入一次"); SecureField("", text: $again).accessibilityLabel("再輸入一次密碼") }
                GridRow { Text("提示"); TextField("", text: $hint, prompt: Text("可以不填")).accessibilityLabel("密碼提示") }
            }
            .textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: 4) {
                Text(remark.text).foregroundStyle(remark.isProblem ? Color.red : .secondary)
                Text("加密前就存在的舊版本（檔案 › 回復到）不會跟著加密。").foregroundStyle(.secondary)
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if isProtected { Button("移除密碼", role: .destructive) { set(nil) } }
                Spacer()
                Button("取消") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button(isProtected ? "變更" : "設定") { set(FileProtection(password: password, hint: hint)) }
                    .keyboardShortcut(.defaultAction).disabled(!isReady)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { isFocused = true }
    }

    private func set(_ protection: FileProtection?) {
        state.mutate(protection == nil ? "移除密碼" : isProtected ? "變更密碼" : "設定密碼") { $0.protection = protection }
        isPresented = false
    }
}
