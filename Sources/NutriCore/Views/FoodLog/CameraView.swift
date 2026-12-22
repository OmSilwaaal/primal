import SwiftUI
import SwiftData
import PhotosUI

/// Scan: the camera full screen (opening on Meal), round glass controls along the top (close, Meal/Barcode, flash),
/// rounded white viewfinder corners, and a thick glass sheet when food is found: what it is and its kcal side by side,
/// three macro tiles, the serving, and Retake / Add. Monochrome.
struct CameraView: View {
    /// DEMO ONLY: hides the free-scan counter while the server's daily limit is raised. Set false (or delete) before release.
    static let demoUnlimitedScans = true

    /// Close: leaves Scan for Home.
    var onClose: () -> Void = {}
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var cameraManager = CameraManager()
    @StateObject private var barcodeService = BarcodeLookupService()
    @StateObject private var aiService = AIService.shared

    @State private var selectedMode = "Image"
    @State private var servingSize: Double = 100.0
    @State private var unit: ServingUnit = .gram
    @State private var currentZoomFactor: CGFloat = 1.0
    /// Bumped when a barcode or photo locks on; flashes the ᛉ in the frame.
    @State private var lockFlash = 0
    /// The photo just taken, held in the viewfinder while it's read, so it's clear a picture was taken.
    @State private var frozenPhoto: UIImage?
    /// A photo picked from the library, while it loads.
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showPaywall = false
    /// A barcode photo had no barcode in it.
    @State private var noBarcodeInPhoto = false
    /// A photo from the library that couldn't be opened.
    @State private var photoUnreadable = false

    private var sheetShown: Bool {
        if selectedMode == "Barcode" { if case .found = barcodeService.state { return true }; return false }
        return aiService.result != nil && !aiService.isAnalyzing
    }

    var body: some View {
        ZStack {
            Mono.base.ignoresSafeArea()

            if cameraManager.isAuthorized {
                CameraPreviewView(cameraManager: cameraManager)
                    .ignoresSafeArea()
                    .gesture(
                        MagnificationGesture()
                            .onChanged { cameraManager.setZoom(factor: currentZoomFactor * $0) }
                            .onEnded { value in
                                currentZoomFactor = min(cameraManager.maxZoom, max(1.0, currentZoomFactor * value))
                                cameraManager.setZoom(factor: currentZoomFactor)
                            }
                    )

                if let frozenPhoto {
                    // Drawn as an overlay on a screen-sized clear view: a 3:4 photo filled to the screen is wider
                    // than it, and as a plain view it widened the whole screen and pushed every control off-centre.
                    Color.clear
                        .overlay { Image(uiImage: frozenPhoto).resizable().scaledToFill() }
                        .clipped()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                ViewfinderCorners(showsScanLine: selectedMode == "Barcode" && frozenPhoto == nil)
                    .offset(y: -25)
                    .allowsHitTesting(false)
                // The tool's signature: a small ᛉ under the frame (outside what the camera reads), and a brief
                // flash of it in the frame when something locks on.
                AlgizMark().fill(Mono.text.opacity(0.55))
                    .frame(width: 12, height: 15)
                    .offset(y: -25 + ViewfinderCorners.size.height / 2 + 22)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                RuneFlash(trigger: lockFlash)
                    .offset(y: -25)
            } else if cameraManager.isDenied {
                permissionPrompt
            }

            VStack(spacing: 0) {
                topControls
                    .padding(.horizontal, Bento.margin)
                    .padding(.top, 4)
                Spacer()
                bottomControls
                    .padding(.horizontal, Space.margin)
                    .padding(.bottom, 110)
            }

            if sheetShown { quickLogSheet }
        }
        .hidesTabBar(sheetShown)
        .sheet(isPresented: $showPaywall, onDismiss: {
            // Bought Pro: the limit is lifted, so back to the viewfinder for another go.
            if SubscriptionManager.shared.isSubscribed { resetAI() }
        }) {
            PaywallView(onNotNow: { showPaywall = false }, showsAccountButton: false)
        }
        .onChange(of: sheetShown) { _, shown in if shown { lockFlash += 1 } }
        .onAppear {
            cameraManager.checkPermissions()
            cameraManager.setBarcodeScanning(selectedMode == "Barcode")
            // Ready before the shutter: USDA's foods loaded, the AI's connection open and its function awake.
            LocalUSDA.warmUp()
            VitalisAI.warmUp()
            #if DEBUG
            // `-uiTestAnalyzing`: a portrait photo frozen on screen while "Analyzing" shows, as after the shutter,
            // so the layout can be checked in the Simulator (which has no camera).
            if ProcessInfo.processInfo.arguments.contains("-uiTestAnalyzing") {
                cameraManager.isAuthorized = true
                frozenPhoto = UIGraphicsImageRenderer(size: CGSize(width: 756, height: 1008)).image { ctx in
                    UIColor(red: 0.45, green: 0.2, blue: 0.15, alpha: 1).setFill()
                    ctx.fill(CGRect(x: 0, y: 0, width: 756, height: 1008))
                }
                aiService.isAnalyzing = true
                if ProcessInfo.processInfo.arguments.contains("-uiTestStreaming") { aiService.debugShowStreaming() }
            }
            if ProcessInfo.processInfo.arguments.contains("-uiTestPhotoMeal") {
                cameraManager.isAuthorized = true
                var bowl = PhotoMeal.debugBowl()
                if ProcessInfo.processInfo.arguments.contains("-uiTestRemembered") { bowl.rememberedMeal = "Chicken burrito bowl" }
                aiService.result = bowl
            }
            if ProcessInfo.processInfo.arguments.contains("-uiTestScanLimit") {
                cameraManager.isAuthorized = true
                aiService.debugShowLimitReached()
            }
            #endif
        }
        .onDisappear {
            cameraManager.stopSession()
            // A photo still being read, frozen in the viewfinder: let go of both.
            if aiService.isAnalyzing { resetAI() }
        }
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                pickedPhoto = nil
                guard let data else { photoUnreadable = true; return }
                cameraManager.capturedDepth = nil   // an older photo: no depth reading of its own
                cameraManager.capturedPhotoData = data
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { cameraManager.checkPermissions() }
        }
        .onChange(of: cameraManager.scannedBarcode) { _, code in
            if let code, selectedMode == "Barcode" { barcodeService.lookup(code) }
        }
        .onChange(of: cameraManager.capturedPhotoData) { _, data in
            frozenPhoto = data.flatMap(UIImage.init(data:))
            guard let data else { return }
            if selectedMode == "Image" {
                let depth = cameraManager.capturedDepth
                aiService.scan(data, depth: depth)
            } else {
                // A photo of a barcode: read it on the phone, then look it up as if it had been scanned live.
                Task {
                    let code = await Task.detached(priority: .userInitiated) { CameraManager.barcode(in: data) }.value
                    guard selectedMode == "Barcode", cameraManager.capturedPhotoData == data else { return }
                    if let code { barcodeService.lookup(code) } else { noBarcodeInPhoto = true }
                }
            }
        }
        .onChange(of: barcodeService.state.foodServing) { _, grams in
            if let grams { servingSize = grams }
            unit = barcodeService.state.foundFood?.householdUnit ?? .gram
        }
        .onChange(of: selectedMode) { _, mode in
            AppTour.shared.did(.changedScanMode)
            resetBarcode()
            resetAI()
            cameraManager.setBarcodeScanning(mode == "Barcode")
        }
    }

    // MARK: - Pieces

    private var topControls: some View {
        GlassGroup(spacing: 12) {
        HStack(spacing: 12) {
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("Close")
            BentoSegmented(options: [("Image", "Meal"), ("Barcode", "Barcode")], selection: $selectedMode)
                .frame(maxWidth: 220)
                .tourTarget(.scanMode)
                .frame(maxWidth: .infinity)
            Button { Haptics.tap(); cameraManager.flashOn.toggle() } label: {
                Image(systemName: cameraManager.flashOn ? "bolt.fill" : "bolt.slash")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.bentoRound)
            .disabled(!cameraManager.isAuthorized || !cameraManager.hasFlash)
            .opacity(cameraManager.isAuthorized && cameraManager.hasFlash ? 1 : 0.4)
            .accessibilityLabel(cameraManager.flashOn ? "Flash on" : "Flash off")
            .accessibilityHint("Fires the flash when you take the photo")
        }
        }
    }

    private var permissionPrompt: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Camera access needed").font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
            Text("Allow camera access to scan barcodes and photograph meals.")
                .font(.bentoBody).foregroundColor(Mono.label)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.bentoPrimary)
            .padding(.top, 6)
        }
        .bentoTile(padding: 20)
        .padding(.horizontal, Bento.margin)
    }

    @ViewBuilder
    private var bottomControls: some View {
        VStack(spacing: 14) {
            if cameraManager.captureFailed {
                ErrorCard(text: "Couldn't take the photo", actionTitle: "Try again") { cameraManager.captureFailed = false }
            } else if photoUnreadable {
                ErrorCard(text: "Couldn't open that photo. Try another one.", actionTitle: "OK") { photoUnreadable = false }
            } else if selectedMode == "Barcode" {
                switch barcodeService.state {
                case .idle where noBarcodeInPhoto:
                    ErrorCard(text: "No barcode in that photo. Get closer so it fills the frame.", actionTitle: "Try again") {
                        resetBarcode()
                    }
                case .idle where cameraManager.capturedPhotoData != nil:
                    StatusPill(text: "Reading barcode…")
                case .idle where !cameraManager.isAuthorized:
                    if cameraManager.isDenied { libraryButton }
                case .idle:
                    Text("Take a photo of the barcode").font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label)
                    shutter
                case .loading:
                    StatusPill(text: "Looking up product…")
                case .found:
                    EmptyView()
                case .notFound:
                    ErrorCard(text: "Product not found", actionTitle: "Scan again") { resetBarcode() }
                case .failed(let message):
                    ErrorCard(text: message, actionTitle: "Scan again") { resetBarcode() }
                }
            } else if aiService.isAnalyzing {
                if !aiService.streamedItems.isEmpty {
                    StreamedFoodsCard(mealName: aiService.streamedMealName, items: aiService.streamedItems)
                }
                StatusPill(text: aiService.streamedItems.isEmpty ? "Analyzing image with AI…" : "Finding foods…")
            } else if aiService.result != nil {
                EmptyView()
            } else if let err = aiService.errorMessage {
                if aiService.limitReached {
                    // Out of free photo scans for today: trying again can't work, Pro can (barcodes stay free).
                    ErrorCard(text: err, actionTitle: "See Avalon Pro", secondaryTitle: "Not now",
                              onSecondary: { resetAI() }) { showPaywall = true }
                } else {
                    ErrorCard(text: err, actionTitle: "Try again") { resetAI() }
                }
            } else if cameraManager.isAuthorized {
                Text("Place the whole plate in frame").font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label)
                // DEMO: server limit raised (AI_SCAN_FREE_PER_DAY=1000), so the "of 4" line is hidden. Remove `demoUnlimitedScans` to restore.
                if !SubscriptionManager.shared.isSubscribed && !Self.demoUnlimitedScans {
                    // Free accounts: 4 photo scans a day, counted on the server. Barcode scans are unlimited.
                    Text(aiService.scansLeftToday.map { "\($0) of \(AIService.freeScansPerDay) free photo scans left today" }
                         ?? "\(AIService.freeScansPerDay) free photo scans a day")
                        .font(.ui(size: 12)).foregroundColor(Mono.label)
                }
                shutter
            } else if cameraManager.isDenied {
                libraryButton
            }
        }
    }

    /// Without the camera, a photo already on the phone still works.
    private var libraryButton: some View {
        PhotosPicker(selection: $pickedPhoto, matching: .images, photoLibrary: .shared()) {
            Label("Choose a photo", systemImage: "photo.on.rectangle")
                .font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                .padding(.horizontal, 22).frame(height: 52)
                .glass(.clear, in: Capsule())
        }
    }

    /// The shutter, with the photo library beside it: a meal photographed earlier (or a screenshot) is scanned the
    /// same way as one taken now.
    private var shutter: some View {
        HStack {
            PhotosPicker(selection: $pickedPhoto, matching: .images, photoLibrary: .shared()) {
                Image(systemName: "photo.on.rectangle")
                    .font(.ui(size: 20, weight: .medium)).foregroundColor(Mono.text)
                    .frame(width: 52, height: 52)
                    .glass(.clear, in: Circle())
            }
            .accessibilityLabel(selectedMode == "Barcode" ? "Choose a photo of a barcode" : "Choose a photo of a meal")
            .disabled(cameraManager.isCapturing)
            Spacer()
            shutterButton
            Spacer()
            Color.clear.frame(width: 52, height: 52)
        }
        .padding(.horizontal, 36)
    }

    /// Takes the picture: of the meal, or of a barcode, so you needn't hold the phone over it until it reads.
    private var shutterButton: some View {
        Button {
            Haptics.tap()
            cameraManager.capturePhoto()
        } label: {
            Circle().fill(Mono.text).padding(5)
                .overlay(Circle().strokeBorder(Mono.text, lineWidth: 3))
                .frame(width: 76, height: 76)
                .opacity(cameraManager.isCapturing ? 0.5 : 1)
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .disabled(cameraManager.isCapturing)
        .accessibilityLabel(selectedMode == "Barcode" ? "Take photo of barcode" : "Capture")
    }

    @ViewBuilder
    private var quickLogSheet: some View {
        if selectedMode == "Barcode", case .found(let food) = barcodeService.state {
            QuickLogSheet(title: food.subtitle.isEmpty ? "Scanned" : "Scanned · \(food.subtitle)", foodName: food.description,
                          per100g: .init(food), servingSize: $servingSize, unit: $unit,
                          units: ServingUnit.options([food.householdUnit].compactMap { $0 }),
                          onLog: {
                              let entry = MealEntry(from: food, servingSize: servingSize)
                              entry.unit = unit
                              log([entry])
                              resetBarcode()
                          },
                          onCancel: { resetBarcode() })
        } else if let meal = aiService.result {
            PhotoMealSheet(meal: meal, onLog: { entries in log(entries); resetAI() }, onCancel: { resetAI() })
        }
    }

    // MARK: - Actions

    private func log(_ entries: [MealEntry]) {
        for entry in entries { MealLogger.log(entry, in: modelContext) }
        guard let first = entries.first else { return }
        let message = entries.count == 1
            ? QuickLogCard.loggedMessage(first.foodName, amount: first.amountText)
            : "Logged — " + entries.map { // "3 bananas, Ribeye steak"
                $0.unit.isWeight ? ($0.foodName.components(separatedBy: ",").first ?? $0.foodName) : $0.amountText
            }.joined(separator: ", ")
        ToastCenter.shared.show(message, branded: true)
    }

    private func resetBarcode() {
        cameraManager.resetBarcode()
        cameraManager.capturedPhotoData = nil
        noBarcodeInPhoto = false
        barcodeService.reset()
        servingSize = 100.0
        unit = .gram
    }

    private func resetAI() {
        cameraManager.capturedPhotoData = nil
        aiService.cancel()
    }
}

private extension BarcodeLookupService.State {
    /// The default portion for a found product, so the card opens on the label serving.
    var foodServing: Double? { foundFood?.defaultServingGrams }

    var foundFood: FoodSearchResult? {
        if case .found(let food) = self { return food }
        return nil
    }
}

// MARK: - Scan pieces

/// The viewfinder: four rounded white corner brackets around a 278 × 306 pt frame; in barcode mode a white scan line
/// runs across the middle.
struct ViewfinderCorners: View {
    static let size = CGSize(width: 278, height: 306)
    var showsScanLine = false

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let w = size.width, h = size.height, t: CGFloat = 2.5, o = t / 2
                let l: CGFloat = 36, r: CGFloat = 18
                var p = Path()
                // Top left, top right, bottom right, bottom left: a straight run into a rounded corner and out.
                p.move(to: .init(x: o, y: l)); p.addLine(to: .init(x: o, y: o + r))
                p.addQuadCurve(to: .init(x: o + r, y: o), control: .init(x: o, y: o)); p.addLine(to: .init(x: l, y: o))
                p.move(to: .init(x: w - l, y: o)); p.addLine(to: .init(x: w - o - r, y: o))
                p.addQuadCurve(to: .init(x: w - o, y: o + r), control: .init(x: w - o, y: o)); p.addLine(to: .init(x: w - o, y: l))
                p.move(to: .init(x: w - o, y: h - l)); p.addLine(to: .init(x: w - o, y: h - o - r))
                p.addQuadCurve(to: .init(x: w - o - r, y: h - o), control: .init(x: w - o, y: h - o)); p.addLine(to: .init(x: w - l, y: h - o))
                p.move(to: .init(x: l, y: h - o)); p.addLine(to: .init(x: o + r, y: h - o))
                p.addQuadCurve(to: .init(x: o, y: h - o - r), control: .init(x: o, y: h - o)); p.addLine(to: .init(x: o, y: h - l))
                ctx.stroke(p, with: .color(Mono.text), style: StrokeStyle(lineWidth: t, lineCap: .round, lineJoin: .round))
            }
            if showsScanLine {
                Capsule().fill(Mono.text.opacity(0.7)).frame(height: 2).padding(.horizontal, 20)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// The foods the AI has named so far, while it's still looking: each appears as soon as the server streams it.
struct StreamedFoodsCard: View {
    let mealName: String
    let items: [PhotoMeal.Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !mealName.isEmpty {
                Text(mealName).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text).lineLimit(1)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 8) {
                    Text(item.name).font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.text).lineLimit(1)
                    if item.isInferred {
                        Text("likely").font(.ui(size: 11)).foregroundColor(Mono.label)
                    }
                    Spacer(minLength: 8)
                    Text("\(Int(item.grams.rounded())) g").font(.ui(size: 13).monospacedDigit()).foregroundColor(Mono.label)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: 320, alignment: .leading)
        .glass(.tinted, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.easeOut(duration: 0.25), value: items.count)
        .accessibilityElement(children: .combine)
    }
}

/// Tinted-glass status message ("Align barcode within frame", "Analyzing image with AI…").
struct StatusPill: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.ui(size: 14, weight: .semibold))
            .foregroundColor(Mono.text)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20).padding(.vertical, 13)
            .glass(.tinted, in: Capsule())
    }
}

struct ErrorCard: View {
    let text: String
    var actionTitle = "Rescan"
    /// An optional second button beside the first (e.g. "Not now").
    var secondaryTitle: String? = nil
    var onSecondary: (() -> Void)? = nil
    let onRescan: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            StatusPill(text: text)
            HStack(spacing: 10) {
                if let secondaryTitle, let onSecondary {
                    Button(secondaryTitle, action: onSecondary)
                        .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 44))
                        .fixedSize()
                }
                Button(actionTitle, action: onRescan)
                    .buttonStyle(BentoCapsuleButtonStyle(solid: secondaryTitle != nil, height: 44))
                    .fixedSize()
            }
        }
        .frame(maxWidth: 320)
    }
}

struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.98
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

// MARK: - Quick log

/// Energy and macros per 100 g, used to preview a serving before it's logged.
struct Per100g {
    var kcal = 0.0, protein = 0.0, carbs = 0.0, fat = 0.0

    init(_ food: FoodSearchResult) {
        kcal = food.caloriesPer100g; protein = food.proteinPer100g; carbs = food.carbsPer100g; fat = food.fatPer100g
    }

    /// A logged meal's own numbers, per 100 g (every nutrient is linear in the portion).
    init(_ meal: MealEntry) {
        let k = meal.servingSize > 0 ? 100 / meal.servingSize : 0
        kcal = meal.calories * k; protein = meal.protein * k; carbs = meal.carbohydrates * k; fat = meal.totalFat * k
    }
}

private struct CardGlass: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.glass(.thick, in: RoundedRectangle(cornerRadius: 30, style: .continuous)) } else { content }
    }
}

/// Thick-glass card over a dimmed screen: what was found, energy and macros for the serving, the portion control.
struct QuickLogSheet: View {
    let title: String
    let foodName: String
    let per100g: Per100g
    @Binding var servingSize: Double
    @Binding var unit: ServingUnit
    var units: [ServingUnit] = ServingUnit.options([])
    var secondaryTitle = "Retake"
    let onLog: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.35).ignoresSafeArea()
                .onTapGesture(perform: onCancel)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Dismiss")
            QuickLogCard(title: title, foodName: foodName, per100g: per100g, servingSize: $servingSize,
                         unit: $unit, units: units, secondaryTitle: secondaryTitle, onLog: onLog, onCancel: onCancel)
                .padding(10)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .zIndex(40)
    }
}

struct QuickLogCard: View {
    let title: String
    let foodName: String
    let per100g: Per100g
    @Binding var servingSize: Double
    @Binding var unit: ServingUnit
    var units: [ServingUnit] = ServingUnit.options([])
    var secondaryTitle = "Retake"
    /// Nil: "Add to Lunch" (whichever meal it is now).
    var primaryTitle: String? = nil
    /// Inside a system sheet, which is already the glass panel: no second panel of its own.
    var inSheet = false
    let onLog: () -> Void
    let onCancel: () -> Void

    private var k: Double { servingSize / 100 }

    private var kcal: Double { per100g.kcal * k }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Capsule().fill(Color.white.opacity(0.3)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, -6)
                .accessibilityHidden(true)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label).lineLimit(1)
                    Text(foodName.capitalized).font(.ui(size: 22, weight: .bold)).foregroundColor(Mono.text)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Int(kcal).formatted()).font(.bentoNumber(34)).tracking(Font.bentoTracking(34))
                        .foregroundColor(Mono.text)
                        .lineLimit(1).fixedSize()
                        .contentTransition(.numericText())
                    Text("kcal").font(.ui(size: 12)).foregroundColor(Mono.label)
                }
                .accessibilityElement(children: .combine)
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 10) {
                macro("Protein", per100g.protein * k)
                macro("Carbs", per100g.carbs * k)
                macro("Fat", per100g.fat * k)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Serving").font(.ui(size: 13, weight: .medium)).foregroundColor(Mono.label)
                PortionControl(grams: $servingSize, unit: $unit, units: units)
            }

            HStack(spacing: 10) {
                Button(secondaryTitle, action: onCancel).buttonStyle(.bentoSecondary)
                Button(primaryTitle ?? "Add to \(MealSlot.name())") {
                    Haptics.success()
                    onLog()
                }
                .buttonStyle(.bentoPrimary)
            }
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 18)
        .modifier(CardGlass(on: !inSheet))
    }

    /// A small tile: the macro's name over its grams for this serving.
    private func macro(_ name: String, _ grams: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.ui(size: 12, weight: .medium)).foregroundColor(Mono.label).lineLimit(1)
            Text("\(grams >= 1 ? Int(grams.rounded()).formatted() : NutrientRow.dec(grams)) g").font(.bentoNumber(20)).tracking(Font.bentoTracking(20))
                .foregroundColor(Mono.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .glass(.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// "Logged — Bananas, 3 bananas"
    static func loggedMessage(_ name: String, amount: String) -> String {
        "Logged — \(name.components(separatedBy: ",").first ?? name), \(amount)"
    }
}

/// A ᛉ that flashes in the viewfinder when a scan locks on: grows in, then fades. Fades only with Reduce Motion.
private struct RuneFlash: View {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false

    var body: some View {
        AlgizMark().fill(Mono.text)
            .frame(width: 76, height: 98)
            .scaleEffect(visible || reduceMotion ? 1 : 0.7)
            .opacity(visible ? 0.85 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: trigger) { _, _ in
                withAnimation(Motion.small) { visible = true }
                withAnimation(Motion.small.delay(0.35)) { visible = false }
            }
    }
}
