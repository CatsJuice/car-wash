import Foundation

/// floor.js: what ends up on the ground. A 256 × 336 RGBA8 map (R red runoff, G foam, B water, A unused) over a
/// 6.4 × 8.4 m area centred on the origin, 0.025 m per texel. Row-major, x fastest, row 0 at z = −4.2.
/// Shader uniforms: uFloorMin = (−3.2, −4.2), uFloorInv = (1/6.4, 1/8.4).
public final class FloorFluid {
    public static let width = 6.4, length = 8.4, res = 0.025
    public let nx: Int, nz: Int
    public private(set) var data: [UInt8]
    public private(set) var isDirty = true
    private var clock = 0.0
    private var row = 0
    private var box = (x0: 1_000_000_000, x1: -1, z0: 1_000_000_000, z1: -1)

    public init() {
        nx = Int(jsRound(Self.width / Self.res)); nz = Int(jsRound(Self.length / Self.res))
        data = Array(repeating: 0, count: nx * nz * 4)
    }

    public var shaderMin: SIMD2<Float> { SIMD2(Float(-Self.width / 2), Float(-Self.length / 2)) }
    public var shaderInv: SIMD2<Float> { SIMD2(Float(1 / Self.width), Float(1 / Self.length)) }

    public func reset() {
        for i in 0..<data.count { data[i] = 0 }
        isDirty = true
        box = (1_000_000_000, -1, 1_000_000_000, -1)
    }

    /// Returns true (and clears the flag) if the texture needs re-uploading.
    public func takeDirty() -> Bool { let d = isDirty; isDirty = false; return d }

    public func value(x: Int, z: Int, channel: Int) -> UInt8 { data[(x + z * nx) * 4 + channel] }

    /// ch: 0 red runoff, 1 foam, 2 water. rad in texels.
    public func deposit(x: Double, z: Double, channel ch: Int, amount: Double, radius rad: Int = 1) {
        let cx = Int(((x + Self.width / 2) / Self.res).rounded(.down)), cz = Int(((z + Self.length / 2) / Self.res).rounded(.down))
        for dz in -rad...rad {
            for dx in -rad...rad {
                let X = cx + dx, Z = cz + dz
                if X < 0 || Z < 0 || X >= nx || Z >= nz { continue }
                let f = 1 - Double(dx * dx + dz * dz) / Double(rad * rad + 1)
                if f <= 0 { continue }
                let i = (X + Z * nx) * 4
                data[i + ch] = clampU8(Double(data[i + ch]) + amount * f)
                if ch == 2 {
                    data[i + 1] = clampU8(Double(data[i + 1]) - amount * f * 0.5)
                    data[i] = clampU8(Double(data[i]) - amount * f * 0.25)
                }
            }
        }
        box.x0 = min(box.x0, cx - rad); box.x1 = max(box.x1, cx + rad); box.z0 = min(box.z0, cz - rad); box.z1 = max(box.z1, cz + rad)
        isDirty = true
    }

    /// Fluids sink through the grating every 0.1 s (nz/12 rows round-robin), then puddles spread.
    public func update(dt: Double, rng: inout SimRandom) {
        clock += dt
        if clock > 0.1 {
            clock = 0
            let rows = Int((Double(nz) / 12).rounded(.up))
            for _ in 0..<rows {
                let z = row
                row = (row + 1) % nz
                var i = z * nx * 4
                for _ in 0..<nx {
                    if data[i + 1] != 0 { data[i + 1] = clampU8(Double(data[i + 1]) - (data[i + 1] > 120 ? 4 : 2)) }
                    if data[i + 2] > 70 { data[i + 2] = clampU8(Double(data[i + 2]) - 3) }
                    if data[i] != 0 && data[i + 2] < 90 { data[i] = clampU8(Double(data[i]) - 1) }
                    i += 4
                }
            }
            spread(&rng)
            isDirty = true
        }
    }

    private func spread(_ rng: inout SimRandom) {
        if box.x1 < box.x0 { return }
        let x0 = max(1, box.x0 - 1), x1 = min(nx - 2, box.x1 + 1), z0 = max(1, box.z0 - 1), z1 = min(nz - 2, box.z1 + 1)
        let off = [4, -4, nx * 4, -nx * 4]
        if x0 <= x1 && z0 <= z1 {
            for z in z0...z1 {
                for x in x0...x1 {
                    let i = (x + z * nx) * 4
                    for ch in 0..<3 {
                        let v = Double(data[i + ch])
                        if v < (ch == 1 ? 110 : 60) { continue }
                        let j = i + off[Int(rng.next() * 4)]
                        let d = v - Double(data[j + ch])
                        if d < 24 { continue }
                        let m = d * (ch == 1 ? 0.12 : 0.3)
                        data[i + ch] = clampU8(v - m)
                        data[j + ch] = clampU8(Double(data[j + ch]) + m * 0.96)
                    }
                }
            }
        }
        box = (x0, x1, z0, z1)
    }
}
