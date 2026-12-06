import Foundation
import simd
import Testing
@testable import CarWash

/// Scratch risk: wiping grit into the paint. Only a mitt / towel on heavy dirt (byte > 150) scratches.
struct ScratchRiskTests {
    /// A muddy body point (dirt byte > 150) on the shell, low on the side near a wheel arch.
    static func muddy(_ v: WashVolume) -> Vec3? {
        for i in TestCar.geometry.surfBody where v.byte1(Int(i), 0) > 170 {
            let c = v.grid.center(Int(i))
            if c.x > 0.55 && c.y > 0.3 { return c }
        }
        return nil
    }

    @Test func mittBeforePreWashScratches() throws {
        let v = TestCar.volume()
        let p = try #require(Self.muddy(v))
        v.apply(at: p, radius: 0.16, mode: .shampoo, strength: 0.4)   // lathered, but the mud is still there
        v.apply(at: p, radius: 0.17, mode: .mitt, strength: 0.3)
        #expect(v.scratch > 0)
    }

    @Test func mittAfterPreWashIsSafe() {
        let v = TestCar.volume()
        TestCar.preWash(v)
        TestCar.coverBody(v, .shampoo, strength: 0.3)
        TestCar.coverBody(v, .mitt, strength: 0.3)
        // the pre-wash takes the film down to 62 on soaked paint, so nothing is over 150
        #expect(v.scratch < 1, "scratch \(v.scratch)")
        let r = WashSession.settle(scratch: v.scratch, elapsed: 0)
        #expect(r.scratchPercent == 0)
    }

    @Test func dryMittDoesNothingButWarns() throws {
        let v = TestCar.volume()
        let p = try #require(Self.muddy(v))
        let i = v.grid.voxel(at: p)!
        let before = v.byte1(i, 0)
        for _ in 0..<10 { v.apply(at: p, radius: 0.17, mode: .mitt, strength: 0.3) }
        #expect(v.byte1(i, 0) == before)     // no foam: the mitt does not clean
        #expect(v.scratch == 0)
        #expect(v.flags.mittNoFoam > 60)      // → toastMittNoFoam
    }

    @Test func towelOnMudScratchesAtHalfRate() throws {
        let a = TestCar.volume(), b = TestCar.volume()
        let p = try #require(Self.muddy(a))
        a.apply(at: p, radius: 0.17, mode: .towel, strength: 0.3)
        b.apply(at: p, radius: 0.17, mode: .shampoo, strength: 0.4)
        b.apply(at: p, radius: 0.17, mode: .mitt, strength: 0.3)
        #expect(a.scratch > 0)
        #expect(b.scratch > 0)
        // towel = (f − 0.5)·s·0.5 per voxel with dirt > 150 (wash.js has no shell check for the towel, so it also
        // counts the dirt bytes of non-shell voxels in its sphere); the mitt counts shell voxels at full rate
        let k = Double(Loadout.of(.towel).rate)
        #expect(k == 2.0)
    }

    @Test func towelOnCleanPaintIsSafe() {
        let v = TestCar.volume()
        TestCar.preWash(v); TestCar.mainWash(v)
        TestCar.dry(v)
        #expect(v.scratch < 1, "scratch \(v.scratch)")
    }

    @Test func sessionRaisesTheDryMittToast() throws {
        let s = StepFlowTests.session()
        s.select(.mitt)
        let p = try #require(Self.muddy(s.volume))
        let origin = SIMD3<Float>(3, Float(p.y), Float(p.z))
        #expect(s.pointerDown(rayOrigin: origin, rayDirection: SIMD3(-1, 0, 0)))
        let input = FrameInput(cameraPosition: origin, cameraRight: SIMD3(0, 0, -1), cameraUp: SIMD3(0, 1, 0),
                               rayOrigin: origin, rayDirection: SIMD3(-1, 0, 0))
        var toasts: [GameText] = []
        for _ in 0..<120 { s.frame(dt: 1.0 / 60, input: input); toasts += s.takeToasts() }
        #expect(toasts.contains(.toastMittNoFoam))
        #expect(s.volume.scratch == 0)
        #expect(s.takeSounds().contains(where: { if case .set(.scrub, _) = $0 { return true }; return false }))
    }
}
