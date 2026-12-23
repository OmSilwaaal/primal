import CoreLocation
import SwiftUI

/// Which part of the day it is, from the sun where the phone is: morning runs from just before sunrise until three
/// hours after it, evening from an hour and a half before sunset until the light has gone.
enum DayPart: String, CaseIterable {
    case morning, day, evening, night

    init(date: Date, sunrise: Date, sunset: Date) {
        let sinceRise = date.timeIntervalSince(sunrise) / 60, sinceSet = date.timeIntervalSince(sunset) / 60
        self = if sinceRise < -45 || sinceSet > 45 { .night }
            else if sinceSet > -90 { .evening }
            else if sinceRise < 180 { .morning }
            else { .day }
    }

    /// Without a location, usual hours for the season.
    @MainActor static func at(_ date: Date, season: Season.Kind, location: CLLocation?) -> DayPart {
        if let c = location?.coordinate {
            let sun = SunService.dayTimes(for: date, lat: c.latitude, lon: c.longitude)
            if let rise = sun.sunrise, let set = sun.sunset { return DayPart(date: date, sunrise: rise, sunset: set) }
            // Far north or south: the sun stays up, or down, all day.
            return SunService.elevation(at: date, lat: c.latitude, lon: c.longitude) > 0 ? .day : .night
        }
        let start = Calendar.current.startOfDay(for: date)
        let (rise, set) = switch season {
        case .winter: (7.4, 16.8)
        case .summer: (5.8, 20.5)
        case .spring, .autumn: (6.7, 18.9)
        }
        return DayPart(date: date, sunrise: start.addingTimeInterval(rise * 3600), sunset: start.addingTimeInterval(set * 3600))
    }
}

/// The weather as far as the photos go, from the WMO code Home already fetches.
enum SkyCondition: String, CaseIterable {
    case clear, cloudy, fog, rain, snow, storm

    init(code: Int?) {
        self = switch code ?? 0 {
        case 3: .cloudy
        case 45, 48: .fog
        case 51...67, 80...82: .rain
        case 71...77, 85, 86: .snow
        case 95...99: .storm
        default: .clear
        }
    }
}

/// The photo behind the app, for the season, the weather and the time of day outside. Each has three or more photos;
/// a new one is picked whenever any of those changes and each time the app opens. It crossfades to the next.
@MainActor @Observable
final class SkyBackdrop {
    static let shared = SkyBackdrop()

    private(set) var current: Backdrop
    @ObservationIgnored private var set: String
    @ObservationIgnored private let fixed: Bool
    @ObservationIgnored private var changing: Task<Void, Never>?

    private static let lastKey = "lastBackdrop", codeKey = "lastWeatherCode", codeDateKey = "lastWeatherDate"

    private init() {
        #if DEBUG
        // UI tests and screenshots: a set photo (`-uiTestBackdrop desert`, `-uiTestBackdrop snow-night-1`).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-uiTestBackdrop"), i + 1 < args.count {
            current = Backdrop(rawValue: args[i + 1]); set = ""; fixed = true
            // Changes to another a few seconds in, to watch the crossfade (`-uiTestNextBackdrop rain-night-1`).
            if let j = args.firstIndex(of: "-uiTestNextBackdrop"), j + 1 < args.count {
                Task { try? await Task.sleep(for: .seconds(5)); self.show(Backdrop(rawValue: args[j + 1])) }
            }
            return
        }
        #endif
        fixed = false
        set = Self.setNow()
        current = Self.pick(from: set, not: UserDefaults.standard.string(forKey: Self.lastKey))
        UserDefaults.standard.set(current.rawValue, forKey: Self.lastKey)
    }

    /// Looks outside again: on coming back to the app, when the weather arrives, and every few minutes.
    func refresh() {
        guard !fixed else { return }
        // At most every 15 minutes (WeatherService's own limit), and only where location is already allowed.
        if let place = CLLocationManager().location { Task { await WeatherService.shared.refresh(location: place) } }
        let now = Self.setNow()
        guard now != set else { return }
        set = now
        let next = Self.pick(from: now, not: current.rawValue)
        UserDefaults.standard.set(next.rawValue, forKey: Self.lastKey)
        show(next)
    }

    private func show(_ next: Backdrop) {
        changing?.cancel()
        changing = Task {
            // Decoded before it's shown, so the crossfade starts clean.
            await Task.detached(priority: .utility) { _ = Backdrop.blurred(next) }.value
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 1.6)) { current = next }
            GlassLight.shared.setSession(next)
        }
    }

    /// Kept for the next launch, which is on screen before the weather has been fetched.
    func remember(code: Int) {
        UserDefaults.standard.set(code, forKey: Self.codeKey)
        UserDefaults.standard.set(Date.now, forKey: Self.codeDateKey)
        refresh()
    }

    private static func setNow(_ now: Date = .now) -> String {
        let place = CLLocationManager().location
        let season = Season(date: now, latitude: place?.coordinate.latitude).kind
        var code: Int?
        if let seen = UserDefaults.standard.object(forKey: codeDateKey) as? Date, now.timeIntervalSince(seen) < 3 * 3600 {
            code = UserDefaults.standard.integer(forKey: codeKey)
        }
        return name(season: season, sky: SkyCondition(code: code), part: DayPart.at(now, season: season, location: place))
    }

    /// The photos for each kind of sky and time of day (`Sky-<name>` in the asset catalog). A good photo can serve more
    /// than one: a pink dawn suits spring and summer. Greys, whites, sunsets, northern lights and clear colours only;
    /// nothing brown, which is hard to read on.
    nonisolated static let photos: [String: [String]] = [
        "winter-morning": ["winter-morning-3", "winter-evening-2", "winter-evening-3", "winter-evening-4"],
        "winter-day": ["winter-day-1", "winter-day-2", "winter-day-3", "winter-day-4"],
        "winter-evening": ["winter-evening-1", "winter-evening-2", "winter-evening-3", "winter-evening-4"],
        "winter-night": ["winter-night-1", "winter-night-2", "winter-night-3", "winter-night-4"],
        "spring-morning": ["fog-evening-3", "cloudy-morning-1", "summer-morning-4", "fog-evening-2"],
        "spring-day": ["spring-day-1", "summer-day-2", "summer-day-4"],
        "spring-evening": ["spring-evening-1", "spring-evening-2", "summer-evening-3", "autumn-evening-1"],
        "spring-night": ["spring-night-2", "spring-night-3", "summer-night-1"],
        "summer-morning": ["summer-morning-4", "fog-evening-3", "cloudy-morning-1", "summer-evening-2"],
        "summer-day": ["summer-day-2", "summer-day-3", "summer-day-4"],
        "summer-evening": ["summer-evening-1", "summer-evening-2", "summer-evening-3", "summer-evening-4"],
        "summer-night": ["summer-night-1", "summer-night-2", "summer-night-3"],
        "autumn-morning": ["autumn-morning-1", "autumn-morning-2", "fog-evening-2"],
        "autumn-day": ["cloudy-day-1", "cloudy-day-2", "autumn-morning-1", "summer-day-2"],
        "autumn-evening": ["autumn-evening-1", "cloudy-night-3", "summer-evening-1", "spring-evening-2"],
        "autumn-night": ["autumn-night-1", "winter-night-1", "spring-night-2", "summer-night-2"],
        "cloudy-morning": ["cloudy-morning-1", "cloudy-morning-2", "cloudy-morning-3"],
        "cloudy-day": ["cloudy-day-1", "cloudy-day-2", "cloudy-day-3", "cloudy-day-4"],
        "cloudy-evening": ["cloudy-evening-1", "cloudy-evening-2", "cloudy-night-3"],
        "cloudy-night": ["cloudy-night-2", "cloudy-night-3", "cloudy-evening-2"],
        "fog-morning": ["fog-morning-2", "fog-day-1", "fog-day-4", "fog-evening-3"],
        "fog-day": ["fog-day-1", "fog-day-2", "fog-day-3", "fog-day-4"],
        "fog-evening": ["fog-evening-2", "fog-evening-3", "fog-morning-2"],
        "fog-night": ["fog-night-2", "fog-night-3", "snow-night-1"],
        "rain-morning": ["rain-morning-1", "rain-morning-2", "rain-day-1"],
        "rain-day": ["rain-day-1", "rain-day-2", "rain-day-3"],
        "rain-evening": ["rain-evening-1", "rain-day-1", "storm-day-1"],
        "rain-night": ["rain-night-1", "rain-night-2", "fog-night-2"],
        "snow-morning": ["snow-morning-2", "snow-morning-3", "winter-morning-3"],
        "snow-day": ["snow-day-1", "snow-day-2", "snow-day-3", "snow-day-4"],
        "snow-evening": ["snow-evening-1", "snow-evening-2", "snow-evening-3"],
        "snow-night": ["snow-night-1", "snow-night-2", "snow-night-3"],
        "storm-day": ["storm-day-1", "cloudy-night-2", "cloudy-evening-2"],
    ]

    /// The set of photos for what it's like outside. A clear sky looks different in every season; rain, fog, snow and
    /// grey days have sets of their own.
    nonisolated static func name(season: Season.Kind, sky: SkyCondition, part: DayPart) -> String {
        let set = sky == .clear ? "\(season)-\(part)" : "\(sky)-\(part)"
        return sky == .storm ? "storm-day" : set
    }

    nonisolated static func pick(from set: String, not last: String?) -> Backdrop {
        let names = photos[set] ?? []
        return Backdrop(rawValue: names.filter { $0 != last }.randomElement() ?? names.first ?? Backdrop.forest.rawValue)
    }
}
