import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Photo meal recognition: the photo goes to the `ai` Edge Function (Claude Sonnet 5.5, rate limited on the server),
/// which streams back each food as the model names it; each is then matched to USDA's foods carried in the app for
/// its full nutrient profile (see `PhotoMeal`, `LocalUSDA`).
@MainActor
final class AIService: ObservableObject {
    static let shared = AIService()
    private init() {}

    @Published var isAnalyzing = false
    /// The photo's foods, matched to USDA.
    @Published var result: PhotoMeal.Result?
    /// While the model is still writing: the meal's name and the foods named so far, shown as they arrive.
    @Published private(set) var streamedMealName = ""
    @Published private(set) var streamedItems: [PhotoMeal.Item] = []
    @Published var errorMessage: String?
    /// The server's latest word on photo scans left today (nil until the first scan of the session).
    @Published private(set) var scansLeftToday: Int?
    /// Set when the refusal is a limit Pro would lift, so the scan screen can offer Vitalis Pro.
    @Published private(set) var limitReached = false

    private var task: Task<Void, Never>?
    /// The scan in progress. A reply for any other scan (one since cancelled) is ignored.
    private var run: UUID?

    /// Starts reading a photo, replacing any scan still going.
    func scan(_ imageData: Data, depth: DepthMeasure.Info? = nil) {
        cancel()
        task = Task { await analyzeImage(imageData, depth: depth) }
    }

    /// Stops the scan in progress (leaving Scan, switching to Barcode), so its foods can't turn up later.
    func cancel() {
        run = nil
        task?.cancel()
        task = nil
        isAnalyzing = false
        clearResult()
    }

    /// Photo scans a day without Pro, as the server allows them: guests get fewer.
    static var freeScansPerDay: Int { AuthManager.shared.isGuest ? 2 : 4 }

    /// `depth`: what the depth camera measured with the photo, when the phone has one (see `DepthMeasure`).
    func analyzeImage(_ imageData: Data, depth: DepthMeasure.Info? = nil) async {
        let id = UUID()
        run = id
        isAnalyzing = true
        errorMessage = nil
        limitReached = false
        result = nil
        streamedMealName = ""
        streamedItems = []
        defer { if run == id { isAnalyzing = false; run = nil } }

        do {
            // Shrink the photo while the subscription proof and the sign-in are fetched: neither waits for the other.
            async let entitlement = SubscriptionManager.shared.entitlementJWS()
            async let signedIn = AuthManager.shared.ensureSession()
            let jpeg = try await Task.detached(priority: .userInitiated) { try Self.prepare(imageData) }.value
            _ = await signedIn
            let sized = depth.flatMap { d in Self.longSide(of: jpeg).map { d.forPhoto(longSide: $0) } }
            // This person's portions against the AI's estimates so far (1 until there's enough to go on).
            let factor = PortionLearning.factor()
            let reply = try await VitalisAI.scanStreamed(
                jpeg: jpeg, depth: sized, entitlement: await entitlement,
                onMeal: { [weak self] name in if self?.run == id { self?.streamedMealName = name } },
                onItem: { [weak self] item in if self?.run == id { self?.streamedItems += PortionLearning.adjust([item], by: factor) } })
            scansLeftToday = reply.remaining
            guard run == id else { return }
            // Then, for a meal they've logged before, their own portions of it (more specific than the factor).
            // Only for food in front of them: a packet's weight is on its label, and a picture of food is a typical serving.
            let kind = reply.photoKind ?? "meal"
            let served = PhotoMeal.isServed(kind)
            let remembered = served ? MealMemory.apply(PortionLearning.adjust(reply.items, by: factor), mealName: reply.mealName ?? "")
                : (items: reply.items, remembered: nil)
            var meal = await PhotoMeal.resolve(remembered.items, mealName: reply.mealName ?? "", photoKind: kind)
            guard run == id else { return }
            meal.portionFactor = served ? factor : 1
            meal.rememberedMeal = remembered.remembered
            if meal.parts.isEmpty { errorMessage = "No food recognised. Try again with the plate centred." }
            else { result = meal }
        } catch let failure as VitalisAI.Failure {
            guard run == id else { return }
            errorMessage = failure.message
            if failure.code == "quota" { scansLeftToday = 0; limitReached = !SubscriptionManager.shared.isSubscribed }
        } catch {
            guard run == id else { return }
            errorMessage = error is PrepareError ? error.localizedDescription : "That didn't work. Try again."
        }
    }

    #if DEBUG
    /// UI tests: half-way through a streamed scan (three foods named so far).
    func debugShowStreaming() {
        isAnalyzing = true
        streamedMealName = "Chicken burrito bowl"
        streamedItems = Array(PhotoMeal.debugBowl().items.prefix(3))
    }

    /// UI tests: as if today's free photo scans had run out.
    func debugShowLimitReached() {
        errorMessage = "You've used today's 4 free photo scans. Avalon Pro gives you 30 a day."
        scansLeftToday = 0
        limitReached = true
    }
    #endif

    func clearResult() {
        result = nil
        streamedMealName = ""
        streamedItems = []
        errorMessage = nil
        limitReached = false
    }

    /// Downscale + recompress: full-resolution photos are several MB and slow the request for no accuracy gain.
    /// The server only accepts JPEGs up to 1.2 MB, so this also keeps every photo inside that.
    /// Decodes straight to `maxPixels` on the long side (ImageIO reads a 12 MP photo at the smaller size, never the
    /// full ~48 MB bitmap), upright, then encodes the JPEG; the full decode is only a fallback. Any format iOS reads
    /// works (HEIC, PNG screenshots, JPEG from the camera roll).
    nonisolated static let maxPixels: CGFloat = 1600
    nonisolated static func prepare(_ data: Data) throws -> Data {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceShouldCacheImmediately: true,
               kCGImageSourceThumbnailMaxPixelSize: maxPixels,
           ] as CFDictionary) {
            for quality in [0.75, 0.6, 0.45, 0.3] {
                let out = NSMutableData()
                guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { break }
                CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(dest), out.length <= 1_100_000 { return out as Data }
            }
        }
        guard let image = UIImage(data: data) else { throw PrepareError.badImage }
        let maxSide = maxPixels
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        for quality in [0.75, 0.6, 0.45, 0.3] {
            if let jpeg = resized.jpegData(compressionQuality: quality), jpeg.count <= 1_100_000 { return jpeg }
        }
        throw PrepareError.badImage
    }

    /// The longest side of an image in pixels, as it displays (orientation applied).
    nonisolated static func longSide(of data: Data) -> Double? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double, let h = props[kCGImagePropertyPixelHeight] as? Double
        else { return nil }
        return max(w, h)
    }

    enum PrepareError: LocalizedError {
        case badImage
        var errorDescription: String? { "Couldn't read the photo." }
    }
}
