import SwiftUI

// MARK: - Result card

struct ResultCard: View {
    @Bindable var model: GameSession
    var result: WashResult

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture { /* the result card is modal for tools, not for looking */ }

            VStack(spacing: 0) {
                Text("交车！")
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(3)
                    .foregroundStyle(Palette.text)
                Text(result.comment)
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
                    .padding(.bottom, 14)

                HStack(spacing: 8) {
                    cell(value: "\(result.score)", label: "评分")
                    cell(value: Format.timer(result.elapsed), label: "用时")
                    cell(value: "\(result.scratchRisk)%", label: "划痕风险")
                }
                .padding(.bottom, 16)

                HStack(spacing: 10) {
                    Button("继续欣赏") {
                        model.continueAdmiring()
                    }
                    .buttonStyle(SoftButtonStyle())

                    Button("再洗一台") {
                        model.washAnother()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("wash-another")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(width: 380)
            .panel(radius: 24)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("result-card")
        }
        .transition(.opacity)
    }

    private func cell(value: String, label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.text)
                .minimumScaleFactor(0.8)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.06))
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Showcase

struct ShowcaseOverlay: View {
    @Bindable var model: GameSession
    var size: CGSize
    var reduceMotion: Bool

    private var barHeight: CGFloat { size.height * 0.065 }

    var body: some View {
        ZStack {
            // Letterbox bars plus a full-screen tap catcher that wakes the pill. Both are decoration for
            // VoiceOver: keeping the tap gesture here (not on the ZStack) stops the whole screen from
            // becoming one accessibility element that swallows the exit pill.
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.wakeShowcase() }
                VStack(spacing: 0) {
                    Color.black.frame(height: barHeight)
                    Spacer(minLength: 0)
                    Color.black.frame(height: barHeight)
                }
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)

            VStack {
                HStack {
                    Spacer()
                    Button {
                        model.exitShowcase()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                            Text("退出欣赏").font(.system(size: 13))
                        }
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .panel(radius: 18)
                        // Dim the drawing only: the hit shape below stays opaque, so a touch on the dimmed
                        // pill still exits instead of falling through to the wake catcher behind it.
                        .opacity(model.showcaseIdle ? 0.18 : 1)
                        .animation(.easeInOut(duration: 0.3), value: model.showcaseIdle)
                        .background {
                            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.001))
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("退出欣赏"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.exitShowcase() }
                    .accessibilityIdentifier("exit-showcase")
                }
                .padding(.trailing, 20)
                .padding(.top, 12)
                Spacer()
            }
            .ignoresSafeArea()
        }
        .onAppear {
            model.wakeShowcase()
        }
        .transition(reduceMotion ? .opacity : .opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("showcase")
    }
}

// MARK: - Hidden UI eye

struct HiddenEyeButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "eye")
                .font(.system(size: 15))
                .foregroundStyle(Palette.text)
                .frame(width: 36, height: 36)
                .panel(radius: 18)
                .opacity(0.35)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("显示界面"))
        .accessibilityIdentifier("show-ui")
    }
}

// MARK: - Loading

struct LoadingView: View {
    var load: LoadState
    var onFallback: () -> Void

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            VStack(spacing: 0) {
                Text("精洗工位准备中")
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Palette.text)
                Text(load.status)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
                    .padding(.bottom, 14)
                    .accessibilityIdentifier("load-status")

                if load.failure != nil {
                    Button("换回默认车辆", action: onFallback)
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("load-fallback")
                        .accessibilityLabel(Text("换回默认车辆"))
                        .padding(.bottom, 2)
                } else {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.10))
                            Capsule().fill(Palette.accent)
                                .frame(width: max(0, geo.size.width * min(1, max(0, load.progress))))
                        }
                    }
                    .frame(width: 280, height: 4)
                    .accessibilityElement()
                    .accessibilityLabel(Text("载入进度"))
                    .accessibilityValue(Text(verbatim: "\(Int(load.progress * 100))%"))
                }

                Text(load.credit)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.4))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .padding(.top, 14)
            }
            .padding(24)
        }
        .transition(.opacity)
        .accessibilityIdentifier("loading-screen")
    }
}
