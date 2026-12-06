import SwiftUI

/// Root of the game screen. The 3D view is injected: the integrator passes the
/// MTKView wrapper as `scene`; until then `PlaceholderScene` stands in.
struct GameScreen<SceneContent: View>: View {
    @Bindable var model: GameSession
    private let scene: () -> SceneContent

    init(model: GameSession, @ViewBuilder scene: @escaping () -> SceneContent) {
        self.model = model
        self.scene = scene
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        GeometryReader { geo in
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            let size = geo.size
            let metrics = Metrics(isPad: isPad, isNarrow: !isPad && size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing < 800)
            let padLandscape = isPad && size.width > size.height

            ZStack {
                scene()
                    .ignoresSafeArea()
                    .accessibilityHidden(true)

                gestureLayer
                    .ignoresSafeArea()

                if model.phase == .ready {
                    hud(metrics: metrics, size: size, isPad: isPad, padLandscape: padLandscape)
                        .opacity(model.uiHidden || model.showcase ? 0 : 1)
                        .allowsHitTesting(!model.uiHidden && !model.showcase)
                        .animation(.easeInOut(duration: 0.3), value: model.uiHidden)
                        .animation(.easeInOut(duration: reduceMotion ? 0 : 0.6), value: model.showcase)

                    if model.uiHidden && !model.showcase {
                        VStack {
                            HStack {
                                Spacer()
                                HiddenEyeButton { model.showUI() }
                            }
                            Spacer()
                        }
                        .padding(.top, isPad ? 20 : 12)
                        .padding(.trailing, isPad ? 20 : 0)
                        .transition(.opacity)
                    }

                    if model.showcase {
                        ShowcaseOverlay(model: model, size: geo.size, reduceMotion: reduceMotion)
                            .transition(reduceMotion ? .identity : .opacity.animation(.easeInOut(duration: 1.1)))
                    }

                    if let result = model.result, model.resultVisible {
                        ResultCard(model: model, result: result)
                            .ignoresSafeArea()
                    }
                }

                if let toast = model.toast, !model.isGaragePresented {
                    VStack {
                        ToastBanner(toast: toast)
                            .padding(.top, metrics.toastTop)
                        Spacer()
                    }
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                if model.phase != .ready {
                    LoadingView(load: model.load) {
                        model.drive(model.garage.builtIn)
                    }
                    .ignoresSafeArea()
                }
            }
            .onAppear { model.setViewSize(fullSize(geo)) }
            .onChange(of: geo.size) { _, _ in model.setViewSize(fullSize(geo)) }
            .onChange(of: reduceMotion, initial: true) { _, value in model.engine.reduceMotion = value }
        }
        .ignoresSafeArea(.keyboard)
        .background(Palette.background.ignoresSafeArea())
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .fullScreenCover(isPresented: $model.isGaragePresented) {
            GarageSheet(model: model)
        }
        .sheet(isPresented: $model.isAboutPresented) {
            AboutView()
        }
        .onAppear { model.start() }
        .onChange(of: model.analyticsScreen, initial: true) { _, screen in
            if let screen { Analytics.screen(screen) }
        }
    }

    private func fullSize(_ geo: GeometryProxy) -> CGSize {
        CGSize(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
               height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
    }

    // MARK: Gestures

    private var gestureLayer: some View {
        GameGestureSurface(
            onSizeChange: { model.setViewSize($0) },
            onBegan: { point in
                if model.stepsPanelExpanded || model.quickViewsOpen || model.moreMenuOpen {
                    model.closePanels()
                    return false
                }
                let used = model.toolTouchBegan(at: point)
                if !used { model.engine.cancelFlight() }
                return used
            },
            onMoved: { model.toolTouchMoved(to: $0) },
            onEnded: { point, _ in model.toolTouchEnded(at: point) },
            onTapEmpty: { model.tapWallItem(at: $0) },
            onOrbit: { model.orbit(delta: $0) },
            onPan: { model.pan(delta: $0) },
            onZoom: { model.zoom(scale: $0) },
            onTwoFingerDoubleTap: { model.toggleUI() },
            onAnyTouch: { model.wakeShowcase() },
            onKey: { model.handleKey($0) }
        )
        .accessibilityElement()
        .accessibilityLabel(Text("洗车画面"))
        .accessibilityAction(named: Text("在车身中心使用工具")) { model.useToolAtCenter() }
        .accessibilityActions {
            ForEach(QuickViewID.allCases) { view in
                Button(view.label) { model.fly(to: view) }
            }
            Button("欣赏模式") { model.enterShowcase() }
        }
    }

    // MARK: HUD

    @ViewBuilder
    private func hud(metrics: Metrics, size: CGSize, isPad: Bool, padLandscape: Bool) -> some View {
        let edge: CGFloat = isPad ? 20 : 0
        let top: CGFloat = isPad ? 20 : 12
        let showRail = isPad && padLandscape

        ZStack(alignment: .topLeading) {
            // Tap outside an open phone panel closes it.
            if !isPad && (model.stepsPanelExpanded || model.quickViewsOpen || model.moreMenuOpen) {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { model.closePanels() }
            }

            // Top bar: pill/panel left, hint, right buttons.
            HStack(alignment: .top, spacing: 12) {
                leftColumn(metrics: metrics, isPad: isPad)
                if !isPad {
                    HintBar(hint: model.hint, fontSize: metrics.hintSize)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    if !showRail {
                        CircleIconButton(systemName: "camera.viewfinder", active: model.quickViewsOpen, accessibilityLabel: String(localized: "快速视角"), identifier: "open-views") {
                            let open = !model.quickViewsOpen
                            model.closePanels()
                            model.quickViewsOpen = open
                        }
                    }
                    CircleIconButton(systemName: "ellipsis", active: model.moreMenuOpen, accessibilityLabel: String(localized: "更多"), identifier: "open-more") {
                        let open = !model.moreMenuOpen
                        model.closePanels()
                        model.moreMenuOpen = open
                    }
                }
            }
            .padding(.horizontal, edge)
            .padding(.top, top)

            if isPad {
                HStack {
                    Spacer()
                    HintBar(hint: model.hint, fontSize: metrics.hintSize)
                        .frame(maxWidth: 520)
                    Spacer()
                }
                .padding(.horizontal, 290)
                .padding(.top, top)
            }

            // Right column: popovers (phone) or resident rail (iPad).
            HStack {
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    if model.moreMenuOpen {
                        MoreMenu(model: model, width: 236)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                    } else if model.quickViewsOpen && !showRail {
                        QuickViewsPopover(model: model, width: 306)
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                    } else if showRail {
                        ViewsRail(model: model, width: 138)
                    }
                }
            }
            .padding(.trailing, edge)
            .padding(.top, isPad ? 72 : 60)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.moreMenuOpen)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.quickViewsOpen)

            // Toolbar
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    GameToolbar(model: model, metrics: metrics) { model.showFullName(of: $0) }
                    Spacer()
                }
                .padding(.bottom, isPad ? metrics.toolbarBottomGap : 8)
            }
        }
    }

    @ViewBuilder
    private func leftColumn(metrics: Metrics, isPad: Bool) -> some View {
        if isPad {
            if model.stepsPanelCollapsedOnPad {
                StepPill(model: model) { model.stepsPanelCollapsedOnPad = false }
            } else {
                StepsPanel(model: model, width: metrics.stepsPanelWidth) { model.stepsPanelCollapsedOnPad = true }
            }
        } else if model.stepsPanelExpanded {
            StepsPanel(model: model, width: metrics.stepsPanelWidth) { model.stepsPanelExpanded = false }
                .transition(.opacity)
        } else {
            StepPill(model: model) { model.toggleStepsPanel() }
        }
    }
}

/// Dark gradient that stands in for the MTKView until the renderer lands.
struct PlaceholderScene: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.carWashSceneTop, .carWashSceneBottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.white.opacity(0.07), .clear], center: .init(x: 0.5, y: 0.55), startRadius: 10, endRadius: 420)
            Image(systemName: "car.side.fill")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 420)
                .foregroundStyle(Color.white.opacity(0.10))
                .offset(y: 20)
        }
    }
}
