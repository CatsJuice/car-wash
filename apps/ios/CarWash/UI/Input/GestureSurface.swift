import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - SwiftUI wrapper

/// Gesture layer over the 3D view. UIKit recognisers are used so a one-finger
/// press reports `.began` immediately (a pump sprayer must fire on touch-down),
/// while two fingers pan/pinch, and two taps with two fingers toggle the UI.
struct GameGestureSurface: UIViewRepresentable {
    var onSizeChange: (CGSize) -> Void
    /// Returns true when the touch landed on the car and is driving a tool.
    var onBegan: (CGPoint) -> Bool
    var onMoved: (CGPoint) -> Void
    var onEnded: (CGPoint, Bool) -> Void
    var onTapEmpty: (CGPoint) -> Void
    var onOrbit: (CGSize) -> Void
    var onPan: (CGSize) -> Void
    var onZoom: (CGFloat) -> Void
    var onTwoFingerDoubleTap: () -> Void
    var onAnyTouch: () -> Void
    var onKey: (GameKey) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> GameInputView {
        let view = GameInputView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.onKey = onKey
        view.onLayout = onSizeChange

        let recognizer = GameTouchRecognizer()
        recognizer.onOneBegan = { [weak coordinator = context.coordinator] point in
            coordinator?.oneBegan(point)
        }
        recognizer.onOneMoved = { [weak coordinator = context.coordinator] point in
            coordinator?.oneMoved(point)
        }
        recognizer.onOneEnded = { [weak coordinator = context.coordinator] point in
            coordinator?.oneEnded(point)
        }
        recognizer.onOneCancelled = { [weak coordinator = context.coordinator] in
            coordinator?.oneCancelled()
        }
        recognizer.onTwoChanged = { [weak coordinator = context.coordinator] pan, zoom in
            coordinator?.twoChanged(pan: pan, zoom: zoom)
        }
        recognizer.onDoubleTap = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onTwoFingerDoubleTap()
        }
        recognizer.onAnyTouch = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onAnyTouch()
        }
        view.addGestureRecognizer(recognizer)
        context.coordinator.recognizer = recognizer
        return view
    }

    func updateUIView(_ view: GameInputView, context: Context) {
        context.coordinator.parent = self
        view.onKey = onKey
        view.onLayout = onSizeChange
    }

    @MainActor
    final class Coordinator {
        var parent: GameGestureSurface
        weak var recognizer: GameTouchRecognizer?
        private var toolActive = false
        private var startPoint: CGPoint = .zero
        private var lastPoint: CGPoint = .zero
        private var moved = false

        init(_ parent: GameGestureSurface) {
            self.parent = parent
        }

        func oneBegan(_ point: CGPoint) {
            parent.onAnyTouch()
            startPoint = point
            lastPoint = point
            moved = false
            toolActive = parent.onBegan(point)
        }

        func oneMoved(_ point: CGPoint) {
            if hypot(point.x - startPoint.x, point.y - startPoint.y) > 5 { moved = true }
            if toolActive {
                parent.onMoved(point)
            } else if moved {
                parent.onOrbit(CGSize(width: point.x - lastPoint.x, height: point.y - lastPoint.y))
            }
            lastPoint = point
        }

        func oneEnded(_ point: CGPoint) {
            if toolActive {
                parent.onEnded(point, moved)
                toolActive = false
            } else if !moved {
                parent.onTapEmpty(point)
            }
            moved = false
        }

        func oneCancelled() {
            if toolActive {
                parent.onEnded(lastPoint, true)
                toolActive = false
            }
            moved = false
        }

        func twoChanged(pan: CGSize, zoom: CGFloat) {
            parent.onAnyTouch()
            if pan != .zero { parent.onPan(pan) }
            if abs(zoom - 1) > 0.0001 { parent.onZoom(zoom) }
        }
    }
}

// MARK: - The input view (keyboard commands live here)

final class GameInputView: UIView {
    var onKey: ((GameKey) -> Void)?
    var onLayout: ((CGSize) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size.width > 0, bounds.size.height > 0 {
            onLayout?(bounds.size)
        }
    }

    override var keyCommands: [UIKeyCommand]? { Self.commands }

    private static let inputs: [String] = {
        var inputs = Array("1234567890-zxcvbnm,./p")
        inputs.append("\u{1B}")
        return inputs.map(String.init)
    }()

    private static let commands: [UIKeyCommand] = inputs.map { input in
        let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(GameInputView.handleKeyCommand(_:)))
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    @objc private func handleKeyCommand(_ command: UIKeyCommand) {
        guard let key = GameKey(input: command.input ?? "") else { return }
        onKey?(key)
    }
}

// MARK: - One recogniser for all touch gestures

/// Handles 1- and 2-finger input in one place:
/// * 1 finger: begins immediately (tool or orbit, decided by the car hit test),
///   the caller gets moved/ended and decides what a < 5 pt tap means.
/// * 2 fingers: pan (centroid delta) and pinch (distance ratio) at once.
/// * 2-finger double tap: reported after two quick, still taps.
final class GameTouchRecognizer: UIGestureRecognizer {
    var onOneBegan: ((CGPoint) -> Void)?
    var onOneMoved: ((CGPoint) -> Void)?
    var onOneEnded: ((CGPoint) -> Void)?
    var onOneCancelled: (() -> Void)?
    var onTwoChanged: ((CGSize, CGFloat) -> Void)?
    var onDoubleTap: (() -> Void)?
    var onAnyTouch: (() -> Void)?

    private enum Mode { case idle, one, two }

    private var mode: Mode = .idle
    private var trackedTouch: UITouch?
    private var lastCentroid: CGPoint = .zero
    private var lastDistance: CGFloat = 1
    private var twoStartTime: CFTimeInterval = 0
    private var twoMoved = false
    private var twoTapCounted = false
    private var lastTapTime: CFTimeInterval = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        onAnyTouch?()
        let active = activeTouches(event)
        if active.count >= 2 {
            if mode == .one {
                onOneCancelled?()
            }
            mode = .two
            twoStartTime = CACurrentMediaTime()
            twoMoved = false
            twoTapCounted = false
            lastCentroid = centroid(active)
            lastDistance = max(1, distance(active))
            state = state == .possible ? .began : .changed
        } else if active.count == 1, mode == .idle {
            mode = .one
            trackedTouch = active.first
            let point = active.first?.location(in: view) ?? .zero
            state = .began
            onOneBegan?(point)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        switch mode {
        case .one:
            guard let touch = trackedTouch else { return }
            onOneMoved?(touch.location(in: view))
        case .two:
            let active = activeTouches(event)
            guard active.count >= 2 else { return }
            let centre = centroid(active)
            let delta = CGSize(width: centre.x - lastCentroid.x, height: centre.y - lastCentroid.y)
            if hypot(delta.width, delta.height) > 2 { twoMoved = true }
            let distanceNow = max(1, distance(active))
            let zoom = distanceNow / lastDistance
            lastCentroid = centre
            lastDistance = distanceNow
            onTwoChanged?(delta, zoom)
            state = .changed
        case .idle:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        let remaining = activeTouches(event).count
        switch mode {
        case .one:
            if let touch = touches.first, touch === trackedTouch, remaining == 0 {
                onOneEnded?(touch.location(in: view))
                finish()
            }
        case .two:
            if remaining < 2 {
                if !twoMoved, !twoTapCounted, CACurrentMediaTime() - twoStartTime < 0.35 {
                    twoTapCounted = true
                    registerTwoFingerTap()
                }
                if remaining == 0 {
                    finish()
                } else {
                    // One finger left: do not fall back to camera or tool input.
                    mode = .two
                }
            }
        case .idle:
            break
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if mode == .one { onOneCancelled?() }
        finish()
    }

    override func reset() {
        super.reset()
        mode = .idle
        trackedTouch = nil
        twoMoved = false
    }

    private func finish() {
        mode = .idle
        trackedTouch = nil
        state = .ended
    }

    private func registerTwoFingerTap() {
        let now = CACurrentMediaTime()
        if now - lastTapTime < 0.45 {
            lastTapTime = 0
            onDoubleTap?()
        } else {
            lastTapTime = now
        }
    }

    private func activeTouches(_ event: UIEvent) -> [UITouch] {
        (event.allTouches ?? []).filter {
            $0.view === view && $0.phase != .ended && $0.phase != .cancelled
        }
    }

    private func centroid(_ touches: [UITouch]) -> CGPoint {
        let points = touches.prefix(2).map { $0.location(in: view) }
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    private func distance(_ touches: [UITouch]) -> CGFloat {
        let points = touches.prefix(2).map { $0.location(in: view) }
        guard points.count == 2 else { return 1 }
        return hypot(points[0].x - points[1].x, points[0].y - points[1].y)
    }
}
