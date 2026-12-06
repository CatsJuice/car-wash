import Foundation
import simd
import Testing
@testable import CarWash

/// The six-step flow: the right tools in the right order bring each step to 100 %, and the session settles.
struct StepFlowTests {
    static func session() -> WashSession {
        WashSession(car: TestCar.car, collider: TestCar.collider, geometry: TestCar.geometry, seed: 3, particleCapacity: 2000)
    }

    @Test func eachStepReachesFullWithTheRightSequence() {
        let v = TestCar.volume()
        let p0 = v.progress()
        #expect(p0.rim < 0.05 && p0.tire < 0.05 && p0.pre < 0.05 && p0.main < 0.05 && p0.dry == 0 && p0.shine == 0)

        TestCar.washRims(v)
        let p1 = v.progress()
        #expect(p1.rim >= 0.9, "rim \(p1.rim) dirt \(p1.raw.rim.dirt) iron \(p1.raw.rim.iron)")

        TestCar.washTyres(v)
        let p2 = v.progress()
        #expect(p2.tire >= 0.9, "tire \(p2.tire) dirt \(p2.raw.tire.dirt) foam \(p2.raw.tire.foam)")

        TestCar.preWash(v)
        let p3 = v.progress()
        #expect(p3.pre >= 0.9, "pre \(p3.pre) dirt \(p3.raw.body.dirt)")

        TestCar.mainWash(v)
        let p4 = v.progress()
        #expect(p4.main >= 0.9, "main \(p4.main) dirt \(p4.raw.body.dirt) foam \(p4.raw.body.foam)")
        #expect(p4.dry < 0.9, "still wet: \(p4.raw.body.wet)")

        TestCar.dry(v)
        let p5 = v.progress()
        #expect(p5.dry >= 0.9, "dry \(p5.dry) wet \(p5.raw.body.wet)")

        TestCar.dress(v)
        let p6 = v.progress()
        #expect(p6.shine >= 0.9, "shine \(p6.shine) chem \(p6.raw.tire.chem) foam \(p6.raw.tire.foam)")
        // earlier steps stay done
        #expect(p6.rim >= 0.9 && p6.tire >= 0.9 && p6.main >= 0.9 && p6.dry >= 0.9)
    }

    @Test func plainWaterCannotFinishThePreWash() {
        let v = TestCar.volume()
        for _ in 0..<4 { TestCar.coverBody(v, .water, strength: 0.6); TestCar.run(v, seconds: 0.3) }
        // without the pre-wash soak the paint film stops at 138 (0.54)
        #expect(v.progress().main < 0.05)
    }

    @Test func dressingIsBlockedOnADirtyTyre() {
        let v = TestCar.volume()
        TestCar.dress(v)
        #expect(v.progress().shine < 0.05)
        #expect(v.flags.dressBlocked > 40)
    }

    @Test func sessionTracksStepsAndSettles() {
        let s = Self.session()
        #expect(s.currentStep == 0)
        #expect(s.steps.count == 6)
        #expect(s.steps[0].current && !s.steps[1].current)
        #expect(s.headerText(.zh).hasPrefix("1/6 "))
        #expect(s.headerText(.zh).hasSuffix(" 0%"))
        #expect(s.suggestedItems == [.iron, .gun])
        #expect(!s.timerStarted && s.timerText == "00:00")

        // touching the car starts the timer and fires one pump of the spray bottle
        let hit = s.pointerDown(rayOrigin: SIMD3(3, 0.6, 0), rayDirection: SIMD3(-1, 0, 0))
        #expect(hit && s.timerStarted && s.using)
        #expect(s.takeSounds().contains(.pulse(.mist, duration: 0.2)))
        s.pointerUp()
        // a miss means orbit
        #expect(!s.pointerDown(rayOrigin: SIMD3(3, 3, 0), rayDirection: SIMD3(0, 1, 0)))

        let v = s.volume
        TestCar.washRims(v); TestCar.washTyres(v); TestCar.preWash(v); TestCar.mainWash(v); TestCar.dry(v); TestCar.dress(v)
        s.refreshProgressNow()
        #expect(s.currentStep == nil)
        #expect(s.steps.allSatisfy { $0.done && $0.percent == 100 })
        #expect(s.headerText(.zh) == "全部完成 ✓")
        #expect(s.finished)
        let r = try? #require(s.result)
        #expect(r?.scratchPercent == 0 && r?.score == 100)
        #expect(r?.comment == .resultClean)
        #expect(!s.resultVisible)                 // shows 0.9 s later
        for _ in 0..<60 { s.frame(dt: 1.0 / 60, input: nil) }
        #expect(s.resultVisible)
        s.keepAdmiring()
        #expect(!s.resultVisible && s.canUse)

        // wash another: re-dirty and start over
        s.restart()
        #expect(s.currentStep == 0 && !s.finished && s.result == nil && !s.timerStarted)
        #expect(s.activeItems == [.iron])
        #expect(s.volume.progress().rim < 0.05)
    }

    @Test func settlementFormula() {
        let a = WashSession.settle(scratch: 0, elapsed: 120)
        #expect(a.score == 100 && a.scratchPercent == 0 && a.comment == .resultClean)
        // scratch% = min(99, round(s·0.05)); score = max(60, round(100 − %·0.5 − max(0, t − 300)/12))
        let b = WashSession.settle(scratch: 300, elapsed: 420)
        #expect(b.scratchPercent == 15 && b.comment == .resultSwirls)
        #expect(b.score == 83)                    // 100 − 7.5 − 10 = 82.5 → 83
        let c = WashSession.settle(scratch: 1e6, elapsed: 9000)
        #expect(c.scratchPercent == 99 && c.score == 60)
        let d = WashSession.settle(scratch: 250, elapsed: 0)
        #expect(d.scratchPercent == 13 && d.comment == .resultSwirls)   // > 12 → swirl comment
        let e = WashSession.settle(scratch: 240, elapsed: 0)
        #expect(e.scratchPercent == 12 && e.comment == .resultClean)
        #expect(WashSession.clockText(65.9) == "01:05")
        #expect(WashSession.clockText(3599) == "59:59")
    }

    @Test func loadoutsMatchTheWebTable() {
        let gun = Loadout.of(.gun)
        #expect(gun.mode == .water && gun.radius == 0.078 && gun.rate == 2.6 && !gun.pump)
        let iron = Loadout.of(.iron)
        #expect(iron.pump && iron.dose == 0.62 && iron.radius == 0.15)
        #expect(Loadout.of(.tire).dose == 0.55 && Loadout.of(.tire).radius == 0.14)
        #expect(Loadout.of(.pre).foamPot == .pre && Loadout.of(.shampoo).foamPot == .shampoo)
        #expect(Loadout.of(.mitt).radius == 0.17 && Loadout.of(.towel).radius == 0.3)
        #expect(Loadout.of(.shine) == Loadout.of(.wax))
        #expect(ItemID.allCases.map(\.hotkey) == ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-"])
        #expect(ItemID.allCases.filter(\.isChemical).count == 5)
    }

    @Test func stringsAreCompleteInBothLanguages() {
        for t in GameText.allCases {
            #expect(!t.zh.isEmpty && !t.en.isEmpty, "\(t)")
        }
        #expect(GameText.resultClean.zh == "漆面通透，胎壁黑亮，可以交车了。")
        let runs = GameText.runs("先<b>喷</b>再冲")
        #expect(runs.count == 3 && runs[1].0 == "喷" && runs[1].1)
    }
}
