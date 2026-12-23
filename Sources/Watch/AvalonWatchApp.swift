import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct AvalonWatchApp: App {
    @StateObject private var link = PhoneLink()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ScrollView {
                WatchHome(state: link.state, added: link.added) { link.act($0, saying: $1) }
            }
            .onChange(of: phase) { _, now in if now == .active { link.newDay() } }
        }
    }
}

/// The watch's side: keeps the last numbers the phone sent, and sends each tap to be logged there. A tap shows at once
/// and is delivered later if the phone is away.
@MainActor
final class PhoneLink: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var state: WatchState
    @Published private(set) var added: String?
    private static let foodsKey = "foods"

    override init() {
        let foods = UserDefaults.standard.data(forKey: Self.foodsKey).flatMap { try? JSONDecoder().decode([WatchFood].self, from: $0) }
        state = WatchState(today: WidgetSnapshot.load() ?? .empty, foods: foods ?? [])
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func newDay() { if let today = WidgetSnapshot.load() { state.today = today } }

    func act(_ kind: WatchAction.Kind, saying words: String) {
        newDay()
        WCSession.default.transferUserInfo(WatchAction(kind).message)
        WKInterfaceDevice.current().play(.success)
        switch kind {
        case .water(let ml): state.today.waterLitres += ml / 1000
        case .food(let id): state.today.calories += state.foods.first { $0.id == id }?.kcal ?? 0
        }
        state.today.save()
        withAnimation(.smooth) { added = words }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.smooth) { if added == words { added = nil } }
        }
    }

    private func take(_ new: WatchState) {
        state = new
        new.today.save()
        UserDefaults.standard.set(try? JSONEncoder().encode(new.foods), forKey: Self.foodsKey)
        newDay()
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let new = WatchState(message: context) else { return }
        Task { @MainActor in take(new) }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard let new = WatchState(message: session.receivedApplicationContext) else { return }
        Task { @MainActor in take(new) }
    }
}
