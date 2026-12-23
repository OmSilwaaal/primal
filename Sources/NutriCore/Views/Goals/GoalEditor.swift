import SwiftUI

/// Set or change a goal: what it is (or an idea), whether the log follows it or it's ticked by hand, and when — once,
/// every day, on chosen weekdays, or any few days a week — with an optional end, reminder and Apple Calendar event.
struct GoalEditor: View {
    let day: Date
    let targets: NutrientGoals
    /// The goal, whether it's new, and whether to put it in Apple Calendar.
    let onSave: (Goal, Bool, Bool) -> Void
    private let editing: Goal?
    private let metrics: [GoalMetric]
    @AppStorage("goalsToCalendar") private var toCalendar = true
    @Environment(\.dismiss) private var dismiss

    enum Schedule: Hashable { case once, daily, weekdays, flexible }

    @State private var title = ""
    @State private var icon = "target"
    @State private var kind: GoalTemplate.Kind = .food
    @State private var metric = ""
    @State private var target: Double = 0
    @State private var schedule: Schedule = .daily
    @State private var times = 3
    @State private var date: Date
    @State private var weekdays: Set<Int> = []
    @State private var hasEnd = false
    @State private var end: Date
    @State private var reminds = false
    @State private var remindAt: Date
    @State private var picking = false
    /// The tracking was chosen by hand (or came with an idea), so typing a title leaves it alone.
    @State private var tracked = false
    @FocusState private var typing: Bool

    init(day: Date, start: GoalsView.Editing, targets: NutrientGoals, sunGoal: Int, onSave: @escaping (Goal, Bool, Bool) -> Void) {
        self.day = day
        self.targets = targets
        self.onSave = onSave
        metrics = GoalMetric.all(goals: targets, sunGoal: sunGoal)
        let cal = Calendar.current
        let first = max(day, cal.startOfDay(for: .now))
        _date = State(initialValue: first)
        _end = State(initialValue: cal.date(byAdding: .day, value: 30, to: first) ?? first)
        _remindAt = State(initialValue: cal.date(bySettingHour: 9, minute: 0, second: 0, of: .now) ?? .now)
        switch start {
        case .new:
            editing = nil
        case .idea(let t):
            editing = nil
            _title = State(initialValue: t.title)
            _icon = State(initialValue: t.icon)
            _kind = State(initialValue: t.kind)
            _metric = State(initialValue: t.metric)
            _target = State(initialValue: t.target > 0 ? t.target : metrics.first { $0.id == t.metric }?.suggested ?? 0)
            if t.timesPerWeek > 0 { _schedule = State(initialValue: .flexible); _times = State(initialValue: t.timesPerWeek) }
        case .edit(let g):
            editing = g
            _title = State(initialValue: g.title)
            _icon = State(initialValue: g.icon)
            _metric = State(initialValue: g.metric)
            _target = State(initialValue: g.target)
            _schedule = State(initialValue: g.isOneOff ? .once : g.isFlexible ? .flexible : g.weekdays.isEmpty ? .daily : .weekdays)
            _times = State(initialValue: g.isFlexible ? g.timesPerWeek : 3)
            _weekdays = State(initialValue: Set(g.weekdays))
            _date = State(initialValue: g.start)
            _hasEnd = State(initialValue: g.end != nil && !g.isOneOff)
            if let e = g.end, !g.isOneOff { _end = State(initialValue: e) }
            _reminds = State(initialValue: g.reminderMinutes >= 0)
            if g.reminderMinutes >= 0 {
                _remindAt = State(initialValue: cal.date(bySettingHour: g.reminderMinutes / 60, minute: g.reminderMinutes % 60,
                                                         second: 0, of: .now) ?? .now)
            }
        }
    }

    private static let icons = ["target", "leaf", "carrot", "fish", "fork.knife", "frying.pan", "drop", "waterbottle",
                                "cup.and.saucer", "sun.max", "sunrise", "figure.walk", "moon", "bolt", "flame", "heart", "sparkles"]

    private var chosen: GoalMetric? { GoalMetric.find(metric, in: metrics) }
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        !name.isEmpty && (schedule != .weekdays || !weekdays.isEmpty) && (!hasEnd || schedule == .once || end >= date)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                Text(editing == nil ? "New goal" : "Edit goal").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                    .padding(.top, 20)
                    .accessibilityAddTraits(.isHeader)

                section("Goal") {
                    TextField("", text: $title, prompt: Text("What do you want to do?").foregroundColor(Mono.label))
                        .font(.ui(size: 17, weight: .medium)).foregroundColor(Mono.text)
                        .focused($typing)
                        .submitLabel(.done)
                        // "Eat salmon", "100 g protein": followed from the log without having to ask for it.
                        .onChange(of: title) { _, new in
                            guard editing == nil, !tracked, typing else { return }
                            let found = GoalMetric.inferred(from: new, in: metrics)
                            withAnimation(Motion.small) { metric = found?.metric ?? ""; target = found?.target ?? 0 }
                            if let m = chosen { icon = m.icon }
                        }
                        .padding(.horizontal, 16).frame(minHeight: 52)
                        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    if editing == nil {
                        BentoSegmented(options: GoalTemplate.Kind.allCases.map { ($0, $0.title) }, selection: $kind)
                        FlowLayout(spacing: 8) {
                            ForEach(GoalTemplate.all.filter { $0.kind == kind }) { t in
                                GoalChip(text: t.title, symbol: t.icon, on: title == t.title) { use(t) }
                            }
                        }
                    }
                }

                section("Tracking") {
                    BentoSegmented(options: [(false, "I'll tick it off"), (true, "From my log")], selection: Binding(
                        get: { !metric.isEmpty },
                        set: { on in tracked = true; on ? follow(chosen ?? metrics[0]) : { metric = "" }() }))
                    if let chosen { amount(chosen) }
                }

                section("When") {
                    BentoSegmented(options: [(Schedule.once, "Once"), (.daily, "Every day"), (.weekdays, "Set days"), (.flexible, "Weekly")],
                                   selection: $schedule)
                    if schedule == .weekdays { weekdayPicker }
                    if schedule == .flexible {
                        stepper(times == 1 ? "Once a week" : "\(times) days a week", detail: "Whichever days suit you",
                                minus: times > 1 ? { times -= 1 } : nil, plus: times < 6 ? { times += 1 } : nil)
                    }
                    dateRow(schedule == .once ? "On" : "Starts", $date)
                    if schedule != .once {
                        toggle("Ends", isOn: $hasEnd.animation(Motion.page))
                        if hasEnd { dateRow("Until", $end) }
                    }
                }

                section("Reminder") {
                    toggle("Remind me", isOn: $reminds.animation(Motion.page))
                    if reminds {
                        DatePicker(selection: $remindAt, displayedComponents: .hourAndMinute) {
                            Text("At").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                        }
                        .tint(.vitalisLime)
                    }
                    if editing == nil, schedule != .flexible {
                        toggle("Add to Apple Calendar", detail: "On each day it's due, in an Avalon calendar", isOn: $toCalendar)
                    }
                }

                section("Icon") { iconPicker }

            }
            .padding(.horizontal, 20).padding(.bottom, 30)
            .animation(Motion.small, value: schedule)
            .animation(Motion.small, value: metric)
        }
        .scrollDismissesKeyboard(.interactively)
        // Always in reach, however long the page.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(editing == nil ? "Add goal" : "Save") { save() }
                .buttonStyle(.bentoPrimary)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.5)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background {
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $picking) {
            MetricPicker(metrics: metrics, selected: metric) { follow($0); picking = false }
        }
    }

    // MARK: Pieces

    private func use(_ t: GoalTemplate) {
        typing = false
        title = t.title
        icon = t.icon
        metric = t.metric
        if let m = metrics.first(where: { $0.id == t.metric }) { target = t.target > 0 ? t.target : m.suggested }
        if t.timesPerWeek > 0 { schedule = .flexible; times = t.timesPerWeek } else if schedule == .flexible { schedule = .daily }
    }

    private func follow(_ m: GoalMetric) {
        if metric != m.id || target <= 0 { target = m.suggested }
        metric = m.id
        if name.isEmpty { title = m.name; icon = m.icon }
    }

    /// What's measured, and how much a day.
    private func amount(_ m: GoalMetric) -> some View {
        VStack(spacing: 0) {
            Button { typing = false; picking = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: m.icon).font(.ui(size: 15, weight: .medium)).frame(width: 24)
                    Text(m.name).font(.ui(size: 16, weight: .semibold))
                    Spacer()
                    Text("Change").font(.ui(size: 14)).foregroundColor(Mono.label)
                    Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
                }
                .foregroundColor(Mono.text)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            HStack(spacing: 12) {
                roundStep("minus", "Less", target > m.step ? { change(-1, m) } : nil)
                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(GoalMetric.text(target)).font(.display(32)).foregroundColor(Mono.text)
                            .contentTransition(.numericText())
                        Text(m.unit).font(.ui(size: 15)).foregroundColor(Mono.label)
                    }
                    Text(m.id == GoalMetric.calories ? "near this, each day" : "or more, each day").font(.ui(size: 12)).foregroundColor(Mono.label)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                roundStep("plus", "More", { change(1, m) })
            }
            .padding(.vertical, 14)
        }
        .padding(.horizontal, 16)
        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .transition(.opacity)
    }

    private func change(_ by: Double, _ m: GoalMetric) {
        Haptics.selection()
        withAnimation(Motion.small) { target = max(m.step, ((target / m.step).rounded() + by) * m.step) }
    }

    private func roundStep(_ symbol: String, _ label: String, _ action: (() -> Void)?) -> some View {
        Button { action?() } label: { Image(systemName: symbol) }
            .buttonStyle(.bentoRound)
            .disabled(action == nil)
            .opacity(action == nil ? 0.35 : 1)
            .accessibilityLabel(label)
    }

    private func stepper(_ text: String, detail: String, minus: (() -> Void)?, plus: (() -> Void)?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text).contentTransition(.numericText())
                Text(detail).font(.ui(size: 12)).foregroundColor(Mono.label)
            }
            Spacer()
            roundStep("minus", "Fewer days", minus.map { step in { Haptics.selection(); withAnimation(Motion.small) { step() } } })
            roundStep("plus", "More days", plus.map { step in { Haptics.selection(); withAnimation(Motion.small) { step() } } })
        }
    }

    private var weekdayPicker: some View {
        HStack(spacing: 6) {
            ForEach((0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }, id: \.self) { wd in
                let on = weekdays.contains(wd)
                Button {
                    Haptics.selection()
                    if on { weekdays.remove(wd) } else { weekdays.insert(wd) }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[wd - 1])
                        .font(.ui(size: 14, weight: .semibold))
                        .foregroundColor(on ? Mono.onWhite : Mono.text)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { Capsule().fill(on ? Mono.text : Color.white.opacity(0.06)) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[wd - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var iconPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.icons.contains(icon) ? Self.icons : [icon] + Self.icons, id: \.self) { symbol in
                    Button { Haptics.selection(); icon = symbol } label: {
                        Image(systemName: symbol).font(.ui(size: 16, weight: .medium))
                            .foregroundColor(icon == symbol ? Mono.onWhite : Mono.text)
                            .frame(width: 44, height: 44)
                            .background { Circle().fill(icon == symbol ? Mono.text : Color.white.opacity(0.06)) }
                            .overlay { Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(symbol)
                    .accessibilityAddTraits(icon == symbol ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }

    private func section(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(label).font(.bentoLabel).foregroundColor(Mono.label)
            content()
        }
    }

    private func toggle(_ label: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                if let detail { Text(detail).font(.ui(size: 12)).foregroundColor(Mono.label) }
            }
        }
        .tint(.ncMoss)
    }

    private func dateRow(_ label: String, _ value: Binding<Date>) -> some View {
        DatePicker(selection: value, displayedComponents: .date) {
            Text(label).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
        }
        .tint(.vitalisLime)
    }

    private func save() {
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        let last: Date? = schedule == .once ? start : hasEnd ? cal.startOfDay(for: end) : nil
        let goal = editing ?? Goal(title: name, icon: icon, start: start)
        goal.title = name
        goal.icon = icon
        goal.start = start
        goal.end = last
        goal.weekdays = schedule == .weekdays && weekdays.count < 7 ? weekdays.sorted() : []
        goal.timesPerWeek = schedule == .flexible ? times : 0
        goal.metric = metric
        goal.target = metric.isEmpty ? 0 : target
        let at = cal.dateComponents([.hour, .minute], from: remindAt)
        goal.reminderMinutes = reminds ? (at.hour ?? 9) * 60 + (at.minute ?? 0) : -1
        onSave(goal, editing == nil, toCalendar)
        dismiss()
    }
}

/// Everything the log can follow, to pick one.
private struct MetricPicker: View {
    let metrics: [GoalMetric]
    let selected: String
    let onPick: (GoalMetric) -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Follow from my log").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                    .padding(.top, 24)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(metrics.enumerated()), id: \.element.id) { i, m in
                        Button { Haptics.selection(); onPick(m) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: m.icon).font(.ui(size: 15, weight: .medium)).frame(width: 26)
                                Text(m.name).font(.ui(size: 16, weight: .medium))
                                Spacer()
                                Text("\(GoalMetric.text(m.suggested)) \(m.unit)").font(.ui(size: 14)).foregroundColor(Mono.label)
                                if m.id == selected { Image(systemName: "checkmark").font(.ui(size: 13, weight: .bold)) }
                            }
                            .foregroundColor(Mono.text)
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) } }
                    }
                }
                .padding(.horizontal, 16)
                .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                Text("Suggested amounts follow NIH dietary reference intakes for your age and sex.")
                    .font(.ui(size: 12)).foregroundColor(Mono.label)
            }
            .padding(.horizontal, 20).padding(.bottom, 30)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
        .environment(\.colorScheme, .dark)
    }
}
