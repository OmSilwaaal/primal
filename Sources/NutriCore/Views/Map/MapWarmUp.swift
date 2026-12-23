import MapKit

/// The first map in a launch loads MapKit's frameworks and shaders, a visible pause. A tiny one made while the app is
/// idle takes that pause where nobody sees it. It shows nothing, isn't on screen and doesn't ask for location.
@MainActor enum MapWarmUp {
    private static var map: MKMapView?
    private static var done = false

    static func run() {
        guard !done else { return }
        done = true
        map = MKMapView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        Task {
            try? await Task.sleep(for: .seconds(3))
            map = nil
        }
    }
}
