import SwiftUI
import SwiftData

/// Send friends what you're eating: who to, the foods (from today's log in a tap, or typed), and a short note.
/// Only names go: no calories, no amounts.
struct SendMealSheet: View {
    /// Already chosen, when it's opened from a friend or a logged meal.
    var to: BasicProfile? = nil
    var foods: String? = nil
    @StateObject private var social = SocialService.shared
    @Query private var today: [MealEntry]
    @State private var chosen: Set<UUID> = []
    @State private var text = ""
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field { case foods, note }

    init(to: BasicProfile? = nil, foods: String? = nil) {
        self.to = to
        self.foods = foods
        let start = Calendar.current.startOfDay(for: .now)
        _today = Query(filter: #Predicate<MealEntry> { $0.date >= start }, sort: \MealEntry.date)
        _chosen = State(initialValue: to.map { [$0.userId] } ?? [])
        _text = State(initialValue: foods ?? "")
    }

    /// Today's meals as one line each: "Breakfast" → "Scrambled eggs, Latte".
    private var meals: [(slot: String, foods: String)] {
        var slots: [(slot: String, names: [String])] = []
        for m in today {
            let slot = MealSlot.name(for: m.date), name = Self.short(m.foodName)
            if let i = slots.firstIndex(where: { $0.slot == slot }) {
                if !slots[i].names.contains(name) { slots[i].names.append(name) }
            } else { slots.append((slot, [name])) }
        }
        return slots.map { ($0.slot, $0.names.joined(separator: ", ")) }
    }

    /// "Chicken breast, roasted, no skin" is "Chicken breast" to a friend.
    static func short(_ name: String) -> String { name.components(separatedBy: ",").first ?? name }

    private var ready: Bool { !chosen.isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sending }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                Text("Send a meal").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                    .padding(.top, 24)
                    .accessibilityAddTraits(.isHeader)

                part("To") {
                    FlowLayout(spacing: 8) {
                        ForEach(social.friends) { friend in
                            let on = chosen.contains(friend.userId)
                            Button {
                                Haptics.selection()
                                if on { chosen.remove(friend.userId) } else { chosen.insert(friend.userId) }
                            } label: {
                                HStack(spacing: 8) {
                                    AvatarView(url: friend.avatarUrl, name: friend.name, size: 26)
                                    Text(friend.name).font(.ui(size: 14, weight: .semibold))
                                    if on { Image(systemName: "checkmark").font(.ui(size: 11, weight: .bold)) }
                                }
                                .foregroundColor(on ? Mono.onWhite : Mono.text)
                                .padding(.leading, 7).padding(.trailing, 13).frame(minHeight: 40)
                                .background { Capsule().fill(on ? Mono.text : Color.white.opacity(0.06)) }
                                .overlay { Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }

                part("What you're eating") {
                    if !meals.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(meals.enumerated()), id: \.element.slot) { i, meal in
                                let on = text == meal.foods
                                Button { Haptics.selection(); focus = nil; text = meal.foods } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(meal.slot).font(.ui(size: 13)).foregroundColor(Mono.label)
                                            Text(meal.foods).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text)
                                                .lineLimit(2).multilineTextAlignment(.leading)
                                        }
                                        Spacer(minLength: 8)
                                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.ui(size: 20))
                                            .foregroundColor(on ? .vitalisLime : Mono.label)
                                    }
                                    .padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) } }
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 16)
                        .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    field("Or type it: ramen, gyoza, iced tea", text: $text, focus: .foods)
                }

                part("Note") { field("Say something (optional)", text: $note, focus: .note) }

                VStack(spacing: 10) {
                    Button { Task { await send() } } label: {
                        Text(sending ? "Sending…" : "Send").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bentoPrimary)
                    .disabled(!ready)
                    .opacity(ready ? 1 : 0.5)
                    Text(error ?? "They'll see the foods and your note. Never calories or amounts.")
                        .font(.ui(size: 13)).foregroundColor(error == nil ? Mono.label : .ncError)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            if social.friends.isEmpty { await social.refreshFriends() }
            if chosen.isEmpty, social.friends.count == 1 { chosen = [social.friends[0].userId] }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .glassSheetBackground()
        .presentationCornerRadius(Bento.radius)
        .environment(\.colorScheme, .dark)
    }

    private func part(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.bentoLabel).foregroundColor(Mono.label)
            content()
        }
    }

    private func field(_ prompt: String, text: Binding<String>, focus field: Field) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundColor(Mono.label), axis: .vertical)
            .font(.ui(size: 16)).foregroundColor(Mono.text)
            .lineLimit(1...4)
            .focused($focus, equals: field)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .liquidGlassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityLabel(field == .foods ? "What you're eating" : "Note")
    }

    private func send() async {
        sending = true
        defer { sending = false }
        error = await social.sendMeal(text, note: note, to: Array(chosen))
        guard error == nil else { return }
        Haptics.success()
        let names = social.friends.filter { chosen.contains($0.userId) }.map(\.name)
        ToastCenter.shared.show(names.count == 1 ? "Sent to \(names[0])" : "Sent to \(names.count) friends", branded: true)
        dismiss()
    }
}

/// A meal sent between friends: who, when, the foods and note, then (for the reader) reactions and logging it too, or
/// (for the sender) how they reacted.
struct SentMealCard: View {
    let meal: SentMeal
    /// Whoever it's with, when that isn't already on screen.
    var friend: BasicProfile? = nil
    var onLog: (String) -> Void
    @StateObject private var social = SocialService.shared
    @State private var reporting = false

    private var isMine: Bool { meal.senderId == social.myId }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let friend { AvatarView(url: friend.avatarUrl, name: friend.name, size: 34) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(isMine ? "You sent" : friend?.name ?? "Sent you").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                        .lineLimit(1)
                    Text(when).font(.ui(size: 12)).foregroundColor(Mono.label)
                }
                Spacer(minLength: 8)
                if !isMine && meal.seenAt == nil {
                    Circle().fill(Color.vitalisLime).frame(width: 8, height: 8).accessibilityLabel("New")
                }
                Menu {
                    Button(role: .destructive) { Task { await social.remove(meal) } } label: { Label("Remove", systemImage: "trash") }
                    if !isMine { Button { reporting = true } label: { Label("Report", systemImage: "flag") } }
                } label: {
                    Image(systemName: "ellipsis").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.label)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel("More options for this meal")
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(meal.foods).font(.ui(size: 18, weight: .medium)).foregroundColor(Mono.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !meal.note.isEmpty {
                    Text(meal.note).font(.ui(size: 15)).foregroundColor(Mono.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if isMine {
                if let reaction = meal.reaction {
                    Label(reaction.title, systemImage: reaction.icon + (reaction == .want ? "" : ".fill"))
                        .font(.ui(size: 13, weight: .medium)).foregroundColor(.vitalisLime)
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(MealReaction.allCases) { reaction in
                        let on = meal.reaction == reaction
                        Button { Haptics.selection(); Task { await social.react(reaction, to: meal) } } label: {
                            Image(systemName: reaction.icon + (on && reaction != .want ? ".fill" : ""))
                                .font(.ui(size: 15, weight: .medium))
                                .foregroundColor(on ? Mono.onWhite : Mono.text)
                                .frame(width: 44, height: 44)
                                .background { Circle().fill(on ? Mono.text : Color.white.opacity(0.07)) }
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(reaction.title)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Spacer(minLength: 8)
                    Button("Log this too") { Haptics.tap(); onLog(meal.foods) }
                        .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 40))
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .vitalisGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .confirmationDialog("Report this meal?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach([ReportReason.harassment, .spam, .other]) { reason in
                Button(reason.label) {
                    Task {
                        let error = await social.report(meal.senderId, reason: reason, detail: "Sent meal: \(meal.foods) / \(meal.note)")
                        ToastCenter.shared.show(error ?? "Thanks. We'll review it.")
                    }
                }
            }
        } message: { Text("Reports are private. They won't know who sent it.") }
    }

    private var when: String {
        -meal.createdAt.timeIntervalSinceNow < 60 ? "Just now" : meal.createdAt.formatted(.relative(presentation: .named))
    }
}
