import SwiftUI

// MARK: - Steps panel

/// 精洗流程 list: title, timer, fold button and six rows.
struct StepsPanel: View {
    @Bindable var model: GameSession
    var width: CGFloat
    var onFold: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("精洗流程")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 4)
                Text(verbatim: model.timerText)
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                Button(action: onFold) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("收起流程"))
                .accessibilityIdentifier("fold-steps")
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)
            .padding(.bottom, 8)

            ForEach(Array(model.steps.enumerated()), id: \.element.id) { index, step in
                StepRow(step: step, isCurrent: index == model.currentStepIndex)
            }

        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(width: width)
        .panel(radius: 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("steps-panel")
    }

}

private struct StepRow: View {
    var step: WashStep
    var isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(step.id.name + (step.isDone ? " ✓" : ""))
                    .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 4)
                Text(verbatim: "\(step.percent)%")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
            }
            if isCurrent {
                Text(step.id.desc)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(2)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.white.opacity(0.10))
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Palette.accent)
                        .frame(width: max(0, geo.size.width * step.displayProgress))
                }
            }
            .frame(height: 3)
            .padding(.top, 3)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.accent.opacity(0.14))
            }
        }
        .opacity(step.isDone ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(step.id.name))
        .accessibilityValue(Text(verbatim: "\(step.percent)%"))
        .accessibilityAddTraits(step.isDone ? [.isSelected] : [])
    }
}

// MARK: - Quick views

/// iPhone: 3-column popover under ◎.
struct QuickViewsPopover: View {
    @Bindable var model: GameSession
    var width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("快速视角")
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 6) {
                ForEach(Array(QuickViewID.phoneGrid.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        ForEach(row) { view in
                            viewButton(view)
                        }
                        if row.count < 3 {
                            Color.clear.frame(height: 38).frame(maxWidth: .infinity)
                        }
                    }
                }
            }

            Button {
                model.enterShowcase()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.system(size: 12, weight: .semibold))
                    Text("欣赏模式").font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(Palette.accentInk)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("enter-showcase")
        }
        .padding(10)
        .frame(width: width)
        .panel(radius: 20)
        .accessibilityIdentifier("quick-views")
    }

    private func viewButton(_ view: QuickViewID) -> some View {
        let active = model.currentView == view
        return Button {
            model.fly(to: view)
        } label: {
            Text(view.label)
                .font(.system(size: 13))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(active ? Palette.accent.opacity(0.28) : Color.white.opacity(0.07))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Palette.accent.opacity(active ? 0.8 : 0), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(view.label))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("quickview-\(view.rawValue)")
    }
}

/// iPad: resident right-hand list, same order as the web version.
struct ViewsRail: View {
    @Bindable var model: GameSession
    var width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            ForEach(QuickViewID.padOrder) { view in
                railButton(view)
                if QuickViewID.padSeparatorsAfter.contains(view) {
                    Rectangle()
                        .fill(Palette.hairline)
                        .frame(height: 1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                }
            }
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            Button {
                model.enterShowcase()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.system(size: 10))
                    Text("欣赏模式").font(.system(size: 13))
                }
                .foregroundStyle(Palette.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("enter-showcase")
        }
        .padding(6)
        .frame(width: width)
        .panel(radius: 18)
        .accessibilityIdentifier("views-rail")
    }

    private func railButton(_ view: QuickViewID) -> some View {
        let active = model.currentView == view
        return Button {
            model.fly(to: view)
        } label: {
            Text(view.label)
                .font(.system(size: 13))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? Palette.accent.opacity(0.22) : .clear)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("quickview-\(view.rawValue)")
    }
}

// MARK: - More menu

struct MoreMenu: View {
    @Bindable var model: GameSession
    var width: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            row(symbol: "car.fill", title: "车库", value: model.garage.currentCar.name, identifier: "more-garage") {
                model.openGarage()
            }
            divider
            row(symbol: "arrow.counterclockwise", title: "重新弄脏", value: nil, identifier: "more-reset") {
                model.resetDirt()
            }
            divider
            row(symbol: model.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill", title: "声音", value: model.soundOn ? String(localized: "开") : String(localized: "关"), identifier: "more-sound") {
                model.toggleSound()
            }
            divider
            row(symbol: "eye.slash", title: "隐藏界面", value: nil, identifier: "more-hide") {
                model.hideUI()
            }
            divider
            row(symbol: "info.circle", title: "关于与致谢", value: nil, identifier: "more-about") {
                model.moreMenuOpen = false
                model.isAboutPresented = true
            }
        }
        .padding(6)
        .frame(width: width)
        .panel(radius: 18)
        .accessibilityIdentifier("more-menu")
    }

    private var divider: some View {
        Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, 10)
    }

    private func row(symbol: String, title: LocalizedStringKey, value: String?, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.text)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 8)
                if let value {
                    Text(value)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value ?? ""))
        .accessibilityIdentifier(identifier)
    }
}
