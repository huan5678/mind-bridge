import SwiftUI
import AppKit
import MindBridgeCore

/// Canvas colour in ZEN mode: the map's own, or one that is easy on the
/// eyes. `DocumentState.derived` applies it, so text colours follow.
enum ZenBackground: String, CaseIterable, Identifiable {
    case map, light, dark, eyeCare

    static let storageKey = "mindbridge.zen.background"
    static var stored: ZenBackground {
        UserDefaults.standard.string(forKey: storageKey).flatMap(ZenBackground.init) ?? .map
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .map: return "圖面原色"
        case .light: return "淺色"
        case .dark: return "深色"
        case .eyeCare: return "護眼"
        }
    }

    /// nil: leave the map's colour.
    var hex: String? {
        switch self {
        case .map: return nil
        case .light: return "#FAFAF9"
        case .dark: return "#1B1D21"
        case .eyeCare: return "#F1EBD9"
        }
    }

    fileprivate var appearance: NSAppearance? {
        self == .map ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua)
    }
}

/// One stay in ZEN mode: what the pill counts, and the focus timer.
@MainActor
final class ZenSession: ObservableObject {
    let timer = CountdownTimer(minutes: 25)
    @Published fileprivate(set) var startTopics: Int
    @Published fileprivate(set) var startCharacters: Int

    init(state: DocumentState) {
        startTopics = state.topicCount
        startCharacters = Self.characters(in: state.sheet)
    }

    static func characters(in sheet: Sheet) -> Int {
        var count = 0
        sheet.rootTopic.walk { count += $0.title.count + ($0.note?.plainText.count ?? 0) }
        return count
    }

    /// Characters added since the session began (deleting takes them off).
    func typed(in state: DocumentState) -> Int {
        max(0, Self.characters(in: state.sheet) - startCharacters)
    }
}

/// Enters and leaves ZEN mode for a document window.
@MainActor
enum ZenModeController {
    private final class Entry {
        let session: ZenSession
        weak var window: NSWindow?
        var enteredFullScreen = false
        var previousAppearance: NSAppearance?
        var observer: NSObjectProtocol?
        init(session: ZenSession) { self.session = session }
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }

    // Weak keys: a closed document takes its session with it.
    private static let entries = NSMapTable<DocumentState, Entry>.weakToStrongObjects()

    static func toggle(window: NSWindow?, state: DocumentState) {
        state.isZen ? exit(state: state) : enter(window: window, state: state)
    }

    static func enter(window: NSWindow?, state: DocumentState) {
        guard !state.isZen else { return }
        let entry = Entry(session: ZenSession(state: state))
        entry.window = window
        entries.setObject(entry, forKey: state)
        state.isZen = true
        guard let window else { return }
        entry.previousAppearance = window.appearance
        window.appearance = ZenBackground.stored.appearance
        if !window.styleMask.contains(.fullScreen) {
            entry.enteredFullScreen = true
            window.toggleFullScreen(nil)
        }
        // Leaving full screen any other way (green button, ⌃⌘F) ends ZEN.
        entry.observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) {
            [weak state] _ in
            MainActor.assumeIsolated {
                if let state { end(state: state, windowIsLeaving: true) }
            }
        }
    }

    static func exit(state: DocumentState) { end(state: state, windowIsLeaving: false) }

    /// `windowIsLeaving`: full screen is already ending, so do not toggle.
    private static func end(state: DocumentState, windowIsLeaving: Bool) {
        guard state.isZen else { return }
        state.isZen = false
        guard let entry = entries.object(forKey: state) else { return }
        entries.removeObject(forKey: state)
        entry.session.timer.reset()
        if let observer = entry.observer { NotificationCenter.default.removeObserver(observer) }
        entry.observer = nil
        guard let window = entry.window else { return }
        window.appearance = entry.previousAppearance
        // A window that was in full screen before stays there.
        if entry.enteredFullScreen, !windowIsLeaving, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
    }

    static func session(for state: DocumentState) -> ZenSession {
        if let entry = entries.object(forKey: state) { return entry.session }
        let entry = Entry(session: ZenSession(state: state))
        entries.setObject(entry, forKey: state)
        return entry.session
    }

    fileprivate static func apply(_ background: ZenBackground, to state: DocumentState) {
        entries.object(forKey: state)?.window?.appearance = background.appearance
    }
}

// MARK: - Overlay

/// Sits over the canvas while `state.isZen`. Only the pill takes clicks.
struct ZenOverlay: View {
    @ObservedObject var state: DocumentState

    var body: some View {
        // The session is created once per stay, outside SwiftUI's storage.
        ZenOverlayContent(state: state, session: ZenModeController.session(for: state))
    }
}

private struct ZenOverlayContent: View {
    @ObservedObject var state: DocumentState
    @ObservedObject var session: ZenSession
    @ObservedObject private var timer: CountdownTimer

    @AppStorage(ZenBackground.storageKey) private var background = ZenBackground.map
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isVisible = true
    @State private var isOverPill = false
    @State private var showsCustom = false
    @State private var hideTask: Task<Void, Never>?

    init(state: DocumentState, session: ZenSession) {
        self.state = state
        self.session = session
        timer = session.timer
    }

    /// Height of the strip at the top that brings the pill back.
    private static let revealHeight: CGFloat = 96

    private var pillShown: Bool { isVisible || isOverPill || showsCustom || voiceOver }

    var body: some View {
        VStack(spacing: 12) {
            pill
                .opacity(pillShown ? 1 : 0)
                .offset(y: pillShown || reduceMotion ? 0 : -8)
                .allowsHitTesting(pillShown)
                .animation(.easeOut(duration: 0.2), value: pillShown)
            if timer.isFinished { banner }
            Spacer(minLength: 0)
        }
        .padding(.top, 16)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PointerTracker { point in
            if let point, point.y < Self.revealHeight { reveal() }
        }.allowsHitTesting(false).accessibilityHidden(true))
        .onAppear { reveal(for: 5) }
        .onDisappear { hideTask?.cancel() }
        .onChange(of: background, initial: true) { _, new in
            ZenModeController.apply(new, to: state)
            state.zenBackground = new.hex
        }
    }

    private func reveal(for seconds: Double = 2.5) {
        if !isVisible { isVisible = true }
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { isVisible = false }
        }
    }

    // MARK: Pill

    private var pill: some View {
        HStack(spacing: 12) {
            counts
            separator
            timerControls
            separator
            backgroundMenu
            separator
            Button { ZenModeController.exit(state: state) } label: {
                Label("離開", systemImage: "arrow.down.right.and.arrow.up.left")
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
            }
            .help("離開 ZEN 專注模式（⌥⌘F）")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 18, style: .circular).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .circular)
            .strokeBorder(.primary.opacity(0.12)))
        .onHover { over in
            isOverPill = over
            if !over { reveal() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("ZEN 專注模式")
    }

    private var separator: some View { Divider().frame(height: 16) }

    private var counts: some View {
        let topics = state.topicCount
        let added = topics - session.startTopics
        return HStack(spacing: 12) {
            Text("\(topics) 個主題" + (added > 0 ? "（＋\(added)）" : ""))
                .help("這張圖的主題數，括號內是這次新增的")
            Text("本次輸入 \(session.typed(in: state)) 字")
                .help("進入 ZEN 後，標題和筆記增加的字數")
        }
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    private var timerControls: some View {
        HStack(spacing: 4) {
            Menu {
                ForEach([15, 25, 45], id: \.self) { minutes in
                    Button("\(minutes) 分鐘") { timer.set(minutes: minutes) }
                }
                Divider()
                Button("自訂…") { showsCustom = true }
            } label: {
                Text(timer.clockText)
                    .monospacedDigit()
                    .frame(minWidth: 44, minHeight: 28)
            }
            .menuStyle(.button)
            .fixedSize()
            .help("設定專注時間")
            .accessibilityLabel("專注時間")
            .accessibilityValue(timer.clockText)
            .popover(isPresented: $showsCustom, arrowEdge: .bottom) {
                CustomMinutesPopover(minutes: timer.minutes, isPresented: $showsCustom) {
                    timer.set(minutes: $0)
                }
            }
            iconButton(timer.isRunning ? "pause.fill" : "play.fill",
                       timer.isRunning ? "暫停計時" : "開始計時") { timer.toggle() }
            iconButton("arrow.counterclockwise", "重設計時") { timer.reset() }
                .disabled(!timer.hasStarted)
                .opacity(timer.hasStarted ? 1 : 0.35)
        }
    }

    private var backgroundMenu: some View {
        Menu {
            Picker("畫布背景", selection: $background) {
                ForEach(ZenBackground.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: background.hex) ?? Color(hex: state.sheet.themeBackgroundColor) ?? .white)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.35)))
                    .frame(width: 12, height: 12)
                Text(background.name)
            }
            .frame(minHeight: 28)
        }
        .menuStyle(.button)
        .fixedSize()
        .help("畫布背景")
        .accessibilityLabel("畫布背景")
        .accessibilityValue(background.name)
    }

    private func iconButton(_ symbol: String, _ help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: Time's up

    private var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "bell")
            Text("專注 \(timer.minutes) 分鐘完成，休息一下吧")
            Button("再來一輪") { timer.start() }
            Button("知道了") { timer.reset() }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)))
        .fixedSize()
        .onAppear { AccessibilityNotification.Announcement("專注時間到").post() }
    }
}
