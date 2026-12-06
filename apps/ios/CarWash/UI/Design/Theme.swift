import SwiftUI

enum Palette {
    static let accent = Color(red: 143 / 255, green: 179 / 255, blue: 156 / 255)          // #8FB39C
    static let accentInk = Color(red: 13 / 255, green: 20 / 255, blue: 16 / 255)          // #0D1410
    static let text = Color(red: 238 / 255, green: 241 / 255, blue: 244 / 255)            // #EEF1F4
    static let secondary = Color(red: 152 / 255, green: 161 / 255, blue: 171 / 255)       // #98A1AB
    static let warning = Color(red: 184 / 255, green: 94 / 255, blue: 20 / 255)           // #B85E14
    static let background = Color(red: 11 / 255, green: 12 / 255, blue: 14 / 255)         // #0B0C0E
    static let sheet = Color(red: 20 / 255, green: 22 / 255, blue: 25 / 255)              // #141619
    static let row = Color(red: 28 / 255, green: 31 / 255, blue: 35 / 255)                // #1C1F23
    static let rowCurrent = Color(red: 27 / 255, green: 36 / 255, blue: 32 / 255)         // #1B2420
    static let hairline = Color.white.opacity(0.10)
    static let glassTint = Color(red: 16 / 255, green: 18 / 255, blue: 21 / 255)          // #101215
}

// MARK: - Glass panels

private struct PanelModifier: ViewModifier {
    var radius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(Palette.glassTint.opacity(0.72)), in: shape)
                .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1) }
                .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10)
        } else {
            content
                .background { shape.fill(.ultraThinMaterial) }
                .background { shape.fill(Palette.glassTint.opacity(0.72)) }
                .overlay { shape.strokeBorder(Palette.hairline, lineWidth: 1) }
                .clipShape(shape)
                .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10)
        }
    }
}

extension View {
    /// The floating chrome surface: Liquid Glass on iOS 26, tinted ultra-thin
    /// material below it. 1 pt white 10% hairline, soft drop shadow.
    func panel(radius: CGFloat = 20) -> some View {
        modifier(PanelModifier(radius: radius))
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 44
    var horizontalPadding: CGFloat = 18
    var fontSize: CGFloat = 15

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(Palette.accentInk)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background(Palette.accent, in: Capsule())
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(Capsule())
    }
}

struct SoftButtonStyle: ButtonStyle {
    var height: CGFloat = 44
    var horizontalPadding: CGFloat = 18
    var fontSize: CGFloat = 15

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .regular))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background(Color.white.opacity(0.10), in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

// MARK: - Metrics

struct Metrics {
    let isPad: Bool
    /// Width below 800 pt (SE / mini landscape): icons only in the toolbar.
    let isNarrow: Bool

    var topInset: CGFloat { 12 }
    var pillHeight: CGFloat { 40 }
    var circleButton: CGFloat { 40 }
    var toolbarHeight: CGFloat { isPad ? 72 : 62 }
    var toolbarCorner: CGFloat { isPad ? 24 : 22 }
    var toolbarBottomGap: CGFloat { isPad ? 24 : 29 }
    var itemWidth: CGFloat { isNarrow ? 44 : (isPad ? 70 : 54) }
    var itemHeight: CGFloat { isNarrow ? 44 : (isPad ? 62 : 52) }
    var itemLabelSize: CGFloat { isPad ? 11 : 10 }
    var iconSize: CGFloat { 20 }
    var hintSize: CGFloat { isPad ? 14 : 12.5 }
    var stepsPanelWidth: CGFloat { isPad ? 240 : 258 }
    var viewsPanelWidth: CGFloat { isPad ? 138 : 306 }
    var toastTop: CGFloat { isPad ? 72 : 62 }
}

extension Color {
    static let carWashSceneTop = Color(red: 24 / 255, green: 28 / 255, blue: 33 / 255)
    static let carWashSceneBottom = Color(red: 8 / 255, green: 9 / 255, blue: 11 / 255)
}
