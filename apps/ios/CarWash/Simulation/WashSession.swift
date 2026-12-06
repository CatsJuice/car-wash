import Foundation
import simd

/// What the renderer tells the session each frame (main.js reads these from the camera and the pointer).
public struct FrameInput: Sendable {
    public var cameraPosition: SIMD3<Float>
    /// Camera basis in world space (three.js: (1,0,0) / (0,1,0) rotated by the camera quaternion).
    public var cameraRight: SIMD3<Float>
    public var cameraUp: SIMD3<Float>
    /// The pointer ray (camera through the finger); nil = no pointer (tool hovers along the view centre).
    public var rayOrigin: SIMD3<Float>
    public var rayDirection: SIMD3<Float>
    public init(cameraPosition: SIMD3<Float>, cameraRight: SIMD3<Float>, cameraUp: SIMD3<Float>, rayOrigin: SIMD3<Float>, rayDirection: SIMD3<Float>) {
        self.cameraPosition = cameraPosition; self.cameraRight = cameraRight; self.cameraUp = cameraUp
        self.rayOrigin = rayOrigin; self.rayDirection = simd_normalize(rayDirection)
    }
}

/// The held tool's placement. `basis` columns are the model's local X, Y, Z axes in world space.
public struct ToolPose: Sendable {
    public var model: ToolModel
    /// gun only: which PA pot is mounted (nil = plain lance tip)
    public var foamPot: ItemID?
    public var position: SIMD3<Float>
    public var basis: simd_float3x3
    public var nozzle: SIMD3<Float>
    public var visible: Bool
}

/// The pressure washer's fan sheet (main.js jetSheet uniforms) and the paint-shader jet impact uniforms.
public struct JetState: Sendable {
    public static let rays = 9
    public var nozzle = SIMD3<Float>(0, 0, 0)
    public var dir = SIMD3<Float>(0, 0, 1)
    public var fanU = SIMD3<Float>(0, 1, 0)
    public var half: Float = 0.2
    /// uLen[9]: how far each ray of the fan travels before it lands
    public var lengths = [Float](repeating: 2.6, count: JetState.rays)
    /// sheet uOn (eases at rate 25); draw the sheet while > 0.01
    public var sheetOn: Float = 0
    /// paint shader uJetA / uJetB / uJet
    public var impactA = SIMD3<Float>(0, 0, 0)
    public var impactB = SIMD3<Float>(0, 0, 0)
    public var impact: Float = 0
}

/// Sound commands for `ProceduralSound` (audio.js `set` / `pulse`).
public enum SoundCommand: Sendable, Equatable {
    case set(SoundName?, level: Double)
    case pulse(SoundName, duration: Double)
}

public struct StepStatus: Sendable {
    public var spec: WashStepSpec
    public var value: Double
    public var done: Bool
    /// round(min(1, v/0.9)·100)
    public var percent: Int
    /// bar width 0…1 = min(1, v/0.9)
    public var bar: Double
    public var current: Bool
}

public struct ResultSummary: Sendable, Equatable {
    public var score: Int
    public var elapsed: Double
    public var scratchPercent: Int
    public var comment: GameText
    public var timeText: String { WashSession.clockText(elapsed) }
}

/// The game: tool use, the six-step flow, timer, scratch risk, settlement, re-dirty.
/// One instance per car; drive it from a single actor (the render loop). Ports main.js's game logic.
public final class WashSession {
    public let car: CarDescription
    public let collider: any CarCollider
    public let volume: WashVolume
    public let floor = FloorFluid()
    public let particles: ParticleSystem
    public let beads = Beads()
    public let drips = FoamDrips()
    public var rng: SimRandom

    // selection
    public private(set) var loadout: Loadout = .of(.iron)
    // state (main.js `state`)
    public private(set) var using = false
    public private(set) var timerStarted = false
    public private(set) var elapsed = 0.0
    public private(set) var finished = false
    public var admire = false
    public var showcaseActive = false { didSet { if showcaseActive { using = false; sounds.append(.set(nil, level: 1)) } } }
    private var startClock = 0.0
    private var clock = 0.0
    private var time = 0.0
    private var pump = 0.0, pumpCool = 0.0, pumpFresh = false
    private var dripBudget = 0
    private struct Landing { var x: Double, z: Double, ch: Int, amount: Double, rad: Int, t: Double }
    private var landing: [Landing] = []
    private var stroke = (has: false, p: Vec3.zero, dir: Vec3.zero, speed: 0.0)
    private var poseInit = false
    private var air: AirField?

    // outputs
    public private(set) var pose: ToolPose
    public private(set) var jet = JetState()
    public private(set) var steps: [StepStatus] = []
    public private(set) var currentStep: Int? = 0
    public private(set) var progress = WashProgress()
    public private(set) var result: ResultSummary?
    /// seconds until the result dialog shows (900 ms after finishing); nil = not pending
    public private(set) var resultDelay: Double?
    public var resultVisible: Bool { result != nil && resultDelay == nil && !admire }
    private var uiClock = 0.0
    private var toasts: [GameText] = []
    private var sounds: [SoundCommand] = []

    public static let jetRays = JetState.rays

    public init(car: CarDescription, collider: any CarCollider, geometry: WashGeometry, seed: UInt64 = 1, particleCapacity: Int = 14000) {
        self.car = car
        self.collider = collider
        self.volume = WashVolume(geometry: geometry)
        self.particles = ParticleSystem(capacity: particleCapacity)
        self.rng = SimRandom(seed: seed)
        pose = ToolPose(model: .bottleIron, foamPot: nil, position: .zero, basis: matrix_identity_float3x3, nozzle: .zero, visible: true)
        select(.iron)
        refreshUI(force: true)
    }

    /// Builds the voxel geometry off the main thread, then the session.
    public static func make(car: CarDescription, collider: any CarCollider, seed: UInt64 = 1) async -> sending WashSession {
        let g = await WashGeometry.scan(car: car, collider: collider)
        return WashSession(car: car, collider: collider, geometry: g, seed: seed)
    }

    // MARK: - drain queued outputs

    /// Toasts raised since the last call (show each for 2.2 s).
    public func takeToasts() -> [GameText] { let t = toasts; toasts.removeAll(); return t }
    public func takeSounds() -> [SoundCommand] { let s = sounds; sounds.removeAll(); return s }

    // MARK: - selection and input

    public func select(_ id: ItemID) {
        loadout = .of(id)
        stroke.has = false
        poseInit = false
        pose.model = loadout.model
        pose.foamPot = loadout.model == .gun ? loadout.foamPot : nil
    }

    /// Items to highlight as `active` / `suggest` in the toolbar.
    public var activeItems: [ItemID] { loadout.active }
    public var suggestedItems: [ItemID] { currentStep.map { WashStepSpec.all[$0].use } ?? [] }
    public var hint: (title: GameText, tip: GameText) { (loadout.title, loadout.tip) }
    public var canUse: Bool { !finished || admire }

    /// Pointer / finger down. Returns true when it hit the car (start the tool; disable orbit). A miss means orbit.
    @discardableResult
    public func pointerDown(rayOrigin: SIMD3<Float>, rayDirection: SIMD3<Float>) -> Bool {
        if showcaseActive { return false }
        guard collider.raycast(origin: rayOrigin, direction: rayDirection) != nil else { return false }
        using = true
        if !timerStarted { timerStarted = true; startClock = clock }
        if loadout.pump && pumpCool <= 0 && canUse {
            pump = 0.13; pumpCool = 0.26; pumpFresh = true
            sounds.append(.pulse(.mist, duration: 0.2))
        }
        return true
    }

    public func pointerUp() { using = false }

    /// main.js restart(): re-dirty the car and start over.
    public func restart() {
        volume.reset(); floor.reset(); beads.clear(); landing.removeAll(); drips.clear()
        timerStarted = false; elapsed = 0; finished = false; admire = false; result = nil; resultDelay = nil
        using = false
        select(.iron)
        refreshUI(force: true)
    }

    /// "继续欣赏": close the result and keep using the tools.
    public func keepAdmiring() { admire = true }

    // MARK: - frame

    /// One render frame (main.js `frame`). `dt` is the raw frame time; the simulation clamps it to 0.05 s.
    public func frame(dt rawDt: Double, input: FrameInput?) {
        clock += max(0, rawDt)
        let dt = min(max(0, rawDt), 0.05)
        time += dt
        dripBudget = 14
        air = nil
        var jetOn: Float = 0, jetSheetOn: Float = 0
        if !showcaseActive, let input { updateTool(dt: dt, input: input, jetOn: &jetOn, jetSheetOn: &jetSheetOn) }
        jet.sheetOn += (jetSheetOn - jet.sheetOn) * Float(1 - exp(-dt * 25))
        jet.impact += (jetOn - jet.impact) * Float(1 - exp(-dt * (jetOn > 0 ? 30 : 9)))

        for e in beads.update(dt: dt, air: air, collider: collider) {
            switch e {
            case let .leave(p, v, n, gap):
                if gap { break }
                let v2 = v + n * (0.2 + rng.next() * 0.3)
                particles.emit(p, v2, ParticleSpec(r: 0.75, g: 0.82, b: 0.86, a: 0.35, size: 0.0016 + rng.next() * 0.0012, life: 0.8, stretch: 0.009))
            case let .settle(p, size):
                volume.wet(at: p, amount: 40 + size * 9000)
            }
        }
        volume.update(dt: dt)
        for d in volume.takeDrips() { onDrip(d) }
        refreshUI(dt: dt)
        updateLanding(dt: dt)
        for l in drips.update(dt: dt, rng: &rng) { foamLand(l) }
        floor.update(dt: dt, rng: &rng)
        particles.update(dt: dt)
        if var d = resultDelay { d -= dt; resultDelay = d > 0 ? d : nil }
    }

    // MARK: - tools

    private static let nozzleOffsets: [ToolModel: SIMD3<Double>] = [
        .gun: SIMD3(0, 0, 0.505), .bottleIron: SIMD3(0, -0.002, 0.086), .bottleTire: SIMD3(0, -0.002, 0.086), .blower: SIMD3(0, 0, 0.4),
    ]
    private static let paNozzle = SIMD3<Double>(0, 0, 0.58)

    private var nozzle = Vec3.zero, jetDir = Vec3(0, 0, 1), fanU = Vec3(0, 1, 0), fanW = Vec3(1, 0, 0)
    private var aim = Vec3(0, 0.8, 0), aimN = Vec3(0, 1, 0)
    private var toolPos = Vec3.zero

    private func updateTool(dt: Double, input: FrameInput, jetOn: inout Float, jetSheetOn: inout Float) {
        let L = loadout
        let ro = vec3(input.rayOrigin), rd = vec3(input.rayDirection)
        let hit = collider.raycast(origin: input.rayOrigin, direction: input.rayDirection)
        var hasSurface = hit != nil
        if let hit {
            aim = vec3(hit.position); aimN = vec3(hit.normal)
            if simd_dot(aimN, rd) > 0 { aimN = -aimN }
        } else {
            var d = 2.2; aimN = Vec3(0, 1, 0)
            if rd.y < -0.02 { let fd = -ro.y / rd.y; if fd < 9 { d = fd; hasSurface = true } }
            aim = ro + rd * d
        }
        let usingNow = using && canUse
        let camRight = vec3(input.cameraRight), camUp = vec3(input.cameraUp), camPos = vec3(input.cameraPosition)
        pumpCool -= dt

        if L.type == .spray {
            var toCam = camPos - aim
            let d = simd_length(toCam); toCam /= max(d, 1e-9)
            let s = min(L.standoff, max(0.1, d - L.reach - 0.45))
            let kick = pump > 0 ? 0.018 : (usingNow && !L.pump ? sin(time * 70) * 0.003 : 0)
            let target = aim + toCam * (s + L.reach + kick) + camRight * L.side - camUp * L.drop
            if !poseInit { toolPos = target; poseInit = true } else { toolPos += (target - toolPos) * (1 - exp(-dt * 22)) }
            // Object3D.lookAt: +Z towards the target, up = camUp
            var z = aim - toolPos; z = simd_length(z) > 1e-9 ? simd_normalize(z) : Vec3(0, 0, 1)
            var x = simd_cross(camUp, z)
            if simd_length(x) < 1e-9 { x = simd_cross(Vec3(0, 0, 1), z) }
            x = simd_normalize(x)
            let y = simd_cross(z, x)
            let off = (L.model == .gun && L.foamPot != nil) ? Self.paNozzle : (Self.nozzleOffsets[L.model] ?? .zero)
            nozzle = toolPos + x * off.x + y * off.y + z * off.z
            pose = ToolPose(model: L.model, foamPot: pose.foamPot, position: float3(toolPos),
                            basis: simd_float3x3(float3(x), float3(y), float3(z)), nozzle: float3(nozzle), visible: true)
            jetDir = aim - nozzle
            let dist = simd_length(jetDir); jetDir /= max(dist, 1e-9)
            fanU = camUp - jetDir * simd_dot(camUp, jetDir)
            if simd_length_squared(fanU) < 1e-4 { fanU = camRight }
            fanU = simd_normalize(fanU)
            fanW = simd_cross(jetDir, fanU)

            if L.pump {
                if pump > 0 {
                    let f = min(dt, pump) / 0.13; pump -= dt
                    firePump(L, frac: f)
                    if pumpFresh, let hit { volume.apply(at: vec3(hit.position), radius: L.radius, mode: L.mode, strength: L.dose); pumpFresh = false }
                }
            } else if usingNow {
                switch L.fx {
                case .water: fireWater(L, dt: dt, dist: dist, jetOn: &jetOn); jetSheetOn = 1
                case .foam: fireFoam(L, dt: dt, dist: dist, hasSurface: hasSurface)
                default: fireAir(L, dt: dt, dist: dist, hit: hit)
                }
                sounds.append(.set(L.sound, level: 1))
            } else {
                sounds.append(.set(nil, level: 1))
            }
        } else {
            if let hit {
                let y = aimN
                var z = camUp - y * simd_dot(camUp, y)
                if simd_length_squared(z) < 1e-4 { z = camRight }
                z = simd_normalize(z)
                let x = simd_cross(y, z)
                let hp = vec3(hit.position)
                pose = ToolPose(model: L.model, foamPot: nil, position: float3(hp + y * 0.004),
                                basis: simd_float3x3(float3(x), float3(y), float3(z)), nozzle: float3(hp), visible: true)
                if stroke.has {
                    var sd = hp - stroke.p
                    let l = simd_length(sd)
                    stroke.speed = l / max(dt, 1e-3)
                    if l > 1e-4 { sd /= l; stroke.dir = sd }
                } else { stroke.speed = 0 }
                stroke.p = hp; stroke.has = true
                if usingNow {
                    let k = clampD(stroke.speed / 0.45, 0.12, 1.6)
                    volume.apply(at: hp, radius: L.radius, mode: L.mode, strength: L.rate * dt * k, direction: stroke.speed > 0.03 ? stroke.dir : nil)
                    sounds.append(.set(L.sound, level: min(1.3, 0.25 + k)))
                    if (L.mode == .mitt || L.mode == .tbrush) && stroke.speed > 0.15 && rng.next() < 0.6 {
                        let v = stroke.dir * 0.6 + Vec3(rng.sym(0.5), 0.2 + rng.next() * 0.5, rng.sym(0.5))
                        particles.emit(hp, v, ParticleSpec(r: 1, g: 1, b: 1, a: 0.6, size: 0.008 + rng.next() * 0.012, life: 0.45, soft: 0.3, gravity: 5))
                    }
                } else { sounds.append(.set(nil, level: 1)) }
            } else {
                stroke.has = false
                // hover 1.1 m along the ray, camera orientation turned 1.1 rad about X
                let back = simd_cross(camRight, camUp)
                let c = cos(1.1), s = sin(1.1)
                let yAxis = camUp * c + back * s, zAxis = -camUp * s + back * c
                pose = ToolPose(model: L.model, foamPot: nil, position: float3(ro + rd * 1.1),
                                basis: simd_float3x3(float3(camRight), float3(yAxis), float3(zAxis)), nozzle: float3(ro + rd * 1.1), visible: true)
                sounds.append(.set(nil, level: 1))
            }
        }
        // feedback for the two classic mistakes
        if volume.flags.mittNoFoam > 60 { toasts.append(.toastMittNoFoam); volume.flags.mittNoFoam = 0 }
        if volume.flags.dressBlocked > 40 { toasts.append(.toastDressBlocked); volume.flags.dressBlocked = 0 }
        volume.flags.mittNoFoam *= 0.98; volume.flags.dressBlocked *= 0.98
    }

    /// Ray from the nozzle: car hit, or the floor point (y = 0) when it points down and lands within `far`.
    private func castNozzle(_ dir: Vec3, far: Double) -> (car: Hit?, floor: Vec3?) {
        if let h = collider.raycast(origin: float3(nozzle), direction: float3(dir), maxDistance: Float(far)) { return (h, nil) }
        if dir.y < -0.02 {
            let t = -nozzle.y / dir.y
            if t < far { var p = nozzle + dir * t; p.y = 0; return (nil, p) }
        }
        return (nil, nil)
    }

    private static let waterColor = (r: 0.86, g: 0.93, b: 1.0)

    private func fireWater(_ L: Loadout, dt: Double, dist: Double, jetOn: inout Float) {
        let HALF = 0.2, N = JetState.rays
        var first = -1, last = -1
        var hits: [(on: Int, p: Vec3, n: Vec3)] = []
        for k in 0..<N {
            let th = (Double(k) / Double(N - 1) - 0.5) * 2 * HALF
            let v = jetDir * cos(th) + fanU * sin(th)
            let r = castNozzle(v, far: 2.6)
            if let h = r.car {
                var n = vec3(h.normal); if simd_dot(n, v) > 0 { n = -n }
                hits.append((1, vec3(h.position), n))
                volume.apply(at: vec3(h.position), radius: L.radius, mode: L.mode, strength: L.rate * dt * 0.6)
                if first < 0 { first = k }; last = k
            } else if let f = r.floor {
                hits.append((2, f, Vec3(0, 1, 0)))
                floor.deposit(x: f.x, z: f.z, channel: 2, amount: 35, radius: 3)
            } else { hits.append((0, .zero, .zero)) }
            jet.lengths[k] = hits[k].on != 0 ? Float(simd_length(hits[k].p - nozzle)) : 2.6
        }
        jet.nozzle = float3(nozzle); jet.dir = float3(jetDir); jet.fanU = float3(fanU); jet.half = Float(HALF)
        if first >= 0 { jet.impactA = float3(hits[first].p); jet.impactB = float3(hits[last].p); jetOn = 1 }
        for _ in 0..<40 {
            let th = rng.sym(HALF), sp = 26 + rng.next() * 7
            let k = Int(jsRound((th / HALF * 0.5 + 0.5) * Double(N - 1)))
            let v = (jetDir * cos(th) + fanU * sin(th) + fanW * rng.sym(0.012)) * sp
            let p = nozzle + v * ((rng.next() - 1) * dt)
            particles.emit(p, v, ParticleSpec(r: 0.94, g: 0.97, b: 1, a: 0.3, size: 0.002 + rng.next() * 0.004,
                                              life: dt + Double(jet.lengths[k]) / sp * (0.55 + rng.next() * 0.45), stretch: 0.005, soft: 0.5, gravity: 1))
        }
        for _ in 0..<4 {
            let t = 0.3 + 0.7 * rng.next()
            let p = nozzle + jetDir * (dist * t) + fanU * rng.sym(HALF * dist * t)
            let v = jetDir * 3 + Vec3(rng.sym(0.6), rng.sym(0.6), rng.sym(0.6))
            particles.emit(p, v, ParticleSpec(r: 0.92, g: 0.95, b: 1, a: 0.03, size: 0.02 + t * 0.03, life: 0.4 + rng.next() * 0.3, soft: 1, gravity: 0.3, drag: 1.2, grow: 0.2))
        }
        let W = Self.waterColor
        for H in hits where H.on != 0 {
            let Nn = H.n
            var tw = fanW - Nn * simd_dot(fanW, Nn)
            if simd_length_squared(tw) < 1e-4 { tw = fanU }
            tw = simd_normalize(tw)
            for _ in 0..<2 {
                let p = H.p + fanU * rng.sym(0.015) + Nn * 0.006
                let v = Nn * (0.3 + rng.next() * 0.9) + tw * rng.sym(1.6)
                particles.emit(p, v, ParticleSpec(r: 0.97, g: 0.985, b: 1, a: 0.13 + rng.next() * 0.09, size: 0.01 + rng.next() * 0.012,
                                                  life: 0.07 + rng.next() * 0.09, soft: 0.9, gravity: 0, drag: 6, grow: 0.3))
            }
            for _ in 0..<3 {
                let side: Double = rng.next() < 0.5 ? -1 : 1, sp = 1.2 + rng.next() * 3.2
                let p = H.p + Nn * 0.004
                let v = tw * (side * sp) + fanU * rng.sym(1.2) + Nn * (0.1 + rng.next() * rng.next() * 1.6)
                particles.emit(p, v, ParticleSpec(r: W.r, g: W.g, b: W.b, a: 0.25 + rng.next() * 0.25, size: 0.0008 + rng.next() * 0.0014,
                                                  life: 0.08 + rng.next() * 0.2, stretch: 0.004, gravity: 9.8, drag: 1.5))
            }
            if rng.next() < 0.22 {
                let p = H.p + Nn * 0.01
                let v = Nn * (1 + rng.next() * 2.5) + tw * rng.sym(2.5) + fanU * rng.sym(1.5)
                particles.emit(p, v, ParticleSpec(r: W.r, g: W.g, b: W.b, a: 0.45, size: 0.0012 + rng.next() * 0.002,
                                                  life: 0.3 + rng.next() * 0.4, stretch: 0.003, gravity: 9.8, drag: 0.4))
            }
            if rng.next() < 0.3 {
                let p = H.p + Nn * 0.03
                let v = Nn * (0.4 + rng.next() * 1.2) + Vec3(rng.sym(1.0), rng.sym(0.7) + 0.3, rng.sym(1.0))
                particles.emit(p, v, ParticleSpec(r: 0.93, g: 0.96, b: 1, a: 0.016 + rng.next() * 0.016, size: 0.04 + rng.next() * 0.05,
                                                  life: 0.6 + rng.next() * 0.7, soft: 1, gravity: -0.1, drag: 2.6, grow: 0.22))
            }
        }
    }

    private func fireFoam(_ L: Loadout, dt: Double, dist: Double, hasSurface: Bool) {
        let HALF = 0.19
        for k in 0..<4 {
            let v = simd_normalize(jetDir + fanU * (k > 0 ? rng.sym(HALF) : 0) + fanW * (k > 0 ? rng.sym(HALF) : 0))
            let r = castNozzle(v, far: 3)
            if let h = r.car { volume.apply(at: vec3(h.position), radius: L.radius, mode: L.mode, strength: L.rate * dt * (k > 0 ? 0.7 : 1)) }
            else if let f = r.floor { floor.deposit(x: f.x, z: f.z, channel: 1, amount: 7, radius: 4) }
        }
        for _ in 0..<90 {
            let sp = 9 + rng.next() * 4
            let v = simd_normalize(jetDir + fanU * rng.sym(HALF) + fanW * rng.sym(HALF)) * sp
            let p = nozzle + v * (rng.next() * dt)
            particles.emit(p, v, ParticleSpec(r: 0.97, g: 0.96, b: 0.94, a: 0.55, size: 0.0025 + rng.next() * 0.005, life: dist / sp * 1.05,
                                              stretch: 0.004, soft: 0.4, gravity: 4, grow: 0.02))
        }
        for _ in 0..<16 {
            let sp = 8 + rng.next() * 3, t = rng.next()
            let v = simd_normalize(jetDir + fanU * rng.sym(HALF) + fanW * rng.sym(HALF)) * sp
            let p = nozzle + v * (t * dist / sp)
            particles.emit(p, v, ParticleSpec(r: 0.97, g: 0.97, b: 0.96, a: 0.07 + 0.05 * t, size: 0.015 + t * 0.05,
                                              life: dt * 1.5 + (1 - t) * dist / sp * 0.6, soft: 1, gravity: 2, grow: 0.3))
        }
        for _ in 0..<5 {
            let v = jetDir * 2.5 + Vec3(rng.sym(0.8), rng.sym(0.8) + 0.2, rng.sym(0.8))
            let p = nozzle + jetDir * (dist * (0.3 + 0.7 * rng.next()))
            particles.emit(p, v, ParticleSpec(r: 1, g: 1, b: 1, a: 0.03, size: 0.06, life: 0.9 + rng.next() * 0.8, soft: 1, gravity: 0.2, drag: 1.5, grow: 0.3))
        }
        if hasSurface {
            for _ in 0..<5 {
                let p = aim + fanU * rng.sym(HALF * dist) + fanW * rng.sym(HALF * dist)
                let v = aimN * (0.3 + rng.next() * 0.7) + Vec3(rng.sym(0.8), rng.sym(0.6), rng.sym(0.8))
                particles.emit(p, v, ParticleSpec(r: 1, g: 1, b: 1, a: 0.4, size: 0.02 + rng.next() * 0.03, life: 0.3 + rng.next() * 0.3, soft: 0.6, gravity: 3, drag: 2))
            }
        }
    }

    private func firePump(_ L: Loadout, frac: Double) {
        let foamy = L.fx == .foamSpray, n = Int(jsRound(260 * frac))
        let tint = vec3(L.tint)
        for _ in 0..<max(0, n) {
            let sp = 4.5 + rng.next() * 5.5, c = foamy ? 0.2 : 0.3
            let v = simd_normalize(jetDir + fanU * (rng.sym(c) * rng.next()) + fanW * (rng.sym(c) * rng.next())) * sp
            if foamy {
                particles.emit(nozzle, v, ParticleSpec(r: 1, g: 1, b: 1, a: 0.75, size: 0.004 + rng.next() * 0.008, life: 0.2 + rng.next() * 0.25,
                                                       stretch: 0.002, soft: 0.3, gravity: 3, drag: 4))
            } else {
                particles.emit(nozzle, v, ParticleSpec(r: tint.x, g: tint.y, b: tint.z, a: 0.55, size: 0.003 + rng.next() * 0.004,
                                                       life: 0.18 + rng.next() * 0.3, stretch: 0.004, gravity: 2.6, drag: 5.5))
            }
        }
        for _ in 0..<max(0, Int(jsRound(22 * frac))) {
            let v = (jetDir + fanU * rng.sym(0.25) + fanW * rng.sym(0.25)) * (1.6 + rng.next() * 2)
            let p = nozzle + jetDir * (rng.next() * 0.12)
            particles.emit(p, v, ParticleSpec(r: tint.x, g: tint.y, b: tint.z, a: foamy ? 0.07 : 0.05, size: 0.022 + rng.next() * 0.02,
                                              life: 0.5 + rng.next() * 0.6, soft: 1, gravity: 0.5, drag: 3.2, grow: 0.22))
        }
    }

    private func fireAir(_ L: Loadout, dt: Double, dist: Double, hit: Hit?) {
        for _ in 0..<5 {
            let v = jetDir * 24 + Vec3(rng.sym(1.5), rng.sym(1.5), rng.sym(1.5))
            particles.emit(nozzle, v, ParticleSpec(r: 1, g: 1, b: 1, a: 0.04, size: 0.03, life: dist / 24, stretch: 0.004, soft: 1, gravity: 0, grow: 0.3))
        }
        guard let hit else { return }
        var blowDir = jetDir - aimN * simd_dot(jetDir, aimN)
        let along = simd_length(blowDir)
        blowDir = along > 1e-3 ? blowDir / along : .zero
        air = AirField(aim: vec3(hit.position), dir: blowDir * min(1, along * 1.6), radius: 0.5)
        for _ in 0..<26 {
            let r = L.radius * rng.next().squareRoot(), th = rng.next() * 6.283
            let v = simd_normalize(aim + fanU * (cos(th) * r) + fanW * (sin(th) * r) - nozzle)
            guard let h = castNozzle(v, far: 1.5).car else { continue }
            let wv = volume.wetAt(vec3(h.position))
            if wv < 0.1 || rng.next() > wv * 1.6 { continue }
            var n = vec3(h.normal); if simd_dot(n, v) > 0 { n = -n }
            beads.spawn(vec3(h.position), normal: n, size: 0.0028 + rng.next() * 0.0034)
        }
        volume.apply(at: vec3(hit.position), radius: L.radius, mode: L.mode, strength: L.rate * dt)
    }

    // MARK: - what falls off the car

    private func land(_ p: Vec3, ch: Int, amount: Double, rad: Int) {
        landing.append(Landing(x: p.x, z: p.z, ch: ch, amount: amount, rad: rad, t: (max(0, p.y) / 4.9).squareRoot()))
    }

    private func updateLanding(dt: Double) {
        var k = landing.count - 1
        while k >= 0 {
            landing[k].t -= dt
            if landing[k].t <= 0 {
                let d = landing[k]
                floor.deposit(x: d.x, z: d.z, channel: d.ch, amount: d.amount, radius: d.rad)
                if d.ch != 1 && rng.next() < 0.35 {
                    let p = Vec3(d.x, 0.012, d.z), v = Vec3(rng.sym(0.5), 0.5 + rng.next() * 0.7, rng.sym(0.5))
                    let c = d.ch == 0 ? (0.2, 0.02, 0.02) : (Self.waterColor.r, Self.waterColor.g, Self.waterColor.b)
                    particles.emit(p, v, ParticleSpec(r: c.0, g: c.1, b: c.2, a: 0.6, size: 0.002 + rng.next() * 0.0015, life: 0.22, stretch: 0.006))
                }
                landing[k] = landing[landing.count - 1]; landing.removeLast()
            }
            k -= 1
        }
    }

    /// Floor deposits still in the air (for tests / debugging).
    public var pendingLandings: Int { landing.count }

    private func foamLand(_ l: DripLanding) {
        floor.deposit(x: l.x, z: l.z, channel: 1, amount: min(255, l.mass * 0.9), radius: 4)
        if l.speed < 1.2 { return }
        let g = 1 - l.grime * 0.45, n = 3 + Int(rng.next() * 4)
        for _ in 0..<n {
            let p = Vec3(l.x, 0.014, l.z), v = Vec3(rng.sym(0.55), 0.35 + rng.next() * 0.75, rng.sym(0.55))
            particles.emit(p, v, ParticleSpec(r: 0.93 * g, g: 0.915 * g, b: 0.89 * g, a: 0.9, size: 0.0015 + rng.next() * 0.002, life: 0.3,
                                              stretch: 0.012, soft: 0.15, gravity: 9.8))
        }
    }

    /// Where a drip leaving the shell at p hangs from (sills / bumper bottoms on the outline), or nil if hidden.
    public func dripAnchor(_ p: Vec3) -> Double? {
        guard let h = collider.raycast(origin: float3(Vec3(p.x, p.y - 0.06, p.z)), direction: SIMD3(0, 1, 0), maxDistance: 0.3) else { return nil }
        let hy = Double(h.position.y)
        if hy < 0.05 || hy > max(0.26, Double(car.bounds.max.y) * 0.23) { return nil }
        for k in 0..<8 {
            let a = Double(k) * Double.pi / 4
            let o = SIMD3<Float>(Float(p.x + cos(a) * 0.2), 3.5, Float(p.z + sin(a) * 0.2))
            if collider.raycast(origin: o, direction: SIMD3(0, -1, 0), maxDistance: 4) == nil { return hy }
        }
        return nil
    }

    private func onDrip(_ e: DripEvent) {
        var p = volume.grid.center(e.voxel)
        p.x += rng.sym(0.012); p.z += rng.sym(0.012)
        let v = Vec3(rng.sym(0.08), -0.2, rng.sym(0.08))
        switch e.kind {
        case .water:
            if e.red < 0 { return }
            land(p, ch: 2, amount: e.mass * 1.3, rad: 1)
            if dripBudget > 0 && rng.next() < min(0.5, e.mass * 0.03) {
                dripBudget -= 1
                let W = Self.waterColor
                particles.emit(p, v, ParticleSpec(r: W.r, g: W.g, b: W.b, a: 0.5, size: 0.0025 + rng.next() * 0.002, life: 0.9, stretch: 0.01))
            }
        case .foam:
            let fed = drips.feed(p, amount: e.mass, grime: e.red / 255, rng: &rng, anchor: { self.dripAnchor($0) })
            if !fed { land(p, ch: 1, amount: e.mass * 0.9, rad: 3) }
        case .iron:
            let k = e.red / 255
            land(p, ch: 0, amount: e.mass * 3.4 * (0.15 + k), rad: 1)
            land(p, ch: 2, amount: e.mass, rad: 1)
            if dripBudget > 0 {
                dripBudget -= 1
                particles.emit(p, v, ParticleSpec(r: 0.5 - 0.36 * k, g: 0.45 - 0.44 * k, b: 0.42 - 0.41 * k, a: 0.25 + 0.65 * k,
                                                  size: 0.003 + rng.next() * 0.002, life: 0.9, stretch: 0.011))
            }
        }
    }

    // MARK: - steps, timer, result

    private func refreshUI(dt: Double = 0, force: Bool = false) {
        uiClock += dt
        if !force && uiClock < 0.25 { return }
        uiClock = 0
        let p = volume.progress()
        progress = p
        var cur: Int?
        var list: [StepStatus] = []
        for (i, s) in WashStepSpec.all.enumerated() {
            let v = p.value(for: s.key), done = v >= 0.9
            let bar = min(1, v / 0.9)
            list.append(StepStatus(spec: s, value: v, done: done, percent: Int(jsRound(bar * 100)), bar: max(0, bar), current: false))
            if !done && cur == nil { cur = i }
        }
        if let cur { list[cur].current = true }
        steps = list
        currentStep = cur
        if timerStarted && !finished { elapsed = clock - startClock }
        if cur == nil && !finished {
            finished = true; using = false
            result = Self.settle(scratch: volume.scratch, elapsed: elapsed)
            resultDelay = 0.9
        }
    }

    /// Settlement: scratch% = min(99, round(scratch·0.05)); score = max(60, round(100 − scratch%·0.5 − max(0, t − 300)/12)).
    public static func settle(scratch rawScratch: Double, elapsed: Double) -> ResultSummary {
        let scratch = min(99, Int(jsRound(rawScratch * 0.05)))
        let score = max(60, Int(jsRound(100 - Double(scratch) * 0.5 - max(0, elapsed - 300) / 12)))
        return ResultSummary(score: score, elapsed: elapsed, scratchPercent: scratch, comment: scratch > 12 ? .resultSwirls : .resultClean)
    }

    /// Recomputes progress now (the web does it every 0.25 s).
    public func refreshProgressNow() { refreshUI(force: true) }

    /// "1/6 轮毂除锈 37%" or "全部完成 ✓".
    public func headerText(_ lang: GameLanguage) -> String {
        guard let c = currentStep else { return GameText.allDone.text(lang) }
        return "\(c + 1)/\(WashStepSpec.all.count) \(WashStepSpec.all[c].name.text(lang)) \(steps[c].percent)%"
    }

    /// mm:ss
    public var timerText: String { Self.clockText(elapsed) }
    public static func clockText(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
