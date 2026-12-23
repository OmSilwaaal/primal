import SwiftUI
import SwiftData

/// How one goal is going: today in a large ring, the run and the last 30 days, two weeks of days (bars against the
/// target when the log follows it, marks when it's ticked by hand), foods that help, and who can see it.
struct GoalDetailSheet: View {
    @Bindable var goal: Goal
    let log: GoalLog
    let targets: NutrientGoals
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var confirmsDelete = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private var metric: GoalMetric? { goal.isAutomatic ? GoalMetric.find(goal.metric, in: GoalMetric.all(goals: targets)) : nil }

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(goal.title).font(.ui(size: 24, weight: .bold)).foregroundColor(Mono.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(goal.scheduleText).font(.ui(size: 14)).foregroundColor(Mono.label)
                    }
                    Spacer(minLength: 8)
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.bentoRound)
                        .accessibilityLabel("Close")
                }
                .padding(.top, 24)

                hero(today)
                stats
                chart(today)
                if let id = metric?.id, let foods = NutrientExtras.quick(id) {
                    note("Foods that help", foods.prefix(1).uppercased() + foods.dropFirst() + ".")
                }

                if SocialService.isEnabled {
                Toggle(isOn: Binding(get: { !goal.hiddenFromFriends }, set: { goal.hiddenFromFriends = !$0; try? context.save(); if !$0 { SocialService.shared.unshareGoal(goal.id) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Friends can see when I do this").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                        Text("Only if you share goals with friends. The amount is never shown.").font(.ui(size: 12)).foregroundColor(Mono.label)
                    }
                }
                .tint(.ncMoss)
                .padding(16)
                .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }

                HStack(spacing: 10) {
                    Button("Delete") { confirmsDelete = true }.buttonStyle(.bentoSecondary)
                    Button("Edit goal", action: onEdit).buttonStyle(.bentoPrimary)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 30)
        }
        .confirmationDialog("Delete \(goal.title)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete goal", role: .destructive, action: onDelete)
        } message: { Text("Its history goes too.") }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Today

    private func hero(_ today: Date) -> some View {
        let progress = log.progress(goal, on: today)
        return HStack(spacing: 20) {
            GoalRing(progress: progress, icon: goal.icon, size: 96)
            VStack(alignment: .leading, spacing: 4) {
                Text("Today").font(.bentoLabel).foregroundColor(Mono.label)
                if let metric {
                    let v = log.value(metric.id, on: today)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(GoalMetric.text(v < 10 ? (v * 10).rounded() / 10 : v.rounded())).font(.display(34)).foregroundColor(Mono.text)
                        Text("of \(GoalMetric.text(goal.target)) \(metric.unit)").font(.ui(size: 15)).foregroundColor(Mono.label)
                    }
                    Text(left(metric, v, done: progress >= 1)).font(.ui(size: 14)).foregroundColor(Mono.label)
                } else if goal.isFlexible {
                    Text("\(log.doneInWeek(goal, of: today)) of \(goal.timesPerWeek)").font(.display(34)).foregroundColor(Mono.text)
                    Text("days this week").font(.ui(size: 14)).foregroundColor(Mono.label)
                } else {
                    Text(!goal.isDue(on: today) ? "Not today" : progress >= 1 ? "Done" : "Not yet").font(.display(30)).foregroundColor(Mono.text)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func left(_ metric: GoalMetric, _ value: Double, done: Bool) -> String {
        if done { return "Done for today" }
        if metric.id == GoalMetric.calories { return value > goal.target ? "A bit over your target, that's fine" : "Finishes near your target" }
        let rest = goal.target - value
        return "\(GoalMetric.text(rest < 10 ? max(0.1, (rest * 10).rounded() / 10) : rest.rounded())) \(metric.unit) to go"
    }

    // MARK: Numbers

    private var stats: some View {
        let recent = log.recent(goal)
        let run = log.run(goal)
        return HStack(spacing: 10) {
            stat(goal.isFlexible ? "Weeks in a row" : "Current run", goal.isFlexible ? "\(run)" : run == 1 ? "1 day" : "\(run) days")
            stat("Last 30 days", recent.due > 0 ? "\(recent.done) of \(recent.due)" : "–")
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.bentoLabel).foregroundColor(Mono.label)
            Text(value).font(.display(22)).foregroundColor(Mono.text).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Two weeks

    private func chart(_ today: Date) -> some View {
        let cal = Calendar.current
        let days = (0..<14).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        let height: CGFloat = 110
        let top = metric.map { m in max(goal.target * 1.15, days.map { log.value(m.id, on: $0) }.max() ?? 0) } ?? 1
        return VStack(alignment: .leading, spacing: 14) {
            Text("Last two weeks").font(.bentoLabel).foregroundColor(Mono.label)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days, id: \.self) { day in
                    let done = log.isDone(goal, on: day)
                    let due = goal.isDue(on: day)
                    VStack(spacing: 7) {
                        if let metric {
                            Capsule().fill(done ? Color.vitalisLime : Color.white.opacity(0.35))
                                .frame(height: max(4, height * log.value(metric.id, on: day) / max(top, 0.001)))
                                .frame(height: height, alignment: .bottom)
                        } else {
                            ZStack {
                                if done { Circle().fill(Color.vitalisLime) }
                                else if due { Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1.2) }
                                else { Circle().fill(Color.white.opacity(0.1)).frame(width: 4, height: 4) }
                            }
                            .frame(height: 16)
                        }
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.ui(size: 11, weight: .medium))
                            .foregroundColor(day == today ? Mono.text : Mono.label)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide).day())), \(done ? "done" : due ? "not done" : "not due")")
                }
            }
            .overlay(alignment: .bottom) {
                if metric != nil {
                    // The target, across the bars.
                    Line().stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .frame(height: 1)
                        .padding(.bottom, 21 + height * goal.target / max(top, 0.001))
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(18)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: 0, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        }
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.bentoLabel).foregroundColor(Mono.label)
            Text(text).font(.ui(size: 15)).foregroundColor(Mono.text).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
