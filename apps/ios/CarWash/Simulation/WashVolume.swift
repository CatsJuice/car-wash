import Foundation
import simd

/// Tool effect applied to the wash volume (wash.js MODE).
public enum WashMode: Int, Sendable, CaseIterable {
    case water = 0, pre, shampoo, mitt, iron, tireClean, tbrush, blow, towel, dress
}

/// What leaves the fluid shell at a FALL voxel (wash.js DRIP).
public enum DripKind: Int, Sendable {
    case water = 0, foam, iron
}

/// One `onDrip(i, type, m, red)` call of the web step, queued instead of called back.
public struct DripEvent: Sendable, Equatable {
    public var voxel: Int
    public var kind: DripKind
    public var mass: Double
    /// FOAM: grime carried by the foam (0…255). IRON: redness (0…255). WATER: 0.
    public var red: Double
}

/// The 13 wipe axes (washShader.js WDIRS) and the byte step they are stored with in tex2.a.
public enum WipeAxes {
    public static let step: Int = 18
    public static let dirs: [SIMD3<Double>] = {
        var out: [SIMD3<Double>] = []
        for z in -1...1 { for y in -1...1 { for x in -1...1 {
            if z < 0 || (z == 0 && (y < 0 || (y == 0 && x <= 0))) { continue }
            let v = SIMD3<Double>(Double(x), Double(y), Double(z))
            out.append(v / simd_length(v))
        } } }
        return out
    }()
}

/// Voxel grid placement: bounds = car bounds + 0.12 m, target cell 0.033 m. Index = x + nx·(y + ny·z).
public struct WashGrid: Sendable, Equatable {
    public static let targetCell: Double = 0.033
    public static let margin: Double = 0.12
    public let min: Vec3
    public let size: Vec3
    public let nx: Int, ny: Int, nz: Int
    public let vx: Double, vy: Double, vz: Double
    public var count: Int { nx * ny * nz }

    public init(carBounds: SimBox) {
        let mn = vec3(carBounds.min) - Vec3(repeating: Self.margin)
        let mx = vec3(carBounds.max) + Vec3(repeating: Self.margin)
        min = mn
        size = mx - mn
        nx = Int((size.x / Self.targetCell).rounded(.up))
        ny = Int((size.y / Self.targetCell).rounded(.up))
        nz = Int((size.z / Self.targetCell).rounded(.up))
        vx = size.x / Double(nx); vy = size.y / Double(ny); vz = size.z / Double(nz)
    }

    @inline(__always) public func index(_ x: Int, _ y: Int, _ z: Int) -> Int { x + nx * (y + ny * z) }
    @inline(__always) public func coords(_ i: Int) -> (x: Int, y: Int, z: Int) { (i % nx, (i / nx) % ny, i / (nx * ny)) }
    public func center(_ i: Int) -> Vec3 {
        let c = coords(i)
        return Vec3(min.x + (Double(c.x) + 0.5) * vx, min.y + (Double(c.y) + 0.5) * vy, min.z + (Double(c.z) + 0.5) * vz)
    }
    /// Voxel containing p, or nil outside the grid.
    public func voxel(at p: Vec3) -> Int? {
        let x = Int(((p.x - min.x) / vx).rounded(.down)), y = Int(((p.y - min.y) / vy).rounded(.down)), z = Int(((p.z - min.z) / vz).rounded(.down))
        if x < 0 || y < 0 || z < 0 || x >= nx || y >= ny || z >= nz { return nil }
        return index(x, y, z)
    }
    /// Shader uniforms: uWashMin, uWashInv (= 1/size), uWashSize (= dims).
    public var shaderMin: SIMD3<Float> { float3(min) }
    public var shaderInvSize: SIMD3<Float> { SIMD3<Float>(Float(1 / size.x), Float(1 / size.y), Float(1 / size.z)) }
    public var shaderDims: SIMD3<Float> { SIMD3<Float>(Float(nx), Float(ny), Float(nz)) }
}

private struct ScanHit: Sendable { var voxel: Int32; var n: SIMD3<Float>; var part: CarPartKind }

/// Per-direction hit buckets, one slot per scan direction written by its own thread.
private final class HitSlots: @unchecked Sendable {
    let ptr: UnsafeMutablePointer<[ScanHit]>
    private let count: Int
    init(_ n: Int) { count = n; ptr = .allocate(capacity: n); ptr.initialize(repeating: [], count: n) }
    func release() { ptr.deinitialize(count: count); ptr.deallocate() }
}

/// Everything wash.js `scan()` derives from the car once: surface voxels, normals, kinds, the fluid shell,
/// the bottom-up order and where each voxel drains. Immutable and Sendable so it can be built off the main thread.
public struct WashGeometry: Sendable {
    public static let stay: Int32 = -2
    public static let fall: Int32 = -1

    public let grid: WashGrid
    public let wheels: [WheelInfo]
    /// per voxel: 0 body/glass, 2 rim, 3 tyre (glass is never stored, exactly like the web)
    public let kind: [UInt8]
    /// per voxel normal (Float32 like the web), 3 floats per voxel
    public let normals: [Float]
    public let shell: [UInt8]
    public let order: [Int32]
    public let down: [Int32]
    public let rate: [Float]
    public let frate: [Float]
    public let surfBody: [Int32]
    public let surfRim: [Int32]
    public let surfTire: [Int32]

    /// The 17 scan directions.
    public static let scanDirections: [Vec3] = [
        Vec3(1, 0, 0), Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, -1), Vec3(0, -1, 0),
        Vec3(1, -1, 0), Vec3(-1, -1, 0), Vec3(0, -1, 1), Vec3(0, -1, -1),
        Vec3(1, 0, 1), Vec3(1, 0, -1), Vec3(-1, 0, 1), Vec3(-1, 0, -1),
        Vec3(1, -0.35, 0.6), Vec3(1, -0.35, -0.6), Vec3(-1, -0.35, 0.6), Vec3(-1, -0.35, -0.6),
    ].map { simd_normalize($0) }

    /// The 26-neighbourhood in wash.js order (dz, dy, dx loops), with 1/|o|.
    static let offsets: [(Int, Int, Int, Double)] = {
        var o: [(Int, Int, Int, Double)] = []
        for dz in -1...1 { for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 || dz != 0 {
            o.append((dx, dy, dz, 1 / (Double(dx * dx + dy * dy + dz * dz)).squareRoot()))
        } } }
        return o
    }()


    /// Runs the scan on a background task (concurrently per direction; results are merged in the web's order).
    public static func scan(car: CarDescription, collider: any CarCollider) async -> WashGeometry {
        await Task.detached(priority: .userInitiated) { build(car: car, collider: collider) }.value
    }

    /// Synchronous scan (17 directions in parallel on the calling thread's behalf).
    public static func build(car: CarDescription, collider: any CarCollider) -> WashGeometry {
        let grid = WashGrid(carBounds: car.bounds)
        let n = grid.count, nx = grid.nx, ny = grid.ny, nz = grid.nz
        let bmin = vec3(car.bounds.min), bmax = vec3(car.bounds.max)
        let c = (bmin + bmax) * 0.5
        let R = simd_length(bmax - bmin) / 2
        let step = 0.03
        var corners: [Vec3] = []
        for i in 0..<8 {
            corners.append(Vec3(i & 1 != 0 ? bmax.x : bmin.x, i & 2 != 0 ? bmax.y : bmin.y, i & 4 != 0 ? bmax.z : bmin.z) - c)
        }
        let dirs = scanDirections
        let out = HitSlots(dirs.count)
        DispatchQueue.concurrentPerform(iterations: dirs.count) { di in
            let d = dirs[di]
            var u = abs(d.y) > 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
            u = simd_normalize(simd_cross(u, d))
            let v = simd_normalize(simd_cross(d, u))
            var u0 = Double.infinity, u1 = -Double.infinity, v0 = Double.infinity, v1 = -Double.infinity
            for k in corners {
                let a = simd_dot(k, u), b = simd_dot(k, v)
                u0 = Swift.min(u0, a); u1 = Swift.max(u1, a); v0 = Swift.min(v0, b); v1 = Swift.max(v1, b)
            }
            let df = float3(d)
            var hits: [ScanHit] = []
            hits.reserveCapacity(20000)
            var a = u0
            while a <= u1 {
                var bb = v0
                while bb <= v1 {
                    let o = c + d * (-R - 1) + u * a + v * bb
                    if let hit = collider.raycast(origin: float3(o), direction: df, maxDistance: .infinity), hit.part != .interior {
                        let p = vec3(hit.position)
                        let x = Int(((p.x - grid.min.x) / grid.vx).rounded(.down))
                        let y = Int(((p.y - grid.min.y) / grid.vy).rounded(.down))
                        let z = Int(((p.z - grid.min.z) / grid.vz).rounded(.down))
                        if !(x < 1 || y < 1 || z < 1 || x >= nx - 1 || y >= ny - 1 || z >= nz - 1) {
                            let fn = hit.normal
                            let s: Float = simd_dot(vec3(fn), d) > 0 ? -1 : 1
                            hits.append(ScanHit(voxel: Int32(grid.index(x, y, z)), n: fn * s, part: hit.part))
                        }
                    }
                    bb += step
                }
                a += step
            }
            out.ptr[di] = hits
        }
        defer { out.release() }

        var surf = [UInt8](repeating: 0, count: n)
        var N = [Float](repeating: 0, count: n * 3)
        var kind = [UInt8](repeating: 0, count: n)
        for di in 0..<dirs.count {
            for h in out.ptr[di] {
                let i = Int(h.voxel)
                surf[i] = 1
                N[i * 3] = Float(Double(N[i * 3]) + Double(h.n.x))
                N[i * 3 + 1] = Float(Double(N[i * 3 + 1]) + Double(h.n.y))
                N[i * 3 + 2] = Float(Double(N[i * 3 + 2]) + Double(h.n.z))
                if h.part == .rim || h.part == .tyre { kind[i] = h.part.rawValue }
            }
        }
        var lb: [Int32] = [], lr: [Int32] = [], lt: [Int32] = []
        for i in 0..<n where surf[i] != 0 {
            if kind[i] == CarPartKind.rim.rawValue { lr.append(Int32(i)) } else if kind[i] == CarPartKind.tyre.rawValue { lt.append(Int32(i)) } else { lb.append(Int32(i)) }
        }

        // the fluid shell: surface voxels plus two rings around them
        var shell = surf
        var front: [Int] = []
        for i in 0..<n where surf[i] != 0 {
            let a = Double(N[i * 3]), b = Double(N[i * 3 + 1]), cc = Double(N[i * 3 + 2])
            var l = (a * a + b * b + cc * cc).squareRoot()
            if l == 0 { l = 1 }
            N[i * 3] = Float(a / l); N[i * 3 + 1] = Float(b / l); N[i * 3 + 2] = Float(cc / l)
            front.append(i)
        }
        let sxy = nx * ny
        for _ in 0..<2 {
            var next: [Int] = []
            for i in front {
                let x = i % nx, y = (i / nx) % ny, z = i / sxy
                for (dx, dy, dz, _) in offsets {
                    let X = x + dx, Y = y + dy, Z = z + dz
                    if X < 0 || Y < 0 || Z < 0 || X >= nx || Y >= ny || Z >= nz { continue }
                    let j = X + nx * (Y + ny * Z)
                    if shell[j] != 0 { continue }
                    shell[j] = 1
                    N[j * 3] = N[i * 3]; N[j * 3 + 1] = N[i * 3 + 1]; N[j * 3 + 2] = N[i * 3 + 2]
                    if kind[j] == 0 { kind[j] = kind[i] }
                    next.append(j)
                }
            }
            front = next
        }

        // bottom-up processing order, and where each voxel drains to
        var order: [Int32] = []
        for y in 0..<ny { for z in 0..<nz { for x in 0..<nx {
            let i = x + nx * (y + ny * z)
            if shell[i] != 0 { order.append(Int32(i)) }
        } } }
        var down = [Int32](repeating: stay, count: n)
        var rate = [Float](repeating: 0, count: n)
        for oi in order {
            let i = Int(oi)
            let x = i % nx, y = (i / nx) % ny, z = i / sxy
            let nX = Double(N[i * 3]), nY = Double(N[i * 3 + 1]), nZ = Double(N[i * 3 + 2])
            let len = Swift.max(0, 1 - nY * nY).squareRoot()
            if nY < -0.3 { down[i] = fall; rate[i] = 1; continue }
            if len < 0.2 { down[i] = nY > 0 ? stay : fall; rate[i] = nY > 0 ? 0 : 1; continue }
            let dx = nX * nY / len, dy = (nY * nY - 1) / len, dz = nZ * nY / len
            rate[i] = Float(Swift.min(1, len * 1.15))
            let X = x + Int(jsRound(dx)), Y = y + Int(jsRound(dy)), Z = z + Int(jsRound(dz))
            var t = -1
            if X >= 0 && Y >= 0 && Z >= 0 && X < nx && Y < ny && Z < nz {
                let j = X + nx * (Y + ny * Z)
                if shell[j] != 0 && j != i { t = j }
            }
            if t < 0 {
                var best = 0.35
                for (ox, oy, oz, inv) in offsets {
                    if oy > 0 { continue }
                    let X2 = x + ox, Y2 = y + oy, Z2 = z + oz
                    if X2 < 0 || Y2 < 0 || Z2 < 0 || X2 >= nx || Y2 >= ny || Z2 >= nz { continue }
                    let j = X2 + nx * (Y2 + ny * Z2)
                    if shell[j] == 0 { continue }
                    let sc = (Double(ox) * dx + Double(oy) * dy + Double(oz) * dz) * inv
                    if sc > best { best = sc; t = j }
                }
            }
            down[i] = t >= 0 ? Int32(t) : (nY > 0.55 ? stay : fall)
        }
        // lather finds columns and runs down those (foam fingers)
        var frate = [Float](repeating: 0, count: n)
        for oi in order {
            let i = Int(oi)
            let x = i % nx, z = i / sxy
            let cN = washNoise((grid.min.x + Double(x) * grid.vx) * 17, 3.1, (grid.min.z + Double(z) * grid.vz) * 17)
            frate[i] = Float(Double(rate[i]) * (0.25 + 2.2 * cN * cN))
        }
        return WashGeometry(grid: grid, wheels: car.wheels, kind: kind, normals: N, shell: shell, order: order, down: down,
                            rate: rate, frate: frate, surfBody: lb, surfRim: lr, surfTire: lt)
    }
}

/// Mean of each channel over a surface list, as 0…1 (wash.js `averages()`).
public struct ChannelAverages: Sendable, Equatable {
    public var dirt = 0.0, foam = 0.0, wet = 0.0, chem = 0.0, iron = 0.0
}

public struct WashAverages: Sendable, Equatable {
    public var body = ChannelAverages()
    public var rim = ChannelAverages()
    public var tire = ChannelAverages()
}

/// wash.js `progress()`: 0…1 per step. A step is done at ≥ 0.9 (main.js).
public struct WashProgress: Sendable, Equatable {
    public var rim = 0.0, tire = 0.0, pre = 0.0, main = 0.0, dry = 0.0, shine = 0.0
    public var raw = WashAverages()
    public func value(for step: WashStepKey) -> Double {
        switch step {
        case .rim: return rim
        case .tire: return tire
        case .pre: return pre
        case .main: return main
        case .dry: return dry
        case .shine: return shine
        }
    }
}

public struct WashFlags: Sendable, Equatable {
    public var mittNoFoam = 0.0
    public var dressBlocked = 0.0
}

/// The voxel wash state and its 30 Hz flow simulation (wash.js `WashState`).
///
/// Two RGBA8 volumes, laid out exactly like the web's `Data3DTexture`s (x fastest, then y, then z; 4 bytes per voxel):
/// - `tex1`: R dirt, G foam, B water, A static chemical (pre-wash soak on paint / tyre dressing)
/// - `tex2`: R iron-remover liquid, G its reaction (redness), B grime carried in the foam, A wipe axis ((index+1)·18)
///
/// Not thread-safe: own it from one actor (the game loop). Read the bytes with `withVolumeBytes`.
public final class WashVolume {
    public static let stepInterval = 1.0 / 30.0
    public let geometry: WashGeometry
    public var grid: WashGrid { geometry.grid }
    public let voxelCount: Int

    /// tex1 / tex2 bytes (count = voxelCount·4 each).
    public let tex1: UnsafeMutablePointer<UInt8>
    public let tex2: UnsafeMutablePointer<UInt8>

    private let kindP: UnsafeMutablePointer<UInt8>
    private let shellP: UnsafeMutablePointer<UInt8>
    private let downP: UnsafeMutablePointer<Int32>
    private let rateP: UnsafeMutablePointer<Float>
    private let frateP: UnsafeMutablePointer<Float>
    private let normalP: UnsafeMutablePointer<Float>
    private let orderP: UnsafeMutablePointer<Int32>
    private let orderCount: Int

    public private(set) var scratch: Double = 0
    public private(set) var mittLoad: Double = 0
    public var flags = WashFlags()
    public private(set) var initial = WashAverages()
    public private(set) var lcg = WashLCG(seed: 12345)
    public private(set) var stepCount = 0
    private var acc = 0.0
    /// Drip events from the steps run since the last `takeDrips()`, in the web's call order.
    public private(set) var pendingDrips: [DripEvent] = []

    /// z-slab range touched since the last `takeDirtySlabs()`; nil = clean.
    private var dirtyZ: (lo: Int, hi: Int)?

    public init(geometry: WashGeometry, seed: UInt32 = 12345) {
        self.geometry = geometry
        let n = geometry.grid.count
        voxelCount = n
        tex1 = .allocate(capacity: n * 4); tex1.initialize(repeating: 0, count: n * 4)
        tex2 = .allocate(capacity: n * 4); tex2.initialize(repeating: 0, count: n * 4)
        func copy<T>(_ a: [T]) -> UnsafeMutablePointer<T> {
            let p = UnsafeMutablePointer<T>.allocate(capacity: Swift.max(1, a.count))
            a.withUnsafeBufferPointer { b in if let base = b.baseAddress { p.initialize(from: base, count: a.count) } }
            return p
        }
        kindP = copy(geometry.kind); shellP = copy(geometry.shell); downP = copy(geometry.down)
        rateP = copy(geometry.rate); frateP = copy(geometry.frate); normalP = copy(geometry.normals)
        orderP = copy(geometry.order); orderCount = geometry.order.count
        lcg = WashLCG(seed: seed)
        reset()
    }

    deinit {
        tex1.deallocate(); tex2.deallocate(); kindP.deallocate(); shellP.deallocate(); downP.deallocate()
        rateP.deallocate(); frateP.deallocate(); normalP.deallocate(); orderP.deallocate()
    }

    // MARK: byte access

    public func withVolumeBytes<R>(_ body: (UnsafeBufferPointer<UInt8>, UnsafeBufferPointer<UInt8>) throws -> R) rethrows -> R {
        try body(UnsafeBufferPointer(start: tex1, count: voxelCount * 4), UnsafeBufferPointer(start: tex2, count: voxelCount * 4))
    }

    /// The z slices (each nx·ny·4 bytes, starting at z·nx·ny·4) changed since the last call; nil when nothing changed.
    public func takeDirtySlabs() -> Range<Int>? {
        guard let d = dirtyZ else { return nil }
        dirtyZ = nil
        return d.lo..<(d.hi + 1)
    }

    public var isDirty: Bool { dirtyZ != nil }

    private func markDirty(_ z0: Int, _ z1: Int) {
        let lo = Swift.max(0, z0), hi = Swift.min(grid.nz - 1, z1)
        if lo > hi { return }
        if let d = dirtyZ { dirtyZ = (Swift.min(d.lo, lo), Swift.max(d.hi, hi)) } else { dirtyZ = (lo, hi) }
    }

    public func takeDrips() -> [DripEvent] {
        let d = pendingDrips
        pendingDrips.removeAll(keepingCapacity: true)
        return d
    }

    // MARK: per-voxel read helpers (tests, debugging, UI)

    public func kind(at i: Int) -> UInt8 { kindP[i] }
    public func isShell(_ i: Int) -> Bool { shellP[i] != 0 }
    public func down(at i: Int) -> Int32 { downP[i] }
    public func normal(at i: Int) -> Vec3 { Vec3(Double(normalP[i * 3]), Double(normalP[i * 3 + 1]), Double(normalP[i * 3 + 2])) }
    public func tex1(_ i: Int, _ c: Int) -> UInt8 { tex1[i * 4 + c] }
    public func tex2(_ i: Int, _ c: Int) -> UInt8 { tex2[i * 4 + c] }
    public func setTex1(_ i: Int, _ c: Int, _ v: UInt8) { tex1[i * 4 + c] = v; let z = grid.coords(i).z; markDirty(z, z) }
    public func setTex2(_ i: Int, _ c: Int, _ v: UInt8) { tex2[i * 4 + c] = v; let z = grid.coords(i).z; markDirty(z, z) }

    /// main.js `wetAt(p)`: water byte / 255 at the voxel containing p (0 outside).
    public func wetAt(_ p: Vec3) -> Double {
        guard let i = grid.voxel(at: p) else { return 0 }
        return Double(tex1[i * 4 + 2]) / 255
    }

    // MARK: reset

    /// Initial dirt (road dust film, wheel-arch mud, sills, tail, rims, tyres). Clears everything else.
    public func reset() {
        mittLoad = 0
        let D = tex1
        tex2.update(repeating: 0, count: voxelCount * 4)
        let g = grid
        let wheels = geometry.wheels
        for z in 0..<g.nz { for y in 0..<g.ny { for x in 0..<g.nx {
            let i = g.index(x, y, z), k = kindP[i]
            let wx = g.min.x + (Double(x) + 0.5) * g.vx, wy = g.min.y + (Double(y) + 0.5) * g.vy, wz = g.min.z + (Double(z) + 0.5) * g.vz
            let hN = wy / g.size.y
            var d = 0.3 + 0.32 * pow(1 - hN, 1.5) + 0.12 * (washNoise(wx * 1.6, wy * 1.6, wz * 1.6) - 0.5)
            d = Swift.min(0.58, Swift.max(0.26, d))
            var m = 0.0
            for w in wheels {
                let c = vec3(w.center)
                if abs(wx - c.x) > 0.5 { continue }
                let R = Double(w.radius), dz = wz - c.z, r = hypot(dz, wy - c.y)
                if r > R * 0.9 && r < R * 1.6 { m = Swift.max(m, 0.85 * (1 - (r - R * 0.9) / (R * 0.7))) }
                let t = (dz + R * 0.2) / 2.1
                if t > 0 && t < 1 {
                    let top = Swift.min(c.y + R * 1.45, g.size.y * 0.6) * (1 - 0.55 * t)
                    if wy < top { m = Swift.max(m, 1.15 * pow(1 - t, 0.5) * Swift.min(1, (top - wy) / (top * 0.6))) }
                }
            }
            if wy < 0.42 { m = Swift.max(m, 0.75 * (1 - wy / 0.42)) }
            if wz > g.min.z + g.size.z - 0.42 && wy < 0.85 { m = Swift.max(m, 0.7 * (1 - wy / 0.85)) }
            m *= 0.55 + 0.9 * washNoise(wx * 4.5, wy * 4.5, wz * 4.5)
            if m > 0.06 { d = Swift.max(d, 0.56 + 0.44 * Swift.min(1, m)) }
            if k == CarPartKind.rim.rawValue { d = 0.88 + 0.12 * washNoise(wx * 14, wy * 14, wz * 14) }
            if k == CarPartKind.tyre.rawValue { d = 0.8 + 0.2 * washNoise(wx * 10, wy * 10, wz * 10) }
            D[i * 4] = clampU8(d * 255); D[i * 4 + 1] = 0; D[i * 4 + 2] = 0; D[i * 4 + 3] = 0
        } } }
        scratch = 0
        flags = WashFlags()
        pendingDrips.removeAll()
        initial = averages()
        markDirty(0, g.nz - 1)
    }

    // MARK: apply

    /// wash.js `apply(p, radius, mode, strength, dir?)`. `dir` is a world-space stroke / airflow direction.
    public func apply(at p: Vec3, radius: Double, mode: WashMode, strength: Double, direction dir: Vec3? = nil) {
        let D = tex1, E = tex2, K = kindP, S = shellP
        let g = grid
        let nx = g.nx, ny = g.ny
        var push = 0
        if let dir {
            push = Int(jsRound(dir.x * 2)) + nx * (Int(jsRound(dir.y * 2)) + ny * Int(jsRound(dir.z * 2)))
        }
        let x0 = Swift.max(0, Int(((p.x - radius - g.min.x) / g.vx).rounded(.down))), x1 = Swift.min(g.nx - 1, Int(((p.x + radius - g.min.x) / g.vx).rounded(.up)))
        let y0 = Swift.max(0, Int(((p.y - radius - g.min.y) / g.vy).rounded(.down))), y1 = Swift.min(g.ny - 1, Int(((p.y + radius - g.min.y) / g.vy).rounded(.up)))
        let z0 = Swift.max(0, Int(((p.z - radius - g.min.z) / g.vz).rounded(.down))), z1 = Swift.min(g.nz - 1, Int(((p.z + radius - g.min.z) / g.vz).rounded(.up)))
        if x0 > x1 || y0 > y1 || z0 > z1 { return }
        let r2 = radius * radius
        let rim = CarPartKind.rim.rawValue, tyre = CarPartKind.tyre.rawValue
        @inline(__always) func dget(_ i: Int) -> Double { Double(D[i]) }
        @inline(__always) func eget(_ i: Int) -> Double { Double(E[i]) }
        for z in z0...z1 {
            let dz = g.min.z + (Double(z) + 0.5) * g.vz - p.z
            for y in y0...y1 {
                let dy = g.min.y + (Double(y) + 0.5) * g.vy - p.y
                for x in x0...x1 {
                    let dx = g.min.x + (Double(x) + 0.5) * g.vx - p.x
                    let d2 = dx * dx + dy * dy + dz * dz
                    if d2 > r2 { continue }
                    let f = 1 - d2 / r2, a = f * strength * 255
                    let vi = x + nx * (y + ny * z), i = vi * 4, k = K[vi], sh = S[vi] != 0
                    switch mode {
                    case .water:
                        if sh {
                            D[i + 2] = clampU8(Swift.max(dget(i + 2), f * 380))
                            D[i + 1] = clampU8(dget(i + 1) - a * 3.5)
                            E[i] = clampU8(eget(i) - a * 3)
                        }
                        if k == rim {
                            if D[i] < 120 { D[i] = clampU8(dget(i) - a * 4) } else if D[i] > 135 { D[i] = clampU8(Swift.max(135, dget(i) - a)) }
                        } else if k == tyre {
                            if D[i] > 150 { D[i] = clampU8(Swift.max(150, dget(i) - a)) }
                        } else {
                            let floor: Double = D[i + 3] > 90 ? 62 : 138
                            if dget(i) > floor { D[i] = clampU8(Swift.max(floor, dget(i) - a * 2.2)) }
                        }
                    case .pre:
                        if !sh { break }
                        if D[i + 1] < 185 { D[i + 1] = clampU8(Swift.min(185, dget(i + 1) + a * 1.6)) }
                        if D[i + 1] > 110 { E[i + 3] = 0 }
                        D[i + 2] = clampU8(Swift.max(dget(i + 2), f * 110))
                        if k < rim { D[i + 3] = clampU8(dget(i + 3) + a * 2.2) }
                    case .shampoo:
                        if !sh { break }
                        D[i + 1] = clampU8(dget(i + 1) + a * 2.2)
                        D[i + 2] = clampU8(Swift.max(dget(i + 2), f * 110))
                        if D[i + 1] > 110 { E[i + 3] = 0 }
                    case .mitt:
                        if k >= rim { break }
                        let soapy = D[i + 1] > 12 || (mittLoad > 0 && D[i + 2] > 20)
                        if soapy || !sh {
                            if D[i] > 150 && f > 0.5 && sh { scratch += (f - 0.5) * strength }
                            if D[i] > 30 { E[i + 2] = clampU8(eget(i + 2) + a * 0.5) }
                            D[i] = clampU8(dget(i) - a * 5)
                            if D[i + 1] > 0 {
                                mittLoad = Swift.min(4000, mittLoad + Swift.min(dget(i + 1), a * 5))
                                D[i + 2] = clampU8(Swift.max(dget(i + 2), 95))
                            } else {
                                mittLoad = Swift.max(0, mittLoad - a * 0.15)
                            }
                            smear(vi, a * 5, push, keep: 40, carry: 0.3)
                            if sh, let dir, D[i + 1] < 150 { E[i + 3] = UInt8(wipeAxis(vi, dir)) }
                        } else if D[i] > 30 {
                            flags.mittNoFoam += f
                        }
                    case .iron:
                        if sh { E[i] = clampU8(eget(i) + a) }
                    case .tireClean:
                        if sh && D[i + 1] < 235 { D[i + 1] = clampU8(Swift.min(235, dget(i + 1) + a)) }
                    case .tbrush:
                        if D[i + 1] > 40 {
                            if k == tyre {
                                if D[i] > 10 { E[i + 2] = clampU8(eget(i + 2) + a * 3) }
                                D[i] = clampU8(dget(i) - a * 2.6)
                            } else if k == rim && D[i] > 100 {
                                D[i] = clampU8(Swift.max(100, dget(i) - a))
                            }
                            smear(vi, a * 1.2, push)
                            if sh, let dir, D[i + 1] < 150 { E[i + 3] = UInt8(wipeAxis(vi, dir)) }
                        }
                    case .blow:
                        let w = dget(i + 2)
                        if w == 0 || !sh { break }
                        D[i + 2] = clampU8(w - Swift.min(w, a * 3 + 1))
                    case .towel:
                        if D[i] > 150 && f > 0.5 { scratch += (f - 0.5) * strength * 0.5 }
                        D[i + 2] = clampU8(dget(i + 2) - a * 5)
                        D[i + 1] = clampU8(dget(i + 1) - a * 2)
                        E[i] = clampU8(eget(i) - a * 2)
                    case .dress:
                        if k != tyre { break }
                        if D[i + 1] < 25 && D[i] < 95 { D[i + 3] = clampU8(dget(i + 3) + a * 2.6) } else { flags.dressBlocked += f }
                    }
                }
            }
        }
        markDirty(z0 - 2, z1 + 2)
    }

    /// The axis the streaks of a wipe lie across, snapped to WDIRS; stored as (index+1)·18.
    func wipeAxis(_ vi: Int, _ dir: Vec3) -> Int {
        let a = Double(normalP[vi * 3]), b = Double(normalP[vi * 3 + 1]), c = Double(normalP[vi * 3 + 2])
        let mx = b * dir.z - c * dir.y, my = c * dir.x - a * dir.z, mz = a * dir.y - b * dir.x
        var best = 0, bd = -1.0
        for (k, w) in WipeAxes.dirs.enumerated() {
            let d = abs(mx * w.x + my * w.y + mz * w.z)
            if d > bd { bd = d; best = k }
        }
        return (best + 1) * WipeAxes.step
    }

    /// A settled bead soaks back in (`wash.wet`).
    public func wet(at p: Vec3, amount: Double) {
        guard let vi = grid.voxel(at: p) else { return }
        let i = vi * 4 + 2
        if tex1[i] < 110 {
            tex1[i] = clampU8(Swift.min(110, Double(tex1[i]) + amount))
            let z = grid.coords(vi).z
            markDirty(z, z)
        }
    }

    private func smear(_ vi: Int, _ amount: Double, _ push: Int, keep: Double = 52, carry: Double = 0.85) {
        let D = tex1, E = tex2, i = vi * 4, g = Double(D[i + 1])
        let take = Swift.min(g - keep, amount)
        if take <= 0 { return }
        D[i + 1] = clampU8(g - take)
        let t = vi + push
        if push != 0 && t >= 0 && t < voxelCount && shellP[t] != 0 {
            let tj = t * 4, gt = Double(D[tj + 1]), mv = Swift.min(take * carry, 255 - gt)
            if mv > 0 {
                E[tj + 2] = clampU8((Double(E[tj + 2]) * gt + Double(E[i + 2]) * mv) / (gt + mv))
                D[tj + 1] = clampU8(gt + mv)
            }
        }
    }

    // MARK: step

    /// Accumulates dt (capped at 2 steps) and runs whole fixed 1/30 s steps.
    public func update(dt: Double) {
        acc = Swift.min(acc + dt, Self.stepInterval * 2)
        while acc >= Self.stepInterval {
            acc -= Self.stepInterval
            step()
        }
    }

    /// One flow step: every shell voxel hands part of its fluid to the voxel downhill of it, bottom-up.
    public func step() {
        let D = tex1, E = tex2, down = downP, rate = rateP, frate = frateP, K = kindP, order = orderP
        stepCount += 1
        let slow = stepCount % 90 == 0
        var s = lcg
        let rimK = CarPartKind.rim.rawValue
        let STAY = WashGeometry.stay
        let nxy = grid.nx * grid.ny
        var zlo = Int.max, zhi = Int.min
        for o in 0..<orderCount {
            let i = Int(order[o]), j = i * 4
            if (D[j + 1] | D[j + 2] | E[j]) == 0 { continue }
            let z = i / nxy
            if z < zlo { zlo = z }
            if z > zhi { zhi = z }
            let t32 = down[i], t = Int(t32), r = Double(rate[i]), tj = t * 4
            let rnd = s.next()

            // water
            let b = Double(D[j + 2])
            if b > 120 {
                if t32 == STAY {
                    D[j + 2] = clampU8(b - 2)
                } else {
                    let m = Double(Int((b - 120) * 0.4 * r + rnd))
                    if m > 0 {
                        D[j + 2] = clampU8(b - m)
                        let g0 = Double(D[j + 1]), carry = Swift.min(g0, m * 1.3)
                        if carry > 0 { D[j + 1] = clampU8(g0 - carry) }
                        if t >= 0 {
                            D[tj + 2] = clampU8(Double(D[tj + 2]) + m * 2.5)
                            E[tj] = clampU8(Double(E[tj]) - m * 0.6)
                            if carry > 0 {
                                let gt = Double(D[tj + 1]), mv = Swift.min(carry * 0.8, 255 - gt)
                                if mv > 0 {
                                    E[tj + 2] = clampU8((Double(E[tj + 2]) * gt + Double(E[j + 2]) * mv) / (gt + mv))
                                    D[tj + 1] = clampU8(gt + mv)
                                }
                            }
                        } else {
                            pendingDrips.append(DripEvent(voxel: i, kind: .water, mass: m, red: 0))
                            if carry > 6 { pendingDrips.append(DripEvent(voxel: i, kind: .foam, mass: carry, red: Double(E[j + 2]))) }
                        }
                    }
                }
            }
            // foam
            let g = Double(D[j + 1])
            if g > 0 {
                if slow { D[j + 1] = clampU8(g - (t32 == STAY && g > 70 ? 3 : 1)) }
                if g > 60 && t32 != STAY {
                    let m = Double(Int((g - 60) * (t >= 0 ? 0.004 : 0.002) * Double(frate[i]) + rnd * 0.9))
                    if m > 0 {
                        if t >= 0 {
                            let gt = Double(D[tj + 1]), mv = Swift.min(m, 255 - gt)
                            if mv > 0 {
                                E[tj + 2] = clampU8((Double(E[tj + 2]) * gt + Double(E[j + 2]) * mv) / (gt + mv))
                                D[tj + 1] = clampU8(gt + mv)
                                D[j + 1] = clampU8(Double(D[j + 1]) - mv)
                                if gt + mv > 120 { E[tj + 3] = 0 }
                            }
                        } else {
                            D[j + 1] = clampU8(Double(D[j + 1]) - m)
                            pendingDrips.append(DripEvent(voxel: i, kind: .foam, mass: m, red: Double(E[j + 2])))
                        }
                    }
                }
                if D[j + 1] == 0 { E[j + 2] = 0; E[j + 3] = 0 }
            }
            // iron remover
            let L = Double(E[j])
            if L > 0 {
                if K[i] == rimK && L > 25 && D[j] > 28 {
                    if rnd < 0.34 { E[j + 1] = clampU8(Double(E[j + 1]) + 1) }
                    if rnd > 0.72 { D[j] = clampU8(Double(D[j]) - 1) }
                }
                if L > 55 && t32 != STAY {
                    let m = Double(Int((L - 55) * 0.07 * r + rnd))
                    if m > 0 {
                        if t >= 0 {
                            let lt = Double(E[tj]), mv = Swift.min(m, 255 - lt)
                            if mv > 0 {
                                E[tj + 1] = clampU8((Double(E[tj + 1]) * lt + Double(E[j + 1]) * mv) / (lt + mv))
                                E[tj] = clampU8(lt + mv)
                                E[j] = clampU8(Double(E[j]) - mv)
                            }
                        } else {
                            E[j] = clampU8(Double(E[j]) - m)
                            pendingDrips.append(DripEvent(voxel: i, kind: .iron, mass: m, red: Double(E[j + 1])))
                        }
                    }
                }
                if E[j] == 0 { E[j + 1] = 0 }
            }
        }
        lcg = s
        if zlo <= zhi { markDirty(zlo - 1, zhi + 1) }
    }

    // MARK: progress

    public func averages() -> WashAverages {
        func avg(_ list: [Int32]) -> ChannelAverages {
            var r = 0.0, g = 0.0, b = 0.0, a = 0.0, e = 0.0
            for v in list {
                let j = Int(v) * 4
                r += Double(tex1[j]); g += Double(tex1[j + 1]); b += Double(tex1[j + 2]); a += Double(tex1[j + 3]); e += Double(tex2[j])
            }
            let m = 1 / (255 * Double(Swift.max(1, list.count)))
            return ChannelAverages(dirt: r * m, foam: g * m, wet: b * m, chem: a * m, iron: e * m)
        }
        return WashAverages(body: avg(geometry.surfBody), rim: avg(geometry.surfRim), tire: avg(geometry.surfTire))
    }

    public func progress() -> WashProgress {
        let A = averages(), I = initial
        let main = clamp01((0.26 - A.body.dirt) / 0.22)
        var p = WashProgress()
        p.rim = clamp01(1 - (A.rim.dirt - 0.03) / (I.rim.dirt - 0.03)) * clamp01(1.15 - A.rim.iron * 2.5)
        p.tire = clamp01(1 - (A.tire.dirt - 0.04) / (I.tire.dirt - 0.04)) * clamp01(1.1 - A.tire.foam * 2)
        p.pre = clamp01((I.body.dirt - A.body.dirt) / (I.body.dirt - 0.27))
        p.main = main * clamp01(1.1 - A.body.foam * 2.5)
        p.dry = main > 0.85 ? clamp01(1 - (A.body.wet - 0.03) / 0.4) : 0
        p.shine = A.tire.foam < 0.08 ? clamp01(A.tire.chem / 0.8) : 0
        p.raw = A
        return p
    }

    /// Restores the scratch accumulator (for save/restore and tests).
    public func setScratch(_ v: Double) { scratch = v }
}
