import Foundation
import simd

/// One hanging-drip billboard (drips.js instance data). Layout matches MSL
/// `struct { float3 top; float4 params; float3 color; }` → position = top point of the drip,
/// params = (H total height, R bulb radius, root half-width, thread half-width), color = lather tint.
/// Billboard rotates about Y only to face the camera; the SDF shape is in drips.js's fragment shader.
public struct DripInstance: Sendable, Equatable {
    public var top: SIMD3<Float>
    public var params: SIMD4<Float>
    public var color: SIMD3<Float>
}

/// A drip (or falling drop) landing on the floor: (x, z, mass, speed, grime 0…1).
public struct DripLanding: Sendable, Equatable {
    public var x: Double, z: Double, mass: Double, speed: Double, grime: Double
}

/// drips.js FoamDrips: lather hanging off the car's lower edges, swelling, stretching and letting go.
public final class FoamDrips {
    public static let floorY = 0.012, gravity = 9.8
    public let capacity: Int

    public struct Cell: Sendable {
        public var x: Double, y: Double, z: Double
        public var hidden: Bool
        public var lobe = 0.0, acc = 0.0
        public var on = false
        public var wait: Double
        public var grime = 0.0
        public var age = 0.0, L = 0.0, v = 0.0, base = 0.0, mass = 0.0, R = 0.0, hold = 0.0, Lmax = 0.0, snap = 0.0
    }
    public struct Drop: Sendable {
        public var x: Double, y: Double, z: Double, v: Double, R: Double, tail: Double, mass: Double, grime: Double
    }

    private struct Key: Hashable { var x: Int; var z: Int }
    private var cells: [Key: Cell] = [:]
    private var keys: [Key] = []          // insertion order, like a JS Map
    public private(set) var free: [Drop] = []
    public private(set) var instances: [DripInstance] = []

    public init(capacity: Int = 900) { self.capacity = capacity }

    public func clear() { cells.removeAll(); keys.removeAll(); free.removeAll(); instances.removeAll() }

    public var allCells: [Cell] { keys.compactMap { cells[$0] } }

    /// Lather arriving at a spot on the lower edge. `anchor(p)` gives the height the drip hangs from, or nil when
    /// the spot is out of sight. Returns false when the lather should simply go to the floor.
    public func feed(_ p: Vec3, amount: Double, grime: Double, rng: inout SimRandom, anchor: (Vec3) -> Double?) -> Bool {
        let key = Key(x: Int(jsRound(p.x / 0.045)), z: Int(jsRound(p.z / 0.045)))
        if cells[key] == nil {
            let y = anchor(p)
            cells[key] = Cell(x: p.x, y: y ?? 0, z: p.z, hidden: y == nil, wait: rng.next() * 1.5)
            keys.append(key)
        }
        guard var c = cells[key], !c.hidden else { return false }
        c.acc = min(700, c.acc + amount)
        c.grime += (grime - c.grime) * 0.2
        c.lobe = min(1, c.lobe + amount / 90)
        cells[key] = c
        return true
    }

    /// Advances drips; returns floor landings (call `foamLand` on each).
    public func update(dt: Double, rng: inout SimRandom) -> [DripLanding] {
        var landings: [DripLanding] = []
        let G = Self.gravity, FLOOR = Self.floorY
        for key in keys {
            guard var c = cells[key], !c.hidden else { continue }
            defer { cells[key] = c }
            c.lobe = max(0, c.lobe - dt / 40)
            if !c.on {
                c.wait -= dt
                if c.acc < 90 || c.wait > 0 { continue }
                let big = min(1, c.acc / 380)
                c.on = true; c.age = 0; c.L = 0; c.v = 0; c.base = 0.004 + 0.012 * c.lobe; c.mass = min(c.acc, 260); c.acc -= c.mass
                c.R = 0.003 + 0.0045 * big * (0.5 + 0.5 * rng.next()) + rng.next() * 0.001
                c.hold = 0.5 + rng.next() * 1.6
                c.Lmax = rng.next() < 0.6 ? 0.025 + rng.next() * 0.1 : 0.14 + rng.next() * 0.5
                c.snap = 0
                continue
            }
            c.age += dt
            if c.snap > 0 {
                c.snap -= dt
                if c.snap <= 0 { c.on = false; c.wait = 0.4 + rng.next() * 1.8 }
                continue
            }
            if c.age > c.hold {
                c.v = min(2.6, c.v + min(G, 0.12 + 7 * c.L) * dt)
                c.L += c.v * dt
            } else {
                c.L = 0.004 * (c.age / c.hold)
            }
            let bottom = c.y - c.base - c.L - 2 * c.R
            if bottom <= FLOOR {
                landings.append(DripLanding(x: c.x, z: c.z, mass: c.mass, speed: c.v, grime: c.grime))
                c.snap = 0.18 + rng.next() * 0.25
                c.L = c.y - c.base - FLOOR - 2 * c.R
            } else if c.L >= c.Lmax {
                free.append(Drop(x: c.x, y: bottom + 2 * c.R, z: c.z, v: c.v, R: c.R, tail: min(c.L * 0.35, 0.03), mass: c.mass, grime: c.grime))
                let n = c.L > 0.06 ? 1 + Int(rng.next() * 3) : 0
                for k in 0..<n {
                    let f = (Double(k) + 0.5 + rng.next() * 0.4) / (Double(n) + 0.5)
                    free.append(Drop(x: c.x, y: c.y - c.base - c.L * f, z: c.z, v: c.v * f, R: c.R * (0.22 + rng.next() * 0.2),
                                     tail: 0.004, mass: 0, grime: c.grime))
                }
                c.on = false; c.wait = 0.5 + rng.next() * 2.2
            }
        }
        var k = free.count - 1
        while k >= 0 {
            var d = free[k]
            d.v += G * dt; d.y -= d.v * dt
            d.tail = max(0.002, d.tail - dt * 0.05)
            if d.y - 2 * d.R <= FLOOR {
                if d.mass > 0 { landings.append(DripLanding(x: d.x, z: d.z, mass: d.mass, speed: d.v, grime: d.grime)) }
                free[k] = free[free.count - 1]; free.removeLast()
            } else {
                free[k] = d
            }
            k -= 1
        }
        writeInstances()
        return landings
    }

    private func writeInstances() {
        instances.removeAll(keepingCapacity: true)
        func put(_ x: Double, _ y: Double, _ z: Double, _ H: Double, _ R: Double, _ root: Double, _ tip: Double, _ grime: Double) {
            if instances.count >= capacity { return }
            let g = 1 - grime * 0.45
            instances.append(DripInstance(top: SIMD3(Float(x), Float(y), Float(z)), params: SIMD4(Float(H), Float(R), Float(root), Float(tip)),
                                          color: SIMD3(Float(0.93 * g), Float(0.915 * g), Float(0.89 * g * g))))
        }
        for key in keys {
            guard let c = cells[key], !c.hidden, c.lobe >= 0.03 else { continue }
            let root = 0.004 + 0.011 * c.lobe, lobeLen = 0.004 + 0.012 * c.lobe
            if !c.on { let r = 0.0012 + 0.002 * c.lobe; put(c.x, c.y + 0.006, c.z, lobeLen + 2 * r + 0.006, r, root, r * 0.9, c.grime); continue }
            if c.snap > 0 { let t = min(1, c.snap / 0.3); put(c.x, c.y + 0.006, c.z, c.base + c.L + 0.006, 0.0005, root, c.R * 0.18 * t, c.grime); continue }
            let grow = min(1, c.age / (c.hold * 0.7)), R = c.R * (0.35 + 0.65 * grow)
            let tip = R * max(0.2, 0.55 / (1 + c.L * 22))
            put(c.x, c.y + 0.006, c.z, c.base + c.L + 2 * R + 0.006, R, root, tip, c.grime)
        }
        for d in free { put(d.x, d.y + 1.6 * d.R + d.tail, d.z, 3.6 * d.R + d.tail, d.R, d.R * 0.1, d.R * 0.1, d.grime) }
    }
}
