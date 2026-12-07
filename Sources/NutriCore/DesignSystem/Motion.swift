import SwiftUI

// MARK: - Motion
/// One easing family for the whole app, the same as Ryvi's: SwiftUI's smooth spring with no bounce, so every
/// animation starts and ends gently, never overshoots or wobbles, and picks up from its current speed when it's
/// interrupted (a second tap mid-animation glides on instead of jumping). Change the feel of the app here.
enum Motion {
    /// Tab and page changes, a day or month picked, things appearing or leaving.
    static let page = Animation.smooth(duration: 0.5, extraBounce: 0)
    /// A card or panel opening into something bigger, and closing back.
    static let expand = Animation.smooth(duration: 0.5, extraBounce: 0)
    /// Sheets and overlays rising from the bottom; the Data scenes crossfading behind a tab change.
    static let sheet = Animation.smooth(duration: 0.65, extraBounce: 0)
    /// A wheel or deck settling on its next card.
    static let deck = Animation.smooth(duration: 0.6, extraBounce: 0)
    /// Rings, bars and numbers drawing themselves in.
    static let draw = Animation.smooth(duration: 1.2, extraBounce: 0)
    /// Small state changes (toggles, chips, counters, the tab bar's highlight).
    static let small = Animation.smooth(duration: 0.35, extraBounce: 0)
    /// A button sinking under the finger and coming back: quick enough to feel instant, with no wobble.
    static let press = Animation.smooth(duration: 0.22, extraBounce: 0)

    /// A longer glide (a map flying to a place, a dial sweeping across) on the same curve.
    static func glide(_ duration: Double) -> Animation { .smooth(duration: duration, extraBounce: 0) }
}
