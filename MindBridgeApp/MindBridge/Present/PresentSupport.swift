import SwiftUI
import AppKit
import MindBridgeCore

/// Count-down shared by ZEN mode and brainstorming. Runs against an end
/// date, so it stays right when the app is busy or the Mac sleeps.
@MainActor
final class CountdownTimer: ObservableObject {
    @Published private(set) var duration: TimeInterval
    @Published private(set) var remaining: TimeInterval
    @Published private(set) var isRunning = false
    /// Set when the time is up, until dismissed or the timer is reused.
    @Published var isFinished = false

    private var endDate: Date?
    private var ticker: Timer?

    init(minutes: Int) {
        let seconds = TimeInterval(minutes * 60)
        duration = seconds
        remaining = seconds
    }

    deinit { ticker?.invalidate() }

    var minutes: Int { Int(duration / 60) }
    var hasStarted: Bool { isRunning || remaining < duration }

    var clockText: String { Self.clock(remaining.rounded(.up)) }

    /// "m:ss", or "h:mm:ss" from one hour.
    static func clock(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                         : String(format: "%d:%02d", minutes, seconds)
    }

    func set(minutes: Int) {
        duration = TimeInterval(min(max(minutes, 1), 600) * 60)
        reset()
    }

    func toggle() { isRunning ? pause() : start() }

    func start() {
        guard !isRunning else { return }
        if remaining <= 0 { remaining = duration }
        isFinished = false
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        let ticker = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // `.common`: keep counting while a menu is open or a card is dragged.
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
    }

    func pause() {
        guard isRunning, let endDate else { return }
        remaining = max(0, endDate.timeIntervalSinceNow)
        stop()
    }

    func reset() {
        stop()
        remaining = duration
        isFinished = false
    }

    private func stop() {
        ticker?.invalidate()
        ticker = nil
        endDate = nil
        isRunning = false
    }

    func tick(now: Date = Date()) {
        guard let endDate else { return }
        let left = max(0, endDate.timeIntervalSince(now))
        // Publish once a second, not on every tick.
        if left.rounded(.up) != remaining.rounded(.up) || left == 0 { remaining = left }
        if left == 0 {
            stop()
            isFinished = true
            NSSound(named: "Glass")?.play()
        }
    }
}

/// Reports the pointer without taking part in hit testing, so views
/// below keep their clicks and drags. Locations are top-left based.
struct PointerTracker: NSViewRepresentable {
    let onMove: (CGPoint?) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }
    func updateNSView(_ view: TrackingView, context: Context) { view.onMove = onMove }

    final class TrackingView: NSView {
        var onMove: ((CGPoint?) -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                                       .enabledDuringMouseDrag, .inVisibleRect],
                owner: self))
        }

        override func mouseMoved(with event: NSEvent) {
            onMove?(convert(event.locationInWindow, from: nil))
        }
        override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
        override func mouseExited(with event: NSEvent) { onMove?(nil) }
    }
}

/// Asks for a number of minutes (the 自訂 entry of the timer menus).
struct CustomMinutesPopover: View {
    @Binding var isPresented: Bool
    let onSet: (Int) -> Void
    @State private var minutes: Int

    init(minutes: Int, isPresented: Binding<Bool>, onSet: @escaping (Int) -> Void) {
        _isPresented = isPresented
        self.onSet = onSet
        _minutes = State(initialValue: minutes)
    }

    var body: some View {
        HStack(spacing: 8) {
            TextField("分鐘", value: $minutes, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
                .onSubmit(commit)
            Stepper("分鐘", value: $minutes, in: 1...600)
            Button("設定", action: commit)
                .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    private func commit() {
        onSet(min(max(minutes, 1), 600))
        isPresented = false
    }
}
