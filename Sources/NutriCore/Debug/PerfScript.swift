#if DEBUG
import SwiftUI
import UIKit

/// `-uiTestTabs -hitchLog -perfScript`: the app takes itself through its everyday movement on the sample store, so
/// late frames can be measured on a real iPhone without a test runner. Compiled out of release builds.
@MainActor enum PerfScript {
    static let ask = Notification.Name("perfAsk")
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-perfScript") }

    static func run(open: @escaping (AppTab) -> Void, began: @escaping () -> Void, moved: @escaping (CGFloat) -> Void,
                    ended: @escaping (CGFloat, CGFloat) -> Void) async {
        UIApplication.shared.isIdleTimerDisabled = true
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func step(_ name: String, _ hold: Double = 1.3, _ act: () async -> Void) async {
            HitchMonitor.mark(name); await act(); await wait(hold)
        }
        /// A finger moving 200 points in about 0.28 s, a little every frame.
        func swipe(_ way: CGFloat) async {
            began()
            for i in 1...17 { moved(way * 200 * CGFloat(i) / 17); try? await Task.sleep(for: .milliseconds(16)) }
            ended(way * 200, way * 720)
        }
        await wait(4)
        // `-perfSettled`: start once every page has been got ready; without it, taps arrive in the middle of that.
        await step("idle", ProcessInfo.processInfo.arguments.contains("-perfSettled") ? 6 : 2) {}
        for r in 1...2 {
            for (n, t) in [("Data", AppTab.data), ("Profile", .profile), ("Home", .home), ("Map", .map), ("Scan", .scan), ("Home", .home)] {
                await step("tap \(n) \(r)") { open(t) }
            }
        }
        for r in 1...2 {
            await step("swipe home-map \(r)") { await swipe(-1) }
            await step("swipe map-scan \(r)") { await swipe(-1) }
            await step("swipe scan-data \(r)") { await swipe(-1) }
            await step("swipe data-profile \(r)") { await swipe(-1) }
            await step("swipe profile-data \(r)") { await swipe(1) }
            await step("tap back \(r)") { open(.home) }
        }
        await step("home scroll", 0.3) { await scroll() }
        for r in 1...2 {
            await step("ask open \(r)") { NotificationCenter.default.post(name: ask, object: true) }
            await step("ask close \(r)") { NotificationCenter.default.post(name: ask, object: false) }
        }
        open(.profile); await wait(1.3)
        await step("profile scroll", 0.3) { await scroll() }
        HitchMonitor.mark("end")
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Moves the front page's scroll view down and back, a little every frame.
    private static func scroll() async {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        func find(_ v: UIView) -> UIScrollView? {
            if v.isHidden || v.alpha < 0.01 || v.layer.opacity < 0.01 { return nil }
            if let s = v as? UIScrollView, s.contentSize.height > s.bounds.height + 40, s.bounds.height > 300 { return s }
            for c in v.subviews.reversed() { if let s = find(c) { return s } }
            return nil
        }
        guard let window, let s = find(window) else { HitchMonitor.mark("NOTHING TO SCROLL"); return }
        let top = -s.adjustedContentInset.top, room = s.contentSize.height - s.bounds.height
        for i in 0...180 {
            s.contentOffset.y = top + room * (1 - cos(Double(i) / 180 * 2 * .pi)) / 2
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}
#endif
