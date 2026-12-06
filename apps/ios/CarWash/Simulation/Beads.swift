import Foundation
import simd

/// One water bead to draw: an instanced sphere scaled (size·stretch, 0.55·size, size/√stretch) in the basis
/// (x = along velocity, y = surface normal, z = x × y) at `position`. `transform` is that matrix, ready to use.
public struct BeadInstance: Sendable, Equatable {
    public var transform: simd_float4x4
}

/// The air gun's push: where it lands, which way it runs along the panel, how far it reaches.
public struct AirField: Sendable {
    public var aim: Vec3
    public var dir: Vec3
    public var radius: Double
    public init(aim: Vec3, dir: Vec3, radius: Double = 0.5) { self.aim = aim; self.dir = dir; self.radius = radius }
}

/// What happened to a bead this update.
public enum BeadEvent: Sendable {
    /// Ran off an edge (gap = false: flung off as spray) or dropped into a panel gap (gap = true).
    case leave(position: Vec3, velocity: Vec3, normal: Vec3, gap: Bool)
    /// Came to rest and soaks back in.
    case settle(position: Vec3, size: Double)
}

/// beads.js: up to 2200 beads glued to the paint, pushed by air, sliding downhill, re-attached with the collider.
public final class Beads {
    public let capacity: Int
    private var pos: [Vec3], nor: [Vec3], vel: [Vec3], size: [Double], idle: [Double], alive: [Bool]
    public private(set) var count = 0
    private var cursor = 0
    public private(set) var instances: [BeadInstance] = []

    public init(capacity: Int = 2200) {
        self.capacity = capacity
        let zv = [Vec3](repeating: .zero, count: capacity), zd = [Double](repeating: 0, count: capacity)
        pos = zv; nor = zv; vel = zv
        size = zd; idle = zd
        alive = Array(repeating: false, count: capacity)
    }

    public func clear() {
        for i in 0..<capacity { alive[i] = false }
        count = 0; instances.removeAll()
    }

    @discardableResult
    public func spawn(_ p: Vec3, normal n: Vec3, size s: Double) -> Bool {
        var i = -1
        for k in 0..<capacity {
            let j = (cursor + k) % capacity
            if !alive[j] { i = j; break }
        }
        if i < 0 { return false }
        cursor = (i + 1) % capacity
        pos[i] = p; nor[i] = n; vel[i] = .zero; size[i] = s; idle[i] = 0; alive[i] = true; count += 1
        return true
    }

    public func alivePositions() -> [Vec3] { (0..<capacity).filter { alive[$0] }.map { pos[$0] } }

    /// Advances every bead; returns leave/settle events in slot order.
    public func update(dt: Double, air: AirField?, collider: any CarCollider) -> [BeadEvent] {
        var events: [BeadEvent] = []
        instances.removeAll(keepingCapacity: true)
        for i in 0..<capacity where alive[i] {
            var p = pos[i], y = nor[i], d = vel[i]
            var a = Vec3.zero
            if let air {
                var o = p - air.aim
                let dist = simd_length(o)
                if dist < air.radius {
                    let k = 1 - dist / air.radius
                    if dist > 1e-4 { o *= 0.7 / dist }
                    o += air.dir
                    o -= y * simd_dot(o, y)
                    let l = simd_length(o)
                    if l > 1e-4 { a += o * ((20 * k * (0.35 + 0.65 * k)) / l) }
                }
            }
            var sp = simd_length(d)
            if sp > 0.03 || simd_length_squared(a) > 0 {
                a.y -= 6.5
                a -= y * simd_dot(a, y)
            }
            d = (d + a * dt) * exp(-5.5 * dt)
            d -= y * simd_dot(d, y)
            sp = simd_length(d)
            if sp < 0.025 {
                d = .zero
                idle[i] += dt
                if idle[i] > 1.4 && air == nil {
                    alive[i] = false; count -= 1
                    events.append(.settle(position: p, size: size[i]))
                    continue
                }
            } else {
                idle[i] = 0
                p += d * dt
                let o = p + y * 0.03
                let h = collider.raycast(origin: float3(o), direction: float3(-y), maxDistance: 0.075)
                guard let h, h.distance <= 0.052 else {
                    alive[i] = false; count -= 1
                    events.append(.leave(position: p, velocity: d, normal: y, gap: h != nil))
                    continue
                }
                p = vec3(h.position)
                var z = vec3(h.normal)
                if simd_dot(z, y) < 0 { z = -z }
                y = simd_normalize(y + (z - y) * 0.6)
            }
            pos[i] = p; nor[i] = y; vel[i] = d
            // a flattened dome, drawn out into a streak while it is moving
            var x: Vec3
            if sp > 1e-3 { x = d / sp } else {
                x = abs(y.x) > 0.9 ? Vec3(0, 0, 1) : Vec3(1, 0, 0)
                x = simd_normalize(x - y * simd_dot(x, y))
            }
            let zz = simd_cross(x, y)
            let s = size[i], st = 1 + min(0.9, sp * 0.5)
            let sx = s * st, sy = s * 0.55, sz = s / st.squareRoot()
            let m = simd_float4x4(columns: (SIMD4<Float>(float3(x * sx), 0), SIMD4<Float>(float3(y * sy), 0),
                                            SIMD4<Float>(float3(zz * sz), 0), SIMD4<Float>(float3(p), 1)))
            instances.append(BeadInstance(transform: m))
        }
        return events
    }
}
