import Foundation
import simd

/// Which part of the car a surface belongs to. Matches car.js KIND (body 0, glass 1, rim 2, tire 3);
/// `interior` is car.js SKIP: drawn, never washed, never in the collider.
public enum CarPartKind: UInt8, Sendable, CaseIterable {
    case body = 0
    case glass = 1
    case rim = 2
    case tyre = 3
    case interior = 4
}

/// An axis-aligned box in world space (metres, Y up, nose at −Z).
public struct SimBox: Sendable, Equatable {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>
    public init(min: SIMD3<Float>, max: SIMD3<Float>) { self.min = min; self.max = max }
    public init(center: SIMD3<Float>, size: SIMD3<Float>) {
        let h = size * 0.5
        self.init(min: center - h, max: center + h)
    }
    public var size: SIMD3<Float> { max - min }
    public var center: SIMD3<Float> { (max + min) * 0.5 }
    public func expanded(by d: Float) -> SimBox { SimBox(min: min - SIMD3(repeating: d), max: max + SIMD3(repeating: d)) }
}

/// A ray hit against the car. Mirrors three.js `Intersection` + `face.normal` + the face's kind.
public struct Hit: Sendable, Equatable {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var distance: Float
    public var part: CarPartKind
    /// Which wheel the hit belongs to, when the collider knows (used by ignite/bead logic).
    public var wheelIndex: Int?
    public init(position: SIMD3<Float>, normal: SIMD3<Float>, distance: Float, part: CarPartKind, wheelIndex: Int? = nil) {
        self.position = position; self.normal = normal; self.distance = distance; self.part = part; self.wheelIndex = wheelIndex
    }
}

/// Everything the simulation asks of the car's geometry. The renderer supplies a BVH-backed implementation
/// (`three-mesh-bvh` in the web original); tests use the analytic `AnalyticCarCollider` below.
public protocol CarCollider: Sendable {
    func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>, maxDistance: Float) -> Hit?
}

public extension CarCollider {
    func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Hit? {
        raycast(origin: origin, direction: direction, maxDistance: .infinity)
    }
}

/// One wheel: centre of the tyre, outer radius, and the plane of the rim.
public struct WheelInfo: Sendable, Equatable {
    public var center: SIMD3<Float>
    public var radius: Float
    /// Tonneau axis: the wheel's axle direction (±X for a car). Used by the analytic collider only.
    public var axis: SIMD3<Float>
    public var width: Float
    public var index: Int
    public init(center: SIMD3<Float>, radius: Float, axis: SIMD3<Float> = SIMD3(1, 0, 0), width: Float = 0.22, index: Int = 0) {
        self.center = center; self.radius = radius; self.axis = axis; self.width = width; self.index = index
    }
}

/// The car as the simulation sees it (car.js output): world bounds of the washable meshes, wheels, the
/// collider and per-face part kinds. `bounds` excludes the 0.12 m expansion the voxel grid adds.
public struct CarDescription: Sendable {
    public var bounds: SimBox
    public var wheels: [WheelInfo]
    public var name: String
    public init(bounds: SimBox, wheels: [WheelInfo], name: String = "car") {
        self.bounds = bounds; self.wheels = wheels; self.name = name
    }
}

// MARK: - Analytic car

/// A simple solid car: a box body with cylindrical wheels (tyre + rim disc on the outboard face).
/// Good enough for tests and as a placeholder before the real model loads. Rays are cast in world space.
public struct AnalyticCarCollider: CarCollider {
    public var body: SimBox
    public var wheels: [WheelInfo]
    /// Rim disc radius as a fraction of the tyre radius (`car.js` wheels show a rim on the outer face).
    public var rimFraction: Float
    public init(body: SimBox, wheels: [WheelInfo], rimFraction: Float = 0.62) {
        self.body = body; self.wheels = wheels; self.rimFraction = rimFraction
    }

    public func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>, maxDistance: Float) -> Hit? {
        let dir = simd_length(direction) > 0 ? simd_normalize(direction) : SIMD3<Float>(0, 0, 1)
        var best: Hit?
        var bestT = min(maxDistance, 1e9)

        // body box (slab test); a ray that starts inside still exits on the far face
        if let r = Self.boxHit(box: body, origin: origin, dir: dir), r.0 < bestT, r.0 <= maxDistance {
            bestT = r.0
            best = Hit(position: origin + dir * r.0, normal: r.1, distance: r.0, part: .body)
        }

        // wheels: a finite cylinder about `axis`, plus a rim disc on the outboard face
        for w in wheels {
            let a = simd_normalize(simd_length(w.axis) > 0 ? w.axis : SIMD3<Float>(1, 0, 0))
            // tyre, as a cylinder
            if let r = Self.cylinderHit(center: w.center, axis: a, radius: w.radius, halfWidth: w.width * 0.5,
                                        origin: origin, dir: dir), r.0 < bestT, r.0 <= maxDistance {
                bestT = r.0
                best = Hit(position: origin + dir * r.0, normal: r.1, distance: r.0, part: .tyre, wheelIndex: w.index)
            }
            // rim disc, on the outboard side of the wheel
            let side: Float = simd_dot(origin - w.center, a) >= 0 ? 1 : -1
            let face = w.center + a * (side * (w.width * 0.5 + 0.002))
            let denom = simd_dot(dir, a)
            if abs(denom) > 1e-6 {
                let t = simd_dot(face - origin, a) / denom
                if t > 0, t < bestT, t <= maxDistance {
                    let p = origin + dir * t
                    let d = simd_length(p - face)
                    if d <= w.radius * rimFraction, simd_dot(dir, a) * side < 0 {
                        bestT = t
                        best = Hit(position: p, normal: a * side, distance: t, part: .rim, wheelIndex: w.index)
                    }
                }
            }
        }
        return best
    }

    /// Ray/box; returns the entry distance and the face normal there (the exit face when the origin is inside).
    static func boxHit(box: SimBox, origin o: SIMD3<Float>, dir d: SIMD3<Float>) -> (Float, SIMD3<Float>)? {
        var tmin = -Float.infinity, tmax = Float.infinity
        var inAxis = 0, outAxis = 0
        for i in 0..<3 {
            if abs(d[i]) < 1e-12 {
                if o[i] < box.min[i] || o[i] > box.max[i] { return nil }
                continue
            }
            let inv = 1 / d[i]
            var t1 = (box.min[i] - o[i]) * inv
            var t2 = (box.max[i] - o[i]) * inv
            if t1 > t2 { swap(&t1, &t2) }
            if t1 > tmin { tmin = t1; inAxis = i }
            if t2 < tmax { tmax = t2; outAxis = i }
        }
        guard tmax >= tmin, tmax > 0 else { return nil }
        var n = SIMD3<Float>(0, 0, 0)
        if tmin > 0 {
            n[inAxis] = d[inAxis] > 0 ? -1 : 1
            return (tmin, n)
        }
        n[outAxis] = d[outAxis] > 0 ? 1 : -1
        return (tmax, n)
    }

    /// Ray/infinite cylinder about `axis` through `center`, capped by ±halfWidth along the axis.
    static func cylinderHit(center c: SIMD3<Float>, axis a: SIMD3<Float>, radius r: Float, halfWidth hw: Float,
                            origin o: SIMD3<Float>, dir d: SIMD3<Float>) -> (Float, SIMD3<Float>)? {
        let m = simd_dot(d, a)
        let oc = o - c
        let ocA = simd_dot(oc, a)
        let ocP = oc - a * ocA
        let dP = d - a * m
        let A = simd_dot(dP, dP)
        let B = 2 * simd_dot(ocP, dP)
        let C = simd_dot(ocP, ocP) - r * r
        var bestT = Float.infinity
        var bestN = SIMD3<Float>(0, 0, 0)
        if abs(A) > 1e-9 {
            let disc = B * B - 4 * A * C
            if disc >= 0 {
                let sq = sqrt(disc)
                for t in [(-B - sq) / (2 * A), (-B + sq) / (2 * A)] where t > 1e-5 {
                    let y = ocA + t * m
                    if abs(y) <= hw {
                        let p = o + d * t
                        let n = simd_normalize(p - (c + a * y))
                        if t < bestT { bestT = t; bestN = n }
                    }
                }
            }
        }
        // end caps
        if abs(m) > 1e-9 {
            for side in [Float(-1), Float(1)] {
                let t = (hw * side - ocA) / m
                if t > 1e-5 {
                    let p = o + d * t
                    let radial = p - (c + a * (hw * side))
                    if simd_length(radial) <= r, t < bestT {
                        bestT = t; bestN = a * side
                    }
                }
            }
        }
        return bestT.isFinite ? (bestT, bestN) : nil
    }
}
