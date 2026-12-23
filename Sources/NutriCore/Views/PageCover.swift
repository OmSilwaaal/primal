import SwiftUI
import UIKit

/// The fade when a tab is tapped. The page being left is swapped for a still picture of itself, which fades away over
/// the new page. Fading the two live pages into each other instead drew two screens of glass, over a changing photo,
/// every frame: far more than the graphics chip can do in time.
@MainActor final class PageCover {
    static let shared = PageCover()
    fileprivate weak var host: UIView?
    private weak var picture: UIView?

    func remove() { picture?.removeFromSuperview() }

    /// Call just before the page changes.
    func show() {
        guard let host, let window = host.window, let still = window.snapshotView(afterScreenUpdates: false) else { return }
        picture?.removeFromSuperview()
        still.frame = host.convert(window.bounds, from: window)
        // Clear behind the tab bar, so its old highlight doesn't show through the glass.
        let mask = CAGradientLayer()
        mask.frame = still.bounds
        mask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        let h = max(1, still.bounds.height)
        mask.locations = [0, NSNumber(value: Double((h - 160) / h)), NSNumber(value: Double((h - 105) / h))]
        still.layer.mask = mask
        host.addSubview(still)
        picture = still
        // Starts once the new page has been drawn underneath, so a slow first frame doesn't eat the fade.
        DispatchQueue.main.async {
            UIView.animate(withDuration: 0.24, delay: 0.02, options: [.curveEaseOut, .allowUserInteraction]) {
                still.alpha = 0
            } completion: { _ in still.removeFromSuperview() }
        }
    }
}

/// Where the picture goes: over the pages, under the tab bar.
struct PageCoverHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        PageCover.shared.host = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}
