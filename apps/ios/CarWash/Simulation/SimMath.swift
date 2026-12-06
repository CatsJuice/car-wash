import Foundation
import simd

/// Double-precision vector used inside the simulation (the web original computes in JS doubles).
public typealias Vec3 = SIMD3<Double>

@inline(__always) func vec3(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }
@inline(__always) func float3(_ v: Vec3) -> SIMD3<Float> { SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)) }

/// `Uint8ClampedArray` store semantics: NaN → 0, clamp to 0…255, round half to even.
@inline(__always) public func clampU8(_ v: Double) -> UInt8 {
    if !(v > 0) { return 0 }
    if v >= 255 { return 255 }
    return UInt8(v.rounded(.toNearestOrEven))
}

/// JavaScript `Math.round`: nearest, ties towards +∞.
@inline(__always) func jsRound(_ x: Double) -> Double {
    let f = x.rounded(.down)
    return x - f >= 0.5 ? f + 1 : f
}

/// JavaScript `Math.sign` for finite values (returns 0 for ±0).
@inline(__always) func jsSign(_ x: Double) -> Double { x > 0 ? 1 : (x < 0 ? -1 : 0) }

@inline(__always) func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
@inline(__always) func clampD(_ x: Double, _ a: Double, _ b: Double) -> Double { min(b, max(a, x)) }
@inline(__always) func lerpD(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
@inline(__always) func smooth01(_ x: Double) -> Double { x * x * (3 - 2 * x) }

/// wash.js `hash(x, y, z)`.
@inline(__always) func washHash(_ x: Double, _ y: Double, _ z: Double) -> Double {
    let s = sin(x * 127.1 + y * 311.7 + z * 74.7) * 43758.5453
    return s - s.rounded(.down)
}

/// wash.js `vnoise`: trilinear value noise with a smoothstep fade.
func washNoise(_ x: Double, _ y: Double, _ z: Double) -> Double {
    let ix = x.rounded(.down), iy = y.rounded(.down), iz = z.rounded(.down)
    var fx = x - ix, fy = y - iy, fz = z - iz
    fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy); fz = fz * fz * (3 - 2 * fz)
    @inline(__always) func l(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    return l(l(l(washHash(ix, iy, iz), washHash(ix + 1, iy, iz), fx), l(washHash(ix, iy + 1, iz), washHash(ix + 1, iy + 1, iz), fx), fy),
             l(l(washHash(ix, iy, iz + 1), washHash(ix + 1, iy, iz + 1), fx), l(washHash(ix, iy + 1, iz + 1), washHash(ix + 1, iy + 1, iz + 1), fx), fy), fz)
}

/// The LCG the wash step uses (`s = s·1664525 + 1013904223 mod 2³²`, rnd = s / 2³²).
public struct WashLCG: Sendable, Equatable {
    public var state: UInt32
    public init(seed: UInt32 = 12345) { state = seed }
    @inline(__always) public mutating func next() -> Double {
        state = state &* 1664525 &+ 1013904223
        return Double(state) / 4294967296.0
    }
}

/// Seedable replacement for `Math.random()` (SplitMix64). Everything random outside the wash step uses one.
public struct SimRandom: Sendable {
    public var state: UInt64
    public init(seed: UInt64) { state = seed }
    /// Uniform in [0, 1).
    @inline(__always) public mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
    /// main.js `rnd(s)` = (random − 0.5)·2·s
    @inline(__always) public mutating func sym(_ s: Double) -> Double { (next() - 0.5) * 2 * s }
    /// showcase.js `rand(a, b)`
    @inline(__always) public mutating func range(_ a: Double, _ b: Double) -> Double { a + next() * (b - a) }
    /// showcase.js `sgn()`
    @inline(__always) public mutating func sign() -> Double { next() < 0.5 ? -1 : 1 }
}

extension SIMD3 where Scalar == Double {
    @inline(__always) var lengthD: Double { simd_length(self) }
    @inline(__always) func normalizedOrZero() -> Vec3 { let l = simd_length(self); return l > 0 ? self / l : Vec3(0, 0, 0) }
}
