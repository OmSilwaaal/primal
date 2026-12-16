import SwiftUI

/// A group in full, as a large frosted-glass sheet: "Today · N items", the name, the dot-matrix
/// score and a close button; Met / On track / Low counters; then every item, lowest percent first so what needs
/// attention leads, the lowest row tinted Ember. Seasonal lists the season's foods instead.
struct GroupDetailSheet: View {
    let summary: DataGroupSummary
    /// Today's meals: tapping a nutrient shows which of them it came from.
    var meals: [MealEntry] = []
    /// The last seven full days (the "Last 7 days" view and each nutrient's week), and the longer log, for foods the
    /// person already eats that are rich in a nutrient.
    var week: WeekReview? = nil
    var history: [MealEntry] = []
    /// For the upper limits that change with age.
    var age = 30
    /// Room kept clear for the status bar and home indicator when it fills the screen.
    var insets = EdgeInsets()
    /// Closes it (as a sheet, the sheet's own dismiss).
    var onClose: (() -> Void)? = nil
    /// How far the page is pulled down past its top, as it changes (iOS 18+), and when the finger lets go.
    var onPull: (CGFloat) -> Void = { _ in }
    var onRelease: () -> Void = {}
    /// Opened from the wheel: shrinks as it's pulled down, with the card around it.
    var shrinksWhenPulled = false
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: Set<String> = GroupDetailSheet.debugExpanded
    @State private var scope: Scope = GroupDetailSheet.debugWeek ? .week : .today
    @Namespace private var scopeSpace

    private enum Scope: Hashable { case today, week }

    #if DEBUG
    /// Screenshots: `-uiTestWeek` opens on the last 7 days, `-uiTestExpand vd` with that nutrient's row open.
    private static var debugWeek: Bool { ProcessInfo.processInfo.arguments.contains("-uiTestWeek") }
    private static var debugExpanded: Set<String> {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-uiTestExpand"), i + 1 < args.count else { return [] }
        return [args[i + 1]]
    }
    #else
    private static let debugWeek = false
    private static let debugExpanded: Set<String> = []
    #endif

    private var kind: DataGroupKind { summary.kind }
    /// Macros, vitamins and minerals: the groups with a today and a 7-day view.
    private var hasWeek: Bool { week != nil && kind.group != nil }
    private var showsWeek: Bool { scope == .week && hasWeek }
    /// The group's nutrients as shown: today's amounts, or each one's daily average over the week.
    private var items: [NutrientInfo] {
        guard showsWeek, let week else { return summary.items }
        return summary.items.map { week.nutrient($0.id)?.asAverage ?? $0 }
    }

    var body: some View {
        let shown = items
        let rows = shown.sorted { $0.share < $1.share }
        let score = DataGroupSummary.score(shown)
        ScrollViewReader { reader in
        ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(summary.isSeasonal ? "In season · \(summary.seasonName)"
                         : kind == .guide ? "What each nutrient does in the body"
                         : showsWeek ? "Daily average · last 7 days · \(week?.loggedDays ?? 0) logged"
                         : "Today · \(summary.items.count) items")
                        .contentTransition(.opacity)
                        .font(.ui(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.75))
                    Text(kind.title).font(.ui(size: 28, weight: .bold)).foregroundColor(.white)
                        .accessibilityAddTraits(.isHeader)
                    if summary.isSeasonal {
                        HStack(alignment: .lastTextBaseline, spacing: 6) {
                            DotMatrixText(text: "\(summary.seasonalEaten)", pitch: 3)
                            Text("/ \(summary.seasonal.count) eaten in \(SeasonalGuide.window) days")
                                .font(.mono(11, .semibold)).foregroundColor(.white.opacity(0.8))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(summary.seasonalEaten) of \(summary.seasonal.count) eaten in the last \(SeasonalGuide.window) days")
                    } else if kind != .guide {
                        HStack(alignment: .lastTextBaseline, spacing: 6) {
                            DotMatrixText(text: "\(score)", pitch: 3)
                            Text("/ 100").font(.mono(11, .semibold)).foregroundColor(.white.opacity(0.8))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Score \(score) out of 100")
                    }
                }
                Spacer(minLength: 56)   // the close button stays over this corner
            }

            if summary.isSeasonal {
                seasonalFoods
            } else if kind == .guide {
                NutrientGuideSheet(items: summary.items, meals: meals)
            } else {
                if hasWeek { scopePicker }

                let met = shown.filter(\.isMet).count, low = shown.filter(\.isDeficient).count
                HStack(spacing: 0) {
                    counter(.ncMoss, met, "Met")
                    counter(.ncPrimary, shown.count - met - low, "On track")
                    counter(.ncEmber, low, "Low")
                }

                weekGaps { id in
                    Haptics.selection()
                    withAnimation(Motion.page) {
                        expanded.insert(id)
                        reader.scrollTo(id, anchor: .top)
                    }
                }

                // A plain stack: a lazy one rebuilds the rows that were pushed off screen as one folds away, and
                // they slide back in over each other.
                VStack(spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, n in
                        row(n, emphasised: i == 0).id(n.id)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, insets.top + 24)
        .padding(.bottom, insets.bottom + 30)
        // Pulled down past the top, the page shrinks with the card around it, about the screen's middle. Drawn from
        // the scroll's own geometry, so nothing outside the scroll view changes while it's being pulled.
        .visualEffect { content, proxy in
            let pulled = max(0, proxy.frame(in: .scrollView).minY)
            let middle = proxy.bounds(of: .scrollView)?.height ?? proxy.size.height
            return content.scaleEffect(shrinksWhenPulled ? openCardShrink(pulled) : 1,
                                       anchor: UnitPoint(x: 0.5, y: (middle / 2 - pulled) / max(1, proxy.size.height)))
        }
        }
        // Always pulls down, even when everything fits: that's how it closes.
        .scrollBounceBehavior(.always, axes: .vertical)
        .modifier(PullToClose(onPull: onPull, onRelease: onRelease))
        #if DEBUG
        .task {
            guard let id = Self.debugExpanded.first else { return }
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(Motion.page) { reader.scrollTo(id, anchor: .top) }
        }
        #endif
        }
        // Stays in the corner while the page scrolls under it.
        .overlay(alignment: .topTrailing) {
            Button { if let onClose { onClose() } else { dismiss() } } label: {
                Image(systemName: "xmark").font(.ui(size: 15, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .glass(.clear, in: Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .padding(.top, insets.top + 18)
            .padding(.trailing, 16)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .environment(\.glassNested, true)
        // Clear glass: a light frost so the rows stay legible, with the page showing through.
        .presentationBackground {
            Mono.sheetInk.opacity(0.22).background(.ultraThinMaterial).environment(\.colorScheme, .dark)
        }
        .presentationCornerRadius(Bento.radius)
    }

    /// The season's foods in full: why now, what each is richest in, and whether you've had it lately — the ones
    /// still to try first.
    private var seasonalFoods: some View {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(summary.seasonal.sorted { !$0.eaten && $1.eaten }) { pick in
                    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(pick.food.name).font(.ui(size: 16, weight: .semibold)).foregroundColor(.white)
                            Spacer(minLength: 6)
                            Text(pick.eaten ? "Had it" : "Not yet")
                                .font(.mono(11, .semibold)).tracking(0.66).textCase(.uppercase)
                                .foregroundColor(pick.eaten ? .vitalisLime : Mono.label)
                        }
                        Text(pick.food.why).font(.ui(size: 14)).foregroundColor(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(pick.food.nutrients.joined(separator: " · "))
                            .font(.mono(11, .semibold)).tracking(0.5).textCase(.uppercase).foregroundColor(Mono.label)
                    }
                    .padding(14)
                    .background { shape.fill(Color.white.opacity(pick.eaten ? 0.08 : 0.04)) }
                    .overlay { shape.strokeBorder(pick.eaten ? Color.vitalisLime.opacity(0.45) : Color.white.opacity(0.08), lineWidth: 1) }
                    .accessibilityElement(children: .combine)
                }
                Text("General guidance for a temperate climate, following your hemisphere when location is on. \"Had it\" means a food with that name was logged in the last \(SeasonalGuide.window) days.")
                    .font(.ui(size: 12)).foregroundColor(Mono.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
    }

    /// Today or the last seven days: one glass capsule, the chosen side a solid Paper pill that slides across.
    private var scopePicker: some View {
        HStack(spacing: 4) {
            ForEach([Scope.today, .week], id: \.self) { s in
                let on = scope == s
                Button {
                    guard !on else { return }
                    Haptics.selection()
                    withAnimation(Motion.small) { scope = s }
                } label: {
                    Text(s == .today ? "Today" : "Last 7 days")
                        .font(.ui(size: 14, weight: .semibold))
                        .foregroundColor(on ? Mono.onWhite : .white.opacity(0.8))
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background {
                            if on { Capsule().fill(Color.ncPrimary).matchedGeometryEffect(id: "scope", in: scopeSpace) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    }

    /// Vitamins and Minerals: the ones that ran lowest across the week, each with its seven days and a tap through to
    /// its row. When none did, a line saying so.
    @ViewBuilder private func weekGaps(open: @escaping (String) -> Void) -> some View {
        if let week, week.loggedDays >= 2, kind == .vitamins || kind == .minerals {
            let gaps = Array(week.missed.filter { $0.group == kind.group }.prefix(3))
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            VStack(alignment: .leading, spacing: 12) {
                if gaps.isEmpty {
                    Label("Every one of your \(kind.title.lowercased()) averaged 70% or more over the last 7 days.",
                          systemImage: "checkmark.seal.fill")
                        .font(.ui(size: 15)).foregroundColor(.white.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Most often low this week").font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                    ForEach(gaps) { n in
                        Button { open(n.id) } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(n.name).font(.ui(size: 16, weight: .semibold)).foregroundColor(.white)
                                    Text("Low \(n.daysLow) of \(n.loggedDays) days · averaged \(Int((n.average * 100).rounded()))%")
                                        .font(.ui(size: 13)).foregroundColor(.white.opacity(0.7))
                                }
                                Spacer(minLength: 8)
                                WeekDots(shares: n.shares)
                                Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.5))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(n.name), low \(n.daysLow) of \(n.loggedDays) days, averaged \(Int((n.average * 100).rounded())) percent")
                        .accessibilityHint("Shows its details")
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { shape.fill((gaps.isEmpty ? Color.ncMoss : Color.ncEmber).opacity(0.1)) }
            .overlay { shape.strokeBorder((gaps.isEmpty ? Color.ncMoss : Color.ncEmber).opacity(0.35), lineWidth: 1) }
        }
    }

    private func counter(_ color: Color, _ n: Int, _ word: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text("\(n)").font(.display(22)).foregroundColor(.white)
            }
            Text(word).font(.ui(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// A nutrient: its status, amount against the target and bar. Tap it to drop down the foods it came from today.
    private func row(_ n: NutrientInfo, emphasised: Bool) -> some View {
        let pct = n.share * 100
        let status = NutrientStatus(percent: pct)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let open = expanded.contains(n.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.selection()
                withAnimation(Motion.page) {
                    if open { expanded.remove(n.id) } else { expanded.insert(n.id) }
                }
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        Circle().fill(status.color).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(n.name).font(.ui(size: 17, weight: .semibold)).foregroundColor(.white)
                                .lineLimit(1).minimumScaleFactor(0.85)
                            Text("\(NutrientRow.dec(n.current)) of \(NutrientRow.dec(n.goal)) \(n.unit) · \(status.word)")
                                .font(.ui(size: 14)).foregroundColor(.white.opacity(0.72)).lineLimit(1).minimumScaleFactor(0.85)
                        }
                        Spacer(minLength: 8)
                        Text("\(Int(pct.rounded()))%").font(.ui(size: 18, weight: .bold)).foregroundColor(.white).monospacedDigit()
                        Image(systemName: "chevron.down")
                            .font(.ui(size: 13, weight: .semibold)).foregroundColor(.white.opacity(0.6))
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                    bar(n.share, color: status.color, height: 6)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(n.name)
            .accessibilityValue("\(NutrientRow.dec(n.current)) of \(NutrientRow.dec(n.goal)) \(n.unit), \(Int(pct.rounded())) percent, \(status.word)")
            .accessibilityHint(open ? "Hides the details" : "Shows what it does and the foods it came from")
            .accessibilityAddTraits(.isButton)

            if open {
                sources(n)
                    .padding(.horizontal, 16).padding(.bottom, 16)
                    .transition(.dropDown)
            }
        }
        .background {
            shape.fill(emphasised ? Color.ncEmber.opacity(0.18) : Color.white.opacity(0.05))
        }
        .overlay {
            shape.strokeBorder(emphasised ? Color.ncEmber.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1)
        }
        .clipShape(shape)
    }

    /// The foods behind one nutrient today, one to a line: the food, what it gave, and its share of the day's total
    /// as a number and a bar — in readable sizes, with room between them.
    @ViewBuilder private func sources(_ n: NutrientInfo) -> some View {
        let list = n.sources(in: showsWeek ? (week?.allMeals ?? []) : meals)
        let nweek = week?.nutrient(n.id)
        VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            if let nweek, let week, nweek.loggedDays > 0 {
                weekStrip(nweek, days: week.days)
            }
            limitWarning(n, week: nweek)
            if let facts = NutrientGuide.facts(for: n.id) {
                // What it does, from the Guide, so the number comes with its meaning.
                VStack(alignment: .leading, spacing: 4) {
                    Text("What it does").font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                    Text(facts.role).font(.ui(size: 15)).foregroundColor(.white.opacity(0.9)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if list.isEmpty {
                Text(showsWeek ? "Nothing logged in the last 7 days has \(n.name.lowercased()) recorded."
                     : "Nothing logged today has \(n.name.lowercased()) recorded yet.")
                    .font(.ui(size: 15)).foregroundColor(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(showsWeek ? "Where it came from this week" : "Where it came from today")
                    .font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                ForEach(list.prefix(8)) { source in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name).font(.ui(size: 16, weight: .medium)).foregroundColor(.white)
                                    .lineLimit(2)
                                Text("\(NutrientRow.dec(source.amount)) \(n.unit)").font(.ui(size: 14))
                                    .foregroundColor(.white.opacity(0.7))
                            }
                            Spacer(minLength: 10)
                            Text("\(Int((source.share * 100).rounded()))%").font(.ui(size: 16, weight: .semibold))
                                .foregroundColor(.white).monospacedDigit()
                        }
                        bar(source.share, color: Color.white.opacity(0.75), height: 5)
                    }
                    .accessibilityElement(children: .combine)
                }
                if list.count > 8 {
                    Text("and \(list.count - 8) more").font(.ui(size: 14)).foregroundColor(.white.opacity(0.7))
                }
            }
            foodIdeas(n)
            if let tip = NutrientExtras.tips[n.id] {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Tip", systemImage: "lightbulb").font(.ui(size: 14, weight: .semibold))
                        .foregroundColor(.white.opacity(0.75))
                    Text(tip).font(.ui(size: 15)).foregroundColor(.white.opacity(0.9)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 2)
    }

    /// The nutrient's last seven days as bars against its target, and what they add up to.
    private func weekStrip(_ n: NutrientWeek, days: [Date]) -> some View {
        let trend: String = switch n.trend {
        case .up: " · rising"
        case .down: " · falling"
        case .steady: ""
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Last 7 days").font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.75))
            WeekBars(shares: n.shares, days: days)
                .frame(height: 96)
            Text("Averaged \(Int((n.average * 100).rounded()))% · met on \(n.daysMet) of \(n.loggedDays) logged days\(trend)")
                .font(.ui(size: 14)).foregroundColor(.white.opacity(0.75))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last 7 days: averaged \(Int((n.average * 100).rounded())) percent of target, met on \(n.daysMet) of \(n.loggedDays) logged days\(trend)")
    }

    /// Above the adult upper limit (only where the limit counts food, not only supplements).
    @ViewBuilder private func limitWarning(_ n: NutrientInfo, week: NutrientWeek?) -> some View {
        if let limit = NutrientExtras.upperLimit(for: n.id, age: age) {
            let overDays = week.map { zip($0.amounts, $0.logged).filter { $1 && $0 > limit }.count } ?? 0
            let overToday = !showsWeek && n.current > limit
            if overToday || (showsWeek && overDays > 0) {
                Label(overToday
                      ? "Today's \(NutrientRow.dec(n.current)) \(n.unit) is above the adult upper limit of \(NutrientRow.dec(limit)) \(n.unit) a day."
                      : "Above the adult upper limit of \(NutrientRow.dec(limit)) \(n.unit) on \(overDays) \(overDays == 1 ? "day" : "days") this week.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.ui(size: 14, weight: .medium)).foregroundColor(.ncEmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Foods from the person's own log that are rich in it, with what one usual portion gives; everyday ideas when
    /// nothing logged is.
    @ViewBuilder private func foodIdeas(_ n: NutrientInfo) -> some View {
        if !["cal", "carb", "fat"].contains(n.id) {
            let fixes = FoodFinder.fixes(for: n.id, goal: n.goal, in: history)
            VStack(alignment: .leading, spacing: 8) {
                Text(fixes.isEmpty ? "Good sources" : "Foods you already eat with it")
                    .font(.ui(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                if fixes.isEmpty {
                    if let quick = NutrientExtras.quickSources[n.id] {
                        Text(quick.prefix(1).uppercased() + quick.dropFirst() + ".")
                            .font(.ui(size: 15)).foregroundColor(.white.opacity(0.9))
                    }
                } else {
                    ForEach(fixes) { fix in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(fix.name).font(.ui(size: 16, weight: .medium)).foregroundColor(.white).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(Int((fix.share * 100).rounded()))% a portion")
                                .font(.ui(size: 14, weight: .semibold)).foregroundColor(.vitalisLime).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func bar(_ value: Double, color: Color, height: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule().fill(color).frame(width: geo.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
    }
}

#if DEBUG
#Preview("Sheet · Vitamins") {
    Color.black.sheet(isPresented: .constant(true)) { GroupDetailSheet(summary: DataPreview.summaries[1]) }
        .preferredColorScheme(.dark)
}

#Preview("Sheet · Seasonal") {
    Color.black.sheet(isPresented: .constant(true)) { GroupDetailSheet(summary: DataPreview.summaries[3]) }
        .preferredColorScheme(.dark)
}
#endif

/// Reports the page being pulled down past its top, and the finger letting go, so the open card can shrink with the
/// pull and close. iOS 18 and later; on iOS 17 the close button does it.
private struct PullToClose: ViewModifier {
    let onPull: (CGFloat) -> Void
    let onRelease: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    max(0, -(geo.contentOffset.y + geo.contentInsets.top))
                } action: { _, pulled in
                    onPull(pulled)
                }
                .onScrollPhaseChange { old, new in
                    if old == .interacting, new != .interacting { onRelease() }
                }
        } else {
            content
        }
    }
}

extension AnyTransition {
    /// A row's details dropping down: they fade in just under the row's title as the row grows, and fade out quickly
    /// as it shrinks. Never sliding in from above, which drew them over the title on the way.
    static var dropDown: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.08)).combined(with: .offset(y: -6)),
                    removal: .opacity.animation(.easeOut(duration: 0.12)))
    }
}
