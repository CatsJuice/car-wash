//
//  MetalGameEngine.swift
//  CarWash
//
//  The real `GameEngine`: loads the car (GLB → car.js preparation → collider →
//  voxel scan → WashSession), runs the simulation once per rendered frame,
//  drives the orbit / quick-view / showcase cameras and reports progress,
//  loading and events back to the UI.
//

import CoreGraphics
import Foundation
import MetalKit
import SwiftUI
import simd

@MainActor
final class MetalGameEngine: GameEngine, RenderSimulationSource {
    weak var delegate: (any GameEngineDelegate)?
    var viewSize: CGSize = .zero
    var reduceMotion = false

    private(set) lazy var view: MTKView = makeView()
    private var renderer: Renderer?
    private let camera = OrbitCamera()
    private let director = ShowcaseDirector()
    private let sound = ProceduralSound()

    private var car: PreparedCar?
    private var session: WashSession?
    var renderSession: WashSession? { session }

    private var loadToken = 0
    private var carName = "Car Concept"
    private var credit = AppInfo.builtInCredit
    private var ready = false
    private var selected: ItemID = .iron
    private var pointer: CGPoint?
    private var soundEnabled = true
    private var showcaseOn = false
    private var savedCamera: (pos: Float3, target: Float3)?
    private var showcaseState: CameraState?
    private var showcaseFade: Float = 0
    private var snapshotClock = 0.0
    private var reportedFinish = false
    private var time: Double = 0

    init() {}

    // MARK: view

    private func makeView() -> MTKView {
        let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.isUserInteractionEnabled = false
        v.autoResizeDrawable = true
        v.contentScaleFactor = min(UIScreen.main.scale, 2)
        if let r = Renderer(view: v) {
            renderer = r
            r.simulation = self
            r.onFrame = { [weak self] dt in self?.frame(dt: dt) }
            v.delegate = r
        }
        return v
    }

    // MARK: lifecycle

    func load(car garageCar: GarageCar) {
        _ = view
        loadToken += 1
        let token = loadToken
        ready = false
        showcaseOn = false
        pointer = nil
        reportedFinish = false
        carName = garageCar.name
        credit = garageCar.credit
        session = nil
        renderer?.setCar(nil)
        renderer?.setWash(grid: nil)
        emitLoad(progress: 0.05, status: String(localized: "载入车辆：\(garageCar.name)…"))

        guard let url = Self.url(for: garageCar) else {
            fail(String(localized: "找不到车辆文件"))
            return
        }
        var options = garageCar.isBuiltIn ? CarPreparation.builtInOptions : CarPreparation.Options()
        options.flip = garageCar.flipped
        let name = garageCar.name
        let opts = options
        Task { [weak self] in
            do {
                let prepared = try await Task.detached(priority: .userInitiated) { () throws -> UncheckedBox<PreparedCar> in
                    let scene = try GLTFLoader.load(url: url)
                    return UncheckedBox(CarPreparation.prepare(scene: scene, name: name, options: opts))
                }.value
                guard let self, self.loadToken == token else { return }
                self.emitLoad(progress: 0.6, status: String(localized: "布置工位、扫描车身…"))
                let car = prepared.value
                let description = car.description
                let collider = car.collider
                let geometry = await WashGeometry.scan(car: description, collider: collider)
                guard self.loadToken == token else { return }
                self.install(car: car, session: WashSession(car: description, collider: collider, geometry: geometry,
                                                            seed: UInt64(Date().timeIntervalSince1970 * 1000)))
            } catch {
                guard let self, self.loadToken == token else { return }
                self.fail(error.localizedDescription)
            }
        }
    }

    private static func url(for car: GarageCar) -> URL? {
        guard let fileName = car.fileName else { return nil }
        let ns = fileName as NSString
        if car.isBuiltIn, let bundled = Bundle.main.url(forResource: ns.deletingPathExtension, withExtension: ns.pathExtension) {
            return bundled
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CarWash/Cars", isDirectory: true)
        let local = base.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    private func install(car: PreparedCar, session: WashSession) {
        self.car = car
        self.session = session
        session.select(selected)
        renderer?.setCar(car)
        renderer?.setWash(grid: session.volume.grid)
        let v = OrbitCamera.view(.overview, bounds: car.bounds, wheels: car.wheels)
        camera.position = v.pos
        camera.target = Float3(0, 0.75, 0)
        camera.cancelFlight()
        ready = true
        delegate?.engine(self, didUpdateLoad: LoadState(progress: 1, status: "", credit: credit), phase: .ready)
        emitSnapshot()
    }

    private func emitLoad(progress: Double, status: String) {
        delegate?.engine(self, didUpdateLoad: LoadState(progress: progress, status: status, credit: credit), phase: .loading)
    }

    private func fail(_ reason: String) {
        let status = String(localized: "加载失败：\(reason)")
        delegate?.engine(self, didUpdateLoad: LoadState(progress: 0, status: status, credit: credit, failure: reason), phase: .failed(status))
    }

    func washAnother() { resetDirt() }

    func resetDirt() {
        session?.restart()
        session?.select(selected)
        reportedFinish = false
        emitSnapshot()
    }

    func setSoundEnabled(_ enabled: Bool) {
        soundEnabled = enabled
        sound.muted = !enabled
    }

    // MARK: tools

    func selectItem(_ item: WashItemID) {
        guard let id = ItemID(rawValue: item.rawValue) else { return }
        selected = id
        session?.select(id)
    }

    func touch(at point: CGPoint, phase: ToolTouchPhase) {
        guard ready, !showcaseOn, let session else { return }
        switch phase {
        case .began:
            pointer = point
            if soundEnabled { sound.ensure() }
            guard let ray = renderer?.ray(at: point, viewSize: viewSize) else { return }
            if session.pointerDown(rayOrigin: ray.origin, rayDirection: ray.direction) {
                camera.cancelFlight()
            }
            drainSounds()
        case .moved:
            pointer = point
        case .ended:
            session.pointerUp()
            pointer = nil
        }
    }

    func hitTestCar(at point: CGPoint) -> Bool {
        guard ready, let car, let ray = renderer?.ray(at: point, viewSize: viewSize) else { return false }
        return car.collider.raycast(origin: ray.origin, direction: ray.direction) != nil
    }

    func pickWallItem(at point: CGPoint) -> WashItemID? {
        guard let renderer, let ray = renderer.ray(at: point, viewSize: viewSize) else { return nil }
        // the car hides the wall behind it
        let carDist = car?.collider.raycast(origin: ray.origin, direction: ray.direction)?.distance ?? .greatestFiniteMagnitude
        var best: (ItemID, Float)?
        for p in renderer.roomPicks {
            guard let t = Self.rayBox(ray.origin, ray.direction, p.box), t < carDist else { continue }
            if best == nil || t < best!.1 { best = (p.item, t) }
        }
        guard let id = best?.0 else { return nil }
        return WashItemID(rawValue: id.rawValue)
    }

    private static func rayBox(_ o: Float3, _ d: Float3, _ b: BoundingBox) -> Float? {
        let inv = Float3(1 / d.x, 1 / d.y, 1 / d.z)
        let t0 = (b.min - o) * inv, t1 = (b.max - o) * inv
        let tn = simd_reduce_max(simd_min(t0, t1)), tf = simd_reduce_min(simd_max(t0, t1))
        return tf >= max(tn, 0) ? max(tn, 0) : nil
    }

    // MARK: camera

    func orbit(delta: CGSize) { guard !showcaseOn else { return }; camera.cancelFlight(); camera.orbit(delta: delta, viewHeight: viewSize.height) }
    func pan(delta: CGSize) { guard !showcaseOn else { return }; camera.cancelFlight(); camera.pan(delta: delta, viewHeight: viewSize.height) }
    func zoom(scale: CGFloat) { guard !showcaseOn else { return }; camera.cancelFlight(); camera.zoom(scale: scale) }

    func fly(to id: QuickViewID) {
        guard let car, !showcaseOn else { return }
        let v = OrbitCamera.view(id, bounds: car.bounds, wheels: car.wheels)
        camera.fly(to: v.pos, target: v.target, reduceMotion: reduceMotion)
    }

    func cancelFlight() { camera.cancelFlight() }

    // MARK: showcase

    func startShowcase() {
        guard ready, let car, !showcaseOn else { return }
        savedCamera = (camera.position, camera.target)
        session?.pointerUp()
        pointer = nil
        session?.showcaseActive = true
        drainSounds()
        director.start(car: car.description)
        showcaseOn = true
    }

    func stopShowcase() {
        guard showcaseOn else { return }
        showcaseOn = false
        session?.showcaseActive = false
        director.stop()
        if let s = showcaseState {
            camera.position = s.position
        }
        let t = director.target
        camera.target = Float3(Float(t.x), Float(t.y), Float(t.z))
        showcaseState = nil
        showcaseFade = 0
        if let saved = savedCamera { camera.fly(to: saved.pos, target: saved.target, reduceMotion: reduceMotion) }
    }

    // MARK: thumbnail

    func captureThumbnail() async -> Data? {
        guard let renderer else { return nil }
        return await renderer.captureThumbnail()
    }

    // MARK: frame

    private func frame(dt: Double) -> RenderFrameInput? {
        time += dt
        var cam: CameraState
        var fade: Float = 0
        if showcaseOn {
            let aspect = viewSize.height > 0 ? Double(viewSize.width / viewSize.height) : 16.0 / 9
            let s = director.update(dt: dt, aspect: aspect)
            cam = CameraState(position: Float3(Float(s.position.x), Float(s.position.y), Float(s.position.z)),
                              target: Float3(Float(s.target.x), Float(s.target.y), Float(s.target.z)),
                              fovDegrees: Float(s.fov), roll: Float(s.roll))
            fade = Float(s.fade)
            showcaseState = cam
        } else {
            camera.update(dt: Float(dt))
            cam = camera.state
            fade = camera.fade
        }

        var jet: JetState?
        if let session {
            var input: FrameInput?
            if let pointer, let renderer, let ray = renderer.ray(at: pointer, viewSize: viewSize), let basis = renderer.cameraBasis {
                input = FrameInput(cameraPosition: cam.position, cameraRight: basis.right, cameraUp: basis.up,
                                   rayOrigin: ray.origin, rayDirection: ray.direction)
            }
            session.frame(dt: dt, input: input)
            jet = session.jet
            drainSounds()
            for t in session.takeToasts() {
                switch t {
                case .toastMittNoFoam: delegate?.engine(self, didEmit: .warning(.dryWipe))
                case .toastDressBlocked: delegate?.engine(self, didEmit: .warning(.dressBlocked))
                default: break
                }
            }
            snapshotClock += dt
            if snapshotClock >= 0.25 {
                snapshotClock = 0
                emitSnapshot()
            }
            if let r = session.result, !reportedFinish {
                reportedFinish = true
                emitSnapshot()
                let result = WashResult(score: r.score, elapsed: r.elapsed, scratchRisk: r.scratchPercent,
                                        comment: WashResult.comment(scratchRisk: r.scratchPercent))
                delegate?.engine(self, didEmit: .finished(result))
            }
        }
        return RenderFrameInput(camera: cam, fade: fade, time: Float(time), jet: jet)
    }

    private func drainSounds() {
        guard let session else { return }
        let cmds = session.takeSounds()
        if cmds.isEmpty { return }
        if cmds.contains(where: { if case .pulse = $0 { return true } else { return false } }) {
            delegate?.engine(self, didEmit: .pumpFired)
        }
        if soundEnabled { sound.apply(cmds) }
    }

    private func emitSnapshot() {
        guard let session else { return }
        var progress: [WashStepID: Double] = [:]
        for s in session.steps {
            if let id = WashStepID(rawValue: s.spec.key.rawValue) { progress[id] = s.value }
        }
        let scratch = min(99, session.volume.scratch * 0.05)
        delegate?.engine(self, didUpdate: WashSnapshot(progress: progress, elapsed: session.elapsed, scratchRisk: scratch))
    }
}

/// The MTKView the engine renders into, for `GameScreen`'s scene slot.
struct MetalSceneView: UIViewRepresentable {
    let engine: MetalGameEngine

    func makeUIView(context: Context) -> MTKView { engine.view }
    func updateUIView(_ uiView: MTKView, context: Context) {}
}
