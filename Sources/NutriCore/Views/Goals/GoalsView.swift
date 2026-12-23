import SwiftUI
import SwiftData

/// Looks up the profile itself, so the pushed page never depends on the Profile tab's copy.
struct GoalsDestination: View {
    let month: Date
    @Query private var profiles: [UserProfile]

    var body: some View {
        if let profile = profiles.first {
            GoalsView(profile: profile, month: month)
        } else {
            Text("Set up your profile to see your goals.").font(.bentoBody).foregroundColor(Mono.label)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { AppBackdrop().ignoresSafeArea() }
        }
    }
}

/// Your goals: the week so far with a ring for each day, the chosen day's goals (the ones the log can follow fill in by
/// themselves, the rest are ticked), ideas from what's been running low, the goals not due that day, then the month.
struct GoalsView: View {
    let profile: UserProfile
    @State var month: Date
    @State private var forward = true
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var editor: Editing?
    @State private var opened: Goal?
    @State private var daylight: [Date: Double] = [:]
    @Query(sort: \Goal.created) private var goals: [Goal]
    @Query private var meals: [MealEntry]
    @Query private var hydrations: [DailyHydration]
    @Query private var suns: [SunSession]
    @AppStorage(RawSettings.sunGoalKey) private var sunGoal = 30
    @Environment(\.modelContext) private var context

    /// What the editor opens on: a blank goal, an idea, or one being changed.
    enum Editing: Identifiable {
        case new, idea(GoalTemplate), edit(Goal)
        var id: String {
            switch self {
            case .new: "new"
            case .idea(let t): "idea" + t.id
            case .edit(let g): g.id.uuidString
            }
        }
    }

    init(profile: UserProfile, month: Date) {
        self.profile = profile
        _month = State(initialValue: month)
        // As far back as a run is counted.
        let start = Calendar.current.date(byAdding: .day, value: -121, to: Calendar.current.startOfDay(for: .now)) ?? .now
        _meals = Query(filter: #Predicate<MealEntry> { $0.date >= start })
        _hydrations = Query(filter: #Predicate<DailyHydration> { $0.date >= start })
        _suns = Query(filter: #Predicate<SunSession> { $0.start >= start })
    }

    private var targets: NutrientGoals { NutrientGoals.from(profile) }

    /// The month, setting which way the calendar slides just before it changes (the outgoing month has to know too).
    private var directed: Binding<Date> {
        Binding { month } set: { new in
            let ahead = new > month
            guard ahead != forward else { withAnimation(Motion.page) { month = new }; return }
            // One update for the direction, the next for the month.
            forward = ahead
            DispatchQueue.main.async { withAnimation(Motion.page) { month = new } }
        }
    }

    var body: some View {
        let log = GoalLog(meals: meals, hydrations: hydrations, sun: suns, daylight: daylight)
        let targets = targets
        let ideas = GoalTemplate.suggested(meals: meals, goals: targets, existing: goals)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Bento.gap) {
                HStack(alignment: .center) {
                    Text("Goals").font(.bentoTitle).foregroundColor(Mono.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { Haptics.tap(); editor = .new } label: { Image(systemName: "plus") }
                        .buttonStyle(.bentoRound)
                        .accessibilityLabel("Add goal")
                }
                .padding(.top, 4)

                if goals.isEmpty {
                    welcome
                } else {
                    weekCard(log)
                    dayGoals(log)
                }
                if !ideas.isEmpty { ideasCard(ideas) }
                otherGoals(log)
                calendar(log)
            }
            .padding(.horizontal, Bento.margin)
            .padding(.bottom, 120)
        }
        .glassLightFollowsScroll()
        .background { AppBackdrop().ignoresSafeArea() }
        .task {
            daylight = await HealthKitManager.shared.dailyDaylightMinutes(days: 120)
            Reminders.tidy(goals)
        }
        .sheet(item: $editor) { what in
            GoalEditor(day: selected, start: what, targets: targets, sunGoal: sunGoal, onSave: save)
        }
        .sheet(item: $opened) { goal in
            GoalDetailSheet(goal: goal, log: log, targets: targets) {
                opened = nil
                // Once the detail has gone: two sheets can't trade places in one step.
                Task { try? await Task.sleep(for: .milliseconds(450)); editor = .edit(goal) }
            } onDelete: { delete(goal) }
        }
    }

    // MARK: No goals yet

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pick something to work on").font(.ui(size: 20, weight: .bold)).foregroundColor(Mono.text)
            Text("Goals like protein, water and time outside fill in by themselves as you log. Anything else, tick off yourself.")
                .font(.bentoBody).foregroundColor(Mono.label)
                .fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8) {
                ForEach(GoalTemplate.all.filter { ["Hit protein", "Drink water", "Time outside", "Eat vegetables", "Sleep by 10"].contains($0.title) }) { t in
                    GoalChip(text: t.title, symbol: t.icon) { editor = .idea(t) }
                }
            }
            Button { editor = .new } label: {
                Label("Add a goal", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bentoPrimary)
        }
        .bentoTile(padding: 18, art: .sprig)
    }

    // MARK: The week

    private func weekCard(_ log: GoalLog) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let days = log.week(of: selected)
        let tally = log.weekTally(goals, of: selected)
        let thisWeek = days.contains(today)
        // The longest run going, to notice what's working. Counted up to yesterday, so ticking today's goals never
        // changes this line (or the height of the card, and everything under it).
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
        let best = goals.compactMap { g in log.runText(g, today: yesterday).map { (g, $0, log.run(g, today: yesterday) * (g.isFlexible ? 7 : 1)) } }
            .max { $0.2 < $1.2 }
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(thisWeek ? "This week" : "Week of \((days.first ?? today).formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.bentoLabel).foregroundColor(Mono.label)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(tally.done)").font(.metric(44)).foregroundColor(Mono.text)
                        .contentTransition(.numericText())
                    Text(tally.due > 0 ? "of \(tally.due) done" : "nothing due yet").font(.ui(size: 16)).foregroundColor(Mono.label)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    let t = log.tally(goals, on: day)
                    let isSelected = day == selected
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.small) {
                            selected = day
                            if MonthMath.start(of: day) != month { month = MonthMath.start(of: day) }
                        }
                    } label: {
                        VStack(spacing: 7) {
                            Text(day.formatted(.dateTime.weekday(.narrow))).font(.ui(size: 12, weight: .medium))
                                .foregroundColor(isSelected ? Mono.text : Mono.label)
                            DayRing(done: t.done, due: t.due, number: cal.component(.day, from: day), future: day > today)
                            Circle().fill(isSelected ? Mono.text : .clear).frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .accessibilityValue(t.due == 0 ? "No goals" : "\(t.done) of \(t.due) goals done")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            // Always there, always two lines' worth, so the card keeps its height.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                AlgizMark().fill(Color.vitalisLime).frame(width: 11, height: 14).accessibilityHidden(true)
                Text(best.map { "\($0.0.title): \($0.1). A missed day won't end it." }
                     ?? "Keep a goal up for two days and your run shows here. A missed day won't end it.")
                    .font(.ui(size: 13)).foregroundColor(Mono.label)
                    .lineLimit(2, reservesSpace: true)
            }
        }
        .bentoTile(padding: 18)
    }

    // MARK: The chosen day

    private func dayGoals(_ log: GoalLog) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let due = goals.filter { $0.isDue(on: selected) }
        let tally = log.tally(goals, on: selected)
        let title = selected == today ? "Today" : selected.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(size: 20, weight: .bold)).foregroundColor(Mono.text)
                    .contentTransition(.opacity)
                Text(due.isEmpty ? "No goals on this day" : tally.due == 0 ? "Any day this week works" : "\(tally.done) of \(tally.due) done")
                    .font(.bentoLabel).monospacedDigit().foregroundColor(Mono.label)
                    .contentTransition(.numericText())
            }
            .padding(.bottom, due.isEmpty ? 0 : 6)

            ForEach(Array(due.enumerated()), id: \.element.id) { i, goal in
                row(goal, log: log, canTick: selected <= today, first: i == 0)
            }

            if due.isEmpty {
                Button { editor = .new } label: {
                    Label("Add a goal", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bentoPrimary)
                .padding(.top, 14)
            }
        }
        .bentoTile(padding: 18, art: .sprig)
        .animation(Motion.small, value: selected)
    }

    private func row(_ goal: Goal, log: GoalLog, canTick: Bool, first: Bool) -> some View {
        let isDone = log.isDone(goal, on: selected)
        let byLog = log.isDoneByLog(goal, on: selected)
        return HStack(spacing: 12) {
            Button { Haptics.tap(); opened = goal } label: {
                HStack(spacing: 12) {
                    GoalRing(progress: log.progress(goal, on: selected), icon: goal.icon, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.title).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        caption(goal, log: log)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows how it's going")
            Button {
                Haptics.selection()
                withAnimation(Motion.small) { goal.toggle(on: selected) }
                try? context.save()
                if !isDone { Haptics.success() }
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.ui(size: 24, weight: .regular))
                    .foregroundColor(isDone ? .vitalisLime : Mono.text.opacity(canTick ? 0.7 : 0.25))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canTick || byLog)
            .accessibilityLabel(isDone ? "Done" : "Not done")
            .accessibilityHint(byLog ? "Done from your log" : canTick ? "Marks \(goal.title) for this day"
                               : "Days still to come can't be ticked yet")
        }
        .frame(minHeight: 64)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
        }
        .contentShape(Rectangle())
        .contextMenu { menu(goal) }
    }

    /// Under a goal's name: how far along the log says it is, the week's count, or its schedule.
    @ViewBuilder private func caption(_ goal: Goal, log: GoalLog) -> some View {
        HStack(spacing: 6) {
            if goal.isAutomatic {
                let unit = GoalMetric.find(goal.metric, in: GoalMetric.all(goals: targets))?.unit ?? ""
                Text(log.status(goal, on: selected, unit: unit)).contentTransition(.numericText())
            }
            if goal.isFlexible {
                GoalWeekDots(done: log.doneInWeek(goal, of: selected), of: goal.timesPerWeek)
                Text("\(log.doneInWeek(goal, of: selected)) of \(goal.timesPerWeek) this week")
            } else if !goal.isAutomatic {
                if !goal.calendarEventID.isEmpty {
                    Image(systemName: "calendar").font(.ui(size: 11)).accessibilityLabel("In Calendar")
                }
                Text(log.runText(goal) ?? goal.scheduleText)
            }
        }
        .font(.ui(size: 13)).monospacedDigit().foregroundColor(Mono.label).lineLimit(1).minimumScaleFactor(0.8)
        .contentTransition(.numericText())
    }

    @ViewBuilder private func menu(_ goal: Goal) -> some View {
        Button { editor = .edit(goal) } label: { Label("Edit goal", systemImage: "slider.horizontal.3") }
        if !goal.isFlexible {
            if goal.calendarEventID.isEmpty {
                Button { Task { await addToCalendar(goal, message: "Added to Calendar") } } label: {
                    Label("Add to Calendar", systemImage: "calendar.badge.plus")
                }
            } else {
                Button {
                    GoalCalendar.remove(goal); try? context.save()
                    ToastCenter.shared.show("Removed from Calendar")
                } label: { Label("Remove from Calendar", systemImage: "calendar.badge.minus") }
            }
        }
        Button(role: .destructive) { delete(goal) } label: { Label("Delete goal", systemImage: "trash") }
    }

    // MARK: Ideas

    private func ideasCard(_ ideas: [GoalTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ideas from your week").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 4)
            ForEach(Array(ideas.enumerated()), id: \.element.id) { i, idea in
                Button { Haptics.tap(); editor = .idea(idea) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: idea.icon).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text)
                            .frame(width: 36, height: 36)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(idea.title).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                            Text(idea.reason).font(.ui(size: 13)).foregroundColor(Mono.label)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "plus").font(.ui(size: 13, weight: .bold)).foregroundColor(Mono.text)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.white.opacity(0.1)))
                    }
                    .frame(minHeight: 58)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) } }
                .accessibilityHint("Starts a goal")
            }
        }
        .bentoTile(padding: 18)
    }

    // MARK: Goals not due on the chosen day

    @ViewBuilder private func otherGoals(_ log: GoalLog) -> some View {
        let others = goals.filter { !$0.isDue(on: selected) }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Other goals").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                ForEach(Array(others.enumerated()), id: \.element.id) { i, goal in
                    Button { Haptics.tap(); opened = goal } label: {
                        HStack(spacing: 12) {
                            Image(systemName: goal.icon).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.label)
                                .frame(width: 36, height: 36)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(goal.title).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text).lineLimit(1)
                                Text(goal.scheduleText).font(.ui(size: 13)).foregroundColor(Mono.label).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) } }
                    .contextMenu { menu(goal) }
                }
            }
            .bentoTile(padding: 18)
        }
    }

    // MARK: The month

    private func calendar(_ log: GoalLog) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            MonthSwitcher(month: directed, large: true)
            MonthCalendar(month: month, goal: targets.calories, large: true, goals: goals, log: log, selected: $selected)
                .id(month)
                .transition(.push(from: forward ? .trailing : .leading))
                .monthSwipe(directed)
            HStack(spacing: 14) {
                legend(Circle().fill(Color.vitalisLime), "Goal done")
                legend(Circle().strokeBorder(Color.vitalisLime, lineWidth: 1), "Goal due")
                legend(Circle().fill(Color.ncMoss), "Near energy target")
            }
            .padding(.top, 4)
        }
        .clipped()
        .bentoTile(padding: 18)
    }

    private func legend(_ mark: some View, _ text: String) -> some View {
        HStack(spacing: 6) {
            mark.frame(width: 7, height: 7)
            Text(text).font(.ui(size: 12)).foregroundColor(Mono.label)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    // MARK: Saving

    /// A new goal, or one that's just been changed.
    private func save(_ goal: Goal, isNew: Bool, toCalendar: Bool) {
        if isNew { context.insert(goal) }
        try? context.save()
        Haptics.success()
        Task {
            if goal.reminderMinutes >= 0, await !Reminders.schedule(goal) {
                goal.reminderMinutes = -1
                try? context.save()
                ToastCenter.shared.show("Turn on notifications for Avalon in Settings to get reminders.")
                return
            }
            if goal.reminderMinutes < 0 { Reminders.cancel(goal) }
            // The first goals are when a check-in starts to be useful, so that's when it's asked for (once).
            if isNew, GoalNudge.isOn, !ProcessInfo.processInfo.arguments.contains("-uiTestTabs") { await GoalNudge.allow() }
            // An event already in Calendar moves with the goal.
            if (toCalendar && isNew && !goal.isFlexible) || (!isNew && !goal.calendarEventID.isEmpty) {
                if goal.isFlexible { GoalCalendar.remove(goal); try? context.save() }
                else { await addToCalendar(goal, message: isNew ? "Goal added to Calendar" : "Goal saved"); return }
            }
            ToastCenter.shared.show(isNew ? "Goal added" : "Goal saved", branded: true)
        }
    }

    private func addToCalendar(_ goal: Goal, message: String) async {
        do {
            try await GoalCalendar.add(goal)
            try? context.save()
            ToastCenter.shared.show(message, branded: true)
        } catch {
            ToastCenter.shared.show(error.localizedDescription)
        }
    }

    private func delete(_ goal: Goal) {
        opened = nil
        GoalCalendar.remove(goal)
        Reminders.cancel(goal)
        SocialService.shared.unshareGoal(goal.id)
        withAnimation(Motion.page) { context.delete(goal) }
        try? context.save()
    }
}

// MARK: - Pieces

/// A goal's icon in a ring that fills with the day's progress; lime with a check once it's done.
struct GoalRing: View {
    let progress: Double
    let icon: String
    var size: CGFloat = 42

    var body: some View {
        let done = progress >= 1
        ZStack {
            Circle().stroke(Color.white.opacity(0.16), lineWidth: size * 0.07)
            Circle().trim(from: 0, to: progress)
                .stroke(done ? Color.vitalisLime : Mono.text, style: StrokeStyle(lineWidth: size * 0.07, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: icon).font(.ui(size: size * 0.36, weight: .medium))
                .foregroundColor(done ? .vitalisLime : Mono.text)
        }
        .padding(size * 0.035)
        .frame(width: size, height: size)
        .animation(Motion.draw, value: progress)
        .accessibilityHidden(true)
    }
}

/// A day of the week strip: its number inside a ring of how many of its goals were done.
private struct DayRing: View {
    let done: Int, due: Int, number: Int
    let future: Bool

    var body: some View {
        let share = due > 0 ? Double(done) / Double(due) : 0
        ZStack {
            Circle().stroke(Color.white.opacity(due > 0 ? 0.16 : 0.07), lineWidth: 3)
            Circle().trim(from: 0, to: share)
                .stroke(share >= 1 ? Color.vitalisLime : Mono.text, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(number)").font(.ui(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundColor(Mono.text.opacity(future ? 0.4 : 1))
        }
        .frame(width: 36, height: 36)
        .animation(Motion.page, value: share)
    }
}

/// "2 of 3 this week" as dots.
struct GoalWeekDots: View {
    let done: Int, of: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<min(of, 7), id: \.self) { i in
                if i < done { Circle().fill(Color.vitalisLime).frame(width: 7, height: 7) }
                else { Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: 1).frame(width: 7, height: 7) }
            }
        }
        .accessibilityHidden(true)
    }
}

struct GoalChip: View {
    let text: String
    let symbol: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.selection(); action() } label: {
            Label(text, systemImage: symbol)
                .font(.ui(size: 13, weight: .semibold))
                .foregroundColor(on ? Mono.onWhite : Mono.text)
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background { Capsule().fill(on ? Mono.text : Color.white.opacity(0.06)) }
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
