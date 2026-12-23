#if DEBUG
import QuartzCore
import Foundation

/// Debug builds only, and only with `-hitchLog`: logs every frame that took more than 1.5× its budget (a visible
/// stutter) to Documents/hitches.txt as "<unix time> <frame ms> <budget ms>", so a UI test can line hitches up with
/// what it was doing. Compiled out of release builds.
final class HitchMonitor: NSObject {
    static let shared = HitchMonitor()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var handle: FileHandle?

    static func startIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-hitchLog") else { return }
        shared.start()
    }

    private func start() {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("hitches.txt")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
    }

    /// A line saying what's about to happen.
    static func mark(_ step: String) {
        shared.handle?.write(Data(String(format: "# %.3f %@\n", Date().timeIntervalSince1970, step).utf8))
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        guard last > 0 else { return }
        let frame = link.timestamp - last
        let budget = link.targetTimestamp - link.timestamp
        guard budget > 0, frame > budget * 1.5 else { return }
        let line = String(format: "%.3f %.1f %.1f\n", Date().timeIntervalSince1970, frame * 1000, budget * 1000)
        handle?.write(Data(line.utf8))
    }
}
#endif
