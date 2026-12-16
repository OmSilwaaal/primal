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

/// "Gold · 84" beside a friend: the latest finished week's trophy and score, or a quiet dash.
struct TrophyScoreLabel: View {
    let trophy: WeeklyTrophy?

    var body: some View {
        if let trophy {
            HStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(trophy.score)").font(.ui(size: 17, weight: .bold).monospacedDigit()).foregroundColor(Mono.text)
                    Text(trophy.award == .none ? "No trophy" : trophy.award.title)
                        .font(.mono(10, .semibold)).tracking(0.8).textCase(.uppercase)
                        .foregroundStyle(LinearGradient(colors: [trophy.award.colors.light, trophy.award.colors.dark],
                                                        startPoint: .top, endPoint: .bottom))
                }
                TrophyBadge(tier: trophy.award, size: 24)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(trophy.award == .none ? "Last week scored \(trophy.score), no trophy"
                                : "Last week, \(trophy.award.title.lowercased()) trophy, scored \(trophy.score)")
        } else {
            Text("No trophies yet").font(.ui(size: 12)).foregroundColor(Mono.label)
        }
    }
}
