import SwiftUI

/// Sleep, recovery, movement and workouts from Apple Health, in one calm page.
struct HealthSheet: View {
    @ObservedObject private var health = HealthKitManager.shared
    @State private var day: HealthDay?
    @State private var asking = false
    @Environment(\.dismiss) private var dismiss

    private var connected: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoHealth") { return true }
        #endif
        return health.isAuthorized && !health.needsSleepPermission
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Sleep and activity").font(.display(26)).foregroundColor(Mono.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.bentoRound).accessibilityLabel("Close")
                }
                if !connected {
                    connect
                } else if let day {
                    if day.isEmpty { nothing } else { page(day) }
                    note(day)
                } else {
                    ProgressView().tint(Mono.text).frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(20)
        }
        .task(id: connected) { if connected { day = await health.healthDay() } }
        .presentationDetents([.large])
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
    }

    @ViewBuilder private func page(_ d: HealthDay) -> some View {
        if !d.nights.isEmpty { sleep(d) }
        if let r = d.recovery { recovery(r, d) }
        HStack(spacing: 14) {
            number("Steps", Int(d.steps).formatted(), "")
            number("Burned", Int(d.burned).formatted(), "kcal")
        }
        .fixedSize(horizontal: false, vertical: true)
        if !d.workouts.isEmpty { workouts(d.workouts) }
    }

    private func sleep(_ d: HealthDay) -> some View {
        let longest = max(9 * 3600, d.nights.map(\.asleep).max() ?? 0)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.lastNight == nil ? "Sleep" : "Last night").font(.bentoLabel).foregroundColor(Mono.label)
                    Text(d.lastNight.map { Self.time($0.asleep) } ?? "–").font(.display(40)).foregroundColor(Mono.text)
                }
                Spacer()
                if let average = d.averageSleep {
                    Text("\(Self.time(average)) a night this week").font(.ui(size: 13)).foregroundColor(Mono.label)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(d.nights) { n in
                    VStack(spacing: 6) {
                        Capsule().fill(n.asleep >= 7 * 3600 ? Color.vitalisLime : Color.white.opacity(0.35))
                            .frame(height: max(10, 90 * n.asleep / longest)).frame(height: 90, alignment: .bottom)
                        Text(n.day.formatted(.dateTime.weekday(.narrow))).font(.mono(10, .semibold)).foregroundColor(Mono.label)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(n.day.formatted(.dateTime.weekday(.wide))), \(Self.time(n.asleep))")
                }
            }
            if let n = d.lastNight, n.deep + n.rem > 0 {
                Text("Deep \(Self.time(n.deep)) · REM \(Self.time(n.rem)) · Core \(Self.time(n.core))")
                    .font(.ui(size: 13)).foregroundColor(Mono.label)
            }
        }
        .bentoTile()
    }

    private func recovery(_ r: HealthDay.Recovery, _ d: HealthDay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recovery").font(.bentoLabel).foregroundColor(Mono.label)
            Text(r == .good ? "Well rested" : r == .low ? "Take it easier today" : "About your usual").font(.display(24)).foregroundColor(Mono.text)
            if let h = d.hrv { line("Heart rate variability", "\(Int(h.now)) ms", "usually \(Int(h.usual))") }
            if let h = d.restingHR { line("Resting heart rate", "\(Int(h.now)) bpm", "usually \(Int(h.usual))") }
        }
        .bentoTile()
    }

    private func line(_ name: LocalizedStringKey, _ value: String, _ usual: LocalizedStringKey) -> some View {
        HStack {
            Text(name).foregroundColor(Mono.label)
            Spacer()
            Text(value).foregroundColor(Mono.text)
            Text(usual).foregroundColor(Mono.label)
        }
        .font(.ui(size: 14)).lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func number(_ name: LocalizedStringKey, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.bentoLabel).foregroundColor(Mono.label)
            HStack(alignment: .lastTextBaseline, spacing: 5) {
                Text(value).font(.display(28)).foregroundColor(Mono.text).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.ui(size: 13)).foregroundColor(Mono.label) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .bentoTile()
        .accessibilityElement(children: .combine)
    }

    private func workouts(_ all: [HealthDay.Workout]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Workouts this week").font(.bentoLabel).foregroundColor(Mono.label)
            ForEach(all.prefix(8)) { w in
                HStack(spacing: 12) {
                    Image(systemName: w.icon).font(.system(size: 18, weight: .light)).foregroundColor(Mono.text).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.name).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text)
                        Text(w.start.formatted(.dateTime.weekday(.wide).hour().minute())).font(.ui(size: 12)).foregroundColor(Mono.label)
                    }
                    Spacer()
                    Text("\(Int(w.minutes.rounded())) min" + (w.kcal >= 1 ? " · \(Int(w.kcal)) kcal" : "")).font(.ui(size: 13)).foregroundColor(Mono.label)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .bentoTile()
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("See how you slept, how recovered you are, and what you burned, next to what you eat.")
                .font(.light(22)).foregroundColor(Mono.text).fixedSize(horizontal: false, vertical: true)
            Text("Read from Apple Health and kept on this iPhone.").font(.ui(size: 14)).foregroundColor(Mono.label)
            Button {
                asking = true
                Task {
                    try? await health.requestAuthorization()
                    if health.isAuthorized { UserDefaults.standard.set(true, forKey: HealthKitManager.askedForSleepKey) }
                    day = await health.healthDay()
                    asking = false
                }
            } label: { Text("Connect Apple Health") }
                .buttonStyle(.bentoPrimary).disabled(asking)
        }
        .bentoTile()
    }

    private var nothing: some View {
        Text("Nothing in Apple Health yet. If you turned off access, switch it on in Settings › Health › Data Access.")
            .font(.ui(size: 15)).foregroundColor(Mono.text).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).bentoTile()
    }

    private func note(_ d: HealthDay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !d.sources.isEmpty { Text("From \(d.sources.formatted(.list(type: .and)))") }
            Text("Other watches, rings and straps appear here once their own app is set to share with Apple Health.")
            Text("General information, not medical advice.")
        }
        .font(.ui(size: 12)).foregroundColor(Mono.label).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }

    static func time(_ t: TimeInterval) -> String {
        let m = Int((t / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}
