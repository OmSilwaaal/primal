import Foundation

/// The person's usual plate, measured across, sent with photo scans as a scale reference. Most people eat off the
/// same few plates, and a known plate size is the clearest scale in a photo when the phone has no LiDAR.
enum PlateSize {
    static let storageKey = "plateCm"
    static let options: [Double] = [20, 23, 25, 27, 30]

    static var current: Double? {
        let cm = UserDefaults.standard.double(forKey: storageKey)
        return cm > 0 ? cm : nil
    }

    static func label(_ cm: Double?) -> String {
        guard let cm else { return String(localized: "Not set") }
        switch cm {
        case ..<22: return String(localized: "\(Int(cm)) cm · side plate")
        case 26...28: return String(localized: "\(Int(cm)) cm · dinner plate")
        default: return "\(Int(cm)) cm"
        }
    }
}
