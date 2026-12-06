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
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var hasAutoSearched = false
    @State private var cache: [PlaceKind: (center: CLLocation, items: [MKMapItem])] = [:]
    /// Satellite with 3D terrain instead of the dark street map (remembered).
    @AppStorage("mapTerrain") private var terrain = false
    /// What the map is showing and how big it is, so ring labels can be placed clear of the pins on screen.
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var mapSize: CGSize = .zero
    /// Bumped every camera frame so the rune (drawn over the map, above the pins) follows pans and zooms.
    @State private var cameraFrame = 0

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
            MapReader { proxy in
            Map(position: $position) {
                // Foodshed: contour rings around you, labelled with how far food travels to reach you.
                if let here = locationManager.location?.coordinate {
                    ForEach(selectedKind.rings) { ring in
                        // A fill is needed for MapKit to draw the stroke at all; this one is invisible.
                        MapCircle(center: here, radius: ring.km * 1000)
                            .foregroundStyle(Color.white.opacity(0.0001))
                            .stroke(Color.ncPrimary.opacity(ring.major ? (terrain ? 0.85 : 0.6) : (terrain ? 0.4 : 0.22)),
                                    lineWidth: ring.major ? 1.4 : 0.6)
                            .mapOverlayLevel(level: .aboveRoads)
                    }
                    ForEach(selectedKind.rings.filter(\.major)) { ring in
                        if let spot = Foodshed.labelPoint(around: here, ring: ring,
                                                          avoiding: searchResults.map(\.placemark.coordinate),
                                                          region: visibleRegion, size: mapSize) {
                            Annotation("", coordinate: spot, anchor: .center) {
                                FoodshedLabel(text: Foodshed.labelText(ring))
                            }
                            .annotationTitles(.hidden)
                        }
                    }
                    // A supply line from you to the place you're looking at.
                    if let item = selectedItem {
                        MapPolyline(coordinates: [here, item.placemark.coordinate])
                            .stroke(Color.ncPrimary, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [1, 6]))
                    }
                }
                ForEach(searchResults, id: \.self) { item in
                    Annotation(item.name ?? "Place", coordinate: item.placemark.coordinate, anchor: .bottom) {
                        let on = selectedItem == item
                        Button {
                            Haptics.selection()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selectedItem = item }
                        } label: {
                            HStack(spacing: 5) {
                                Image(selectedKind.pinIcon).renderingMode(.template).resizable().scaledToFit()
                                    .frame(width: 16, height: 16)
                                if let d = distance(to: item) {
                                    Text(d).font(.mono(11, .semibold)).tracking(0.6)
                                }
                            }
                            .foregroundColor(on ? .ncOnPrimary : .ncPrimary)
                            .padding(.leading, 8).padding(.trailing, 10)
                            .frame(minHeight: 32)
                            .background(Capsule().fill(on ? Color.ncPrimary : Color.ncBg))
                            .overlay(Capsule().strokeBorder(Color.ncPrimary, lineWidth: 1))
                            .scaleEffect(on ? 1.08 : 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.name ?? selectedKind.noun.one), \(distance(to: item) ?? "")")
                    }
                    .annotationTitles(.hidden)
                }
            }
            .onMapCameraChange(frequency: .onEnd) { visibleRegion = $0.region }
            .onMapCameraChange(frequency: .continuous) { _ in cameraFrame &+= 1 }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { mapSize = $0 }
            .mapStyle(terrain ? .imagery(elevation: .realistic)
                              : .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControls { }
            .environment(\.colorScheme, .dark)
            // You, drawn over the map rather than as an annotation: MapKit stacks annotations its own way, and the
            // places right next to you would cover the rune.
            .overlay {
                let _ = cameraFrame
                if let here = locationManager.location?.coordinate, let at = proxy.convert(here, to: .local) {
                    RuneMarker().position(at).allowsHitTesting(false)
                }
            }
            }
            .ignoresSafeArea()

            VStack(spacing: 12) {
                header
                Spacer()
                if let searchError { StatusPill(text: searchError) }
                if let item = selectedItem {
                    PlaceDetailCard(item: item, kind: selectedKind, distance: distance(to: item)) {
                        withAnimation(.easeOut(duration: 0.2)) { selectedItem = nil }
                    }
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                FilterWheel(options: PlaceKind.allCases, selection: $selectedKind)
                    .padding(.bottom, 104) // clears the tab bar, including the edge chips' downward arc
                    .onChange(of: selectedKind) { _, _ in
                        selectedItem = nil
                        searchPlaces()
                    }
            }
        }
    }

    /// What the search is doing: no fix yet (it can't search without one), searching, or what it found.
    private var headerText: String {
        if locationManager.location == nil {
            return locationManager.failed ? "CAN'T FIND YOUR LOCATION" : "FINDING YOUR LOCATION…"
        }
        if isSearching { return "SEARCHING \(selectedKind.noun.many.uppercased())…" }
        let n = searchResults.count
        return "\(n) \((n == 1 ? selectedKind.noun.one : selectedKind.noun.many).uppercased()) WITHIN \(Int(selectedKind.radiusMeters / 1000)) KM"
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
            Button {
                Haptics.selection()
                withAnimation(.smooth) { terrain.toggle() }
            } label: {
                Image(systemName: terrain ? "map" : "mountain.2")
                    .font(.ui(size: 15, weight: .semibold)).foregroundColor(.ncPrimary)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().strokeBorder(Color.ncPrimary.opacity(0.4), lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel(terrain ? "Street map" : "Terrain")
            .accessibilityHint("Changes how the map looks")
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 12)
        .glass(.tinted, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// Asks for location in a glass card centred on the screen, kept clear of the floating tab bar.
    private func permissionPrompt(label: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "location").font(.ui(size: 13, weight: .semibold))
                Text(label).font(.bentoLabel)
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

    /// "0.8 km" under 10 km, whole kilometres beyond.
    private func distance(to item: MKMapItem) -> String? {
        guard let here = locationManager.location, let there = item.placemark.location else { return nil }
        let km = here.distance(from: there) / 1000
        return km < 10 ? String(format: "%.1f km", km) : "\(Int(km.rounded())) km"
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
        withAnimation(.smooth(duration: 0.8)) {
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
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(kind.pinIcon).renderingMode(.template).resizable().scaledToFit().frame(width: 14, height: 14)
                        Text([kind.label, distance.map { "\($0) away" }].compactMap { $0 }.joined(separator: " · ").uppercased())
                            .font(.mono(12))
                    }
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

            Button("Directions") {
                item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
            }
            .buttonStyle(.bentoPrimary)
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
            if centered != new { withAnimation(.smooth) { centered = new } }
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
            withAnimation(.smooth) { centered = option }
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
        .animation(.smooth(duration: 0.25), value: on)
    }
}
