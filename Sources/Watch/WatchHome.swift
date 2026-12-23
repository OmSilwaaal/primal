import SwiftUI
#if canImport(NutriCore)
@testable import NutriCore   // the app's tests draw this screen
#endif

/// The whole watch app: today's ring, water in one tap, and recent foods to log again.
struct WatchHome: View {
    let state: WatchState
    var added: String?
    let act: (WatchAction.Kind, String) -> Void

    private var s: WidgetSnapshot { state.today }
    private let paper = Color(red: 242 / 255, green: 241 / 255, blue: 236 / 255)

    var body: some View {
        VStack(spacing: 10) {
            TodayFace(snapshot: s, main: .calories, rows: [.protein, .water], look: .ink)
                .padding(.bottom, 2)
            if !s.isEmpty {
                HStack(spacing: 6) {
                    water(250)
                    water(500)
                }
                if !state.foods.isEmpty {
                    Text("Log again").font(TodayFace.font(13)).foregroundColor(paper.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    ForEach(state.foods) { food in
                        Button { act(.food(food.id), "Added \(food.name)") } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(food.name).font(TodayFace.font(14)).lineLimit(2).multilineTextAlignment(.leading)
                                    Text("\(food.amount) · \(Int(food.kcal)) kcal").font(TodayFace.font(11)).opacity(0.65)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "plus").font(.system(size: 13, weight: .light))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 44)
                            .background(paper.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundColor(paper)
        .overlay(alignment: .top) {
            if let added {
                Text(added).font(TodayFace.font(13)).foregroundColor(.black).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(paper, in: Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func water(_ ml: Int) -> some View {
        Button { act(.water(ml: Double(ml)), "Added \(ml) ml") } label: {
            HStack(spacing: 4) {
                Image(systemName: "drop").font(.system(size: 12, weight: .light))
                Text("\(ml) ml").font(TodayFace.font(14)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(paper.opacity(0.12), in: Capsule())
        }
        .accessibilityLabel("Add \(ml) millilitres of water")
    }
}
