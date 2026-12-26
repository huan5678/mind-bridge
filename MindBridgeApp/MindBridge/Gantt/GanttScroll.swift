import SwiftUI
import AppKit

/// What part of the chart is visible. Kept as a day rather than pixels so
/// that zooming or growing the range never makes the content jump.
@MainActor
final class GanttScroller: ObservableObject {
    /// Fractional day number at the left edge of the timeline.
    @Published fileprivate(set) var leadingDay: Double = 0
    /// Vertical offset shared by the table and the timeline.
    @Published fileprivate(set) var top: CGFloat = 0

    /// Visible size of the timeline below its header.
    var viewport: CGSize = .zero
    fileprivate weak var scrollView: GanttScrollSyncing?

    private var autoscrollTimer: Timer?
    private var autoscrollStep: CGSize = .zero
    private var onAutoscroll: (() -> Void)?

    func jump(toLeadingDay day: Double) {
        leadingDay = day
        scrollView?.syncFromScroller()
    }

    func scroll(toLeadingDay day: Double? = nil, top newTop: CGFloat? = nil) {
        scrollView?.animate(toLeadingDay: day ?? leadingDay, top: newTop ?? top)
    }

    /// Scroll just enough to show the row.
    func reveal(row: Int) {
        let rowTop = CGFloat(row) * GanttStyle.rowHeight
        let rowBottom = rowTop + GanttStyle.rowHeight
        guard viewport.height > GanttStyle.rowHeight else { return }
        if rowTop < top {
            scroll(top: rowTop)
        } else if rowBottom > top + viewport.height {
            scroll(top: rowBottom - viewport.height)
        }
    }

    /// Bring a bar into view when none of it is visible.
    func reveal(start: Int, due: Int, dayWidth: CGFloat) {
        let days = Double(viewport.width / dayWidth)
        guard days > 0, Double(due + 1) <= leadingDay
                || Double(start) >= leadingDay + days else { return }
        scroll(toLeadingDay: Double(start) - min(days / 4, 14))
    }

    // MARK: Autoscroll while dragging

    /// Keep scrolling while the pointer rests at an edge of the timeline.
    func autoscroll(at point: CGPoint, vertically: Bool, onScroll: @escaping () -> Void) {
        func step(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            let edge: CGFloat = 24
            if value < edge { return max(-16, (value - edge) / 3) }
            if value > length - edge { return min(16, (value - length + edge) / 3) }
            return 0
        }
        autoscrollStep = CGSize(width: step(point.x, viewport.width),
                                height: vertically ? step(point.y, viewport.height) : 0)
        onAutoscroll = onScroll
        guard autoscrollStep != .zero else { return stopAutoscroll() }
        guard autoscrollTimer == nil else { return }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.scrollView?.scroll(by: self.autoscrollStep)
                self.onAutoscroll?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoscrollTimer = timer
    }

    func stopAutoscroll() {
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
        onAutoscroll = nil
    }
}

@MainActor
private protocol GanttScrollSyncing: AnyObject {
    func syncFromScroller()
    func animate(toLeadingDay day: Double, top: CGFloat)
    func scroll(by step: CGSize)
}

/// Native scrolling (momentum, scrollers, trackpad) for content that draws
/// only its visible part: the content is laid over an empty document and
/// reads the offset from the scroller. One scroll view therefore drives the
/// table and the timeline, which can never drift apart.
struct GanttScrollHost<Content: View>: NSViewRepresentable {
    let scroller: GanttScroller
    let metrics: GanttMetrics
    /// Width of the table and height of the header, which do not scroll.
    let fixedSize: CGSize
    let rowsHeight: CGFloat
    let content: Content

    func makeNSView(context: Context) -> GanttNSScrollView<Content> {
        let view = GanttNSScrollView(scroller: scroller, content: content)
        scroller.scrollView = view
        return view
    }

    func updateNSView(_ view: GanttNSScrollView<Content>, context: Context) {
        view.hosting.rootView = content
        view.metrics = metrics
        if view.fixedSize != fixedSize {
            view.fixedSize = fixedSize
            view.tile()
        }
        view.documentSize = CGSize(width: fixedSize.width + metrics.width,
                                   height: fixedSize.height + rowsHeight)
        view.syncFromScroller()
    }
}

final class GanttNSScrollView<Content: View>: NSScrollView, GanttScrollSyncing {
    let hosting: NSHostingView<Content>
    var metrics = GanttMetrics(firstDay: 0, dayCount: 1, dayWidth: 1)
    var fixedSize: CGSize = .zero
    var documentSize: CGSize = .zero
    private let scroller: GanttScroller
    private var isSyncing = false

    init(scroller: GanttScroller, content: Content) {
        self.scroller = scroller
        hosting = NSHostingView(rootView: content)
        super.init(frame: .zero)
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        documentView = FlippedView()
        hosting.sizingOptions = []
        addSubview(hosting, positioned: .above, relativeTo: contentView)
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(boundsChanged),
            name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // The offset must reach the content on every step, not after the fact.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    override func tile() {
        super.tile()
        hosting.frame = contentView.frame
        // Scrollers span only the parts that scroll.
        if let scroller = verticalScroller {
            scroller.frame.origin.y += fixedSize.height
            scroller.frame.size.height -= fixedSize.height
        }
        if let scroller = horizontalScroller {
            scroller.frame.origin.x += fixedSize.width
            scroller.frame.size.width -= fixedSize.width
        }
        syncFromScroller()
    }

    func syncFromScroller() {
        guard contentView.bounds.width > 0, documentSize.width > 0, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        documentView?.setFrameSize(documentSize)
        let wanted = origin(leadingDay: scroller.leadingDay, top: scroller.top)
        contentView.setBoundsOrigin(wanted.allowed)
        reflectScrolledClipView(contentView)
        if abs(wanted.allowed.x - wanted.asked.x) > 0.5
            || abs(wanted.allowed.y - wanted.asked.y) > 0.5 {
            // Not during a view update.
            DispatchQueue.main.async { [weak self] in self?.boundsChanged() }
        }
    }

    func animate(toLeadingDay day: Double, top: CGFloat) {
        let target = origin(leadingDay: day, top: top).allowed
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window != nil else {
            contentView.scroll(to: target)
            reflectScrolledClipView(contentView)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            contentView.animator().setBoundsOrigin(target)
        } completionHandler: { [weak self] in
            guard let self else { return }
            self.reflectScrolledClipView(self.contentView)
        }
    }

    func scroll(by step: CGSize) {
        var bounds = contentView.bounds
        bounds.origin.x += step.width
        bounds.origin.y += step.height
        contentView.scroll(to: contentView.constrainBoundsRect(bounds).origin)
        reflectScrolledClipView(contentView)
    }

    private func origin(leadingDay: Double, top: CGFloat) -> (asked: CGPoint, allowed: CGPoint) {
        let asked = CGPoint(
            x: CGFloat(leadingDay - Double(metrics.firstDay)) * metrics.dayWidth, y: top)
        let allowed = contentView.constrainBoundsRect(
            CGRect(origin: asked, size: contentView.bounds.size)).origin
        return (asked, allowed)
    }

    @objc private func boundsChanged() {
        guard !isSyncing else { return }
        let origin = contentView.bounds.origin
        let day = Double(metrics.firstDay) + Double(origin.x / metrics.dayWidth)
        if abs(scroller.leadingDay - day) > 1e-6 { scroller.leadingDay = day }
        if scroller.top != origin.y { scroller.top = origin.y }
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}
