import Foundation

/// Toolbar items, in toolbar order (main.js ITEMS). Hotkeys 1…9, 0, -.
public enum ItemID: String, CaseIterable, Sendable {
    case iron, tire, pre, shampoo, shine, gun, mitt, tbrush, blower, towel, wax

    public var isChemical: Bool { switch self { case .iron, .tire, .pre, .shampoo, .shine: return true; default: return false } }
    public var label: GameText {
        switch self {
        case .iron: return .itemIron
        case .tire: return .itemTire
        case .pre: return .itemPre
        case .shampoo: return .itemShampoo
        case .shine: return .itemShine
        case .gun: return .itemGun
        case .mitt: return .itemMitt
        case .tbrush: return .itemTBrush
        case .blower: return .itemBlower
        case .towel: return .itemTowel
        case .wax: return .itemWax
        }
    }
    public var icon: String {
        switch self {
        case .iron: return "🧪"
        case .tire: return "🫧"
        case .pre: return "💧"
        case .shampoo: return "🧴"
        case .shine: return "✨"
        case .gun: return "🔫"
        case .mitt: return "🧤"
        case .tbrush: return "🪥"
        case .blower: return "💨"
        case .towel: return "🧻"
        case .wax: return "🖌️"
        }
    }
    public var hotkey: String {
        let i = ItemID.allCases.firstIndex(of: self)!
        return i < 9 ? String(i + 1) : (i == 9 ? "0" : "-")
    }
    /// The loadout picked when this item is selected (`shine` and `wax` share one).
    public var loadout: Loadout { Loadout.of(self) }
}

/// The held-tool model a loadout shows (main.js `models`).
public enum ToolModel: String, Sendable, CaseIterable {
    case gun, bottleIron, bottleTire, blower, mitt, towel, tbrush, wax
    public var isSpray: Bool { self == .gun || self == .bottleIron || self == .bottleTire || self == .blower }
}

public enum ToolType: Sendable { case spray, contact }
public enum SprayFX: Sendable { case mist, foamSpray, foam, water, air, none }
public enum SoundName: String, Sendable, CaseIterable { case water, foam, mist, air, scrub, wipe }

/// main.js LOADOUTS (exact values).
public struct Loadout: Sendable, Equatable {
    public var id: ItemID
    public var model: ToolModel
    /// gun only: which PA pot is mounted ('pre' / 'shampoo'), nil = plain water
    public var foamPot: ItemID?
    public var type: ToolType
    public var pump: Bool
    public var mode: WashMode
    public var radius: Double
    /// pump: single dose; others: rate per second
    public var dose: Double
    public var rate: Double
    public var fx: SprayFX
    public var tint: SIMD3<Float>
    public var sound: SoundName?
    public var standoff: Double, reach: Double, side: Double, drop: Double
    public var active: [ItemID]
    public var title: GameText
    public var tip: GameText

    public static func of(_ id: ItemID) -> Loadout {
        switch id {
        case .iron:
            return Loadout(id: .iron, model: .bottleIron, foamPot: nil, type: .spray, pump: true, mode: .iron, radius: 0.15, dose: 0.62, rate: 0,
                           fx: .mist, tint: SIMD3(0.96, 0.93, 0.88), sound: nil, standoff: 0.26, reach: 0.09, side: 0.14, drop: 0.07,
                           active: [.iron], title: .titleIron, tip: .tipIron)
        case .tire:
            return Loadout(id: .tire, model: .bottleTire, foamPot: nil, type: .spray, pump: true, mode: .tireClean, radius: 0.14, dose: 0.55, rate: 0,
                           fx: .foamSpray, tint: SIMD3(1, 1, 1), sound: nil, standoff: 0.26, reach: 0.09, side: 0.14, drop: 0.07,
                           active: [.tire], title: .titleTire, tip: .tipTire)
        case .pre:
            return Loadout(id: .pre, model: .gun, foamPot: .pre, type: .spray, pump: false, mode: .pre, radius: 0.16, dose: 0, rate: 2.0,
                           fx: .foam, tint: SIMD3(1, 1, 1), sound: .foam, standoff: 0.85, reach: 0.57, side: 0.42, drop: 0.24,
                           active: [.pre, .gun], title: .titlePre, tip: .tipPre)
        case .shampoo:
            return Loadout(id: .shampoo, model: .gun, foamPot: .shampoo, type: .spray, pump: false, mode: .shampoo, radius: 0.16, dose: 0, rate: 2.0,
                           fx: .foam, tint: SIMD3(1, 1, 1), sound: .foam, standoff: 0.85, reach: 0.57, side: 0.42, drop: 0.24,
                           active: [.shampoo, .gun], title: .titleShampoo, tip: .tipShampoo)
        case .gun:
            return Loadout(id: .gun, model: .gun, foamPot: nil, type: .spray, pump: false, mode: .water, radius: 0.078, dose: 0, rate: 2.6,
                           fx: .water, tint: SIMD3(1, 1, 1), sound: .water, standoff: 0.65, reach: 0.5, side: 0.42, drop: 0.24,
                           active: [.gun], title: .titleGun, tip: .tipGun)
        case .mitt:
            return Loadout(id: .mitt, model: .mitt, foamPot: nil, type: .contact, pump: false, mode: .mitt, radius: 0.17, dose: 0, rate: 2.4,
                           fx: .none, tint: SIMD3(1, 1, 1), sound: .scrub, standoff: 0, reach: 0, side: 0, drop: 0,
                           active: [.mitt], title: .titleMitt, tip: .tipMitt)
        case .tbrush:
            return Loadout(id: .tbrush, model: .tbrush, foamPot: nil, type: .contact, pump: false, mode: .tbrush, radius: 0.1, dose: 0, rate: 2.6,
                           fx: .none, tint: SIMD3(1, 1, 1), sound: .scrub, standoff: 0, reach: 0, side: 0, drop: 0,
                           active: [.tbrush], title: .titleTBrush, tip: .tipTBrush)
        case .blower:
            return Loadout(id: .blower, model: .blower, foamPot: nil, type: .spray, pump: false, mode: .blow, radius: 0.26, dose: 0, rate: 1.5,
                           fx: .air, tint: SIMD3(1, 1, 1), sound: .air, standoff: 0.4, reach: 0.44, side: 0.26, drop: 0.16,
                           active: [.blower], title: .titleBlower, tip: .tipBlower)
        case .towel:
            return Loadout(id: .towel, model: .towel, foamPot: nil, type: .contact, pump: false, mode: .towel, radius: 0.3, dose: 0, rate: 2.0,
                           fx: .none, tint: SIMD3(1, 1, 1), sound: .wipe, standoff: 0, reach: 0, side: 0, drop: 0,
                           active: [.towel], title: .titleTowel, tip: .tipTowel)
        case .wax, .shine:
            return Loadout(id: .wax, model: .wax, foamPot: nil, type: .contact, pump: false, mode: .dress, radius: 0.1, dose: 0, rate: 2.4,
                           fx: .none, tint: SIMD3(1, 1, 1), sound: .wipe, standoff: 0, reach: 0, side: 0, drop: 0,
                           active: [.wax, .shine], title: .titleWax, tip: .tipWax)
        }
    }
}

public enum WashStepKey: String, CaseIterable, Sendable { case rim, tire, pre, main, dry, shine }

/// main.js STEPS.
public struct WashStepSpec: Sendable {
    public var key: WashStepKey
    public var name: GameText
    public var desc: GameText
    public var use: [ItemID]
    public static let all: [WashStepSpec] = [
        WashStepSpec(key: .rim, name: .stepRimName, desc: .stepRimDesc, use: [.iron, .gun]),
        WashStepSpec(key: .tire, name: .stepTireName, desc: .stepTireDesc, use: [.tire, .tbrush, .gun]),
        WashStepSpec(key: .pre, name: .stepPreName, desc: .stepPreDesc, use: [.pre, .gun]),
        WashStepSpec(key: .main, name: .stepMainName, desc: .stepMainDesc, use: [.shampoo, .mitt, .gun]),
        WashStepSpec(key: .dry, name: .stepDryName, desc: .stepDryDesc, use: [.blower, .towel]),
        WashStepSpec(key: .shine, name: .stepShineName, desc: .stepShineDesc, use: [.shine, .wax]),
    ]
}
