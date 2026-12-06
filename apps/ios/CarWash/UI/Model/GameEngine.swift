import CoreGraphics
import Foundation

/// What the real Metal renderer + wash simulation implements. The UI layer
/// never touches the renderer directly: the integrator supplies the concrete
/// engine to `GameSession` and injects the MTKView as the root scene view.
///
/// Coordinates are in points in the scene view's own space, which fills the
/// whole screen (including under the safe areas).
@MainActor
protocol GameEngine: AnyObject {
    /// Reports wash progress, loading and one-off events back to the UI.
    var delegate: (any GameEngineDelegate)? { get set }

    /// Size of the scene view in points; kept current by the UI on rotation.
    var viewSize: CGSize { get set }

    /// Reduce Motion: quick-view flights become a 0.2 s cross-fade cut.
    var reduceMotion: Bool { get set }

    // MARK: Lifecycle

    func load(car: GarageCar)
    func washAnother()
    func resetDirt()
    func setSoundEnabled(_ enabled: Bool)

    // MARK: Tools

    func selectItem(_ item: WashItemID)

    /// One-finger touch on the car: pumps fire once per `.began`, held tools
    /// (water gun, blower, PA jug) keep spraying while pressed, contact tools
    /// (mitt, brush, towel, wax brush) scrub along `.moved`.
    func touch(at point: CGPoint, phase: ToolTouchPhase)

    /// Hit test against the car mesh, for deciding tool vs. orbit.
    func hitTestCar(at point: CGPoint) -> Bool

    /// Wall items on the pegboard, selected by a tap that moved < 5 pt.
    func pickWallItem(at point: CGPoint) -> WashItemID?

    // MARK: Camera

    func orbit(delta: CGSize)
    func pan(delta: CGSize)
    /// `scale` is the pinch scale increment for this update (1 = no change).
    func zoom(scale: CGFloat)
    /// 0.85 s fly with the web's easeInOutCubic curve, interrupted by any drag.
    func fly(to view: QuickViewID)
    func cancelFlight()

    // MARK: Showcase

    func startShowcase()
    func stopShowcase()

    // MARK: Garage

    /// 16:9 thumbnail of the car in the bay, taken 1.2 s after load, JPEG.
    func captureThumbnail() async -> Data?
}

@MainActor
protocol GameEngineDelegate: AnyObject {
    func engine(_ engine: any GameEngine, didUpdate snapshot: WashSnapshot)
    func engine(_ engine: any GameEngine, didUpdateLoad load: LoadState, phase: GamePhase)
    func engine(_ engine: any GameEngine, didEmit event: GameEvent)
}
