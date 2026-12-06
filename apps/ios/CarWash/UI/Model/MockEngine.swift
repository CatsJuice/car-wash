import SwiftUI
import UIKit

/// Debug-only knobs the mock engine exposes so screenshots can freeze any
/// screen. The real engine does not implement this.
@MainActor
protocol MockControllable: AnyObject {
    func seed(progress: [WashStepID: Double], elapsed: TimeInterval, scratch: Double)
    func hold(_ held: Bool)
    func setAutoPlay(_ on: Bool)
}

/// Stands in for the Metal renderer and the wash simulation: it fakes loading,
/// advances the six steps while a tool is used (or on its own with auto-play),
/// and reports the same snapshots and events the real engine will.
@MainActor
final class MockEngine: GameEngine, MockControllable {
    weak var delegate: (any GameEngineDelegate)?
    var viewSize: CGSize = .zero
    var reduceMotion = false

    private var progress: [WashStepID: Double] = Dictionary(uniqueKeysWithValues: WashStepID.allCases.map { ($0, 0) })
    private var elapsed: TimeInterval = 0
    private var scratch: Double = 0
    private var ready = false
    private var loading = false
    private var loadingProgress: Double = 0
    private var loadingStage = 0
    private var currentCarName = "Car Concept"
    private var currentCredit = AppInfo.builtInCredit
    private var touching = false
    private var activeItem: WashItemID = .iron
    private var showcaseActive = false
    private var soundEnabled = true
    private var autoPlay: Bool
    private var isHeld = false
    private var pumpCool: TimeInterval = 0
    private var warningCool: TimeInterval = 0
    private var finished = false
    private var loop: Task<Void, Never>?

    private let tickInterval: TimeInterval = 0.1

    init(autoPlay: Bool = false) {
        self.autoPlay = autoPlay
        startLoop()
    }

    private func startLoop() {
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self else { return }
                self.tick(self.tickInterval)
            }
        }
    }

    // MARK: GameEngine

    func load(car: GarageCar) {
        currentCarName = car.name
        currentCredit = car.credit
        isHeld = false
        progress = Dictionary(uniqueKeysWithValues: WashStepID.allCases.map { ($0, 0) })
        elapsed = 0
        scratch = 0
        finished = false
        ready = false
        loading = true
        loadingProgress = 0
        loadingStage = 0
        touching = false
        emitLoad(failure: nil)
    }

    func washAnother() {
        resetDirt()
    }

    func resetDirt() {
        progress = Dictionary(uniqueKeysWithValues: WashStepID.allCases.map { ($0, 0) })
        elapsed = 0
        scratch = 0
        finished = false
        ready = true
        loading = false
        emitSnapshot()
    }

    func setSoundEnabled(_ enabled: Bool) {
        soundEnabled = enabled
    }

    func selectItem(_ item: WashItemID) {
        activeItem = item
    }

    func touch(at point: CGPoint, phase: ToolTouchPhase) {
        guard ready, !showcaseActive else { return }
        switch phase {
        case .began:
            touching = true
            if activeItem.isPumpSprayer {
                guard pumpCool <= 0 else { return }
                pumpCool = 0.26
                advance(dose: 0.22)
                delegate?.engine(self, didEmit: .pumpFired)
                emitSnapshot()
                checkCompletion()
            }
        case .moved:
            break
        case .ended:
            touching = false
        }
    }

    func hitTestCar(at point: CGPoint) -> Bool {
        guard viewSize.width > 0 else { return true }
        let width = max(1, viewSize.width)
        let height = max(1, viewSize.height)
        let nx = point.x / width
        let ny = point.y / height
        return nx > 0.10 && nx < 0.90 && ny > 0.16 && ny < 0.90
    }

    func pickWallItem(at point: CGPoint) -> WashItemID? {
        nil
    }

    func orbit(delta: CGSize) {}
    func pan(delta: CGSize) {}
    func zoom(scale: CGFloat) {}
    func fly(to view: QuickViewID) {}
    func cancelFlight() {}

    func startShowcase() {
        showcaseActive = true
        touching = false
    }

    func stopShowcase() {
        showcaseActive = false
    }

    func captureThumbnail() async -> Data? {
        let size = CGSize(width: 320, height: 180)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            let cg = context.cgContext
            let colors = [UIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1).cgColor,
                          UIColor(red: 0.04, green: 0.045, blue: 0.055, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            // A soft floor shadow and a simple car silhouette so the row reads as a car.
            cg.setFillColor(UIColor.black.withAlphaComponent(0.5).cgColor)
            cg.fillEllipse(in: CGRect(x: 38, y: 122, width: 244, height: 34))
            let body = UIBezierPath(roundedRect: CGRect(x: 44, y: 84, width: 232, height: 44), cornerRadius: 20)
            UIColor(red: 0.55, green: 0.58, blue: 0.62, alpha: 1).setFill()
            body.fill()
            let cabin = UIBezierPath(roundedRect: CGRect(x: 104, y: 54, width: 116, height: 40), cornerRadius: 18)
            UIColor(red: 0.40, green: 0.43, blue: 0.47, alpha: 1).setFill()
            cabin.fill()
            for x in [88.0, 232.0] {
                let wheel = UIBezierPath(ovalIn: CGRect(x: x, y: 112, width: 36, height: 36))
                UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1).setFill()
                wheel.fill()
            }
            let foam = UIBezierPath(ovalIn: CGRect(x: 156, y: 38, width: 90, height: 34))
            UIColor.white.withAlphaComponent(0.55).setFill()
            foam.fill()
        }
        return image.jpegData(compressionQuality: 0.72)
    }

    // MARK: MockControllable

    func seed(progress: [WashStepID: Double], elapsed: TimeInterval, scratch: Double) {
        self.progress = progress
        self.elapsed = elapsed
        self.scratch = scratch
        self.ready = true
        self.loading = false
        self.finished = false
        emitSnapshot()
    }

    func hold(_ held: Bool) {
        isHeld = held
    }

    func setAutoPlay(_ on: Bool) {
        autoPlay = on
    }

    // MARK: Simulation

    private var currentStep: WashStepID? {
        WashStepID.allCases.first { (progress[$0] ?? 0) < WashStep.doneThreshold }
    }

    private func tick(_ dt: TimeInterval) {
        pumpCool = max(0, pumpCool - dt)
        warningCool = max(0, warningCool - dt)
        guard !isHeld else { return }

        if loading {
            advanceLoading(dt)
            return
        }
        guard ready, !showcaseActive, !finished else { return }

        if touching || autoPlay {
            elapsed += dt
            if touching {
                if !activeItem.isPumpSprayer {
                    advance(dose: (activeItem.isContactTool ? 0.30 : 0.18) * dt)
                }
            } else {
                advance(dose: 0.06 * dt)
            }
        }

        if touching {
            if activeItem == .mitt || activeItem == .towel {
                if let step = currentStep, step != .main {
                    scratch += 0.5 * dt
                    warnIfDue(.dryWipe)
                }
            }
            if activeItem == .shine || activeItem == .wax {
                if let step = currentStep, step != .shine {
                    warnIfDue(.dressBlocked)
                }
            }
        }

        if touching || autoPlay {
            emitSnapshot()
            checkCompletion()
        }
    }

    private func warnIfDue(_ kind: WarningKind) {
        guard warningCool <= 0 else { return }
        warningCool = 5
        delegate?.engine(self, didEmit: .warning(kind))
    }

    private func advance(dose: Double) {
        guard let step = currentStep else { return }
        progress[step] = min(1, (progress[step] ?? 0) + dose)
    }

    private func checkCompletion() {
        guard currentStep == nil, !finished else { return }
        finished = true
        let risk = min(99, Int((scratch * 0.05).rounded()))
        let result = WashResult(
            score: WashResult.score(elapsed: elapsed, scratchRisk: risk),
            elapsed: elapsed,
            scratchRisk: risk,
            comment: WashResult.comment(scratchRisk: risk)
        )
        delegate?.engine(self, didEmit: .finished(result))
    }

    private func emitSnapshot() {
        delegate?.engine(self, didUpdate: WashSnapshot(progress: progress, elapsed: elapsed, scratchRisk: scratch))
    }

    private func advanceLoading(_ dt: TimeInterval) {
        loadingProgress = min(1, loadingProgress + dt * 0.45)
        if loadingProgress > 0.55, loadingStage == 0 {
            loadingStage = 1
        }
        if loadingProgress >= 1 {
            loading = false
            ready = true
            loadingStage = 2
            emitLoad(failure: nil)
            delegate?.engine(self, didUpdateLoad: LoadState(progress: 1, status: "", credit: currentCredit), phase: .ready)
            emitSnapshot()
            return
        }
        emitLoad(failure: nil)
    }

    private func emitLoad(failure: String?) {
        let status: String
        if let failure {
            status = String(localized: "加载失败：\(failure)")
        } else if loadingStage == 0 {
            status = String(localized: "载入车辆：\(currentCarName)…")
        } else {
            status = String(localized: "布置工位、扫描车身…")
        }
        let credit = currentCredit
        if let failure {
            delegate?.engine(self, didUpdateLoad: LoadState(progress: loadingProgress, status: status, credit: credit, failure: failure), phase: .failed(status))
        } else if ready {
            delegate?.engine(self, didUpdateLoad: LoadState(progress: 1, status: "", credit: credit), phase: .ready)
        } else {
            delegate?.engine(self, didUpdateLoad: LoadState(progress: loadingProgress, status: status, credit: credit), phase: .loading)
        }
    }
}
