//
//  RoomBuilder.swift
//  CarWash
//
//  room.js / props.js in code: the bay (grating floor, walls, splash panels,
//  hexagon LED ceiling, light strips, drain, bay markings, pressure washer)
//  and the pegboard wall with stand-ins for every pickable item.
//

import Foundation
import simd

/// Surface parameters shared by the room and the car (linear colours).
struct SurfaceMaterial {
    var baseColor = Float4(1, 1, 1, 1)
    var metallic: Float = 0
    var roughness: Float = 1
    var clearcoat: Float = 0
    var clearcoatRoughness: Float = 0
    var emissive = Float3.zero
    var unlit = false
    /// 0 none, 1 floor grating + fluid, 2 pegboard, 3 shutter
    var pattern = 0
    var envIntensity: Float = 1
    var castsShadow = false
    var receivesShadow = true
    var transparent = false
    var doubleSided = false

    static func srgb(_ hex: UInt32) -> Float4 {
        func c(_ v: UInt32) -> Float {
            let f = Float(v) / 255
            return f <= 0.04045 ? f / 12.92 : pow((f + 0.055) / 1.055, 2.4)
        }
        return Float4(c((hex >> 16) & 0xff), c((hex >> 8) & 0xff), c(hex & 0xff), 1)
    }

    static func standard(_ hex: UInt32, rough: Float, metal: Float = 0) -> SurfaceMaterial {
        SurfaceMaterial(baseColor: srgb(hex), metallic: metal, roughness: rough)
    }

    static func light(_ r: Float, _ g: Float, _ b: Float) -> SurfaceMaterial {
        SurfaceMaterial(baseColor: Float4(r, g, b, 1), unlit: true, receivesShadow: false)
    }
}

/// CPU geometry for one material.
final class MeshBuilder {
    var vertices: [Vertex] = []
    var indices: [UInt32] = []

    func addQuad(_ p0: Float3, _ p1: Float3, _ p2: Float3, _ p3: Float3, normal n: Float3) {
        let b = UInt32(vertices.count)
        let t = simd_normalize(p1 - p0)
        let tangent = Float4(t, 1)
        vertices.append(Vertex(position: p0, normal: n, uv0: Float2(0, 0), tangent: tangent))
        vertices.append(Vertex(position: p1, normal: n, uv0: Float2(1, 0), tangent: tangent))
        vertices.append(Vertex(position: p2, normal: n, uv0: Float2(1, 1), tangent: tangent))
        vertices.append(Vertex(position: p3, normal: n, uv0: Float2(0, 1), tangent: tangent))
        indices += [b, b + 1, b + 2, b, b + 2, b + 3]
    }

    /// Axis-aligned box in the frame `m`, centred at `c`.
    func addBox(_ c: Float3, _ s: Float3, _ m: Float4x4 = .identity) {
        let h = s * 0.5
        let n3 = m.upperLeft3x3
        func P(_ x: Float, _ y: Float, _ z: Float) -> Float3 { m.transformPoint(c + Float3(x * h.x, y * h.y, z * h.z)) }
        func N(_ v: Float3) -> Float3 { simd_normalize(n3 * v) }
        addQuad(P(-1, -1, 1), P(1, -1, 1), P(1, 1, 1), P(-1, 1, 1), normal: N(Float3(0, 0, 1)))
        addQuad(P(1, -1, -1), P(-1, -1, -1), P(-1, 1, -1), P(1, 1, -1), normal: N(Float3(0, 0, -1)))
        addQuad(P(1, -1, 1), P(1, -1, -1), P(1, 1, -1), P(1, 1, 1), normal: N(Float3(1, 0, 0)))
        addQuad(P(-1, -1, -1), P(-1, -1, 1), P(-1, 1, 1), P(-1, 1, -1), normal: N(Float3(-1, 0, 0)))
        addQuad(P(-1, 1, 1), P(1, 1, 1), P(1, 1, -1), P(-1, 1, -1), normal: N(Float3(0, 1, 0)))
        addQuad(P(-1, -1, -1), P(1, -1, -1), P(1, -1, 1), P(-1, -1, 1), normal: N(Float3(0, -1, 0)))
    }

    /// Upright cylinder (Y axis) in the frame `m`.
    func addCylinder(_ c: Float3, radius r: Float, height h: Float, segments: Int = 18, _ m: Float4x4 = .identity) {
        let n3 = m.upperLeft3x3
        let base = UInt32(vertices.count)
        for i in 0...segments {
            let a = Float(i) / Float(segments) * 2 * .pi
            let d = Float3(cos(a), 0, sin(a))
            let t = Float3(-sin(a), 0, cos(a))
            let n = simd_normalize(n3 * d)
            let tw = Float4(simd_normalize(n3 * t), 1)
            vertices.append(Vertex(position: m.transformPoint(c + d * r + Float3(0, -h / 2, 0)), normal: n, tangent: tw))
            vertices.append(Vertex(position: m.transformPoint(c + d * r + Float3(0, h / 2, 0)), normal: n, tangent: tw))
        }
        for i in 0..<UInt32(segments) {
            let a = base + i * 2
            indices += [a, a + 2, a + 1, a + 1, a + 2, a + 3]
        }
        // caps
        for (y, ny) in [(h / 2, Float(1)), (-h / 2, Float(-1))] {
            let centre = UInt32(vertices.count)
            let n = simd_normalize(n3 * Float3(0, ny, 0))
            vertices.append(Vertex(position: m.transformPoint(c + Float3(0, y, 0)), normal: n))
            for i in 0...segments {
                let a = Float(i) / Float(segments) * 2 * .pi
                vertices.append(Vertex(position: m.transformPoint(c + Float3(cos(a) * r, y, sin(a) * r)), normal: n))
            }
            for i in 0..<UInt32(segments) {
                if ny > 0 { indices += [centre, centre + i + 2, centre + i + 1] } else { indices += [centre, centre + i + 1, centre + i + 2] }
            }
        }
    }

    /// UV sphere of radius 1 (beads).
    static func sphere(segments: Int = 10, rings: Int = 7) -> MeshBuilder {
        let b = MeshBuilder()
        for r in 0...rings {
            let v = Float(r) / Float(rings) * .pi
            for s in 0...segments {
                let u = Float(s) / Float(segments) * 2 * .pi
                let p = Float3(sin(v) * cos(u), cos(v), sin(v) * sin(u))
                b.vertices.append(Vertex(position: p, normal: p))
            }
        }
        let row = UInt32(segments + 1)
        for r in 0..<UInt32(rings) {
            for s in 0..<UInt32(segments) {
                let a = r * row + s, c = a + row
                b.indices += [a, a + 1, c, a + 1, c + 1, c]
            }
        }
        return b
    }
}

struct RoomPart {
    let material: SurfaceMaterial
    let builder: MeshBuilder
}

struct WallPick {
    let item: ItemID
    let box: BoundingBox
}

enum RoomBuilder {
    static let W: Float = 9, L: Float = 12.5, H: Float = 3.7

    static func build() -> (parts: [RoomPart], picks: [WallPick]) {
        var parts: [RoomPart] = []
        var picks: [WallPick] = []
        func part(_ m: SurfaceMaterial, _ fill: (MeshBuilder) -> Void) {
            let b = MeshBuilder(); fill(b)
            if !b.indices.isEmpty { parts.append(RoomPart(material: m, builder: b)) }
        }
        let W = Self.W, L = Self.L, H = Self.H

        // floor
        var floorM = SurfaceMaterial.standard(0x3b3e43, rough: 0.75)
        floorM.pattern = 1; floorM.envIntensity = 0.9; floorM.baseColor = Float4(1, 1, 1, 1)
        part(floorM) { $0.addQuad(Float3(-W / 2, 0, L / 2), Float3(W / 2, 0, L / 2), Float3(W / 2, 0, -L / 2), Float3(-W / 2, 0, -L / 2), normal: Float3(0, 1, 0)) }

        // walls
        part(.standard(0x2a2d32, rough: 0.85)) { b in
            b.addQuad(Float3(-W / 2, 0, -L / 2), Float3(-W / 2, 0, L / 2), Float3(-W / 2, H, L / 2), Float3(-W / 2, H, -L / 2), normal: Float3(1, 0, 0))
            b.addQuad(Float3(W / 2, 0, L / 2), Float3(W / 2, 0, -L / 2), Float3(W / 2, H, -L / 2), Float3(W / 2, H, L / 2), normal: Float3(-1, 0, 0))
            b.addQuad(Float3(W / 2, 0, -L / 2), Float3(-W / 2, 0, -L / 2), Float3(-W / 2, H, -L / 2), Float3(W / 2, H, -L / 2), normal: Float3(0, 0, 1))
        }
        var shutter = SurfaceMaterial.standard(0x5d6268, rough: 0.5, metal: 0.5)
        shutter.pattern = 3
        part(shutter) { $0.addQuad(Float3(-W / 2, 0, L / 2), Float3(W / 2, 0, L / 2), Float3(W / 2, H, L / 2), Float3(-W / 2, H, L / 2), normal: Float3(0, 0, -1)) }
        part(.standard(0xbfc4c9, rough: 0.4, metal: 0.1)) { b in
            let x = -W / 2 + 0.01, x2 = W / 2 - 0.01, z = -L / 2 + 0.01
            b.addQuad(Float3(x, 0, -L / 2), Float3(x, 0, L / 2), Float3(x, 0.8, L / 2), Float3(x, 0.8, -L / 2), normal: Float3(1, 0, 0))
            b.addQuad(Float3(x2, 0, L / 2), Float3(x2, 0, -L / 2), Float3(x2, 1.5, -L / 2), Float3(x2, 1.5, L / 2), normal: Float3(-1, 0, 0))
            b.addQuad(Float3(W / 2, 0, z), Float3(-W / 2, 0, z), Float3(-W / 2, 1.5, z), Float3(W / 2, 1.5, z), normal: Float3(0, 0, 1))
        }
        part(.standard(0x0c0d0f, rough: 1)) { $0.addQuad(Float3(-W / 2, H, -L / 2), Float3(W / 2, H, -L / 2), Float3(W / 2, H, L / 2), Float3(-W / 2, H, L / 2), normal: Float3(0, -1, 0)) }

        // hexagon LED ceiling
        part(.light(7, 7.2, 7.6)) { b in
            let R: Float = 0.62, th: Float = 0.035, y = H - 0.35
            var seen = Set<String>()
            for r in 0..<9 {
                for c in 0..<5 {
                    let cx = (Float(c) - 2) * R * 1.5
                    let cz = (Float(r) - 4) * R * sqrt(3) + (c % 2 == 1 ? R * sqrt(3) / 2 : 0)
                    for k in 0..<6 {
                        let a0 = Float(k) * .pi / 3, a1 = a0 + .pi / 3
                        let x0 = cx + R * cos(a0), z0 = cz + R * sin(a0), x1 = cx + R * cos(a1), z1 = cz + R * sin(a1)
                        let key = "\(Int(((x0 + x1) * 50).rounded()))_\(Int(((z0 + z1) * 50).rounded()))"
                        if seen.contains(key) { continue }
                        seen.insert(key)
                        let m = Float4x4.translation(Float3((x0 + x1) / 2, y, (z0 + z1) / 2)) * Float4x4.rotationY(-atan2(z1 - z0, x1 - x0))
                        b.addBox(.zero, Float3(hypot(x1 - x0, z1 - z0) * 0.96, th, th * 1.6), m)
                    }
                }
            }
        }
        // linear lights on the side and back walls
        part(.light(6, 6.2, 6.6)) { b in
            for sx: Float in [-1, 1] {
                for y: Float in [2.75, 1.85] {
                    if sx < 0 && y < 2 { continue }
                    b.addBox(Float3(sx * (W / 2 - 0.03), y, 0), Float3(0.04, 0.1, L - 1.5))
                }
            }
            b.addBox(Float3(0, 2.6, -L / 2 + 0.03), Float3(W - 2, 0.12, 0.04))
        }
        // drain channel, bay markings
        part(.standard(0x8d9298, rough: 0.35, metal: 1)) { $0.addBox(Float3(W / 2 - 1, 0.004, 0), Float3(0.22, 0.012, L - 2)) }
        part(.standard(0xf2c21a, rough: 0.6)) { b in
            for (w, l, x, z): (Float, Float, Float, Float) in [(0.07, 6.6, -1.75, 0), (0.07, 6.6, 1.75, 0), (3.57, 0.07, 0, 3.3), (3.57, 0.07, 0, -3.3)] {
                b.addBox(Float3(x, 0.003, z), Float3(w, 0.002, l))
            }
        }
        // pressure washer unit
        let unitM = Float4x4.translation(Float3(W / 2 - 0.6, 0, -L / 2 + 0.7)) * Float4x4.rotationY(-0.5)
        var yellow = SurfaceMaterial.standard(0xf2c21a, rough: 0.45); yellow.castsShadow = true
        part(yellow) { $0.addBox(Float3(0, 0.33, 0), Float3(0.55, 0.5, 0.4), unitM) }
        var dark = SurfaceMaterial.standard(0x17181b, rough: 0.5); dark.castsShadow = true
        part(dark) { b in
            b.addBox(Float3(0, 0.63, 0), Float3(0.5, 0.12, 0.36), unitM)
            for i in 0..<7 { b.addBox(Float3(-0.08, 0.2 + Float(i) * 0.03, 0.203), Float3(0.3, 0.012, 0.01), unitM) }
            b.addBox(Float3(0, 1.09, -0.17), Float3(0.5, 0.032, 0.032), unitM)
        }
        part(.standard(0x111111, rough: 0.9)) { b in
            for dx: Float in [-0.2, 0.2] { b.addCylinder(Float3(0, 0, 0), radius: 0.09, height: 0.05, segments: 20, unitM * Float4x4.translation(Float3(dx, 0.09, 0.2)) * Float4x4.rotationX(.pi / 2)) }
        }
        part(.standard(0xc4c8cc, rough: 0.3, metal: 1)) { b in
            for dx: Float in [-0.24, 0.24] { b.addCylinder(Float3(dx, 0.72, -0.17), radius: 0.014, height: 0.75, segments: 10, unitM) }
        }

        // ---- pegboard wall: local frame (board in XY facing +Z), turned to face +X on the left wall
        let wall = Float4x4.translation(Float3(-W / 2 + 0.03, 0.9, 0)) * Float4x4.rotationY(.pi / 2)
        let BW: Float = 5.2, BH: Float = 1.75
        var peg = SurfaceMaterial.standard(0xeceae4, rough: 0.75); peg.pattern = 2
        part(peg) { $0.addBox(Float3(0, BH / 2, 0), Float3(BW, BH, 0.02), wall) }
        let frameM = SurfaceMaterial.standard(0x15171a, rough: 0.5, metal: 0.6)
        part(frameM) { b in
            for (w, h, x, y): (Float, Float, Float, Float) in [(BW + 0.08, 0.04, 0, -0.02), (BW + 0.08, 0.04, 0, BH + 0.02), (0.04, BH + 0.08, -BW / 2 - 0.02, BH / 2), (0.04, BH + 0.08, BW / 2 + 0.02, BH / 2)] {
                b.addBox(Float3(x, y, 0.005), Float3(w, h, 0.05), wall)
            }
            b.addBox(Float3(0, BH + 0.13, 0.08), Float3(BW, 0.03, 0.16), wall)
        }
        part(.light(5, 4.7, 4.2)) { $0.addBox(Float3(0, BH + 0.1, 0.1), Float3(BW - 0.2, 0.03, 0.04), wall) }
        var wood = SurfaceMaterial.standard(0x9c7446, rough: 0.6); wood.castsShadow = true
        part(wood) { b in
            for y: Float in [1.08, 0.5, 1.47] { b.addBox(Float3(-1.25, y, 0.095), Float3(2.5, 0.025, 0.17), wall) }
        }

        func pick(_ id: ItemID, _ c: Float3, _ s: Float3) {
            var bb = BoundingBox.empty
            bb.expand(BoundingBox(min: c - s * 0.5 - Float3(repeating: 0.02), max: c + s * 0.5 + Float3(repeating: 0.02)), transform: wall)
            picks.append(WallPick(item: id, box: bb))
        }
        // sprayer bottles (top shelf): iron, tire, shine
        let chem: [ItemID: UInt32] = [.iron: 0x6d3bd1, .tire: 0xf08a1c, .pre: 0x3aa5f0, .shampoo: 0xf05a8a, .shine: 0x14a37a]
        var x: Float = -2.35
        for id in [ItemID.iron, .tire, .shine] {
            var m = SurfaceMaterial.standard(chem[id]!, rough: 0.3); m.clearcoat = 0.6; m.clearcoatRoughness = 0.1; m.castsShadow = true
            let x0 = x
            part(m) { b in
                for i in 0..<3 { b.addCylinder(Float3(x0 + Float(i) * 0.115, 1.093 + 0.085, 0.1), radius: 0.032, height: 0.17, segments: 16, wall) }
            }
            part(.standard(0x111214, rough: 0.45)) { b in
                for i in 0..<3 { b.addBox(Float3(x0 + Float(i) * 0.115, 1.093 + 0.2, 0.1), Float3(0.03, 0.06, 0.05), wall) }
            }
            pick(id, Float3(x0 + 0.115, 1.093 + 0.12, 0.1), Float3(0.34, 0.26, 0.1))
            x += 0.115 * 3 + 0.36
        }
        // jugs (bottom shelf): pre, shampoo
        x = -2.25
        for id in [ItemID.pre, .shampoo] {
            var m = SurfaceMaterial.standard(chem[id]!, rough: 0.32); m.clearcoat = 0.25; m.castsShadow = true
            let x0 = x
            part(m) { b in
                for i in 0..<3 { b.addBox(Float3(x0 + Float(i) * 0.19, 0.513 + 0.11, 0.1), Float3(0.15, 0.22, 0.1), wall) }
            }
            part(.standard(0x111214, rough: 0.45)) { b in
                for i in 0..<3 { b.addCylinder(Float3(x0 + Float(i) * 0.19 + 0.03, 0.513 + 0.24, 0.1), radius: 0.025, height: 0.04, segments: 12, wall) }
            }
            pick(id, Float3(x0 + 0.19, 0.513 + 0.12, 0.1), Float3(0.55, 0.26, 0.12))
            x += 0.19 * 3 + 0.25
        }
        // folded towels
        for (i, c) in [UInt32(0x7d848c), 0xf07a1c, 0x7d848c, 0x3a78c9].enumerated() {
            part(.standard(c, rough: 1)) { $0.addBox(Float3(-0.28, 0.53 + Float(i) * 0.036, 0.1), Float3(0.3, 0.035, 0.15), wall) }
        }
        pick(.towel, Float3(-0.28, 0.6, 0.1), Float3(0.3, 0.16, 0.15))

        // tools on hooks
        let steel = SurfaceMaterial.standard(0xcfd2d6, rough: 0.3, metal: 1)
        part(steel) { b in
            for (hx, hy, len): (Float, Float, Float) in [(0.6, 1.415, 0.1), (0.95, 1.435, 0.1), (1.35, 1.452, 0.1), (1.55, 1.452, 0.1), (1.92, 1.325, 0.14), (2.2, 1.325, 0.14),
                                                         (0.55, 1.07, 0.1), (0.85, 1.07, 0.1), (1.2, 1.06, 0.1), (1.45, 1.05, 0.1)] {
                b.addCylinder(.zero, radius: 0.005, height: len, segments: 8, wall * Float4x4.translation(Float3(hx, hy, len / 2)) * Float4x4.rotationX(.pi / 2))
            }
            b.addCylinder(.zero, radius: 0.008, height: 0.7, segments: 8, wall * Float4x4.translation(Float3(2.05, 0.95, 0.09)) * Float4x4.rotationZ(.pi / 2))
        }
        // pressure gun: yellow body, black grip, steel lance
        part(.standard(0xf2bd0c, rough: 0.42)) { $0.addBox(Float3(0.75, 1.45, 0.06), Float3(0.22, 0.06, 0.05), wall) }
        part(.standard(0x111214, rough: 0.45)) { $0.addBox(Float3(0.62, 1.40, 0.06), Float3(0.04, 0.12, 0.04), wall) }
        part(.standard(0xc9ccd0, rough: 0.25, metal: 1)) { $0.addCylinder(.zero, radius: 0.008, height: 0.36, segments: 10, wall * Float4x4.translation(Float3(1.0, 1.45, 0.06)) * Float4x4.rotationZ(.pi / 2)) }
        pick(.gun, Float3(0.8, 1.43, 0.06), Float3(0.62, 0.16, 0.1))
        // PA foam pots: clear pot with coloured liquid
        for (id, px) in [(ItemID.shampoo, Float(1.35)), (.pre, 1.55)] {
            var m = SurfaceMaterial.standard(chem[id]!, rough: 0.15); m.clearcoat = 1; m.castsShadow = true
            part(m) { $0.addCylinder(Float3(px, 1.38, 0.07), radius: 0.045, height: 0.16, segments: 18, wall) }
            part(.standard(0x111214, rough: 0.45)) { $0.addBox(Float3(px, 1.48, 0.07), Float3(0.05, 0.04, 0.05), wall) }
            pick(id, Float3(px, 1.4, 0.07), Float3(0.12, 0.24, 0.12))
        }
        // blower
        part(.standard(0x1a1b1e, rough: 0.5)) { $0.addCylinder(.zero, radius: 0.04, height: 0.36, segments: 18, wall * Float4x4.translation(Float3(2.05, 1.4, 0.1)) * Float4x4.rotationZ(.pi / 2)) }
        part(.standard(0xd9281e, rough: 0.4)) { $0.addBox(Float3(1.9, 1.33, 0.1), Float3(0.1, 0.14, 0.06), wall) }
        pick(.blower, Float3(2.02, 1.38, 0.1), Float3(0.44, 0.2, 0.12))
        // mitts
        for (c, mx) in [(UInt32(0x9bd62a), Float(0.55)), (0x2a9bd6, 0.85)] {
            part(.standard(c, rough: 1)) { $0.addBox(Float3(mx, 0.92, 0.05), Float3(0.14, 0.22, 0.06), wall) }
            pick(.mitt, Float3(mx, 0.92, 0.05), Float3(0.16, 0.26, 0.08))
        }
        // tyre brush, wax brush
        part(.standard(0x18191b, rough: 0.9)) { $0.addBox(Float3(1.2, 0.85, 0.03), Float3(0.06, 0.26, 0.05), wall) }
        part(.standard(0xf2bd0c, rough: 0.6)) { $0.addBox(Float3(1.2, 0.72, 0.04), Float3(0.08, 0.06, 0.07), wall) }
        pick(.tbrush, Float3(1.2, 0.82, 0.03), Float3(0.12, 0.34, 0.1))
        part(.standard(0x9c7446, rough: 0.6)) { $0.addBox(Float3(1.45, 0.92, 0.03), Float3(0.03, 0.2, 0.03), wall) }
        part(.standard(0x1b1b1d, rough: 0.8)) { $0.addBox(Float3(1.45, 0.8, 0.035), Float3(0.06, 0.06, 0.05), wall) }
        pick(.wax, Float3(1.45, 0.86, 0.03), Float3(0.1, 0.3, 0.1))
        // towel over the rail
        var towelM = SurfaceMaterial.standard(0x7d848c, rough: 1); towelM.castsShadow = true
        part(towelM) { $0.addBox(Float3(2.05, 0.64, 0.1), Float3(0.6, 0.62, 0.012), wall) }
        pick(.towel, Float3(2.05, 0.64, 0.1), Float3(0.6, 0.62, 0.06))

        return (parts, picks)
    }
}
