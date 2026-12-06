import Foundation
import simd
import Testing
@testable import CarWash

/// The 30 Hz flow: water runs downhill, drips leave from lower edges, iron remover reacts and rinses off.
struct FlowTests {
    /// Mean height (voxel y) of the water on the shell, weighted by the water byte.
    static func waterHeight(_ v: WashVolume) -> Double {
        var s = 0.0, w = 0.0
        for o in TestCar.geometry.order {
            let i = Int(o), b = Double(v.byte1(i, 2))
            if b > 0 { s += b * Double(v.grid.coords(i).y); w += b }
        }
        return w > 0 ? s / w : 0
    }

    @Test func waterMovesDownTheSide() {
        let v = TestCar.volume()
        let top = Vec3(0.605, 0.78, 0)
        v.apply(at: top, radius: 0.06, mode: .water, strength: 0.5)
        let h0 = Self.waterHeight(v)
        let lowIndex = v.grid.voxel(at: Vec3(0.605, 0.35, 0))!
        let lowBefore = v.byte1(lowIndex, 2)
        TestCar.run(v, seconds: 1.5)
        #expect(Self.waterHeight(v) < h0)
        // some of it reached lower on the same side
        var below = 0
        for o in TestCar.geometry.order {
            let i = Int(o), c = v.grid.center(i)
            if c.x > 0.55 && c.y < 0.6 && abs(c.z) < 0.15 && v.byte1(i, 2) > 0 { below += 1 }
        }
        #expect(below > 0)
        #expect(v.byte1(lowIndex, 2) >= lowBefore)
    }

    @Test func standingWaterOnTheRoofOnlyEvaporatesSlowly() {
        let v = TestCar.volume()
        let roof = v.grid.voxel(at: Vec3(0, 0.855, 0))!
        v.setTex1(roof, 2, 200)
        v.step()
        #expect(v.byte1(roof, 2) == 198)   // STAY voxel above 120: −2 per step, never moves
    }

    @Test func dripsLeaveFromLowerEdges() {
        let v = TestCar.volume()
        for p in TestCar.bodyPatches where p.y < 0.5 { v.apply(at: p, radius: 0.16, mode: .water, strength: 0.6) }
        var drips: [DripEvent] = []
        for _ in 0..<60 { v.step(); drips += v.takeDrips() }
        let water = drips.filter { $0.kind == .water }
        #expect(!water.isEmpty)
        let g = v.grid
        for d in drips {
            #expect(v.down(at: d.voxel) == WashGeometry.fall)
            #expect(d.mass > 0)
            // drips come off the bottom half of the car, never the roof
            #expect(g.center(d.voxel).y < 0.6)
        }
        // with nothing wet there are no drips
        let dry = TestCar.volume()
        for _ in 0..<30 { dry.step() }
        #expect(dry.takeDrips().isEmpty)
    }

    @Test func foamCreepsAndDripsAsLather() {
        let v = TestCar.volume()
        for p in TestCar.bodyPatches where p.y < 0.5 { v.apply(at: p, radius: 0.16, mode: .shampoo, strength: 0.6) }
        var foam = 0
        for _ in 0..<300 { v.step(); foam += v.takeDrips().filter { $0.kind == .foam }.count }
        #expect(foam > 0)
    }

    @Test func foamSlowlyDecaysEveryNinetySteps() {
        let v = TestCar.volume()
        let roof = v.grid.voxel(at: Vec3(0, 0.855, 0))!
        v.setTex1(roof, 1, 50)
        for _ in 0..<89 { v.step() }
        #expect(v.byte1(roof, 1) == 50)
        v.step()
        #expect(v.byte1(roof, 1) == 49)
    }

    @Test func ironRemoverTurnsRedOnRimsAfterADelayThenRinsesOff() {
        let v = TestCar.volume()
        let rims = TestCar.geometry.surfRim
        TestCar.coverWheels(v, .iron, strength: 0.62)
        let liquid = TestCar.mean(v, rims, tex: 2, channel: 0)
        #expect(liquid > 50)
        #expect(TestCar.mean(v, rims, tex: 2, channel: 1) == 0)
        TestCar.run(v, seconds: 0.2)
        let early = TestCar.mean(v, rims, tex: 2, channel: 1)
        TestCar.run(v, seconds: 8)
        let late = TestCar.mean(v, rims, tex: 2, channel: 1)
        #expect(early < 3)       // the reaction needs time
        #expect(late > early + 5)
        // the reaction also eats brake dust
        #expect(TestCar.mean(v, rims, tex: 1, channel: 0) < v.initial.rim.dirt * 255)
        // the paint does not redden
        #expect(TestCar.mean(v, TestCar.geometry.surfBody, tex: 2, channel: 1) < 1)

        for _ in 0..<4 { TestCar.coverWheels(v, .water, strength: 0.5); TestCar.run(v, seconds: 0.3) }
        #expect(TestCar.mean(v, rims, tex: 2, channel: 0) < 2)
        // visible red goes with the liquid: the shader only draws red where iron > 0.008 (≈ 2/255); like wash.js,
        // a voxel rinsed straight to 0 liquid is skipped by the step and keeps a stale (invisible) red byte
        var visible = 0.0
        for i in rims where v.byte2(Int(i), 0) > 2 { visible += Double(v.byte2(Int(i), 1)) }
        #expect(visible / Double(rims.count) < late * 0.5, "visible \(visible / Double(rims.count)) late \(late)")
    }

    @Test func ironRunoffDripsRed() {
        let v = TestCar.volume()
        TestCar.coverWheels(v, .iron, strength: 1.0)
        var iron: [DripEvent] = []
        for _ in 0..<600 { v.step(); iron += v.takeDrips().filter { $0.kind == .iron } }
        #expect(!iron.isEmpty)
        #expect(iron.contains { $0.red > 0 })
    }

    @Test func updateRunsFixedStepsAndCapsCatchUp() {
        let v = TestCar.volume()
        v.update(dt: 1.0 / 60)
        #expect(v.stepCount == 0)
        v.update(dt: 1.0 / 60 + 1e-9)
        #expect(v.stepCount == 1)
        v.update(dt: 5)           // a long stall runs at most two steps
        #expect(v.stepCount == 3)
    }

    @Test func dryingAndBlowing() {
        let v = TestCar.volume()
        let p = Vec3(0.605, 0.6, 0), i = v.grid.voxel(at: p)!
        v.apply(at: p, radius: 0.1, mode: .water, strength: 0.5)
        #expect(v.byte1(i, 2) > 200)
        v.apply(at: p, radius: 0.1, mode: .blow, strength: 0.5)
        #expect(v.byte1(i, 2) < 200)
        v.apply(at: p, radius: 0.1, mode: .towel, strength: 0.5)
        #expect(v.byte1(i, 2) == 0)
        // a settled bead soaks back in, up to 110
        v.wet(at: p, amount: 500)
        #expect(v.byte1(i, 2) == 110)
        #expect(abs(v.wetAt(p) - 110.0 / 255) < 1e-9)
    }
}
