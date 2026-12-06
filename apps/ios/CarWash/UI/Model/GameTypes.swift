import SwiftUI

// MARK: - SF Symbols with fallbacks

enum Symbol {
    /// First symbol name the running OS actually has, so a missing glyph
    /// degrades to the nearest one instead of an empty box.
    static func name(_ candidates: String...) -> String {
        for candidate in candidates where UIImage(systemName: candidate) != nil {
            return candidate
        }
        return candidates.last ?? "questionmark"
    }
}

// MARK: - Tools and chemicals

enum ItemKind {
    case chemical
    case tool
}

enum WashItemID: String, CaseIterable, Identifiable, Hashable {
    case iron, tire, pre, shampoo, shine
    case gun, mitt, tbrush, blower, towel, wax

    var id: String { rawValue }

    var kind: ItemKind {
        switch self {
        case .iron, .tire, .pre, .shampoo, .shine: .chemical
        case .gun, .mitt, .tbrush, .blower, .towel, .wax: .tool
        }
    }

    /// Toolbar label, kept as short as the web version's.
    var shortLabel: String {
        switch self {
        case .iron: String(localized: "除锈剂")
        case .tire: String(localized: "轮胎清洁剂")
        case .pre: String(localized: "预洗液")
        case .shampoo: String(localized: "正洗液")
        case .shine: String(localized: "上光剂")
        case .gun: String(localized: "水枪")
        case .mitt: String(localized: "手套")
        case .tbrush: String(localized: "轮胎刷")
        case .blower: String(localized: "风枪")
        case .towel: String(localized: "毛巾")
        case .wax: String(localized: "上蜡刷")
        }
    }

    /// Full name for VoiceOver and the long-press tip.
    var fullLabel: String {
        switch self {
        case .iron: String(localized: "除锈剂")
        case .tire: String(localized: "轮胎清洁剂")
        case .pre: String(localized: "预洗液")
        case .shampoo: String(localized: "正洗液")
        case .shine: String(localized: "轮胎上光剂")
        case .gun: String(localized: "水枪")
        case .mitt: String(localized: "洗车手套")
        case .tbrush: String(localized: "轮胎刷")
        case .blower: String(localized: "大风枪")
        case .towel: String(localized: "大毛巾")
        case .wax: String(localized: "上蜡刷")
        }
    }

    var symbol: String {
        switch self {
        case .iron: Symbol.name("flask.fill", "flask")
        case .tire: Symbol.name("bubbles.and.sparkles.fill", "bubbles.and.sparkles", "sparkles")
        case .pre: Symbol.name("drop.fill", "drop")
        case .shampoo: Symbol.name("waterbottle.fill", "waterbottle", "drop.fill")
        case .shine: Symbol.name("sparkles", "sparkle")
        case .gun: Symbol.name("sprinkler.and.droplets.fill", "sprinkler.and.droplets", "drop.circle.fill")
        case .mitt: Symbol.name("hand.raised.fill", "hand.raised")
        case .tbrush: Symbol.name("paintbrush.pointed.fill", "paintbrush.pointed")
        case .blower: Symbol.name("wind", "wind.circle.fill")
        case .towel: Symbol.name("rectangle.stack.fill", "rectangle.stack")
        case .wax: Symbol.name("paintbrush.fill", "paintbrush")
        }
    }

    /// Keyboard shortcut of the web version: 1…9, 0, -.
    var hotkey: Character {
        switch self {
        case .iron: "1"
        case .tire: "2"
        case .pre: "3"
        case .shampoo: "4"
        case .shine: "5"
        case .gun: "6"
        case .mitt: "7"
        case .tbrush: "8"
        case .blower: "9"
        case .towel: "0"
        case .wax: "-"
        }
    }

    /// Highlighted together with the chosen item (water gun + PA jug, shine + brush).
    var coActive: Set<WashItemID> {
        switch self {
        case .pre: [.pre, .gun]
        case .shampoo: [.shampoo, .gun]
        case .shine: [.shine, .wax]
        case .wax: [.wax, .shine]
        default: [self]
        }
    }

    /// A press fires one dose instead of holding (the two pump sprayers).
    var isPumpSprayer: Bool { self == .iron || self == .tire }

    var isContactTool: Bool {
        switch self {
        case .mitt, .tbrush, .towel, .wax: true
        default: false
        }
    }
}

// MARK: - Steps

enum WashStepID: String, CaseIterable, Identifiable, Hashable {
    case rim, tire, pre, main, dry, shine

    var id: String { rawValue }

    var name: String {
        switch self {
        case .rim: String(localized: "轮毂除锈")
        case .tire: String(localized: "轮胎清洁")
        case .pre: String(localized: "预洗")
        case .main: String(localized: "正洗")
        case .dry: String(localized: "收水")
        case .shine: String(localized: "轮胎上光")
        }
    }

    var desc: String {
        switch self {
        case .rim: String(localized: "点喷除锈剂 → 等渗出锈水 → 冲净")
        case .tire: String(localized: "轮胎清洁剂 → 轮胎刷 → 冲净")
        case .pre: String(localized: "PA 壶喷预洗液 → 清水冲掉泥沙")
        case .main: String(localized: "正洗泡沫 → 手套搓洗 → 冲净")
        case .dry: String(localized: "大风枪赶水 + 大毛巾擦干")
        case .shine: String(localized: "上蜡刷蘸上光剂涂抹胎壁")
        }
    }

    var suggestedItems: Set<WashItemID> {
        switch self {
        case .rim: [.iron, .gun]
        case .tire: [.tire, .tbrush, .gun]
        case .pre: [.pre, .gun]
        case .main: [.shampoo, .mitt, .gun]
        case .dry: [.blower, .towel]
        case .shine: [.shine, .wax]
        }
    }
}

struct WashStep: Identifiable, Equatable {
    let id: WashStepID
    /// Raw wash coverage 0…1. A step counts as done at 0.9, and the shown
    /// percentage is the coverage remapped over that 0.9, as in the web version.
    var progress: Double

    static let doneThreshold: Double = 0.9

    var isDone: Bool { progress >= Self.doneThreshold }

    var displayProgress: Double {
        guard !isDone else { return 1 }
        return min(1, max(0, progress / Self.doneThreshold))
    }

    var percent: Int { Int((displayProgress * 100).rounded()) }
}

// MARK: - Quick views

enum QuickViewID: String, CaseIterable, Identifiable, Hashable {
    case overview, wfl, wfr, wrl, wrr, hood, roof, left, right, front, back

    var id: String { rawValue }

    var label: String {
        switch self {
        case .overview: String(localized: "全车")
        case .wfl: String(localized: "左前轮")
        case .wfr: String(localized: "右前轮")
        case .wrl: String(localized: "左后轮")
        case .wrr: String(localized: "右后轮")
        case .hood: String(localized: "机盖")
        case .roof: String(localized: "车顶")
        case .left: String(localized: "左侧")
        case .right: String(localized: "右侧")
        case .front: String(localized: "车头")
        case .back: String(localized: "车尾")
        }
    }

    var hotkey: Character {
        switch self {
        case .overview: "z"
        case .wfl: "x"
        case .wfr: "c"
        case .wrl: "v"
        case .wrr: "b"
        case .hood: "n"
        case .roof: "m"
        case .left: ","
        case .right: "."
        case .front: ";"
        case .back: "/"
        }
    }

    /// Phone: 3 × 4 grid, 全车/机盖/车顶, wheels, 左侧/右侧, each row in the design order.
    static let phoneGrid: [[QuickViewID]] = [
        [.overview, .hood, .roof],
        [.wfl, .wfr, .front],
        [.wrl, .wrr, .back],
        [.left, .right],
    ]

    /// iPad: the web's vertical order with separators after 全车 and the wheels.
    static let padOrder: [QuickViewID] = [
        .overview, .wfl, .wfr, .wrl, .wrr, .hood, .roof, .left, .right, .front, .back,
    ]

    static let padSeparatorsAfter: Set<QuickViewID> = [.overview, .wrr]
}

// MARK: - Hint

struct HintContent: Equatable {
    var title: String
    var body: String

    init(item: WashItemID) {
        switch item {
        case .iron:
            title = String(localized: "喷壶 · 除锈剂")
            body = String(localized: "贴近<b>轮毂</b>一下一下喷。药剂要十几秒才和铁粉反应，慢慢渗出<b>深红色锈水</b>往下流，然后用水枪冲净。")
        case .tire:
            title = String(localized: "喷壶 · 轮胎清洁剂")
            body = String(localized: "对着<b>胎壁</b>一下一下喷出泡沫，然后换<b>轮胎刷</b>来回刷。")
        case .pre:
            title = String(localized: "水枪 + PA 壶 · 预洗液")
            body = String(localized: "全车覆盖一层预洗泡沫，等它裹着泥沙往下流，再<b>用清水冲掉</b>。")
        case .shampoo:
            title = String(localized: "水枪 + PA 壶 · 正洗液")
            body = String(localized: "打满厚泡沫，趁它还没流光，用<b>洗车手套</b>从上到下来回搓。")
        case .gun:
            title = String(localized: "高压水枪 · 清水")
            body = String(localized: "扇形高压水刀：从上往下冲，泡沫、泥沙和药剂会被水带着流到地上。")
        case .mitt:
            title = String(localized: "洗车手套")
            body = String(localized: "在<b>有泡沫</b>的漆面上<b>来回搓</b>，手套会把泡沫连同污垢一起带走；没预洗就擦会带着泥沙划伤车漆。")
        case .tbrush:
            title = String(localized: "轮胎刷")
            body = String(localized: "来回刷有泡沫的<b>轮胎</b>，泡沫<b>变黄</b>说明脏污被带出来了，然后冲净。")
        case .blower:
            title = String(localized: "大风枪")
            body = String(localized: "水珠会被风<b>推着在漆面上跑</b>：顺着一个方向把它们赶到车身边缘或缝隙才算吹掉。")
        case .towel:
            title = String(localized: "大毛巾")
            body = String(localized: "平铺拖动收水，一遍带走残留水珠。")
        case .wax, .shine:
            title = String(localized: "上蜡刷 · 轮胎上光剂")
            body = String(localized: "在<b>洗净吹干</b>的轮胎胎壁上均匀涂抹，黑亮如新。")
        }
    }

    /// A hint line with no emphasis (short notices reuse the same bar).
    init(title: String, body: String) {
        self.title = title
        self.body = body
    }

    var plainBody: String { HintParser.plain(body) }
}

// MARK: - Toast

enum ToastStyle {
    case warning
    case info
}

struct ToastEvent: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var style: ToastStyle
}

// MARK: - Result

struct WashResult: Equatable {
    var score: Int
    var elapsed: TimeInterval
    var scratchRisk: Int
    /// 划痕风险 above 12 % gets the second comment.
    var comment: String

    static func comment(scratchRisk: Int) -> String {
        scratchRisk > 12
            ? String(localized: "洗干净了，不过带着泥沙擦车留下了一些太阳纹。")
            : String(localized: "漆面通透，胎壁黑亮，可以交车了。")
    }

    /// score = max(60, round(100 − scratch·0.5 − max(0, elapsed−300)/12)), scratch capped at 99.
    static func score(elapsed: TimeInterval, scratchRisk: Int) -> Int {
        let scratch = min(99, max(0, scratchRisk))
        return max(60, Int((100.0 - Double(scratch) * 0.5 - max(0, elapsed - 300) / 12.0).rounded()))
    }
}

// MARK: - Loading

struct LoadState: Equatable {
    var progress: Double = 0
    var status: String = ""
    var credit: String = ""
    var failure: String?
}

enum GamePhase: Equatable {
    case loading
    case ready
    case failed(String)
}

// MARK: - Engine input

enum ToolTouchPhase {
    case began, moved, ended
}

struct WashSnapshot: Equatable {
    var progress: [WashStepID: Double] = [:]
    var elapsed: TimeInterval = 0
    var scratchRisk: Double = 0
}

enum GameEvent: Equatable {
    case pumpFired
    case warning(WarningKind)
    case finished(WashResult)
}

enum WarningKind: Equatable {
    case dryWipe
    case dressBlocked

    var message: String {
        switch self {
        case .dryWipe: String(localized: "这里没有泡沫 —— 先用 PA 壶打正洗泡沫，干擦会划伤车漆")
        case .dressBlocked: String(localized: "轮胎还脏或有泡沫 —— 先清洁并冲净再上光")
        }
    }
}

// MARK: - Hardware keyboard

enum GameKey: Equatable {
    case item(WashItemID)
    case view(QuickViewID)
    case showcase
    case escape

    init?(input: String) {
        let lower = input.lowercased()
        if lower == "p" { self = .showcase; return }
        if lower == "\u{1B}" || lower == "escape" { self = .escape; return }
        if lower.count == 1, let character = lower.first {
            if let item = WashItemID.allCases.first(where: { $0.hotkey == character }) {
                self = .item(item)
                return
            }
            if character != "-", let view = QuickViewID.allCases.first(where: { $0.hotkey == character }) {
                self = .view(view)
                return
            }
            if character == "-" {
                self = .item(.wax)
                return
            }
        }
        return nil
    }
}
