import Observation
import SwiftUI

/// The interface the whole UI layer draws from. `GameSession` is the concrete
/// implementation; tests or previews can substitute another conforming object.
@MainActor
protocol GameModel: AnyObject {
    var steps: [WashStep] { get }
    var currentStepIndex: Int { get }
    var overallProgress: Double { get }
    var timerText: String { get }
    var selectedItem: WashItemID { get }
    var activeItems: Set<WashItemID> { get }
    var suggestedItems: Set<WashItemID> { get }
    var hint: HintContent { get }
    var toast: ToastEvent? { get }
    var result: WashResult? { get }
    var resultVisible: Bool { get }
    var soundOn: Bool { get }
    var currentView: QuickViewID { get }
    var showcase: Bool { get }
    var uiHidden: Bool { get }
    var phase: GamePhase { get }
    var load: LoadState { get }

    func select(_ item: WashItemID)
    func toggleSound()
    func fly(to view: QuickViewID)
    func enterShowcase()
    func exitShowcase()
    func resetDirt()
    func washAnother()
    func hideUI()
    func showUI()
}

/// One object owns the game's UI state: steps and timer come from the engine,
/// panels and sheets are pure view state. Everything the overlays show is read
/// from here, so the real engine only has to implement `GameEngine`.
@MainActor
@Observable
final class GameSession: GameModel {
    let engine: any GameEngine
    let garage: GarageStore

    // MARK: Wash state (driven by the engine)

    private(set) var steps: [WashStep] = WashStepID.allCases.map { WashStep(id: $0, progress: 0) }
    private(set) var elapsed: TimeInterval = 0
    private(set) var scratchRisk: Double = 0
    private(set) var selectedItem: WashItemID = .iron
    private(set) var activeItems: Set<WashItemID> = [.iron]
    private(set) var hint = HintContent(item: .iron)
    private(set) var toast: ToastEvent?
    private(set) var result: WashResult?
    private(set) var soundOn = true
    private(set) var currentView: QuickViewID = .overview
    private(set) var showcase = false
    private(set) var uiHidden = false
    private(set) var phase: GamePhase = .loading
    private(set) var load = LoadState()

    // MARK: Presentation state

    var resultVisible = false
    var stepsPanelExpanded = false
    /// iPad: ▴ folds the resident panel into the capsule; remembered across launches.
    var stepsPanelCollapsedOnPad = false {
        didSet { UserDefaults.standard.set(stepsPanelCollapsedOnPad, forKey: "stepsFolded") }
    }
    /// 继续欣赏: the result card is dismissed and tools work again.
    private(set) var admiring = false
    var quickViewsOpen = false
    var moreMenuOpen = false
    var isGaragePresented = false
    var isAboutPresented = false
    /// The import confirmation alert lives inside the garage sheet.
    var importAlertRequested = false
    /// Showcase exit pill dims after 3 s without a touch.
    var showcaseIdle = false

    private(set) var hasHiddenUIBefore = false

    // MARK: Internals

    private var started = false
    private var toolTouching = false
    private var lastDoneSteps: Set<WashStepID> = []
    /// Wash time when the previous step finished, for step durations in analytics.
    private var lastStepDoneElapsed: TimeInterval = 0
    private var toastTask: Task<Void, Never>?
    private var resultTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var thumbnailTask: Task<Void, Never>?

    init(engine: any GameEngine, garage: GarageStore) {
        self.engine = engine
        self.garage = garage
        self.stepsPanelCollapsedOnPad = UserDefaults.standard.bool(forKey: "stepsFolded")
        engine.delegate = self
    }

    /// Builds the session the app runs with: the Metal engine, or the mock
    /// when a debug launch freezes a UI state / asks for auto-play.
    static func live() -> GameSession {
        let garage = GarageStore()
        #if DEBUG
        if DebugLaunch.state != nil || DebugLaunch.autoPlay {
            return GameSession(engine: MockEngine(autoPlay: DebugLaunch.autoPlay), garage: garage)
        }
        #endif
        return GameSession(engine: MetalGameEngine(), garage: garage)
    }

    // MARK: Derived

    var currentStepIndex: Int {
        steps.firstIndex { !$0.isDone } ?? -1
    }

    var overallProgress: Double {
        let index = currentStepIndex
        guard index >= 0 else { return 1 }
        return steps[index].displayProgress
    }

    var timerText: String { Format.timer(elapsed) }

    var suggestedItems: Set<WashItemID> {
        let index = currentStepIndex
        guard index >= 0, phase == .ready else { return [] }
        return steps[index].id.suggestedItems
    }

    var activeStep: WashStep? {
        let index = currentStepIndex
        return index >= 0 ? steps[index] : nil
    }

    var allDone: Bool { currentStepIndex < 0 && result != nil }

    var headerProgressText: String {
        guard let step = activeStep else { return "\(steps.count)/\(steps.count) · 100%" }
        return "\(currentStepIndex + 1)/\(steps.count) · \(step.percent)%"
    }

    var capsuleTitle: String {
        activeStep?.id.name ?? String(localized: "全部完成 ✓")
    }

    var builtInCarName: String { garage.builtIn.name }

    /// The screen analytics reports; nil while loading. Shape only, no car names.
    var analyticsScreen: Analytics.Screen? {
        guard phase == .ready else { return nil }
        if isAboutPresented { return .about }
        if isGaragePresented { return .garage }
        if showcase { return .showcase }
        if stepsPanelExpanded { return .steps }
        return .play
    }

    // MARK: Lifecycle

    func start() {
        guard !started else { return }
        started = true
        #if DEBUG
        if let state = DebugLaunch.state {
            applyDebugState(state)
            return
        }
        #endif
        drive(garage.currentCar)
    }

    func setViewSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        engine.viewSize = size
    }

    func drive(_ car: GarageCar) {
        resultTask?.cancel()
        result = nil
        resultVisible = false
        admiring = false
        steps = WashStepID.allCases.map { WashStep(id: $0, progress: 0) }
        lastDoneSteps = []
        lastStepDoneElapsed = 0
        elapsed = 0
        scratchRisk = 0
        currentView = .overview
        selectedItem = .iron
        activeItems = [.iron]
        hint = HintContent(item: .iron)
        phase = .loading
        load = LoadState(progress: 0, status: String(localized: "载入车辆：\(car.name)…"), credit: car.credit)
        garage.setCurrent(car.id)
        isGaragePresented = false
        engine.load(car: car)
    }

    func washAnother() {
        resultTask?.cancel()
        result = nil
        resultVisible = false
        admiring = false
        steps = WashStepID.allCases.map { WashStep(id: $0, progress: 0) }
        lastDoneSteps = []
        lastStepDoneElapsed = 0
        elapsed = 0
        scratchRisk = 0
        selectedItem = .iron
        activeItems = [.iron]
        hint = HintContent(item: .iron)
        engine.washAnother()
        engine.selectItem(.iron)
    }

    func resetDirt() {
        moreMenuOpen = false
        result = nil
        resultVisible = false
        admiring = false
        steps = WashStepID.allCases.map { WashStep(id: $0, progress: 0) }
        lastDoneSteps = []
        lastStepDoneElapsed = 0
        elapsed = 0
        scratchRisk = 0
        engine.resetDirt()
        engine.selectItem(selectedItem)
    }

    // MARK: Tools

    func select(_ item: WashItemID) {
        guard phase == .ready, !showcase, !toolsLocked else { return }
        selectedItem = item
        activeItems = item.coActive
        hint = HintContent(item: item)
        engine.selectItem(item)
    }

    func toggleSound() {
        soundOn.toggle()
        engine.setSoundEnabled(soundOn)
    }

    func showFullName(of item: WashItemID) {
        showToast(item.fullLabel, style: .info)
    }

    // MARK: Tool touch (forwarded from the gesture surface)

    /// Returns true when the touch started on the car and is driving a tool.
    @discardableResult
    func toolTouchBegan(at point: CGPoint) -> Bool {
        guard phase == .ready else { return false }
        if showcase {
            wakeShowcase()
            return false
        }
        guard !toolsLocked else { return false }
        guard engine.hitTestCar(at: point) else { return false }
        toolTouching = true
        engine.touch(at: point, phase: .began)
        return true
    }

    func toolTouchMoved(to point: CGPoint) {
        guard toolTouching else { return }
        engine.touch(at: point, phase: .moved)
    }

    func toolTouchEnded(at point: CGPoint) {
        guard toolTouching else { return }
        toolTouching = false
        engine.touch(at: point, phase: .ended)
    }

    func toolTouchCancelled() {
        guard toolTouching else { return }
        toolTouching = false
        engine.touch(at: CGPoint(x: 0, y: 0), phase: .ended)
    }

    func tapWallItem(at point: CGPoint) {
        guard phase == .ready, !showcase, !toolsLocked else {
            if showcase { wakeShowcase() }
            return
        }
        if let item = engine.pickWallItem(at: point) {
            select(item)
        }
    }

    var interactionAllowed: Bool { phase == .ready && !showcase }

    /// Tools are off after the car is handed over, unless the player chose 继续欣赏.
    var toolsLocked: Bool { result != nil && !admiring }

    func continueAdmiring() {
        admiring = true
        withAnimation(.easeOut(duration: 0.2)) { resultVisible = false }
    }

    /// VoiceOver: use the selected tool at the centre of the car without dragging.
    func useToolAtCenter() {
        let size = engine.viewSize
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        guard toolTouchBegan(at: center) else { return }
        Task { [weak self] in
            for step in 0..<12 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                self?.toolTouchMoved(to: CGPoint(x: center.x + (step.isMultiple(of: 2) ? 24 : -24), y: center.y))
            }
            self?.toolTouchEnded(at: center)
        }
    }

    var capsuleAccessibilityLabel: String {
        let minutes = Int(elapsed) / 60
        let seconds = Int(elapsed) % 60
        guard let step = activeStep else {
            return String(localized: "精洗流程，全部完成，用时 \(minutes) 分 \(seconds) 秒")
        }
        let index = currentStepIndex + 1
        let total = steps.count
        let percent = "\(step.percent)%"
        return String(localized: "精洗流程，第 \(index) 步共 \(total) 步，\(step.id.name)，\(percent)，用时 \(minutes) 分 \(seconds) 秒")
    }

    // MARK: Camera

    func orbit(delta: CGSize) {
        guard interactionAllowed else { return }
        engine.orbit(delta: delta)
    }

    func pan(delta: CGSize) {
        guard interactionAllowed else { return }
        engine.pan(delta: delta)
    }

    func zoom(scale: CGFloat) {
        guard interactionAllowed else { return }
        engine.zoom(scale: scale)
    }

    func fly(to view: QuickViewID) {
        guard phase == .ready, !showcase else { return }
        currentView = view
        quickViewsOpen = false
        engine.fly(to: view)
    }

    // MARK: Showcase

    func enterShowcase() {
        guard phase == .ready, !showcase else { return }
        closePanels()
        showcase = true
        showcaseIdle = false
        uiHidden = false
        engine.startShowcase()
        scheduleShowcaseIdle()
    }

    func exitShowcase() {
        guard showcase else { return }
        showcase = false
        showcaseIdle = false
        idleTask?.cancel()
        engine.stopShowcase()
    }

    func wakeShowcase() {
        guard showcase else { return }
        showcaseIdle = false
        scheduleShowcaseIdle()
    }

    private func scheduleShowcaseIdle() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.showcaseIdle = true
        }
    }

    // MARK: Hiding the UI

    func hideUI() {
        guard !uiHidden, !showcase else { return }
        closePanels()
        withAnimation(.easeOut(duration: 0.3)) { uiHidden = true }
        if !hasHiddenUIBefore {
            hasHiddenUIBefore = true
            showToast(String(localized: "界面已隐藏 · 双指连点两下显示"), style: .info)
        }
    }

    func showUI() {
        guard uiHidden else { return }
        withAnimation(.easeIn(duration: 0.3)) { uiHidden = false }
    }

    func toggleUI() {
        if showcase { wakeShowcase(); return }
        if uiHidden { showUI() } else { hideUI() }
    }

    func closePanels() {
        stepsPanelExpanded = false
        quickViewsOpen = false
        moreMenuOpen = false
    }

    @discardableResult
    func toggleStepsPanel() -> Bool {
        if stepsPanelExpanded {
            stepsPanelExpanded = false
        } else {
            stepsPanelExpanded = true
            quickViewsOpen = false
            moreMenuOpen = false
        }
        return stepsPanelExpanded
    }

    // MARK: Garage

    func openGarage() {
        moreMenuOpen = false
        quickViewsOpen = false
        isGaragePresented = true
    }

    func importCar(from url: URL) {
        do {
            let car = try garage.importCar(from: url)
            showToast(String(localized: "已入库，正在开进工位…"), style: .info)
            drive(car)
        } catch {
            showToast(error.localizedDescription, style: .info)
        }
    }

    func deleteCar(_ car: GarageCar) {
        let wasCurrent = garage.currentCar.id == car.id
        garage.delete(car)
        if wasCurrent { drive(garage.builtIn) }
    }

    func flipCar(_ car: GarageCar) {
        garage.flip(car)
        if garage.currentCar.id == car.id, let updated = garage.car(id: car.id) {
            drive(updated)
        }
    }

    // MARK: Toast

    func showToast(_ message: String, style: ToastStyle, seconds: Double = 2.2) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.25)) {
            toast = ToastEvent(message: message, style: style)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { self?.toast = nil }
        }
    }

    // MARK: Keyboard

    func handleKey(_ key: GameKey) {
        if isGaragePresented || isAboutPresented { return }
        switch key {
        case .item(let item):
            if showcase { wakeShowcase(); return }
            select(item)
        case .view(let view):
            guard !showcase else { wakeShowcase(); return }
            fly(to: view)
        case .showcase:
            if showcase { exitShowcase() } else { enterShowcase() }
        case .escape:
            if showcase {
                exitShowcase()
            } else if quickViewsOpen || moreMenuOpen || stepsPanelExpanded {
                closePanels()
            }
        }
    }

    // MARK: Engine delegate

    func engine(_ engine: any GameEngine, didUpdate snapshot: WashSnapshot) {
        elapsed = snapshot.elapsed
        scratchRisk = snapshot.scratchRisk
        var updated = steps
        for index in updated.indices {
            if let value = snapshot.progress[updated[index].id] {
                updated[index].progress = value
            }
        }
        steps = updated
        let done = Set(steps.filter(\.isDone).map(\.id))
        let newlyDone = done.subtracting(lastDoneSteps)
        if !newlyDone.isEmpty {
            lastDoneSteps = done
            Haptics.success()
            for (index, step) in WashStepID.allCases.enumerated() where newlyDone.contains(step) {
                Analytics.stepCompleted(step, index: index, seconds: snapshot.elapsed - lastStepDoneElapsed)
            }
            lastStepDoneElapsed = snapshot.elapsed
        }
    }

    func engine(_ engine: any GameEngine, didUpdateLoad load: LoadState, phase: GamePhase) {
        let wasReady = self.phase == .ready
        self.load = load
        self.phase = phase
        if phase == .ready, !wasReady {
            scheduleThumbnailCapture()
            showFirstRunHintIfNeeded()
        }
    }

    // MARK: First-run hint

    static let firstRunHintKey = "firstRunHintShown"

    /// The gesture hint, shown once ever: on the first entry into the bay
    /// after loading finishes. Same banner as the short toasts, held longer.
    private func showFirstRunHintIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.firstRunHintKey) else { return }
        defaults.set(true, forKey: Self.firstRunHintKey)
        showToast(Self.firstRunHint, style: .info, seconds: 6)
    }

    static var firstRunHint: String {
        String(localized: "单指按住车身用工具 · 空白处拖动环视 · 双指拖动平移 · 捏合拉远拉近")
    }

    func engine(_ engine: any GameEngine, didEmit event: GameEvent) {
        switch event {
        case .pumpFired:
            Haptics.light()
        case .warning(let kind):
            Haptics.warning()
            showToast(kind.message, style: .warning)
        case .finished(let result):
            self.result = result
            Analytics.washFinished(seconds: result.elapsed, score: result.score, scratchRisk: result.scratchRisk)
            resultTask?.cancel()
            resultTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { self?.resultVisible = true }
            }
        }
    }

    private func scheduleThumbnailCapture() {
        thumbnailTask?.cancel()
        let car = garage.currentCar
        thumbnailTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, let self else { return }
            if let data = await self.engine.captureThumbnail() {
                self.garage.setThumbnail(data, for: car.id)
            }
        }
    }

    // MARK: Debug screens

    #if DEBUG
    func applyDebugState(_ state: DebugUIState) {
        let mock = engine as? any MockControllable
        mock?.hold(true)
        mock?.seed(progress: [.rim: 1, .tire: 0.9 * 0.48], elapsed: 192, scratch: 4)
        phase = .ready
        load = LoadState(progress: 1, status: "", credit: AppInfo.builtInCredit)
        currentView = .overview
        scheduleThumbnailCapture()

        switch state {
        case .play:
            break
        case .steps:
            stepsPanelExpanded = true
        case .views:
            quickViewsOpen = true
        case .more:
            moreMenuOpen = true
        case .toast:
            toast = ToastEvent(message: WarningKind.dryWipe.message, style: .warning)
        case .result:
            mock?.seed(progress: Dictionary(uniqueKeysWithValues: WashStepID.allCases.map { ($0, 1) }), elapsed: 521, scratch: 8)
            result = WashResult(score: 94, elapsed: 521, scratchRisk: 4, comment: WashResult.comment(scratchRisk: 4))
            resultVisible = true
        case .garage:
            garage.debugInsertSample()
            isGaragePresented = true
        case .`import`:
            garage.debugInsertSample()
            isGaragePresented = true
            importAlertRequested = true
        case .cinema:
            showcase = true
            engine.startShowcase()
        case .hud:
            uiHidden = true
            hasHiddenUIBefore = true
        case .loading:
            phase = .loading
            load = LoadState(progress: 0.62, status: String(localized: "布置工位、扫描车身…"), credit: AppInfo.builtInCredit)
        case .fail:
            phase = .failed(String(localized: "模型里没有找到可用的网格"))
            load = LoadState(progress: 0.4, status: String(localized: "加载失败：模型里没有找到可用的网格"), credit: AppInfo.builtInCredit, failure: String(localized: "模型里没有找到可用的网格"))
        case .about:
            isAboutPresented = true
        case .firstrun:
            toast = ToastEvent(message: Self.firstRunHint, style: .info)
        }
    }
    #endif
}

extension GameSession: GameEngineDelegate {}
