import SwiftUI
import UIKit

/// The product name: 泡沫车间 (zh-Hans) / Foamwork (English).
/// The catalogue key "AppName" carries it in-app; InfoPlist.xcstrings carries
/// the same name for the home screen (CFBundleDisplayName / CFBundleName).
enum AppName {
    static let key = "AppName"

    static var display: String { String(localized: "AppName") }

    /// 打满泡沫，慢慢洗干净一台车。
    static var tagline: String { String(localized: "打满泡沫，慢慢洗干净一台车。") }
}

enum AppInfo {
    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    /// 车辆模型：“Car Concept” · Eric Chadwick / Darmstadt Graphics Group（基于 Unity Fan 的 CC0 模型）· CC BY 4.0
    static var builtInCredit: String {
        String(localized: "车辆模型：“Car Concept” · Eric Chadwick / Darmstadt Graphics Group（基于 Unity Fan 的 CC0 模型）· CC BY 4.0")
    }

    /// 自定义车辆 · 模型只保存在这台设备上，请确认你有权使用它
    static var importedCredit: String {
        String(localized: "自定义车辆 · 模型只保存在这台设备上，请确认你有权使用它")
    }
}

// MARK: - Haptics

@MainActor
enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

// MARK: - Hint markup

/// The web version marks emphasised words with `<b>…</b>`. The localised copy
/// keeps those tags, so the same string can be styled here without splitting
/// it into several catalogue keys.
enum HintParser {
    static func attributed(_ raw: String, size: CGFloat, accent: Color = Palette.accent, body: Color = Palette.text) -> AttributedString {
        var run = AttributedString()
        var emphasised = false
        var rest = Substring(raw)
        while let range = rest.firstRange(of: emphasised ? "</b>" : "<b>") {
            run.append(segment(String(rest[..<range.lowerBound]), emphasised: emphasised, size: size, accent: accent, body: body))
            rest = rest[range.upperBound...]
            emphasised.toggle()
        }
        run.append(segment(String(rest), emphasised: emphasised, size: size, accent: accent, body: body))
        return run
    }

    static func plain(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<b>", with: "").replacingOccurrences(of: "</b>", with: "")
    }

    private static func segment(_ text: String, emphasised: Bool, size: CGFloat, accent: Color, body: Color) -> AttributedString {
        var piece = AttributedString(text)
        piece[AttributeScopes.SwiftUIAttributes.FontAttribute.self] = .system(size: size, weight: emphasised ? .semibold : .regular)
        piece[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = emphasised ? accent : body
        return piece
    }
}

// MARK: - Debug launch switches

#if DEBUG
/// Screens are reachable for screenshots with
/// `simulator launch so.oooo.carwash --env CARWASH_UI_STATE=result`.
enum DebugUIState: String {
    case play, steps, views, more, toast, result, garage, `import`, cinema, hud, loading, fail, about, firstrun
}

enum DebugLaunch {
    static var state: DebugUIState? {
        ProcessInfo.processInfo.environment["CARWASH_UI_STATE"].flatMap(DebugUIState.init(rawValue:))
    }

    static var autoPlay: Bool {
        ProcessInfo.processInfo.environment["CARWASH_UI_AUTOPLAY"] == "1"
    }
}
#endif

// MARK: - Formatting

enum Format {
    static func timer(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    static func megabytes(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}
