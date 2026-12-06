import SwiftUI

// MARK: - Progress ring

struct ProgressRing: View {
    var value: Double
    var size: CGFloat = 22
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, value)))
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Step capsule

/// Top-left capsule: ring, current step, "2/6 · 48%", timer, ▾.
struct StepPill: View {
    @Bindable var model: GameSession
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                ProgressRing(value: model.overallProgress)
                Text(model.capsuleTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .fixedSize()
                Text(verbatim: model.headerProgressText)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.accent)
                    .fixedSize()
                Text(verbatim: model.timerText)
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .fixedSize()
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 24, height: 24)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 40)
            .panel(radius: 20)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(model.capsuleAccessibilityLabel))
        .accessibilityHint(Text("展开流程"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("step-pill")
    }
}

// MARK: - Hint bar

/// "工具名（绿）　提示正文" — the emphasised `<b>` words stay green.
struct HintBar: View {
    var hint: HintContent
    var fontSize: CGFloat

    var body: some View {
        composed
            .lineLimit(2)
            .truncationMode(.tail)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .panel(radius: 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(hint.title))
            .accessibilityValue(Text(hint.plainBody))
    }

    private var composed: Text {
        let body = HintParser.attributed(hint.body, size: fontSize)
        return Text(hint.title)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundColor(Palette.accent)
            + Text(verbatim: "　")
            + Text(body)
    }
}

// MARK: - Round icon buttons

struct CircleIconButton: View {
    var systemName: String
    var active: Bool = false
    var accessibilityLabel: String
    var identifier: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(active ? Palette.accent : Palette.text)
                .frame(width: 40, height: 40)
                .background {
                    if active {
                        Circle().fill(Palette.accent.opacity(0.28))
                    }
                }
                .panel(radius: 20)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Toolbar

struct GameToolbar: View {
    @Bindable var model: GameSession
    var metrics: Metrics
    var onLongPress: (WashItemID) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(WashItemID.allCases.filter { $0.kind == .chemical }) { item in
                ToolbarItemButton(model: model, item: item, metrics: metrics, onLongPress: onLongPress)
            }
            Rectangle()
                .fill(Palette.hairline)
                .frame(width: 1, height: 30)
                .padding(.horizontal, 5)
                .accessibilityHidden(true)
            ForEach(WashItemID.allCases.filter { $0.kind == .tool }) { item in
                ToolbarItemButton(model: model, item: item, metrics: metrics, onLongPress: onLongPress)
            }
        }
        .padding(.horizontal, 5)
        .frame(height: metrics.toolbarHeight)
        .panel(radius: metrics.toolbarCorner)
        .accessibilityIdentifier("toolbar")
    }
}

private struct ToolbarItemButton: View {
    @Bindable var model: GameSession
    var item: WashItemID
    var metrics: Metrics
    var onLongPress: (WashItemID) -> Void

    private var isSelected: Bool { model.activeItems.contains(item) }
    private var isSuggested: Bool { model.suggestedItems.contains(item) }

    var body: some View {
        Button {
            model.select(item)
        } label: {
            VStack(spacing: 1) {
                Image(systemName: item.symbol)
                    .font(.system(size: metrics.iconSize, weight: .regular))
                    .frame(height: 24)
                if !metrics.isNarrow {
                    Text(item.shortLabel)
                        .font(.system(size: metrics.itemLabelSize))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(isSelected ? Palette.text : Palette.secondary)
                }
            }
            .foregroundStyle(Palette.text)
            .frame(width: metrics.itemWidth, height: metrics.itemHeight)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? Palette.accent.opacity(0.22) : .clear)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.accent.opacity(isSelected ? 0.8 : 0), lineWidth: 1)
            }
            .overlay(alignment: .topLeading) {
                if isSuggested {
                    Circle()
                        .fill(Palette.accent)
                        .frame(width: 6, height: 6)
                        .shadow(color: Palette.accent.opacity(0.9), radius: 3)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            onLongPress(item)
        })
        .accessibilityLabel(Text(item.fullLabel))
        .accessibilityHint(isSuggested ? Text("当前步骤建议使用") : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("tool-\(item.rawValue)")
    }
}

// MARK: - Toast

struct ToastBanner: View {
    var toast: ToastEvent

    var body: some View {
        Text(toast.message)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.text)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 640)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background {
                if toast.style == .warning {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Palette.warning)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Palette.glassTint.opacity(0.92))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Palette.hairline, lineWidth: 1)
                        }
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 8)
            .accessibilityIdentifier("toast")
    }
}
