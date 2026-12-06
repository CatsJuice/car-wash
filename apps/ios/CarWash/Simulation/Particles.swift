import Foundation
import simd

/// One particle as the GPU wants it. Layout matches MSL
/// `struct { float3 position; float3 velocity; float4 color; float4 params; }` (64 bytes);
/// params = (size, stretch seconds, softness, 0). Dead particles have color.a = 0 and size 0.
public struct ParticleInstance: Sendable, Equatable {
    public var position: SIMD3<Float>
    public var velocity: SIMD3<Float>
    public var color: SIMD4<Float>
    public var params: SIMD4<Float>
    public static let zero = ParticleInstance(position: .zero, velocity: .zero, color: .zero, params: .zero)
}

/// particles.js `emit` options: r g b a size life, optional stretch soft gravity drag grow.
public struct ParticleSpec: Sendable {
    public var color: SIMD4<Float>
    public var size: Float
    public var life: Float
    public var stretch: Float = 0
    public var soft: Float = 0
    public var gravity: Float = 9.8
    public var drag: Float = 0
    public var grow: Float = 0
    public init(r: Double, g: Double, b: Double, a: Double, size: Double, life: Double, stretch: Double = 0, soft: Double = 0,
                gravity: Double = 9.8, drag: Double = 0, grow: Double = 0) {
        color = SIMD4(Float(r), Float(g), Float(b), Float(a)); self.size = Float(size); self.life = Float(life)
        self.stretch = Float(stretch); self.soft = Float(soft); self.gravity = Float(gravity); self.drag = Float(drag); self.grow = Float(grow)
    }
}

/// particles.js: a 14 000-slot ring buffer of camera-facing, velocity-stretched quads.
public final class ParticleSystem {
    public let capacity: Int
    public private(set) var cursor = 0
    /// One entry per slot; draw all of them (dead = transparent) or use `liveInstances()`.
    public private(set) var instances: [ParticleInstance]
    private var life: [Float], ttl: [Float], grav: [Float], drag: [Float], grow: [Float], a0: [Float]
    private var live: [ParticleInstance] = []

    public init(capacity: Int = 14000) {
        self.capacity = capacity
        instances = Array(repeating: .zero, count: capacity)
        let z = [Float](repeating: 0, count: capacity)
        life = z; ttl = z; grav = z; drag = z; grow = z; a0 = z
    }

    public func clear() {
        for i in 0..<capacity { life[i] = 0; instances[i] = .zero }
    }

    public func emit(_ p: Vec3, _ v: Vec3, _ o: ParticleSpec) {
        let i = cursor
        cursor = (cursor + 1) % capacity
        instances[i] = ParticleInstance(position: float3(p), velocity: float3(v), color: o.color, params: SIMD4(o.size, o.stretch, o.soft, 0))
        a0[i] = o.color.w
        life[i] = o.life; ttl[i] = o.life
        grav[i] = o.gravity; drag[i] = o.drag; grow[i] = o.grow
    }

    public func update(dt: Double) {
        let dt = Float(dt)
        instances.withUnsafeMutableBufferPointer { ins in
            for i in 0..<capacity {
                if life[i] <= 0 { continue }
                life[i] -= dt
                let k = Swift.max(0, 1 - drag[i] * dt)
                var v = ins[i].velocity
                v.x *= k; v.z *= k; v.y = v.y * k - grav[i] * dt
                ins[i].velocity = v
                ins[i].position += v * dt
                if ins[i].position.y < 0.008 { life[i] = 0 }
                if life[i] <= 0 { ins[i].color.w = 0; ins[i].params.x = 0; continue }
                ins[i].params.x += grow[i] * dt
                let t = life[i] / ttl[i]
                ins[i].color.w = a0[i] * Swift.min(1, t * 3.5) * Swift.min(1, (1 - t) * 12 + 0.6)
            }
        }
    }

    /// Living particles only (the web draws all 14 k every frame; this is the culled list).
    public func liveInstances() -> [ParticleInstance] {
        live.removeAll(keepingCapacity: true)
        for i in 0..<capacity where life[i] > 0 { live.append(instances[i]) }
        return live
    }

    public var liveCount: Int { var n = 0; for l in life where l > 0 { n += 1 }; return n }
}
