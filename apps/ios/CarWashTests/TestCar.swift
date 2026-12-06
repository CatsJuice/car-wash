import Foundation
import simd
@testable import CarWash

/// A small analytic car shared by the tests: a 1.2 × 0.6 × 2.0 m box body (bottom at 0.25 m)
/// on four 0.25 m wheels whose rims face outwards (±X).
enum TestCar {
    static let wheels: [WheelInfo] = [
        WheelInfo(center: SIMD3(-0.6, 0.25, -0.65), radius: 0.25, index: 0),
        WheelInfo(center: SIMD3(0.6, 0.25, -0.65), radius: 0.25, index: 1),
        WheelInfo(center: SIMD3(-0.6, 0.25, 0.65), radius: 0.25, index: 2),
        WheelInfo(center: SIMD3(0.6, 0.25, 0.65), radius: 0.25, index: 3),
    ]
    static let body = SimBox(min: SIMD3(-0.6, 0.25, -1.0), max: SIMD3(0.6, 0.85, 1.0))
    static let collider = AnalyticCarCollider(body: body, wheels: wheels)
    static let car = CarDescription(bounds: SimBox(min: SIMD3(-0.72, 0, -1.0), max: SIMD3(0.72, 0.85, 1.0)), wheels: wheels, name: "test")
    /// Scanned once for the whole test run (immutable, Sendable).
    static let geometry: WashGeometry = WashGeometry.build(car: car, collider: collider)

    static func volume(seed: UInt32 = 12345) -> WashVolume { WashVolume(geometry: geometry, seed: seed) }

    static var wheelCenters: [Vec3] { wheels.map { Vec3(Double($0.center.x), Double($0.center.y), Double($0.center.z)) } }

    /// Points spread over a surface list, about two voxels apart (one per 2×2×2 block).
    static func patches(_ list: [Int32]) -> [Vec3] {
        let g = geometry.grid
        var seen = Set<Int>(), out: [Vec3] = []
        for v in list {
            let c = g.coords(Int(v))
            let key = c.x / 2 + 1000 * (c.y / 2 + 1000 * (c.z / 2))
            if seen.insert(key).inserted { out.append(g.center(Int(v))) }
        }
        return out
    }
    static let bodyPatches: [Vec3] = patches(geometry.surfBody)

    // MARK: driving the volume like a player would

    /// Runs whole 1/30 s flow steps and discards the drips.
    static func run(_ v: WashVolume, seconds: Double) {
        for _ in 0..<Int((seconds * 30).rounded()) { v.step() }
        _ = v.takeDrips()
    }

    static func coverBody(_ v: WashVolume, _ mode: WashMode, strength: Double, radius: Double = 0.16) {
        for p in bodyPatches { v.apply(at: p, radius: radius, mode: mode, strength: strength) }
    }

    static func coverWheels(_ v: WashVolume, _ mode: WashMode, strength: Double, radius: Double = 0.45) {
        for p in wheelCenters { v.apply(at: p, radius: radius, mode: mode, strength: strength) }
    }

    /// Step 1: iron remover, let it react, rinse.
    static func washRims(_ v: WashVolume) {
        coverWheels(v, .iron, strength: 0.62)
        run(v, seconds: 10)
        coverWheels(v, .iron, strength: 0.62)
        run(v, seconds: 10)
        for _ in 0..<4 { coverWheels(v, .water, strength: 0.5); run(v, seconds: 0.3) }
    }

    /// Step 2: tyre cleaner, brush, rinse.
    static func washTyres(_ v: WashVolume) {
        for _ in 0..<6 {
            coverWheels(v, .tireClean, strength: 0.55)
            coverWheels(v, .tbrush, strength: 0.2)
            run(v, seconds: 0.2)
        }
        for _ in 0..<4 { coverWheels(v, .water, strength: 0.5); run(v, seconds: 0.3) }
    }

    /// Step 3: pre-wash foam, soak, rinse.
    static func preWash(_ v: WashVolume) {
        coverBody(v, .pre, strength: 0.5)
        run(v, seconds: 1)
        for _ in 0..<2 { coverBody(v, .water, strength: 0.5); run(v, seconds: 0.3) }
    }

    /// Step 4: shampoo, mitt, rinse.
    static func mainWash(_ v: WashVolume) {
        coverBody(v, .shampoo, strength: 0.3)
        run(v, seconds: 0.3)
        coverBody(v, .mitt, strength: 0.3)
        for _ in 0..<3 { coverBody(v, .water, strength: 0.5); coverWheels(v, .water, strength: 0.5); run(v, seconds: 0.3) }
    }

    /// Step 5: towel dry.
    static func dry(_ v: WashVolume) {
        for _ in 0..<3 { coverBody(v, .towel, strength: 0.5); run(v, seconds: 0.2) }
    }

    /// Step 6: tyre dressing.
    static func dress(_ v: WashVolume) {
        for _ in 0..<4 { coverWheels(v, .dress, strength: 0.5) }
    }

    /// Mean of one byte channel over a surface list.
    static func mean(_ v: WashVolume, _ list: [Int32], tex: Int, channel c: Int) -> Double {
        var s = 0.0
        for i in list { s += Double(tex == 1 ? v.byte1(Int(i), c) : v.byte2(Int(i), c)) }
        return s / Double(max(1, list.count))
    }
}
