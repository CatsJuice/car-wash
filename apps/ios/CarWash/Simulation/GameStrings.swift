import Foundation

/// Every player-facing string of the web game, keyed by an English id.
/// `zh` is copied verbatim from the web source; `en` is a draft for the copywriter.
/// Emphasis is kept as `<b>…</b>` exactly like the web (`GameText.runs` splits it for display).
public enum GameText: String, CaseIterable, Sendable {
    // items (toolbar labels)
    case itemIron, itemTire, itemPre, itemShampoo, itemShine, itemGun, itemMitt, itemTBrush, itemBlower, itemTowel, itemWax
    case toolbarChemicals, toolbarTools
    // loadout titles and tips
    case titleIron, tipIron, titleTire, tipTire, titlePre, tipPre, titleShampoo, tipShampoo, titleGun, tipGun
    case titleMitt, tipMitt, titleTBrush, tipTBrush, titleBlower, tipBlower, titleTowel, tipTowel, titleWax, tipWax
    // steps
    case stepRimName, stepRimDesc, stepTireName, stepTireDesc, stepPreName, stepPreDesc
    case stepMainName, stepMainDesc, stepDryName, stepDryDesc, stepShineName, stepShineDesc
    case stepsHeader, allDone, foldTooltip
    // toasts
    case toastMittNoFoam, toastDressBlocked, toastHudHidden, toastHudShown
    // result
    case resultTitle, resultSwirls, resultClean, resultScore, resultTime, resultScratch, resultAdmire, resultAgain
    // panel buttons
    case buttonGarage, buttonReset, soundOn, soundOff
    // loading
    case loadingTitle, loadingModel, loadingCar, loadingScan, loadingFailed, loadingFallback
    // views
    case viewOverview, viewWheelFL, viewWheelFR, viewWheelRL, viewWheelRR, viewHood, viewRoof, viewLeft, viewRight, viewFront, viewBack
    case viewsLabel, showcaseButton, showcaseTooltip, showcaseExit, showcaseExitTooltip
    case help
    case pageTitle

    public var zh: String { Self.table[self]!.0 }
    public var en: String { Self.table[self]!.1 }

    public func text(_ language: GameLanguage) -> String { language == .zh ? zh : en }

    /// Fills `{0}`, `{1}` … placeholders.
    public func format(_ language: GameLanguage, _ args: String...) -> String {
        var s = text(language)
        for (i, a) in args.enumerated() { s = s.replacingOccurrences(of: "{\(i)}", with: a) }
        return s
    }

    /// Splits `<b>…</b>` markup into (text, emphasised) runs.
    public static func runs(_ s: String) -> [(String, Bool)] {
        var out: [(String, Bool)] = []
        var rest = Substring(s)
        while let open = rest.range(of: "<b>") {
            if open.lowerBound > rest.startIndex { out.append((String(rest[rest.startIndex..<open.lowerBound]), false)) }
            let after = rest[open.upperBound...]
            if let close = after.range(of: "</b>") {
                out.append((String(after[after.startIndex..<close.lowerBound]), true))
                rest = after[close.upperBound...]
            } else {
                out.append((String(after), true)); rest = ""
            }
        }
        if !rest.isEmpty { out.append((String(rest), false)) }
        return out
    }

    static let table: [GameText: (String, String)] = [
        .itemIron: ("除锈剂", "Iron Remover"),
        .itemTire: ("轮胎清洁剂", "Tyre Cleaner"),
        .itemPre: ("预洗液", "Pre-Wash"),
        .itemShampoo: ("正洗液", "Shampoo"),
        .itemShine: ("轮胎上光剂", "Tyre Shine"),
        .itemGun: ("水枪", "Pressure Washer"),
        .itemMitt: ("洗车手套", "Wash Mitt"),
        .itemTBrush: ("轮胎刷", "Tyre Brush"),
        .itemBlower: ("大风枪", "Air Blower"),
        .itemTowel: ("大毛巾", "Drying Towel"),
        .itemWax: ("上蜡刷", "Dressing Brush"),
        .toolbarChemicals: ("药剂", "Chemicals"),
        .toolbarTools: ("工具", "Tools"),

        .titleIron: ("喷壶 · 除锈剂", "Spray Bottle · Iron Remover"),
        .tipIron: ("贴近<b>轮毂</b>一下一下喷。药剂要十几秒才和铁粉反应，慢慢渗出<b>深红色锈水</b>往下流，然后用水枪冲净。",
                   "Get close to the <b>wheel</b> and spray in short pumps. It takes a dozen seconds to react with the iron dust and slowly bleed <b>deep red</b> as it runs down. Then rinse it off with the pressure washer."),
        .titleTire: ("喷壶 · 轮胎清洁剂", "Spray Bottle · Tyre Cleaner"),
        .tipTire: ("对着<b>胎壁</b>一下一下喷出泡沫，然后换<b>轮胎刷</b>来回刷。",
                   "Pump foam onto the <b>sidewall</b>, then switch to the <b>tyre brush</b> and scrub back and forth."),
        .titlePre: ("水枪 + PA 壶 · 预洗液", "Washer + Foam Cannon · Pre-Wash"),
        .tipPre: ("全车覆盖一层预洗泡沫，等它裹着泥沙往下流，再<b>用清水冲掉</b>。",
                  "Cover the whole car in pre-wash foam, let it carry the grit down, then <b>rinse it off with clean water</b>."),
        .titleShampoo: ("水枪 + PA 壶 · 正洗液", "Washer + Foam Cannon · Shampoo"),
        .tipShampoo: ("打满厚泡沫，趁它还没流光，用<b>洗车手套</b>从上到下来回搓。",
                      "Lay down thick foam and, before it runs off, work the <b>wash mitt</b> back and forth from top to bottom."),
        .titleGun: ("高压水枪 · 清水", "Pressure Washer · Clean Water"),
        .tipGun: ("扇形高压水刀：从上往下冲，泡沫、泥沙和药剂会被水带着流到地上。",
                  "A flat high-pressure fan: rinse from the top down and the water carries foam, grit and chemicals to the floor."),
        .titleMitt: ("洗车手套", "Wash Mitt"),
        .tipMitt: ("在<b>有泡沫</b>的漆面上<b>来回搓</b>，手套会把泡沫连同污垢一起带走；没预洗就擦会带着泥沙划伤车漆。",
                   "<b>Scrub back and forth</b> on paint that <b>has foam</b>; the mitt lifts the foam and the dirt with it. Wiping before the pre-wash drags grit across the paint and scratches it."),
        .titleTBrush: ("轮胎刷", "Tyre Brush"),
        .tipTBrush: ("来回刷有泡沫的<b>轮胎</b>，泡沫<b>变黄</b>说明脏污被带出来了，然后冲净。",
                     "Scrub the foamy <b>tyre</b> back and forth. When the foam <b>turns brown</b> the grime is coming out. Then rinse."),
        .titleBlower: ("大风枪", "Air Blower"),
        .tipBlower: ("水珠会被风<b>推着在漆面上跑</b>：顺着一个方向把它们赶到车身边缘或缝隙才算吹掉。",
                     "The air <b>chases the beads across the paint</b>: herd them one way to an edge or a panel gap to blow them off."),
        .titleTowel: ("大毛巾", "Drying Towel"),
        .tipTowel: ("平铺拖动收水，一遍带走残留水珠。", "Lay it flat and drag it to pick up the last beads of water in one pass."),
        .titleWax: ("上蜡刷 · 轮胎上光剂", "Dressing Brush · Tyre Shine"),
        .tipWax: ("在<b>洗净吹干</b>的轮胎胎壁上均匀涂抹，黑亮如新。",
                  "Spread it evenly over <b>clean, dry</b> sidewalls for a deep black finish."),

        .stepRimName: ("轮毂除锈", "Wheel Decon"),
        .stepRimDesc: ("点喷除锈剂 → 等渗出锈水 → 冲净", "Spray iron remover → wait for it to bleed → rinse"),
        .stepTireName: ("轮胎清洁", "Tyre Clean"),
        .stepTireDesc: ("轮胎清洁剂 → 轮胎刷 → 冲净", "Tyre cleaner → tyre brush → rinse"),
        .stepPreName: ("预洗", "Pre-Wash"),
        .stepPreDesc: ("PA 壶喷预洗液 → 清水冲掉泥沙", "Foam cannon pre-wash → rinse the grit off"),
        .stepMainName: ("正洗", "Contact Wash"),
        .stepMainDesc: ("正洗泡沫 → 手套搓洗 → 冲净", "Shampoo foam → mitt wash → rinse"),
        .stepDryName: ("收水", "Drying"),
        .stepDryDesc: ("大风枪赶水 + 大毛巾擦干", "Air blower + drying towel"),
        .stepShineName: ("轮胎上光", "Tyre Shine"),
        .stepShineDesc: ("上蜡刷蘸上光剂涂抹胎壁", "Brush tyre shine onto the sidewalls"),
        .stepsHeader: ("精洗流程", "Detailing Steps"),
        .allDone: ("全部完成 ✓", "All done ✓"),
        .foldTooltip: ("收起 / 展开", "Collapse / Expand"),

        .toastMittNoFoam: ("这里没有泡沫 —— 先用 PA 壶打正洗泡沫，干擦会划伤车漆",
                           "No foam here — foam it with shampoo first; wiping dry scratches the paint"),
        .toastDressBlocked: ("轮胎还脏或有泡沫 —— 先清洁并冲净再上光",
                             "The tyre is still dirty or foamy — clean and rinse it before dressing"),
        .toastHudHidden: ("界面已隐藏 · 再按 Ctrl / Alt 显示", "Interface hidden · tap again to show it"),
        .toastHudShown: ("界面已显示", "Interface shown"),

        .resultTitle: ("交车！", "Ready for Pickup!"),
        .resultSwirls: ("洗干净了，不过带着泥沙擦车留下了一些太阳纹。", "It's clean, but wiping with grit on the paint left some swirl marks."),
        .resultClean: ("漆面通透，胎壁黑亮，可以交车了。", "Crystal-clear paint, deep black tyres — ready to hand back."),
        .resultScore: ("评分", "Score"),
        .resultTime: ("用时", "Time"),
        .resultScratch: ("划痕风险", "Scratch Risk"),
        .resultAdmire: ("继续欣赏", "Keep Admiring"),
        .resultAgain: ("再洗一台", "Wash Another"),

        .buttonGarage: ("车库", "Garage"),
        .buttonReset: ("重新弄脏", "Make It Dirty Again"),
        .soundOn: ("声音：开", "Sound: On"),
        .soundOff: ("声音：关", "Sound: Off"),

        .loadingTitle: ("精洗工位准备中", "Preparing the Detailing Bay"),
        .loadingModel: ("载入车辆模型…", "Loading car model…"),
        .loadingCar: ("载入车辆：{0}…", "Loading car: {0}…"),
        .loadingScan: ("布置工位、扫描车身…", "Setting up the bay, scanning the body…"),
        .loadingFailed: ("加载失败：{0}", "Failed to load: {0}"),
        .loadingFallback: ("换回默认车辆", "Switch Back to the Default Car"),

        .viewOverview: ("全车", "Whole Car"),
        .viewWheelFL: ("左前轮", "Front Left Wheel"),
        .viewWheelFR: ("右前轮", "Front Right Wheel"),
        .viewWheelRL: ("左后轮", "Rear Left Wheel"),
        .viewWheelRR: ("右后轮", "Rear Right Wheel"),
        .viewHood: ("机盖", "Hood"),
        .viewRoof: ("车顶", "Roof"),
        .viewLeft: ("左侧", "Left Side"),
        .viewRight: ("右侧", "Right Side"),
        .viewFront: ("车头", "Front"),
        .viewBack: ("车尾", "Rear"),
        .viewsLabel: ("快速视角", "Quick Views"),
        .showcaseButton: ("欣赏模式", "Showcase"),
        .showcaseTooltip: ("欣赏模式（P）：自动运镜，Esc 退出", "Showcase (P): automatic camera, Esc to exit"),
        .showcaseExit: ("退出欣赏", "Exit Showcase"),
        .showcaseExitTooltip: ("退出欣赏模式（Esc）", "Exit showcase mode (Esc)"),
        .help: ("左键：使用工具（喷壶一下一下点）　·　空白处拖动：环视　·　右键拖动 / WASD：平移　·　滚轮：远近　·　右上角 / Z–/：快速视角　·　P：欣赏模式　·　Ctrl / Alt：隐藏界面　·　数字键 / 点药剂墙：切换",
                "Tap or drag on the car: use the tool (tap spray bottles once per squirt) · Drag elsewhere: look around · Two fingers: pan · Pinch: zoom · Quick views: top right · Tap the chemical wall: switch"),
        .pageTitle: ("精洗模拟 · Car Wash", "Car Wash · Detailing Simulator"),
    ]
}

public enum GameLanguage: String, Sendable { case zh, en }
