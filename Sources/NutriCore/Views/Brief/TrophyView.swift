import SwiftUI
import SceneKit
import CoreMotion

/// The week's trophy in 3D: a turned cup with the ᛉ on its face, on a stone plinth with a metal band and plaque. Each
/// tier is its own physically based metal (bronze, silver, gold) or, for diamond, a faceted crystal cup that throws
/// sparkles. Image-based light from a studio of soft boxes gives the reflections; HDR bloom makes the brightest
/// highlights glow. It tilts with the phone like the Vitalis card (eased Core Motion plus a slow idle sway), so the
/// light slides across the metal as you move.
///
/// Smoothness: it renders only while its page is on screen, at the display's rate; motion is read and eased on the
/// render thread itself, so no SwiftUI view updates while it moves. Shaders are compiled before it's first shown.
struct TrophyView: UIViewRepresentable {
    /// Built off the main thread with `TrophyScene.load()` (it takes ~0.1 s), so it never stalls an animation.
    let scene: TrophyScene
    let tier: AwardTier
    /// On screen: render and follow the phone. Off screen it holds still and draws nothing.
    let active: Bool

    func makeCoordinator() -> TrophyScene { scene }

    func makeUIView(context: Context) -> SCNView {
        let scene = context.coordinator
        let view = SCNView(frame: .zero)
        view.scene = scene.scene
        view.pointOfView = scene.cameraNode
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        view.delegate = scene
        view.isPlaying = false
        view.rendersContinuously = false
        scene.setTier(tier, animated: false)
        // Compile the materials' shaders now, off screen, so the first frame on the awards page doesn't hitch.
        view.prepare([scene.scene], completionHandler: nil)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.setTier(tier, animated: true)
        context.coordinator.setActive(active, in: view)
    }

    static func dismantleUIView(_ view: SCNView, coordinator: TrophyScene) {
        coordinator.setActive(false, in: view)
    }
}

/// The scene, its materials and its motion.
final class TrophyScene: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    /// Builds the scene (geometry, materials, the studio image) on a background thread.
    static func load() async -> TrophyScene {
        await Task.detached(priority: .userInitiated) { TrophyScene() }.value
    }

    /// A scene built ahead (when Profile opens, and again after each brief) so the brief opened from Profile's trophy
    /// starts on a ready cup instead of building one while it fades in.
    @MainActor private static var spare: TrophyScene?
    @MainActor static func preload() async {
        if spare == nil { spare = await load() }
    }
    @MainActor static func takeSpare() async -> TrophyScene {
        if let ready = spare { spare = nil; return ready }
        return await load()
    }

    let scene = SCNScene()
    let cameraNode = SCNNode()
    /// Tilts with the phone.
    private let pivot = SCNNode()
    /// Spins on a tier change and on its entrance.
    private let spin = SCNNode()
    private let cup = SCNNode()
    private let crystalCup = SCNNode()
    private let sparkles = SCNParticleSystem()

    private let metal = SCNMaterial()
    private let crystal = SCNMaterial()
    private let enamel = SCNMaterial()
    private let stone = SCNMaterial()

    private var tier: AwardTier?
    private var active = false
    private var still = false
    private var entered = false

    private let motion = CMMotionManager()
    // Eased tilt, touched only on the render thread.
    private var roll = 0.0, pitch = 0.0, lastTime: TimeInterval = 0

    override init() {
        super.init()
        build()
    }

    // MARK: Building

    private func build() {
        // Camera: a little above the cup, looking slightly down. HDR with bloom so the brightest reflections glow.
        let camera = SCNCamera()
        camera.fieldOfView = 27
        camera.zNear = 0.1
        camera.zFar = 20
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = -0.1
        camera.bloomIntensity = 0.9
        camera.bloomThreshold = 0.88
        camera.bloomBlurRadius = 12
        camera.minimumExposure = -1
        camera.maximumExposure = 1
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0.32, 4.7)
        cameraNode.eulerAngles.x = -0.075
        scene.rootNode.addChildNode(cameraNode)

        // Light: a studio of soft boxes (image-based), plus a crisp key and a cool rim for edges.
        scene.lightingEnvironment.contents = Self.studio()
        scene.lightingEnvironment.intensity = 1.9
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 550
        key.light?.color = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
        key.eulerAngles = SCNVector3(-0.7, -0.55, 0)
        scene.rootNode.addChildNode(key)
        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .omni
        rim.light?.intensity = 900
        rim.light?.color = UIColor(red: 0.8, green: 0.9, blue: 1, alpha: 1)
        rim.position = SCNVector3(1.6, 1.4, -2.2)
        scene.rootNode.addChildNode(rim)

        // Materials.
        for m in [metal, crystal, enamel, stone] { m.lightingModel = .physicallyBased }
        metal.metalness.contents = 1.0
        // Ice-clear crystal: a bright, cool body that glows faintly from within, each facet a mirror on top.
        crystal.metalness.contents = 0.95
        crystal.roughness.contents = 0.02
        crystal.diffuse.contents = UIColor(red: 0.82, green: 0.94, blue: 1, alpha: 1)
        crystal.clearCoat.contents = 1.0
        crystal.clearCoatRoughness.contents = 0.0
        crystal.emission.contents = UIColor(red: 0.07, green: 0.13, blue: 0.19, alpha: 1)
        enamel.diffuse.contents = UIColor(red: 0.05, green: 0.055, blue: 0.06, alpha: 1)
        enamel.metalness.contents = 0.2
        enamel.roughness.contents = 0.22
        stone.diffuse.contents = UIColor(red: 0.075, green: 0.08, blue: 0.09, alpha: 1)
        stone.metalness.contents = 0.0
        stone.roughness.contents = 0.38
        stone.clearCoat.contents = 0.6
        stone.clearCoatRoughness.contents = 0.25

        scene.rootNode.addChildNode(pivot)
        pivot.addChildNode(spin)
        pivot.position = SCNVector3(0, 0.12, 0)

        // The cup and stem, turned on a lathe: one profile from the foot up the outside, over the lip and down the
        // inside. Smooth for metal; ten-sided and flat-shaded for the crystal.
        let profile: [(Float, Float)] = [
            (0.0, -0.75), (0.40, -0.75), (0.41, -0.735), (0.41, -0.70), (0.33, -0.665), (0.2, -0.62), (0.11, -0.57),
            (0.08, -0.48), (0.085, -0.40), (0.13, -0.36), (0.145, -0.32), (0.13, -0.28), (0.075, -0.23), (0.07, -0.15),
            (0.1, -0.08), (0.2, -0.03), (0.33, 0.04), (0.44, 0.13), (0.52, 0.26), (0.555, 0.42), (0.565, 0.58),
            (0.6, 0.655), (0.605, 0.69), (0.57, 0.705), (0.545, 0.62), (0.53, 0.45), (0.495, 0.29), (0.42, 0.16),
            (0.3, 0.08), (0.15, 0.045), (0.0, 0.035),
        ]
        cup.geometry = Self.lathe(profile, segments: 96, faceted: false)
        cup.geometry?.materials = [metal]
        crystalCup.geometry = Self.lathe(profile, segments: 10, faceted: true)
        crystalCup.geometry?.materials = [crystal]
        crystalCup.opacity = 0
        spin.addChildNode(cup)
        spin.addChildNode(crystalCup)

        // Handles: tall loops either side, their inner halves buried in the cup wall.
        for side: Float in [-1, 1] {
            let ring = SCNTorus(ringRadius: 0.17, pipeRadius: 0.034)
            ring.ringSegmentCount = 64
            ring.pipeSegmentCount = 24
            ring.materials = [metal]
            let handle = SCNNode(geometry: ring)
            handle.eulerAngles.x = .pi / 2
            handle.scale = SCNVector3(1, 1, 1.35)
            handle.position = SCNVector3(side * 0.68, 0.36, 0)
            spin.addChildNode(handle)
        }

        // The ᛉ on the cup's face: black enamel with polished metal edges.
        let rune = SCNShape(path: Self.runePath(), extrusionDepth: 4)
        rune.chamferRadius = 0.8
        rune.chamferMode = .front
        rune.materials = [enamel, enamel, metal, metal, metal]
        let runeNode = SCNNode(geometry: rune)
        runeNode.scale = SCNVector3(0.0046, 0.0046, 0.0046)
        runeNode.position = SCNVector3(0, 0.36, 0.552)
        spin.addChildNode(runeNode)

        // Plinth: dark polished stone, a metal band where the cup stands, a metal plaque on the front.
        let base = SCNNode(geometry: SCNBox(width: 0.92, height: 0.34, length: 0.92, chamferRadius: 0.035))
        base.geometry?.materials = [stone]
        base.position = SCNVector3(0, -0.96, 0)
        spin.addChildNode(base)
        let band = SCNNode(geometry: SCNBox(width: 0.95, height: 0.045, length: 0.95, chamferRadius: 0.012))
        band.geometry?.materials = [metal]
        band.position = SCNVector3(0, -0.775, 0)
        spin.addChildNode(band)
        let plaque = SCNNode(geometry: SCNBox(width: 0.46, height: 0.11, length: 0.02, chamferRadius: 0.008))
        plaque.geometry?.materials = [metal]
        plaque.position = SCNVector3(0, -0.98, 0.462)
        spin.addChildNode(plaque)

        // Sparkles, for diamond only: tiny additive glints around the cup that bloom.
        sparkles.particleImage = Self.glint()
        sparkles.birthRate = 0
        sparkles.particleLifeSpan = 1.3
        sparkles.particleLifeSpanVariation = 0.5
        sparkles.particleSize = 0.045
        sparkles.particleSizeVariation = 0.03
        sparkles.particleColor = UIColor(red: 0.9, green: 0.97, blue: 1, alpha: 1)
        sparkles.blendMode = .additive
        sparkles.isLightingEnabled = false
        sparkles.particleVelocity = 0.05
        sparkles.emitterShape = SCNSphere(radius: 0.62)
        sparkles.birthLocation = .surface
        let fade = CAKeyframeAnimation()
        fade.values = [0, 1, 0]
        fade.keyTimes = [0, 0.3, 1]
        sparkles.propertyControllers = [.opacity: SCNParticlePropertyController(animation: fade)]
        let sparkleNode = SCNNode()
        sparkleNode.position = SCNVector3(0, 0.3, 0)
        sparkleNode.addParticleSystem(sparkles)
        pivot.addChildNode(sparkleNode)
    }

    // MARK: Tier

    private struct Finish { let color: UIColor; let roughness: CGFloat; let metalness: CGFloat }

    private static func finish(_ tier: AwardTier) -> Finish {
        switch tier {
        case .none: Finish(color: UIColor(red: 0.2, green: 0.21, blue: 0.23, alpha: 1), roughness: 0.3, metalness: 0.8)
        case .bronze: Finish(color: UIColor(red: 0.7, green: 0.4, blue: 0.22, alpha: 1), roughness: 0.3, metalness: 1)
        case .silver: Finish(color: UIColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1), roughness: 0.16, metalness: 1)
        case .gold: Finish(color: UIColor(red: 1.0, green: 0.76, blue: 0.34, alpha: 1), roughness: 0.18, metalness: 1)
        // Platinum fittings around the crystal cup.
        case .diamond: Finish(color: UIColor(red: 0.9, green: 0.94, blue: 1.0, alpha: 1), roughness: 0.08, metalness: 1)
        }
    }

    /// A new tier: the trophy turns once and the metal changes as it passes side-on.
    func setTier(_ new: AwardTier, animated: Bool) {
        guard new != tier else { return }
        let first = tier == nil
        tier = new
        let f = Self.finish(new)
        let apply = { [self] in
            metal.diffuse.contents = f.color
            metal.roughness.contents = f.roughness
            metal.metalness.contents = f.metalness
            cup.opacity = new == .diamond ? 0 : 1
            crystalCup.opacity = new == .diamond ? 1 : 0
            sparkles.birthRate = new == .diamond ? 14 : 0
        }
        guard animated, !first else { apply(); return }
        spin.removeAction(forKey: "spin")
        let turn = SCNAction.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 1.0)
        turn.timingMode = .easeInEaseOut
        spin.runAction(turn, forKey: "spin")
        // The change lands while the trophy is side-on, mid-turn.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.45
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            apply()
            SCNTransaction.commit()
        }
    }

    // MARK: Showing

    func setActive(_ on: Bool, in view: SCNView) {
        guard on != active else { return }
        active = on
        still = UIAccessibility.isReduceMotionEnabled
        view.isPlaying = on
        view.rendersContinuously = on
        if on {
            if motion.isDeviceMotionAvailable, !UIAccessibility.isReduceMotionEnabled {
                motion.deviceMotionUpdateInterval = 1.0 / 60
                motion.startDeviceMotionUpdates()
            }
            if !entered && !UIAccessibility.isReduceMotionEnabled {
                // First time on screen: it swings round into view and settles.
                entered = true
                spin.eulerAngles.y = -.pi * 0.9
                spin.scale = SCNVector3(0.9, 0.9, 0.9)
                let turn = SCNAction.rotateTo(x: 0, y: 0, z: 0, duration: 1.3, usesShortestUnitArc: false)
                turn.timingMode = .easeOut
                let grow = SCNAction.scale(to: 1, duration: 1.0)
                grow.timingMode = .easeOut
                spin.runAction(.group([turn, grow]))
            }
        } else {
            motion.stopDeviceMotionUpdates()
        }
    }

    /// Every frame, on the render thread: ease towards the phone's tilt plus a slow sway (the Vitalis card's numbers).
    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = lastTime == 0 ? 1.0 / 60 : min(1.0 / 20, max(1.0 / 240, time - lastTime))
        lastTime = time
        var target = (roll: 0.0, pitch: 0.0)
        if let g = motion.deviceMotion?.gravity {
            target = (max(-1, min(1, g.x * 1.6)), max(-1, min(1, (g.y + 0.72) * 1.8)))
        }
        // Reduce Motion: it stands still.
        let sway = still ? 0.0 : 1.0
        let swayRoll = sway * 0.16 * sin(time * 2 * .pi / 7), swayPitch = sway * 0.08 * sin(time * 2 * .pi / 9 + 1.3)
        // Critically damped easing that's the same at any frame rate.
        let k = 1 - exp(-dt * 7)
        roll += (target.roll + swayRoll - roll) * k
        pitch += (target.pitch + swayPitch - pitch) * k
        pivot.eulerAngles = SCNVector3(Float(-pitch * 0.2), Float(roll * 0.55), Float(-roll * 0.04))
    }

    // MARK: Geometry and images

    /// A surface of revolution from an (r, y) profile. Smooth normals follow the profile; `faceted` gives every face
    /// its own flat normal, so a crystal's facets catch the light one by one.
    private static func lathe(_ profile: [(Float, Float)], segments: Int, faceted: Bool) -> SCNGeometry {
        // Triangles wind counter-clockwise seen from outside (SceneKit's front face).
        var vertices: [SCNVector3] = [], normals: [SCNVector3] = [], indices: [UInt32] = []
        func profileNormal(_ i: Int) -> (Float, Float) {
            let a = profile[max(0, i - 1)], b = profile[min(profile.count - 1, i + 1)]
            let dr = b.0 - a.0, dy = b.1 - a.1
            let len = max(0.0001, (dr * dr + dy * dy).squareRoot())
            return (dy / len, -dr / len)
        }
        func point(_ i: Int, _ j: Int) -> SCNVector3 {
            let angle = Float(j) / Float(segments) * 2 * .pi
            return SCNVector3(profile[i].0 * sin(angle), profile[i].1, profile[i].0 * cos(angle))
        }
        if faceted {
            for i in 0..<(profile.count - 1) {
                for j in 0..<segments {
                    let p = [point(i, j), point(i + 1, j), point(i + 1, j + 1), point(i, j + 1)]
                    let u = SCNVector3(p[1].x - p[0].x, p[1].y - p[0].y, p[1].z - p[0].z)
                    let v = SCNVector3(p[3].x - p[0].x, p[3].y - p[0].y, p[3].z - p[0].z)
                    var n = SCNVector3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
                    let len = max(0.0001, (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot())
                    n = SCNVector3(n.x / len, n.y / len, n.z / len)
                    // Point the face away from the axis on the outside, towards it inside (the lathe's own normal).
                    let (nr, ny) = profileNormal(i)
                    let mid = Float(j) / Float(segments) * 2 * .pi
                    let expected = SCNVector3(nr * sin(mid), ny, nr * cos(mid))
                    if n.x * expected.x + n.y * expected.y + n.z * expected.z < 0 { n = SCNVector3(-n.x, -n.y, -n.z) }
                    let base = UInt32(vertices.count)
                    vertices += p
                    normals += [n, n, n, n]
                    indices += [base, base + 2, base + 1, base, base + 3, base + 2]
                }
            }
        } else {
            for i in 0..<profile.count {
                let (nr, ny) = profileNormal(i)
                for j in 0...segments {
                    let angle = Float(j) / Float(segments) * 2 * .pi
                    vertices.append(point(i, j))
                    normals.append(SCNVector3(nr * sin(angle), ny, nr * cos(angle)))
                }
            }
            let row = UInt32(segments + 1)
            for i in 0..<UInt32(profile.count - 1) {
                for j in 0..<UInt32(segments) {
                    let a = i * row + j, b = (i + 1) * row + j
                    indices += [a, b + 1, b, a, a + 1, b + 1]
                }
            }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        return geometry
    }

    /// The ᛉ outline, centred, y up (SceneKit's way round), in points.
    private static func runePath() -> UIBezierPath {
        let path = AlgizMark().path(in: CGRect(x: 0, y: 0, width: 48, height: 62)).cgPath
        var flip = CGAffineTransform(translationX: -24, y: 31).scaledBy(x: 1, y: -1)
        let bezier = UIBezierPath(cgPath: path.copy(using: &flip) ?? path)
        bezier.flatness = 0.1
        return bezier
    }

    /// The studio the metal reflects, as an equirectangular image: a dark room, a soft overhead strip, a large warm
    /// box on the left, a tall cool strip on the right and a small bright spot, the kind of light jewellers use.
    private static func studio() -> UIImage {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let floor = CGGradient(colorsSpace: space, colors: [
                UIColor(white: 0.42, alpha: 1).cgColor, UIColor(white: 0.2, alpha: 1).cgColor,
                UIColor(white: 0.1, alpha: 1).cgColor, UIColor(white: 0.04, alpha: 1).cgColor,
            ] as CFArray, locations: [0, 0.4, 0.56, 1])!
            cg.drawLinearGradient(floor, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            func box(_ rect: CGRect, _ color: UIColor, blur: CGFloat) {
                cg.saveGState()
                cg.setShadow(offset: .zero, blur: blur, color: color.cgColor)
                cg.setFillColor(color.cgColor)
                cg.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 18).cgPath)
                cg.fillPath()
                cg.restoreGState()
            }
            box(CGRect(x: 0, y: 0, width: size.width, height: 40), UIColor(white: 0.62, alpha: 1), blur: 40)
            // Boxes all the way round, so the cup catches light whichever way it's turned.
            let warm = UIColor(red: 1, green: 0.93, blue: 0.82, alpha: 1), cool = UIColor(red: 0.85, green: 0.93, blue: 1, alpha: 1)
            box(CGRect(x: 40, y: 120, width: 150, height: 150), UIColor(white: 0.8, alpha: 1), blur: 46)
            box(CGRect(x: 230, y: 100, width: 200, height: 190), warm, blur: 50)
            box(CGRect(x: 480, y: 140, width: 60, height: 60), .white, blur: 24)
            box(CGRect(x: 600, y: 80, width: 80, height: 270), cool, blur: 36)
            box(CGRect(x: 740, y: 130, width: 170, height: 140), warm.withAlphaComponent(0.85), blur: 46)
            box(CGRect(x: 950, y: 90, width: 60, height: 240), cool, blur: 30)
            box(CGRect(x: 0, y: 300, width: size.width, height: 26), UIColor(white: 0.35, alpha: 1), blur: 30)
        }
    }

    /// A small four-pointed glint for the sparkles.
    private static func glint() -> UIImage {
        let size = CGSize(width: 64, height: 64)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let c = CGPoint(x: 32, y: 32)
            let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 1])!
            cg.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: 14, options: [])
            cg.setFillColor(UIColor.white.cgColor)
            for horizontal in [true, false] {
                let path = UIBezierPath()
                if horizontal {
                    path.move(to: CGPoint(x: 0, y: 32)); path.addQuadCurve(to: CGPoint(x: 64, y: 32), controlPoint: CGPoint(x: 32, y: 29))
                    path.addQuadCurve(to: CGPoint(x: 0, y: 32), controlPoint: CGPoint(x: 32, y: 35))
                } else {
                    path.move(to: CGPoint(x: 32, y: 0)); path.addQuadCurve(to: CGPoint(x: 32, y: 64), controlPoint: CGPoint(x: 29, y: 32))
                    path.addQuadCurve(to: CGPoint(x: 32, y: 0), controlPoint: CGPoint(x: 35, y: 32))
                }
                path.fill()
            }
        }
    }
}
