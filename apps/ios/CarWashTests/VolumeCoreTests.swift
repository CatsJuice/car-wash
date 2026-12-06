import Foundation
import simd
import Testing
@testable import CarWash

/// Uint8Clamped semantics, the LCG, grid sizing, the exterior scan and the byte volumes.
struct VolumeCoreTests {
    @Test func clampMatchesUint8ClampedArray() {
        #expect(clampU8(.nan) == 0)
        #expect(clampU8(-3) == 0)
        #expect(clampU8(300) == 255)
        #expect(clampU8(255) == 255)
        // round half to even, like a Uint8ClampedArray store
        #expect(clampU8(0.5) == 0)
        #expect(clampU8(1.5) == 2)
        #expect(clampU8(2.5) == 2)
        #expect(clampU8(3.5) == 4)
        #expect(clampU8(254.5) == 254)
        #expect(clampU8(254.6) == 255)
        #expect(clampU8(10.49) == 10)
    }

    @Test func jsRoundTiesTowardsPositiveInfinity() {
        #expect(jsRound(2.5) == 3)
        #expect(jsRound(-2.5) == -2)
        #expect(jsRound(-0.5) == 0)
        #expect(jsRound(0.49) == 0)
    }

    @Test func lcgMatchesTheWebSequence() {
        var r = WashLCG(seed: 12345)
        // s = s·1664525 + 1013904223 mod 2³², value = s / 2³² (computed independently)
        #expect(r.next() == 87628868.0 / 4294967296.0)
        #expect(r.next() == 71072467.0 / 4294967296.0)
        #expect(r.next() == 2332836374.0 / 4294967296.0)
    }

    @Test func simRandomIsSeedable() {
        var a = SimRandom(seed: 7), b = SimRandom(seed: 7), c = SimRandom(seed: 8)
        let xa = (0..<5).map { _ in a.next() }, xb = (0..<5).map { _ in b.next() }, xc = (0..<5).map { _ in c.next() }
        #expect(xa == xb)
        #expect(xa != xc)
        #expect(xa.allSatisfy { $0 >= 0 && $0 < 1 })
    }

    @Test func gridCoversTheCarWithAMarginAndSmallCells() {
        let g = TestCar.geometry.grid
        #expect(abs(g.min.x - (-0.72 - 0.12)) < 1e-6)
        #expect(abs(g.size.y - (0.85 + 0.24)) < 1e-6)
        #expect(g.nx == Int((g.size.x / 0.033).rounded(.up)))
        #expect(g.nz == Int((g.size.z / 0.033).rounded(.up)))
        #expect(g.vx <= 0.033 && g.vy <= 0.033 && g.vz <= 0.033)
        let i = g.index(3, 4, 5)
        let c = g.coords(i)
        #expect(c.x == 3 && c.y == 4 && c.z == 5)
        #expect(g.voxel(at: g.center(i)) == i)
        #expect(g.voxel(at: Vec3(10, 0, 0)) == nil)
    }

    @Test func scanFindsBodyRimsAndTyres() {
        let geo = TestCar.geometry
        #expect(geo.surfBody.count > 1000)
        #expect(geo.surfRim.count > 20)
        #expect(geo.surfTire.count > 20)
        for i in geo.surfRim { #expect(geo.kind[Int(i)] == CarPartKind.rim.rawValue) }
        // surface voxels are part of the shell; the shell is wider than the surface
        let surf = geo.surfBody.count + geo.surfRim.count + geo.surfTire.count
        #expect(geo.surfBody.allSatisfy { geo.shell[Int($0)] != 0 })
        #expect(geo.order.count > surf)
        // nothing below the body is ever seen (no upward rays): no surface voxel at the body's underside centre
        let g = geo.grid
        let under = g.voxel(at: Vec3(0, 0.24, 0))!
        #expect(!geo.surfBody.contains(Int32(under)))
        // the roof drains nowhere (flat, facing up), the sides drain downhill
        let roof = g.voxel(at: Vec3(0, 0.855, 0))!
        #expect(geo.shell[roof] != 0)
        #expect(geo.down[roof] == WashGeometry.stay)
        let side = g.voxel(at: Vec3(0.605, 0.6, 0))!
        let t = Int(geo.down[side])
        #expect(t >= 0)
        if t >= 0 { #expect(g.coords(t).y < g.coords(side).y) }
    }

    @Test func scanIsDeterministic() async {
        let again = await WashGeometry.scan(car: TestCar.car, collider: TestCar.collider)
        #expect(again.kind == TestCar.geometry.kind)
        #expect(again.order == TestCar.geometry.order)
        #expect(again.down == TestCar.geometry.down)
        #expect(again.normals == TestCar.geometry.normals)
    }

    @Test func volumesUseTheWebLayoutAndReportDirtySlabs() {
        let v = TestCar.volume()
        let g = v.grid
        v.withVolumeBytes { a, b in
            #expect(a.count == g.nx * g.ny * g.nz * 4)
            #expect(b.count == a.count)
        }
        #expect(v.takeDirtySlabs() == 0..<g.nz)   // reset uploads everything
        #expect(v.takeDirtySlabs() == nil)
        // initial dirt: paint film 0.26…0.58, rims ≥ 0.88, tyres ≥ 0.8
        for i in TestCar.geometry.surfRim { #expect(v.byte1(Int(i), 0) >= 224) }
        for i in TestCar.geometry.surfTire { #expect(v.byte1(Int(i), 0) >= 204) }
        #expect(v.initial.body.dirt > 0.26 && v.initial.body.dirt < 1)
        #expect(v.initial.body.foam == 0 && v.initial.body.wet == 0)
        // a local edit marks only nearby slabs (±2 z slices around the touched range)
        let p = Vec3(0.605, 0.6, 0)
        v.apply(at: p, radius: 0.05, mode: .water, strength: 0.5)
        let r = v.takeDirtySlabs()!
        let z = g.coords(g.voxel(at: p)!).z
        #expect(r.contains(z))
        #expect(r.count < 10)
    }

    @Test func sameSeedSameInputsSameBytes() {
        func run() -> [UInt8] {
            let v = TestCar.volume(seed: 99)
            TestCar.coverBody(v, .shampoo, strength: 0.4)
            TestCar.coverBody(v, .water, strength: 0.5)
            TestCar.run(v, seconds: 2)
            return v.withVolumeBytes { a, b in Array(a) + Array(b) }
        }
        #expect(run() == run())
    }
}
