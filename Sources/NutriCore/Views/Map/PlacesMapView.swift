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
    @State private var frameBeforeZoom: MapCameraPosition?
    /// How much of the bottom of the screen the place card covers, so the place (and its model) is framed in the
    /// map that's still showing above it.
    @State private var cardCover: CGFloat = 0
    /// Counts camera frames, so the model over the map redraws at its place as the camera moves.
    @State private var cameraMoves = 0
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var hasAutoSearched = false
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
                UserAnnotation {
                    Circle().fill(Color.ncMoss).frame(width: 16, height: 16)
                        .padding(8)
                        .background(Circle().fill(Color.ncMoss.opacity(0.18)))
                }
                ForEach(searchResults, id: \.self) { item in
                    // The name shows under each pin (MapKit drops names that would overlap and brings them back
                    // as you zoom in). The pin is the place's logo; tapping it flies in and shows a model of it.
                    Annotation(item.name ?? selectedKind.label, coordinate: item.placemark.coordinate, anchor: .center) {
                        PlacePin(kind: selectedKind, selected: selectedItem == item) { select(item) }
                            .accessibilityLabel("\(item.name ?? selectedKind.noun.one), \(distance(to: item) ?? "")")
                    }
                    .annotationTitles(.automatic)
                }
            }
            // Tilted with buildings in 3D while you're zoomed in on a place; flat and quiet otherwise.
            .mapStyle(.standard(elevation: selectedItem == nil ? .flat : .realistic, emphasis: .muted,
                                pointsOfInterest: .excludingAll))
            .mapControls { }
            .environment(\.colorScheme, .dark)
            // The camera centres the place in what's left between the header and the place card, low enough that
            // its model (which stands above it) clears the header.
            .safeAreaPadding(.top, selectedItem == nil ? 0 : 250)
            .safeAreaPadding(.bottom, selectedItem == nil ? 0 : cardCover)
            // Every camera frame while it moves, so the model below stays on its place through the fly-in.
            .onMapCameraChange(frequency: .continuous) { _ in cameraMoves &+= 1 }
            // The turning model of the place, standing just above its pin. Drawn over the map (not inside the pin,
            // which MapKit rebuilds whenever the map's insets change), at the pin's live position on screen.
            .overlay {
                // In screen points: the map's own "local" space starts below its inset top.
                GeometryReader { geo in
                    if let item = selectedItem, cameraMoves >= 0,
                       let point = proxy.convert(item.placemark.coordinate, to: .global) {
                        let origin = geo.frame(in: .global).origin
                        WireframeBuilding(kind: selectedKind)
                            .frame(width: 150, height: 150)
                            .background(Circle().fill(Color.ncBg.opacity(0.5)).blur(radius: 22))
                            .position(x: point.x - origin.x, y: point.y - origin.y - 98)
                            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
                    }
                }
                .allowsHitTesting(false)
            }
            .animation(Motion.page, value: selectedItem)
            }
            .ignoresSafeArea()

            VStack(spacing: 12) {
                header
                Spacer()
                if let searchError { StatusPill(text: searchError) }
                if let item = selectedItem {
                    PlaceDetailCard(item: item, kind: selectedKind, distance: distance(to: item)) { deselect() }
                    .padding(.horizontal, 16)
                    .background {
                        GeometryReader { g in
                            Color.clear
                                .onAppear { cardCover = coverBelow(g.frame(in: .global).minY) }
                                .onChange(of: g.frame(in: .global).minY) { _, top in cardCover = coverBelow(top) }
                        }
                    }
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

    /// Flies down to the place, tilting towards it, and opens its card.
    private func select(_ item: MKMapItem) {
        Haptics.selection()
        if selectedItem == nil { frameBeforeZoom = position }
        withAnimation(Motion.small) { selectedItem = item }
        // Pulled back far enough to see the place and its street, tilted so its buildings stand up.
        withAnimation(Motion.glide(1.3)) {
            position = .camera(MapCamera(centerCoordinate: item.placemark.coordinate, distance: 1400,
                                         heading: 20, pitch: 50))
        }
    }

    /// From the card's top edge (in screen points) to the bottom of the screen, plus a little air.
    private func coverBelow(_ top: CGFloat) -> CGFloat {
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.height ?? 874
        return max(0, screen - top + 12)
    }

    /// Closes the card and eases back out to where you were.
    private func deselect() {
        withAnimation(Motion.small) { selectedItem = nil }
        withAnimation(Motion.glide(1.0)) {
            if let frameBeforeZoom { position = frameBeforeZoom }
            else if let here = locationManager.location { frame(searchResults, around: here) }
        }
        frameBeforeZoom = nil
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
    let onClose: () -> Void
    @Environment(\.openURL) private var openURL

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

/// The pin: the logo, centred on the place. Selected, it grows (the turning model above it is drawn over the map).
private struct PlacePin: View {
    let kind: PlaceKind
    let selected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            PlaceLogo(kind: kind, size: 34, selected: selected)
                .scaleEffect(selected ? 1.15 : 1)
                .shadow(color: .black.opacity(0.45), radius: selected ? 10 : 4, y: 2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(Motion.page, value: selected)
    }
}
