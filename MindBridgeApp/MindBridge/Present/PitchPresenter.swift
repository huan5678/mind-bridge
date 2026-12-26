import SwiftUI
import AppKit
import MindBridgeCore

// MARK: - Entry point

/// Full-screen presentation of the active sheet.
@MainActor
enum PitchPresenter {
    private static var current: PitchWindowController?

    static var isPresenting: Bool { current != nil }

    /// Present on the screen of the key window, opening on the slide of
    /// `fromTopicId` (nil or the central topic: the cover).
    static func start(state: DocumentState, fromTopicId: String?) {
        stop()
        let owner = NSApp.keyWindow ?? NSApp.mainWindow
        guard let screen = owner?.screen ?? NSScreen.main else { return }
        let show = PitchShow(state: state, fromTopicId: fromTopicId)
        show.onExit = { stop() }
        let controller = PitchWindowController(show: show, screen: screen, owner: owner)
        current = controller
        controller.present()
    }

    static func stop() {
        current?.dismiss()
        current = nil
    }
}

/// Slide change animation.
enum PitchTransition: String, CaseIterable, Identifiable {
    case push, fade, zoom, none

    static let storageKey = "mindbridge.pitch.transition"
    static var stored: PitchTransition {
        UserDefaults.standard.string(forKey: storageKey).flatMap(PitchTransition.init) ?? .push
    }

    var id: String { rawValue }
    var name: String {
        switch self {
        case .push: return "推入"
        case .fade: return "淡化"
        case .zoom: return "縮放"
        case .none: return "無"
        }
    }
}

// MARK: - Show state

/// What is on screen during a presentation, and every way to change it.
@MainActor
final class PitchShow: ObservableObject {
    let renderer: PitchRenderer
    var deck: PitchDeck { renderer.deck }

    @Published private(set) var index: Int
    /// Slide being left, while the transition runs.
    @Published private(set) var leavingIndex: Int?
    /// Counts slide changes; the stage animates towards it.
    @Published private(set) var moveCount = 0
    private(set) var isForward = true

    @Published var theme: PitchTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: PitchTheme.storageKey) }
    }
    @Published var transition: PitchTransition {
        didSet { UserDefaults.standard.set(transition.rawValue, forKey: PitchTransition.storageKey) }
    }
    @Published var showsNotes = false
    @Published var showsGrid = false { didSet { gridIndex = index; updateCursor() } }
    @Published var gridIndex = 0
    /// Set by the grid, for up / down.
    var gridColumns = 4
    @Published var isLaserOn = false { didSet { updateCursor() } }
    @Published private(set) var pointer: CGPoint?
    @Published private(set) var controlsVisible = true
    @Published private(set) var hint: String?
    @Published private(set) var startedAt = Date()
    var isOverControls = false { didSet { updateCursor() } }

    var onExit: () -> Void = {}

    private var hideTask: Task<Void, Never>?
    private var hintTask: Task<Void, Never>?
    private var isCursorHidden = false

    init(state: DocumentState, fromTopicId: String?) {
        renderer = PitchRenderer(state: state)
        index = renderer.deck.slideIndex(forTopic: fromTopicId)
        theme = .stored
        transition = .stored
        if renderer.deck.isEmptyMap {
            hint = "這張心智圖還沒有分支。新增主題後再開始簡報，就會產生投影片。"
        }
    }

    var slide: PitchSlide { deck.slides[index] }

    // MARK: Navigation

    func next() {
        guard index < deck.slides.count - 1 else {
            if !deck.isEmptyMap { flash("已經是最後一張，按 Esc 結束簡報") }
            return
        }
        go(to: index + 1)
    }

    func previous() { go(to: index - 1) }

    func go(to target: Int) {
        guard deck.slides.indices.contains(target), target != index else { return }
        isForward = target > index
        leavingIndex = index
        index = target
        moveCount += 1
        hint = nil
        AccessibilityNotification.Announcement(slide.title).post()
    }

    func finishTransition(_ move: Int) {
        if move == moveCount { leavingIndex = nil }
    }

    func exit() { onExit() }

    func restartClock() { startedAt = Date() }

    private func flash(_ text: String) {
        hint = text
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { self?.hint = nil }
        }
    }

    // MARK: Pointer and controls

    func pointerMoved(to point: CGPoint?) {
        pointer = point
        if point != nil { revealControls(for: 2.5) }
        updateCursor()
    }

    func revealControls(for seconds: Double) {
        if !controlsVisible { controlsVisible = true }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if self.isOverControls || self.showsGrid || NSWorkspace.shared.isVoiceOverEnabled {
                self.revealControls(for: seconds)
            } else {
                self.controlsVisible = false
                if !self.isLaserOn { NSCursor.setHiddenUntilMouseMoves(true) }
            }
        }
    }

    /// The laser dot replaces the pointer, except over the controls.
    private func updateCursor() {
        let hide = isLaserOn && !isOverControls && !showsGrid && pointer != nil
        guard hide != isCursorHidden else { return }
        isCursorHidden = hide
        hide ? NSCursor.hide() : NSCursor.unhide()
    }

    func tearDown() {
        hideTask?.cancel()
        hintTask?.cancel()
        isLaserOn = false
        NSCursor.setHiddenUntilMouseMoves(false)
    }

    // MARK: Keyboard

    /// True when the key was used.
    func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        guard modifiers.isEmpty else { return false }
        if showsGrid, handleGridKey(event) { return true }
        switch event.keyCode {
        case 124, 125, 121, 36, 76: next()                             // → ↓ PgDn ⏎
        case 123, 126, 116, 51: previous()                             // ← ↑ PgUp ⌫
        case 49: event.modifierFlags.contains(.shift) ? previous() : next()
        case 115: go(to: 0)
        case 119: go(to: deck.slides.count - 1)
        case 53: exit()
        default:
            switch Self.letter(event) {
            case "g": showsGrid.toggle()
            case "n": showsNotes.toggle()
            case "l": isLaserOn.toggle()
            case "t": theme = Self.following(theme)
            case "e": transition = Self.following(transition)
            case "r": restartClock()
            default: return false
            }
            revealControls(for: 2.5)
        }
        return true
    }

    private func handleGridKey(_ event: NSEvent) -> Bool {
        let last = deck.slides.count - 1
        switch event.keyCode {
        case 124: gridIndex = min(gridIndex + 1, last)
        case 123: gridIndex = max(gridIndex - 1, 0)
        case 125: gridIndex = min(gridIndex + gridColumns, last)
        case 126: gridIndex = max(gridIndex - gridColumns, 0)
        case 115: gridIndex = 0
        case 119: gridIndex = last
        case 36, 76, 49: pickFromGrid(gridIndex)
        case 53: showsGrid = false
        default: return false
        }
        return true
    }

    func pickFromGrid(_ target: Int) {
        showsGrid = false
        go(to: target)
    }

    private static func following<Choice: CaseIterable & Equatable>(_ value: Choice) -> Choice
        where Choice.AllCases == [Choice] {
        let all = Choice.allCases
        return all[((all.firstIndex(of: value) ?? 0) + 1) % all.count]
    }

    /// The Latin letter of a key. With a Bopomofo or other non-Latin
    /// input source the characters are not letters, so use the position.
    private static func letter(_ event: NSEvent) -> Character? {
        if let character = event.charactersIgnoringModifiers?.lowercased().first,
           character.isASCII, character.isLetter { return character }
        let positions: [UInt16: Character] = [5: "g", 45: "n", 37: "l", 17: "t", 14: "e", 15: "r"]
        return positions[event.keyCode]
    }
}

// MARK: - Window

final class PitchWindow: NSWindow {
    var show: PitchShow?

    // Borderless windows refuse the keyboard by default.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        // Before any focused control sees it: Space always means "next".
        if event.type == .keyDown, show?.handleKey(event) == true { return }
        super.sendEvent(event)
    }

    override func performClose(_ sender: Any?) { show?.exit() }
    override func cancelOperation(_ sender: Any?) { show?.exit() }

    convenience init(show: PitchShow, frame: CGRect) {
        self.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        self.show = show
        title = "簡報"
        isReleasedWhenClosed = false
        hasShadow = false
        backgroundColor = .black
        contentView = NSHostingView(rootView: PitchShowView(show: show))
        setFrame(frame, display: false)
    }
}

@MainActor
private final class PitchWindowController {
    private let show: PitchShow
    private let window: PitchWindow
    private weak var owner: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var activity: NSObjectProtocol?

    /// Above the Dock and the menu bar.
    private static let level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)

    init(show: PitchShow, screen: NSScreen, owner: NSWindow?) {
        self.show = show
        self.owner = owner
        window = PitchWindow(show: show, frame: screen.frame)
        window.level = Self.level
        window.animationBehavior = .none
        // Also over a document window that is itself in full screen.
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
    }

    func present() {
        window.makeKeyAndOrderFront(nil)
        show.restartClock()
        show.revealControls(for: 4)
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Presentation")

        let window = window
        // Step aside when switching to another app, e.g. for a live demo.
        observe(NSApplication.didResignActiveNotification) { window.level = .normal }
        observe(NSApplication.didBecomeActiveNotification) {
            window.level = Self.level
            window.makeKeyAndOrderFront(nil)
        }
        observe(NSApplication.didChangeScreenParametersNotification) {
            if let screen = window.screen ?? NSScreen.main { window.setFrame(screen.frame, display: true) }
        }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
        observers.append(NotificationCenter.default.addObserver(
            forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated(action) })
    }

    func dismiss() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        show.tearDown()
        window.show = nil
        window.orderOut(nil)
        window.close()
        owner?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Views

/// One slide, drawn by the renderer at whatever size it gets.
struct PitchSlideView: View, Equatable {
    let renderer: PitchRenderer
    let slide: PitchSlide
    let theme: PitchTheme

    static func == (a: PitchSlideView, b: PitchSlideView) -> Bool {
        a.renderer === b.renderer && a.slide.id == b.slide.id && a.theme == b.theme
    }

    var body: some View {
        Canvas(opaque: true) { context, size in
            context.withCGContext { renderer.draw(slide, theme: theme, in: $0, size: size) }
        }
        .accessibilityElement()
        .accessibilityLabel("第 \(slide.id + 1) 張，\(slide.spokenText)")
    }
}

struct PitchShowView: View {
    @ObservedObject var show: PitchShow

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                PitchStage(show: show)
                    .overlay(alignment: .bottom) {
                        if show.slide.layout != .cover { PitchProgressBar(show: show) }
                    }
                if show.showsNotes { PitchNotesStrip(slide: show.slide) }
            }
            if show.isLaserOn, !show.showsGrid, !show.isOverControls, let pointer = show.pointer {
                Circle()
                    .fill(Color(red: 0.92, green: 0.11, blue: 0.14))
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    .frame(width: 18, height: 18)
                    .position(pointer)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 12) {
                Spacer()
                if let hint = show.hint {
                    Text(hint)
                        .font(.body)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(PitchChrome())
                }
                PitchControlBar(show: show)
                    .opacity(show.controlsVisible ? 1 : 0)
                    .allowsHitTesting(show.controlsVisible)
                    .animation(.easeOut(duration: 0.2), value: show.controlsVisible)
            }
            .padding(.bottom, show.showsNotes ? PitchNotesStrip.height + 24 : 32)
            .environment(\.colorScheme, .dark)
            if show.showsGrid { PitchGrid(show: show) }
        }
        .background(PointerTracker { show.pointerMoved(to: $0) }.accessibilityHidden(true))
        .ignoresSafeArea()
    }
}

/// Background of everything that floats over the slides.
private struct PitchChrome: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(white: 0.13))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.14)))
    }
}

/// The current slide and, during a transition, the one before it.
private struct PitchStage: View {
    @ObservedObject var show: PitchShow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Follows `show.moveCount` with animation: the fraction in between
    /// is the progress of the transition.
    @State private var settledCount: CGFloat = 0

    private var transition: PitchTransition {
        reduceMotion && show.transition != .none ? .fade : show.transition
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let leaving = show.leavingIndex {
                    slideView(leaving, isEntering: false, width: geometry.size.width)
                        .accessibilityHidden(true)
                }
                slideView(show.index, isEntering: true, width: geometry.size.width)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture { show.next() }
        .accessibilityAction(named: "下一張") { show.next() }
        .accessibilityAction(named: "上一張") { show.previous() }
        .onChange(of: show.moveCount) { _, move in
            guard transition != .none else {
                settledCount = CGFloat(move)
                show.finishTransition(move)
                return
            }
            withAnimation(.easeInOut(duration: transition == .fade ? 0.25 : 0.4)) {
                settledCount = CGFloat(move)
            } completion: {
                show.finishTransition(move)
            }
        }
    }

    private func slideView(_ index: Int, isEntering: Bool, width: CGFloat) -> some View {
        PitchSlideView(renderer: show.renderer, slide: show.deck.slides[index], theme: show.theme)
            .equatable()
            .modifier(PitchMotion(settled: settledCount, move: CGFloat(show.moveCount),
                                  transition: transition, isEntering: isEntering,
                                  direction: show.isForward ? 1 : -1, width: width))
            .id(index)
    }
}

private struct PitchMotion: ViewModifier, Animatable {
    var settled: CGFloat
    let move: CGFloat
    let transition: PitchTransition
    let isEntering: Bool
    let direction: CGFloat
    let width: CGFloat

    var animatableData: CGFloat {
        get { settled }
        set { settled = newValue }
    }

    private var progress: CGFloat { min(max(settled - move + 1, 0), 1) }

    /// Settles from slightly larger, so the slide always covers the stage.
    private var scale: CGFloat {
        transition == .zoom && isEntering ? 1.12 - 0.12 * progress : 1
    }

    private var offset: CGFloat {
        guard transition == .push else { return 0 }
        return direction * width * (isEntering ? 1 - progress : -progress)
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .offset(x: offset)
            // The old slide stays opaque below, so nothing flashes through.
            .opacity(isEntering && (transition == .fade || transition == .zoom) ? progress : 1)
    }
}

/// One segment per part of the talk, as long as its number of slides.
private struct PitchProgressBar: View {
    @ObservedObject var show: PitchShow

    var body: some View {
        let ink = Color(nsColor: show.renderer.palette(show.slide, theme: show.theme).ink.nsColor)
        let slides = show.deck.slides
        Canvas { context, size in
            let step = size.width / CGFloat(slides.count)
            var start = 0
            while start < slides.count {
                var end = start + 1
                while end < slides.count, slides[end].sectionIndex == slides[start].sectionIndex { end += 1 }
                let gap: CGFloat = end < slides.count ? 3 : 0
                let part = CGRect(x: CGFloat(start) * step, y: 0,
                                  width: CGFloat(end - start) * step - gap, height: size.height)
                context.fill(Path(part), with: .color(ink.opacity(0.14)))
                let done = min(max(CGFloat(show.index + 1) * step - part.minX, 0), part.width)
                context.fill(Path(CGRect(x: part.minX, y: 0, width: done, height: size.height)),
                             with: .color(ink.opacity(0.55)))
                start = end
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("進度")
        .accessibilityValue("第 \(show.index + 1) 張，共 \(slides.count) 張")
    }
}

private struct PitchNotesStrip: View {
    static let height: CGFloat = 176
    let slide: PitchSlide

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if slide.notes.isEmpty {
                    Text("這張投影片的主題沒有筆記")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(slide.notes.enumerated()), id: \.offset) { _, note in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(note.text)
                            .font(.system(size: 18))
                            .lineSpacing(4)
                    }
                }
            }
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .id(slide.id) // Start at the top on every slide.
        .frame(height: Self.height)
        .background(Color(white: 0.1))
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("演講備註")
    }
}

// MARK: Control bar

private struct PitchControlBar: View {
    @ObservedObject var show: PitchShow

    var body: some View {
        HStack(spacing: 4) {
            button("chevron.left", "上一張（←）", disabled: show.index == 0) { show.previous() }
            Text("\(show.index + 1) / \(show.deck.slides.count)")
                .monospacedDigit()
                .frame(minWidth: 56)
                .accessibilityLabel("第 \(show.index + 1) 張，共 \(show.deck.slides.count) 張")
            button("chevron.right", "下一張（→ 或空白鍵）",
                   disabled: show.index == show.deck.slides.count - 1) { show.next() }
            separator
            button("square.grid.2x2", "投影片總覽（G）", active: show.showsGrid) { show.showsGrid.toggle() }
            button("note.text", "演講備註（N）", active: show.showsNotes) { show.showsNotes.toggle() }
            button("cursorarrow.rays", "雷射筆（L）", active: show.isLaserOn) { show.isLaserOn.toggle() }
            separator
            menu("paintpalette", "投影片配色（T）", selection: $show.theme, name: \.name)
            menu("square.stack.3d.forward.dottedline", "轉場效果（E）", selection: $show.transition,
                 name: \.name)
            separator
            Button { show.restartClock() } label: {
                TimelineView(.periodic(from: show.startedAt, by: 1)) { timeline in
                    Text(CountdownTimer.clock(timeline.date.timeIntervalSince(show.startedAt)))
                        .monospacedDigit()
                        .frame(minWidth: 48, minHeight: 28)
                        .contentShape(Rectangle())
                }
            }
            .help("已用時間，點按重新計時（R）")
            .accessibilityLabel("重新計時")
            separator
            button("xmark", "結束簡報（Esc）") { show.exit() }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
        .background(PitchChrome())
        .onHover { show.isOverControls = $0 }
    }

    private var separator: some View {
        Divider().frame(height: 18).padding(.horizontal, 4)
    }

    private func button(_ symbol: String, _ help: String, active: Bool = false,
                        disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 28)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(.white.opacity(active ? 0.22 : 0)))
                .contentShape(Rectangle())
        }
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func menu<Choice: CaseIterable & Identifiable & Hashable>(
        _ symbol: String, _ help: String, selection: Binding<Choice>,
        name: KeyPath<Choice, String>) -> some View where Choice.AllCases == [Choice] {
        Menu {
            Picker(help, selection: selection) {
                ForEach(Choice.allCases) { Text($0[keyPath: name]).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(selection.wrappedValue[keyPath: name])
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .frame(minHeight: 28)
        .padding(.horizontal, 6)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(selection.wrappedValue[keyPath: name])
    }
}

// MARK: Slide grid

private struct PitchGrid: View {
    @ObservedObject var show: PitchShow

    var body: some View {
        GeometryReader { geometry in
            let columns = min(max(Int(geometry.size.width / 320), 2), 6)
            VStack(spacing: 0) {
                HStack {
                    Text("投影片總覽").font(.title2.weight(.semibold))
                    Text("\(show.deck.slides.count) 張").foregroundStyle(.secondary)
                    Spacer()
                    Button("關閉") { show.showsGrid = false }
                        .help("關閉總覽（Esc 或 G）")
                }
                .padding(.horizontal, 40)
                .padding(.top, 40)
                .padding(.bottom, 16)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24),
                                                 count: columns), spacing: 24) {
                            ForEach(show.deck.slides) { thumbnail($0).id($0.id) }
                        }
                        .padding(.horizontal, 40)
                        .padding(.vertical, 8)
                        .padding(.bottom, 40)
                    }
                    .onChange(of: show.gridIndex, initial: true) { _, index in
                        proxy.scrollTo(index)
                    }
                }
            }
            .onChange(of: columns, initial: true) { _, count in show.gridColumns = count }
        }
        .background(Color(white: 0.11))
        .environment(\.colorScheme, .dark)
    }

    private func thumbnail(_ slide: PitchSlide) -> some View {
        let isSelected = slide.id == show.gridIndex
        return Button { show.pickFromGrid(slide.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                PitchSlideView(renderer: show.renderer, slide: slide, theme: show.theme)
                    .equatable()
                    .aspectRatio(PitchDeck.canvas.width / PitchDeck.canvas.height, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(4)
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3))
                HStack(spacing: 8) {
                    Text("\(slide.id + 1)").monospacedDigit().foregroundStyle(.secondary)
                    Text(slide.title).lineLimit(1)
                    Spacer(minLength: 0)
                    if slide.id == show.index {
                        Text("目前").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13))
                .padding(.horizontal, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(slide.title)
        .accessibilityLabel("第 \(slide.id + 1) 張，\(slide.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
