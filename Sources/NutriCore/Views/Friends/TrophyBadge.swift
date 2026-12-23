import SwiftUI

/// A week's trophy in 2D, at list size: the cup in its tier's metal (an outline when no trophy was won).
struct TrophyBadge: View {
    let tier: AwardTier
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: tier == .none ? "trophy" : "trophy.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(LinearGradient(colors: [tier.colors.light, tier.colors.dark],
                                            startPoint: .top, endPoint: .bottom))
            .shadow(color: tier == .none ? .clear : tier.colors.light.opacity(0.35), radius: size * 0.35)
            .accessibilityHidden(true)
    }
}
