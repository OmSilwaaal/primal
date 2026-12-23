import SwiftUI
import UIKit

// MARK: - Turning pages by swiping
//
// A sideways drag moves the page with the finger and brings its neighbour in beside it; letting go settles on one of
// them at the finger's own speed. It starts anywhere on a page, except where a sideways swipe already means something:
// the Data wheel, the map and its chips, Home's dates, and anything else that scrolls sideways. There, and everywhere
// else, a swipe in from the very edge of the screen still turns the page.

/// Where the pages are, in pages (0 = Home … 4 = Profile). Only `PageSlide` reads it, so following the finger moves
/// two pages without redrawing them.
@MainActor @Observable final class PagePager {
    /// Pages are being dragged, or are gliding to where they'll rest.
    private(set) var moving = false { didSet { if moving != oldValue { changed?(moving) } } }
    @ObservationIgnored var changed: ((Bool) -> Void)?
    /// A little quicker to settle than the Data wheel: a page has further to travel.
    let physics = WheelPhysics(omega: 13)
    /// The page the glide is heading for is a few points away: what was waiting for it can be built.
    @ObservationIgnored var arriving: (() -> Void)?
    /// It has arrived.
    @ObservationIgnored var arrived: (() -> Void)?
    @ObservationIgnored private var releasedTo: Double?
    @ObservationIgnored private var start = 0.0

    init() {
        physics.onFrame = { [weak self] p in
            guard let self, let end = self.releasedTo else { return }
            if abs(p - end) < 0.015 { self.arriving?() }
            if abs(p - end) < 0.002 { self.settle() }
        }
    }

    /// `page` is where the app is now; mid-glide the pages are picked up from where they are.
    func grab(page: Int) {
        if moving { start = physics.grab() } else {
            physics.jump(to: Double(page))
            start = physics.grab()
        }
        releasedTo = nil
        moving = true
    }

    /// `moved` in pages; it gives less and less past the first and last page.
    func follow(_ moved: Double, page: Int, last: Int) {
        var p = min(Double(page) + 1, max(Double(page) - 1, start + moved))
        if p < 0 { p = -0.18 * (1 - exp(p / 0.25)) }
        let over = p - Double(last)
        if over > 0 { p = Double(last) + 0.18 * (1 - exp(-over / 0.25)) }
        physics.follow(p)
    }

    func release(to page: Int, velocity: Double, instant: Bool) {
        releasedTo = Double(page)
        physics.release(to: Double(page), velocity: velocity, instant: instant)
    }

    /// A tab was tapped mid-glide: the pages stop where they are and the tap's own cross-fade takes over.
    func cancel() { if moving { settle() } }

    private func settle() {
        releasedTo = nil
        physics.stop()
        moving = false
        arrived?()
    }
}

/// Puts one page in its place while pages are being swiped. At rest only the selected one shows.
struct PageSlide: ViewModifier {
    let pager: PagePager
    let index: Int
    let selected: Bool
    let width: CGFloat
    /// During the tour the pages fade themselves (its overlay is on top, so there's no clean picture to fade).
    var fades = false
    /// Being drawn ahead of time: there, but too faint to see.
    var faint = false
    @Environment(\.layoutDirection) private var direction

    func body(content: Content) -> some View {
        let away = pager.moving ? Double(index) - pager.physics.position : 0
        let shown = pager.moving ? abs(away) < 1 : selected
        content
            // Only the drawing moves: nothing inside is told its place changed, so nothing is laid out or lit again.
            .modifier(Sideways(x: abs(away) < 1 ? away * width * (direction == .rightToLeft ? -1 : 1) : 0).ignoredByLayout())
            // Otherwise a tapped tab changes at once, under `PageCover`'s fading picture of the old page.
            .animation(fades && !pager.moving ? Motion.small : nil) { $0.opacity(shown ? 1 : faint ? 0.004 : 0) }
    }
}

private struct Sideways: GeometryEffect {
    let x: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: x, y: 0)) }
}

/// Comes in with a swipe where Map or Scan will be, and fades into it once it's built.
struct PagePlaceholder: View {
    let tab: AppTab

    var body: some View {
        Group {
            if tab == .map {
                Image(LineArt.barn.rawValue).resizable().scaledToFit().frame(width: 130)
            } else {
                // The scanner's own corners.
                Image(systemName: "viewfinder").resizable().scaledToFit().fontWeight(.ultraLight).frame(width: 120)
            }
        }
        .foregroundColor(Mono.text)
        .opacity(0.45)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

extension View {
    /// Sideways swipes here are this view's own (the Data wheel, the map): they don't turn the page.
    func ownsSidewaysSwipes() -> some View { background { SidewaysOwner() } }
}

private struct SidewaysOwner: UIViewRepresentable {
    @Environment(\.page) private var page

    final class Marker: UIView { var on = true }
    /// Every marked area on screen. Weak, so they go with their views.
    @MainActor static let all = NSHashTable<Marker>.weakObjects()

    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        Self.all.add(view)
        return view
    }
    func updateUIView(_ view: Marker, context: Context) { view.on = page?.front ?? true }

    @MainActor static func contains(_ point: CGPoint, in window: UIWindow) -> Bool {
        all.allObjects.contains { $0.on && $0.window === window && $0.convert($0.bounds, to: window).contains(point) }
    }
}

/// The swipe itself: a system pan on the app's own view, so it can tell a sideways swipe from a scroll before either
/// starts, and sheets and pushed screens (which have views of their own) never see it.
struct PageSwipeRecognizer: UIViewRepresentable {
    var enabled: Bool
    var began: () -> Void
    /// Points moved, positive to the right.
    var moved: (CGFloat) -> Void
    /// Points moved, and points a second.
    var ended: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) {
        context.coordinator.parent = self
        // Switching it off also ends a swipe that's under way.
        if context.coordinator.pan.isEnabled != enabled { context.coordinator.pan.isEnabled = enabled }
    }

    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) { coordinator.attach(to: nil) }

    final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { coordinator?.attach(to: nil); return }
            var host: UIView = self
            while let up = host.superview, !(up is UIWindow) { host = up }
            coordinator?.attach(to: host)
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PageSwipeRecognizer
        private var touchedAt: TimeInterval = 0
        private var claimed = false
        private var atEdge = false
        lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            return pan
        }()

        init(_ parent: PageSwipeRecognizer) { self.parent = parent }

        func attach(to host: UIView?) {
            guard pan.view !== host else { return }
            pan.view?.removeGestureRecognizer(pan)
            host?.addGestureRecognizer(pan)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = gesture.view?.window else { return false }
            touchedAt = ProcessInfo.processInfo.systemUptime
            let point = touch.location(in: window)
            atEdge = point.x < 22 || point.x > window.bounds.width - 22
            claimed = false
            if !atEdge {
                claimed = SidewaysOwner.contains(point, in: window)
                var view = touch.view
                while !claimed, let v = view {
                    if let scroll = v as? UIScrollView, scroll.isScrollEnabled,
                       scroll.contentSize.width > scroll.bounds.width + 1 { claimed = true }
                    view = v.superview
                }
            }
            return !claimed
        }

        /// From the very edge the page comes first: the wheel, the map and buttons there wait to see if it's a swipe.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            atEdge
        }

        /// Clearly sideways, and straight away: a touch that rested first is holding a tile to move it.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard ProcessInfo.processInfo.systemUptime - touchedAt < 0.34 else { return false }
            let v = pan.velocity(in: pan.view), t = pan.translation(in: pan.view)
            return abs(t.x) > abs(t.y) * 1.4 && abs(v.x) > abs(v.y)
        }

        @objc private func handle(_ pan: UIPanGestureRecognizer) {
            let x = pan.translation(in: pan.view).x
            switch pan.state {
            case .began: parent.began(); parent.moved(x)
            case .changed: parent.moved(x)
            case .ended: parent.ended(x, pan.velocity(in: pan.view).x)
            case .cancelled, .failed: parent.ended(0, 0)
            default: break
            }
        }
    }
}
