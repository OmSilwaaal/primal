import SwiftUI

/// One carousel card: the group name large in the display font, the score as a small dot-matrix number over
/// "/ 100", a decorative expand button, and the group's nutrients along the bottom as progress bars (Seasonal: the
/// season as a pill; "coming soon" is said once, under the wheel), all on clear Liquid Glass with the
/// moving glass light. The whole card is the button.
struct CarouselCard: View {
    let summary: DataGroupSummary
    let size: CGSize
    /// Off for the face drawn inside an opening card, which brings its own glass.
    var chrome = true
    let onOpen: () -> Void

    private var kind: DataGroupKind { summary.kind }
    private var radius: CGFloat { 58 * size.width / 270 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(kind.title)
                            .font(.display(44)).foregroundColor(.white)
                            .lineLimit(1).minimumScaleFactor(0.55)
                        if summary.isSeasonal {
                            // How many of the season's foods you've had lately, then which season it is.
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .lastTextBaseline, spacing: 6) {
                                    DotMatrixText(text: "\(summary.seasonalEaten)", pitch: 4)
                                    Text("/ \(summary.seasonal.count) eaten").font(.mono(12, .semibold))
                                        .foregroundColor(.white.opacity(0.85))
                                }
                                Text("\(summary.seasonName) · in season now")
                                    .font(.mono(11, .semibold)).tracking(0.88).textCase(.uppercase)
                                    .foregroundColor(.white.opacity(0.75))
                            }
                        } else if kind == .guide {
                            // The Guide has no score: its number is how many nutrients it explains.
                            HStack(alignment: .lastTextBaseline, spacing: 6) {
                                DotMatrixText(text: "\(guideCount)", pitch: 4)
                                Text("nutrients explained").font(.mono(12, .semibold)).foregroundColor(.white.opacity(0.85))
                            }
                        } else {
                            HStack(alignment: .lastTextBaseline, spacing: 6) {
                                DotMatrixText(text: "\(summary.score)", pitch: 4)
                                Text("/ 100").font(.mono(12, .semibold)).foregroundColor(.white.opacity(0.85))
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.ui(size: 14, weight: .semibold)).foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .liquidGlassPanel(in: Circle())
                        .accessibilityHidden(true)
                }
                if summary.isSeasonal {
                    Spacer(minLength: 18)
                    SeasonalList(picks: summary.seasonal)
                    Spacer(minLength: 18)
                } else if kind == .guide {
                    Spacer(minLength: 18)
                    GuideFactsList(items: summary.items)
                    Spacer(minLength: 18)
                } else {
                    // Centred in the space under the title, with equal room above and below.
                    Spacer(minLength: 18)
                    NutrientBars(items: summary.items)
                    Spacer(minLength: 18)
                }
            }
            .padding(.horizontal, 24).padding(.top, 26).padding(.bottom, 24)
            .frame(width: size.width, alignment: .topLeading)
            .frame(minHeight: size.height, alignment: .topLeading)
            // Its own height (taller only if its list needs it), not whatever room the wheel offers: the wheel cuts
            // the cards out of each other and an opened card grows from this frame, both at `size`.
            .fixedSize(horizontal: false, vertical: true)
            // The group's drawing rising out of the bottom-right corner, as on Home's tiles (scaled to the card).
            .lineArt(kind.art, placement: LineArt.Placement(alignment: .bottomTrailing, size: size.width * 0.6,
                                                            offset: CGSize(width: size.width * 0.12, height: size.width * 0.2)),
                     radius: radius)
            // Clear glass: the wheel cuts each card out of the ones behind it, so nothing shows through but the photo.
            .modifier(CardGlass(on: chrome, shape: shape))
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Opens details")
        .accessibilityAddTraits(.isButton)
    }

    private var guideCount: Int { summary.items.filter { NutrientGuide.facts(for: $0.id) != nil }.count }

    private var accessibilityText: String {
        if kind == .guide { return "Guide, what \(guideCount) nutrients do in the body" }
        if summary.isSeasonal {
            return "Seasonal, \(summary.seasonName): \(summary.seasonalEaten) of \(summary.seasonal.count) in-season foods eaten lately"
        }
        let lows = summary.low
        return "\(kind.title), score \(summary.score), \(lows) low nutrient\(lows == 1 ? "" : "s")"
    }
}

private struct CardGlass: ViewModifier {
    let on: Bool
    let shape: RoundedRectangle

    func body(content: Content) -> some View {
        if on {
            content.glass(.clear, in: shape).glassSheen(in: shape, strength: 0.6)
        } else {
            content
        }
    }
}

/// The season's foods on the card, one per row: a lime tick when you've had it in the last two weeks, an outline
/// when not yet, and what it's richest in.
private struct SeasonalList: View {
    let picks: [SeasonalPick]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(picks) { pick in
                HStack(spacing: 10) {
                    Image(systemName: pick.eaten ? "checkmark.circle.fill" : "circle")
                        .font(.ui(size: 16, weight: .medium))
                        .foregroundColor(pick.eaten ? .vitalisLime : .white.opacity(0.45))
                    Text(pick.food.name).font(.ui(size: 15, weight: .semibold)).foregroundColor(.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 6)
                    Text(pick.food.nutrients.first ?? "").font(.mono(10, .semibold)).tracking(0.5).textCase(.uppercase)
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The group's nutrients as bars running left to right: the short name, then a rounded track filled to the
/// nutrient's share of its target (never less than a dot, so an empty one still reads), then the percent. Moss when
/// met, warm gray on track, Ember when low. Rows tighten as the list grows so every group fits the card.
private struct NutrientBars: View {
    let items: [NutrientInfo]

    var body: some View {
        let dense = items.count > 7
        VStack(spacing: dense ? 9 : 16) {
            ForEach(items) { n in
                HStack(spacing: 10) {
                    Text(n.short).font(.mono(dense ? 10 : 11, .semibold)).tracking(0.5).textCase(.uppercase)
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(width: 38, alignment: .leading)
                    NutrientBar(n: n)
                        .frame(height: dense ? 8 : 12)
                    Text("\(Int((min(max(n.share, 0), 9.99) * 100).rounded()))%")
                        .font(.mono(dense ? 10 : 11, .semibold)).monospacedDigit()
                        .foregroundColor(.white.opacity(0.7))
                        .lineLimit(1)
                        .frame(width: 38, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct NutrientBar: View {
    let n: NutrientInfo

    var body: some View {
        let share = min(max(n.share, 0), 1)
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(fill(NutrientStatus(percent: n.share * 100)))
                    .frame(width: max(h, geo.size.width * share))
            }
        }
        .animation(Motion.page, value: share)
        .accessibilityHidden(true)
    }

    private func fill(_ s: NutrientStatus) -> LinearGradient {
        let colors: [Color] = switch s {
        case .met: [Color(hex: "#8FBA79"), Color(hex: "#A9D293")]
        case .low: [Color(hex: "#E07C5F"), Color(hex: "#EC8D70")]
        case .onTrack: [Color(hex: "#8D8C87"), Color(hex: "#A4A39E")]
        }
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }
}

#if DEBUG
#Preview("Cards") {
    ScrollView(.horizontal) {
        HStack(spacing: 20) {
            ForEach(DataPreview.summaries) { s in
                CarouselCard(summary: s, size: CGSize(width: 270, height: 400)) {}
            }
        }
        .padding(30)
    }
    .background(Color(hex: "#08090A"))
    .preferredColorScheme(.dark)
}
#endif
