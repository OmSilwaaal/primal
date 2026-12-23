import SwiftUI
import MapKit

/// Real food sources nearby (see `PlaceSearch`): line-drawn pins with the distance on a dark map, category chips,
/// thick-glass place detail. Each category's results are kept until you move about 2 km, so switching chips is
/// instant and stays inside Apple's search limits.
struct PlacesMapView: View {
    @StateObject private var locationManager = LocationManager()
    @State private var searchResults: [MKMapItem] = []
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selectedKind: PlaceKind = .farm
    @State private var isSearching = false

    @State private var selectedItem: MKMapItem?
    /// Where the map was before flying into a place, to go back to on close.
    @State private var cameraBeforeZoom: MapCamera?
    /// The camera where the map last came to rest.
    @State private var restingCamera: MapCamera?
    /// A flight to a camera: bumping `flights` plays it (see `flightKeyframes`).
    @State private var flights = 0
    @State private var flightTarget: MapCamera?
    @State private var flightDuration = 2.0
    /// 3D buildings: on while you're at a place (and on the way there and back), flat over the overview, where
    /// they cost drawing time and show nothing.
    @State private var threeD = false
    @State private var flattenTask: Task<Void, Never>?
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var hasAutoSearched = false
    /// Opening hours found so far, by place (see `PlaceHours`), and the time they're read at.
    @State private var hours: [String: PlaceHours] = [:]
    @State private var hoursTask: Task<Void, Never>?
    @State private var now = Date.now
    @State private var cache: [PlaceKind: (center: CLLocation, items: [MKMapItem])] = [:]

    var body: some View {
        ZStack {
            // No backdrop here: ContentView draws one that stays still while tabs change.
            switch locationManager.authorizationStatus {
            case .notDetermined:
                permissionPrompt(label: "Find sources nearby",
                                 text: "Allow location to find farms, butchers, farmers markets and organic shops near you.",
                                 button: "Enable location") { locationManager.requestPermission() }
            case .denied, .restricted:
                permissionPrompt(label: "Location off", text: "Turn on location in Settings to use the map.",
                                 button: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            default:
                mapContent
            }
        }
        .onAppear {
            if locationManager.authorizationStatus == .authorizedWhenInUse || locationManager.authorizationStatus == .authorizedAlways {
                locationManager.startUpdating()
                if locationManager.location != nil { searchPlaces() }
            }
        }
        .onDisappear {
            locationManager.stopUpdating()
            searchTask?.cancel()
            hoursTask?.cancel()
        }
        // Places open and close while the map is up.
        .task {
            while !Task.isCancelled {
                now = .now
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .onChange(of: locationManager.location) { _, location in
            // First fix after the tab opens triggers the initial search; later GPS jitter doesn't.
            if location != nil, !hasAutoSearched {
                hasAutoSearched = true
                searchPlaces()
            }
        }
    }

    private var mapContent: some View {
        ZStack {
            Map(position: $position) {
                UserAnnotation {
                    Circle().fill(Color.ncMoss).frame(width: 16, height: 16)
                        .padding(8)
                        .background(Circle().fill(Color.ncMoss.opacity(0.18)))
                }
                ForEach(searchResults, id: \.self) { item in
                    // The name shows under each pin (MapKit drops names that would overlap and brings them back
                    // as you zoom in). The pin is the place's logo; tapping it flies in and shows a model of it.
                    Annotation(item.name ?? selectedKind.label, coordinate: item.placemark.coordinate, anchor: .center) {
                        PlacePin(kind: selectedKind, selected: selectedItem == item, status: status(of: item)) { select(item) }
                            .accessibilityLabel([item.name ?? selectedKind.noun.one, distance(to: item), status(of: item).text(in: item.timeZone)]
                                .compactMap { $0 }.joined(separator: ", "))
                    }
                    .annotationTitles(.automatic)
                }
            }
            // Buildings in 3D near a place. Switched on as a flight starts (still high up, so nothing pops) and off
            // only once the flight back out has finished.
            .mapStyle(.standard(elevation: threeD ? .realistic : .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControls { }
            .onMapCameraChange(frequency: .onEnd) { restingCamera = $0.camera }
            // Flights in to a place and back out, zooming at an even pace all the way and easing in and out.
            .mapCameraKeyframeAnimator(trigger: flights) { start in
                let path = Self.flightPath(from: start, to: flightTarget ?? start)
                let step = flightDuration / Double(Self.flightSteps)
                KeyframeTrack(\MapCamera.distance) {
                    CubicKeyframe(path[0].distance, duration: step); CubicKeyframe(path[1].distance, duration: step)
                    CubicKeyframe(path[2].distance, duration: step); CubicKeyframe(path[3].distance, duration: step)
                    CubicKeyframe(path[4].distance, duration: step); CubicKeyframe(path[5].distance, duration: step)
                    CubicKeyframe(path[6].distance, duration: step); CubicKeyframe(path[7].distance, duration: step)
                    CubicKeyframe(path[8].distance, duration: step); CubicKeyframe(path[9].distance, duration: step)
                }
                KeyframeTrack(\MapCamera.centerCoordinate) {
                    CubicKeyframe(path[0].centerCoordinate, duration: step); CubicKeyframe(path[1].centerCoordinate, duration: step)
                    CubicKeyframe(path[2].centerCoordinate, duration: step); CubicKeyframe(path[3].centerCoordinate, duration: step)
                    CubicKeyframe(path[4].centerCoordinate, duration: step); CubicKeyframe(path[5].centerCoordinate, duration: step)
                    CubicKeyframe(path[6].centerCoordinate, duration: step); CubicKeyframe(path[7].centerCoordinate, duration: step)
                    CubicKeyframe(path[8].centerCoordinate, duration: step); CubicKeyframe(path[9].centerCoordinate, duration: step)
                }
                KeyframeTrack(\MapCamera.pitch) {
                    CubicKeyframe(path[0].pitch, duration: step); CubicKeyframe(path[1].pitch, duration: step)
                    CubicKeyframe(path[2].pitch, duration: step); CubicKeyframe(path[3].pitch, duration: step)
                    CubicKeyframe(path[4].pitch, duration: step); CubicKeyframe(path[5].pitch, duration: step)
                    CubicKeyframe(path[6].pitch, duration: step); CubicKeyframe(path[7].pitch, duration: step)
                    CubicKeyframe(path[8].pitch, duration: step); CubicKeyframe(path[9].pitch, duration: step)
                }
                KeyframeTrack(\MapCamera.heading) {
                    CubicKeyframe(path[0].heading, duration: step); CubicKeyframe(path[1].heading, duration: step)
                    CubicKeyframe(path[2].heading, duration: step); CubicKeyframe(path[3].heading, duration: step)
                    CubicKeyframe(path[4].heading, duration: step); CubicKeyframe(path[5].heading, duration: step)
                    CubicKeyframe(path[6].heading, duration: step); CubicKeyframe(path[7].heading, duration: step)
                    CubicKeyframe(path[8].heading, duration: step); CubicKeyframe(path[9].heading, duration: step)
                }
            }
            .environment(\.colorScheme, .dark)
            .ownsSidewaysSwipes()   // they move the map
            .ignoresSafeArea()

            VStack(spacing: 12) {
                header
                Spacer()
                if let searchError { StatusPill(text: searchError) }
                if let item = selectedItem {
                    PlaceDetailCard(item: item, kind: selectedKind, distance: distance(to: item), status: status(of: item)) { deselect() }
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                FilterWheel(options: PlaceKind.allCases, selection: $selectedKind)
                    .tourTarget(.mapKinds)
                    .padding(.bottom, 104) // clears the tab bar, including the edge chips' downward arc
                    .onChange(of: selectedKind) { _, _ in
                        AppTour.shared.did(.changedMapKind)
                        selectedItem = nil
                        cameraBeforeZoom = nil
                        threeD = false
                        searchPlaces()
                    }
            }
        }
    }

    /// Flies down to the place, tilting towards it, and opens its card.
    private func select(_ item: MKMapItem) {
        Haptics.selection()
        if selectedItem == nil { cameraBeforeZoom = restingCamera }
        flattenTask?.cancel()
        threeD = true
        withAnimation(Motion.small) { selectedItem = item }
        // Pulled back far enough to see the place and its street, tilted so its buildings stand up. The camera aims
        // a little short of the place (towards you), so the place and its model stand in the open map above the
        // card rather than behind it.
        fly(to: MapCamera(centerCoordinate: Self.aimPoint(for: item.placemark.coordinate),
                          distance: Self.flyDistance, heading: Self.flyHeading, pitch: 50), duration: 2.0)
    }

    private func fly(to camera: MapCamera, duration: Double) {
        flightTarget = camera
        flightDuration = duration
        flights &+= 1
    }

    private static let flyDistance: CLLocationDistance = 1400
    private static let flyHeading: CLLocationDirection = 20
    /// How far short of the place the camera aims, as a share of its distance.
    private static let aimShort = 0.125
    private static let flightSteps = 10

    /// The ground point the camera looks at: `aimShort` of its distance back from the place, towards the viewer.
    private static func aimPoint(for place: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        let back = flyDistance * aimShort
        let bearing = (flyHeading + 180) * .pi / 180
        let metresPerDegree = 111_320.0
        return CLLocationCoordinate2D(
            latitude: place.latitude + back * cos(bearing) / metresPerDegree,
            longitude: place.longitude + back * sin(bearing) / (metresPerDegree * cos(place.latitude * .pi / 180)))
    }

    /// The cameras a flight passes through, one per step, ending on `to`. Zoom moves evenly in scale (a straight
    /// line in height zooms almost all at the end, which jumped), the whole flight eases in and out, and the camera
    /// reaches the place a little before it finishes zooming so the place stays put while it settles.
    static func flightPath(from a: MapCamera, to b: MapCamera) -> [MapCamera] {
        func ease(_ t: Double) -> Double { let t = min(1, max(0, t)); return t * t * t * (t * (6 * t - 15) + 10) }
        var heading = b.heading
        while heading - a.heading > 180 { heading -= 360 }
        while heading - a.heading < -180 { heading += 360 }
        let logA = log(max(1, a.distance)), logB = log(max(1, b.distance))
        return (1...flightSteps).map { i in
            let t = Double(i) / Double(flightSteps)
            let p = ease(t), q = ease(t / 0.8)
            return MapCamera(
                centerCoordinate: CLLocationCoordinate2D(
                    latitude: a.centerCoordinate.latitude + (b.centerCoordinate.latitude - a.centerCoordinate.latitude) * q,
                    longitude: a.centerCoordinate.longitude + (b.centerCoordinate.longitude - a.centerCoordinate.longitude) * q),
                distance: exp(logA + (logB - logA) * p),
                heading: a.heading + (heading - a.heading) * p,
                pitch: a.pitch + (b.pitch - a.pitch) * p)
        }
    }

    /// Closes the card and glides back out to where you were.
    private func deselect() {
        withAnimation(Motion.small) { selectedItem = nil }
        if let cameraBeforeZoom {
            fly(to: cameraBeforeZoom, duration: 1.7)
        } else if let here = locationManager.location {
            withAnimation(.easeInOut(duration: 1.2)) { frame(searchResults, around: here) }
        }
        cameraBeforeZoom = nil
        flattenTask?.cancel()
        flattenTask = Task {
            try? await Task.sleep(for: .seconds(1.9))
            if !Task.isCancelled, selectedItem == nil { threeD = false }
        }
    }

    /// What the search is doing: no fix yet (it can't search without one), searching, or what it found.
    private var headerText: String {
        if locationManager.location == nil {
            return locationManager.failed ? "CAN'T FIND YOUR LOCATION" : "FINDING YOUR LOCATION…"
        }
        if isSearching { return "SEARCHING \(selectedKind.noun.many.uppercased())…" }
        let n = searchResults.count
        return "\(n) \((n == 1 ? selectedKind.noun.one : selectedKind.noun.many).uppercased()) WITHIN \(Units.distance(metres: selectedKind.radiusMeters).uppercased())"
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Real food sources").font(.mono(11)).tracking(1.6).textCase(.uppercase).foregroundColor(.ncSecondary)
                Text(headerText)
                    .font(.ui(size: 15, weight: .bold)).foregroundColor(.ncPrimary)
                    .lineLimit(3).minimumScaleFactor(0.8)
            }
            Spacer()
            if openCount > 0 {
                HStack(spacing: 6) {
                    OpenBadge(status: .open(until: nil), size: 9)
                    Text("\(openCount) open").font(.ui(size: 13, weight: .semibold)).foregroundColor(.ncPrimary)
                        .contentTransition(.numericText())
                }
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .glass(.tinted, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// Asks for location in a glass card centred on the screen, kept clear of the floating tab bar.
    private func permissionPrompt(label: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "location").font(.ui(size: 13, weight: .semibold))
                Text(LocalizedStringKey(label)).font(.bentoLabel)
            }
            .foregroundColor(Mono.label)
            Text(text).font(.bentoBody).foregroundColor(Mono.text)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
                .buttonStyle(.bentoPrimary)
                .padding(.top, 6)
        }
        .bentoTile(padding: 20, art: .leaf)
        .padding(.horizontal, Bento.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 100) // clears the floating tab bar
    }

    private func status(of item: MKMapItem) -> PlaceHours.Status {
        hours[Self.key(item)]?.status(at: now, in: item.timeZone ?? .current) ?? .unknown
    }

    private var openCount: Int { searchResults.filter { status(of: $0).isOpen }.count }

    private static func key(_ item: MKMapItem) -> String {
        let c = item.placemark.coordinate
        return String(format: "%@|%.4f|%.4f", item.name ?? "", c.latitude, c.longitude)
    }

    /// Looks up when the nearest places are open; the pins fill in as the answers come.
    private func findHours(_ items: [MKMapItem]) {
        hoursTask?.cancel()
        let market = selectedKind == .market
        let places = items.prefix(25).compactMap { item in
            item.url.map { PlaceHoursLoader.Place(key: Self.key(item), site: $0, street: item.placemark.subThoroughfare, market: market) }
        }
        guard !places.isEmpty else { return }
        hoursTask = Task {
            for await found in PlaceHoursLoader.shared.hours(for: places) {
                guard !Task.isCancelled else { return }
                withAnimation(Motion.small) { hours.merge(found) { $1 } }
            }
        }
    }

    /// "0.8 km" (or miles) away.
    private func distance(to item: MKMapItem) -> String? {
        guard let here = locationManager.location, let there = item.placemark.location else { return nil }
        return Units.distance(metres: here.distance(from: there))
    }

    private func searchPlaces() {
        guard let location = locationManager.location else { return }
        let kind = selectedKind
        // Same category, still within 2 km of where it was searched: show what we have.
        if let cached = cache[kind], cached.center.distance(from: location) < 2_000 {
            searchTask?.cancel()
            isSearching = false
            searchResults = cached.items
            searchError = cached.items.isEmpty ? "No \(kind.noun.many) found nearby" : nil
            frame(cached.items, around: location)
            findHours(cached.items)
            return
        }
        searchTask?.cancel()
        isSearching = true
        searchError = nil

        searchTask = Task {
            do {
                let items = try await PlaceSearch.find(kind, near: location)
                guard !Task.isCancelled else { return }
                cache[kind] = (location, items)
                searchResults = items
                if items.isEmpty { searchError = "No \(kind.noun.many) found nearby" }
                frame(items, around: location)
                findHours(items)
            } catch {
                guard !Task.isCancelled else { return }
                searchResults = []
                searchError = "Search failed. Check your connection."
            }
            isSearching = false
        }
    }

    /// Zooms so the nearest places are on screen (farms are often 20–40 km out, far past the street-level view),
    /// keeping you in the middle. Extra room top and bottom for the header and the category chips.
    private func frame(_ items: [MKMapItem], around location: CLLocation) {
        let here = location.coordinate
        let nearest = items.prefix(10).map(\.placemark.coordinate)
        guard !nearest.isEmpty else { return }
        let dLat = nearest.map { abs($0.latitude - here.latitude) }.max() ?? 0
        let dLon = nearest.map { abs($0.longitude - here.longitude) }.max() ?? 0
        let span = MKCoordinateSpan(latitudeDelta: max(0.02, dLat * 2 * 1.6), longitudeDelta: max(0.02, dLon * 2 * 1.25))
        withAnimation(Motion.glide(0.8)) {
            position = .region(MKCoordinateRegion(center: here, span: span))
        }
    }
}

extension PlaceKind {
    /// The small line icon on the pins and chips.
    var pinIcon: String { "map-\(rawValue)" }

    /// The large line drawing in the corner of the place card, like the Home tiles'.
    var lineArt: LineArt {
        switch self {
        case .farm: .barn
        case .butcher: .cleaver
        case .market: .market
        case .organic: .leaf
        }
    }

    var label: String {
        switch self {
        case .farm: "Farm"
        case .butcher: "Butcher"
        case .market: "Market"
        case .organic: "Organic & natural"
        }
    }
}

struct PlaceDetailCard: View {
    let item: MKMapItem
    let kind: PlaceKind
    var distance: String? = nil
    var status: PlaceHours.Status = .unknown
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var showsApple = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                PlaceLogo(kind: kind, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text([kind.label, distance.map { "\($0) away" }].compactMap { $0 }.joined(separator: " · ").uppercased())
                        .font(.mono(12))
                        .foregroundColor(.ncSecondary)
                    Text(item.name ?? "Unknown place").font(.ui(size: 18, weight: .bold)).foregroundColor(.ncPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.bentoRound)
                    .accessibilityLabel("Close")
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 0, verticalSpacing: 6) {
                if let text = status.text(in: item.timeZone) {
                    GridRow {
                        Text("HOURS").font(.mono(11)).foregroundColor(.ncSecondary).frame(width: 72, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                OpenBadge(status: status, size: 9)
                                Text(text).font(.ui(size: 14, weight: .semibold)).foregroundColor(.ncPrimary)
                            }
                            Text("From their website").font(.ui(size: 12)).foregroundColor(.ncSecondary)
                        }
                    }
                }
                if let address = item.placemark.title {
                    GridRow {
                        Text("ADDRESS").font(.mono(11)).foregroundColor(.ncSecondary).frame(width: 72, alignment: .leading)
                        Text(address).font(.ui(size: 14)).foregroundColor(.ncPrimary)
                    }
                }
                if let phone = item.phoneNumber, let call = Self.callURL(phone) {
                    GridRow {
                        Text("PHONE").font(.mono(11)).foregroundColor(.ncSecondary).frame(width: 72, alignment: .leading)
                        Button(phone) { openURL(call) }
                            .font(.ui(size: 14, weight: .semibold)).foregroundColor(.ncPrimary).underline()
                            .accessibilityHint("Calls this place")
                    }
                }
                if let site = item.url, let host = site.host() {
                    GridRow {
                        Text("WEBSITE").font(.mono(11)).foregroundColor(.ncSecondary).frame(width: 72, alignment: .leading)
                        Button(host.replacingOccurrences(of: "www.", with: "")) { openURL(site) }
                            .font(.ui(size: 14, weight: .semibold)).foregroundColor(.ncPrimary).underline()
                            .lineLimit(1)
                    }
                }
            }
            .padding(.top, 12)
            .overlay(alignment: .top) { Hairline(opacity: 0.14) }

            HStack(spacing: 10) {
                Button("Directions") {
                    item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                }
                .buttonStyle(.bentoPrimary)
                // Apple has hours for nearly everywhere but only shows them itself, on its own place card.
                if #available(iOS 18.0, *) {
                    Button { showsApple = true } label: { Image(systemName: "clock") }
                        .buttonStyle(.bentoRound)
                        .accessibilityLabel("Hours and photos from Apple Maps")
                }
            }
            .modifier(ApplePlaceCard(shown: $showsApple, item: item))
        }
        .padding(20)
        .lineArt(kind.lineArt, placement: .corner, radius: 30)
        .glass(.thick, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    /// "+1 (608) 555-0100" → tel:+16085550100
    static func callURL(_ phone: String) -> URL? {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
    }
}

// MARK: - Filter wheel

/// Categories on a dial: scroll sideways and each chip snaps to the centre, which selects it. Chips further
/// from the centre turn away, shrink and fade round the edge of a drum, like the date wheel on Home.
private struct FilterWheel: View {
    let options: [PlaceKind]
    @Binding var selection: PlaceKind
    @State private var centered: PlaceKind?

    private let chipWidth: CGFloat = 132

    var body: some View {
        GeometryReader { geo in
            let centerX = geo.frame(in: .global).midX
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(options, id: \.self) { option in
                        chip(option)
                            .drumEffect(centerX: centerX, radius: geo.size.width * 0.5)
                    }
                }
                .scrollTargetLayout()
            }
            // Room on both sides so the first and last chips can reach the centre.
            .safeAreaPadding(.horizontal, max(0, (geo.size.width - chipWidth) / 2))
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centered, anchor: .center)
            .scrollClipDisabled()
            .drumRimFade()
        }
        .frame(height: 80)
        .onAppear { centered = selection }
        .onChange(of: centered) { _, new in
            guard let new, new != selection else { return }
            Haptics.selection()
            selection = new
        }
        .onChange(of: selection) { _, new in
            if centered != new { withAnimation(Motion.page) { centered = new } }
        }
        // VoiceOver and Switch Control get a plain picker instead of the wheel.
        .accessibilityRepresentation {
            Picker("Category", selection: $selection) {
                ForEach(options) { Text($0.title).tag($0) }
            }
        }
    }

    private func chip(_ option: PlaceKind) -> some View {
        let on = option == selection
        return Button {
            withAnimation(Motion.page) { centered = option }
        } label: {
            HStack(spacing: 7) {
                Image(option.pinIcon).renderingMode(.template).resizable().scaledToFit().frame(width: 17, height: 17)
                Text(option.title)
                    .font(.mono(12, .semibold)).tracking(1.2).textCase(.uppercase)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
                .foregroundColor(on ? .ncOnPrimary : .ncPrimary)
                .frame(width: chipWidth, height: 44)
                .background {
                    if on {
                        Capsule().fill(Color.ncPrimary)
                    } else {
                        // Drawn see-through glass: these ride a 3D drum, which makes system glass morph.
                        Capsule().fill(Color.clear).liquidGlassPanel(in: Capsule())
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(Motion.small, value: on)
    }
}

// MARK: - Pins

/// Apple's own card for a place, with its full hours, photos and ratings.
private struct ApplePlaceCard: ViewModifier {
    @Binding var shown: Bool
    let item: MKMapItem

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.mapItemDetailSheet(isPresented: $shown, item: item, displaysMap: false)
        } else {
            content
        }
    }
}

extension PlaceHours.Status {
    var isOpen: Bool { if case .open = self { true } else { false } }

    /// "Open until 6 PM", "Closed, opens Tue 9 AM", in the place's own time; nil when it isn't known.
    func text(in zone: TimeZone?) -> String? {
        var time = Date.FormatStyle(date: .omitted, time: .shortened)
        time.timeZone = zone ?? .current
        var cal = Calendar.current
        cal.timeZone = time.timeZone
        switch self {
        case .unknown: return nil
        case .open(nil): return String(localized: "Open now")
        case .open(let until?): return String(localized: "Open until \(until.formatted(time))")
        case .closed(nil): return String(localized: "Closed now")
        case .closed(let opens?):
            if cal.isDateInToday(opens) { return String(localized: "Closed, opens \(opens.formatted(time))") }
            var day = Date.FormatStyle().weekday(.abbreviated)
            day.timeZone = time.timeZone
            return String(localized: "Closed, opens \(opens.formatted(day)) \(opens.formatted(time))")
        }
    }
}

/// Open is a bright dot; closed is a small moon. Different shapes, so it doesn't rest on colour. Not known is nothing.
struct OpenBadge: View {
    let status: PlaceHours.Status
    var size: CGFloat = 11

    var body: some View {
        switch status {
        case .open:
            Circle().fill(Color.vitalisLime).frame(width: size, height: size)
                .shadow(color: .vitalisLime.opacity(0.7), radius: 3)
        case .closed:
            Image(systemName: "moon.fill").font(.system(size: size)).foregroundColor(.ncPrimary)
        case .unknown:
            EmptyView()
        }
    }
}

/// A place's logo: its line icon in a round badge, ringed in white.
struct PlaceLogo: View {
    let kind: PlaceKind
    var size: CGFloat = 34
    var selected = false

    var body: some View {
        Image(kind.pinIcon).renderingMode(.template).resizable().scaledToFit()
            .frame(width: size * 0.52, height: size * 0.52)
            .foregroundColor(selected ? .ncOnPrimary : .ncPrimary)
            .frame(width: size, height: size)
            .background(Circle().fill(selected ? Color.ncPrimary : Color.ncBg))
            .overlay(Circle().strokeBorder(Color.ncPrimary, lineWidth: 1.2))
            .accessibilityHidden(true)
    }
}

/// The pin: the logo, centred on the place. Selected, it grows and a turning wireframe of the building rises above
/// it. (Inside the pin, so it rides with the map exactly, frame for frame.)
private struct PlacePin: View {
    let kind: PlaceKind
    let selected: Bool
    var status: PlaceHours.Status = .unknown
    let onTap: () -> Void

    private var isClosed: Bool { if case .closed = status { true } else { false } }

    var body: some View {
        Button(action: onTap) {
            PlaceLogo(kind: kind, size: 34, selected: selected)
                // Closed places step back; open ones carry a lit dot.
                .opacity(isClosed && !selected ? 0.5 : 1)
                .overlay(alignment: .topTrailing) {
                    if status != .unknown {
                        OpenBadge(status: status)
                            .frame(width: 17, height: 17)
                            .background(Circle().fill(Color.ncBg))
                            .offset(x: 5, y: -5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .scaleEffect(selected ? 1.15 : 1)
                .shadow(color: .black.opacity(0.45), radius: selected ? 10 : 4, y: 2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            if selected {
                WireframeBuilding(kind: kind)
                    .frame(width: 140, height: 140)
                    .background(Circle().fill(Color.ncBg.opacity(0.5)).blur(radius: 20))
                    .offset(y: -34)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.6), value: selected)
    }
}
