//
//  ToolModels.swift
//  CarWash
//
//  models.js in code, simplified to boxes, cylinders and ellipsoids: the held
//  tools drawn at `WashSession.pose`. Spray tools point along +Z with the
//  nozzle where the session puts it; contact tools sit on y = 0, palm down.
//

import Foundation
import simd

enum ToolModels {
    struct Key: Hashable {
        var model: ToolModel
        var pot: ItemID?
    }

    private static func zrot(_ c: Float3) -> Float4x4 { Float4x4.translation(c) * Float4x4.rotationX(.pi / 2) }

    private static func ellipsoid(_ b: MeshBuilder, _ c: Float3, _ r: Float3, _ m: Float4x4 = .identity) {
        let s = MeshBuilder.sphere(segments: 20, rings: 12)
        let t = m * Float4x4.translation(c) * Float4x4.scale(r)
        let base = UInt32(b.vertices.count)
        for v in s.vertices {
            let p = t.transformPoint(Float3(v.px, v.py, v.pz))
            let n = simd_normalize(Float3(v.nx / r.x, v.ny / r.y, v.nz / r.z))
            b.vertices.append(Vertex(position: p, normal: simd_normalize(m.upperLeft3x3 * n)))
        }
        b.indices += s.indices.map { $0 + base }
    }

    static func build() -> [Key: [RoomPart]] {
        var out: [Key: [RoomPart]] = [:]
        let black = SurfaceMaterial.standard(0x111214, rough: 0.45)
        let rubber = SurfaceMaterial.standard(0x18191b, rough: 0.9)
        let steel = SurfaceMaterial.standard(0xc9ccd0, rough: 0.25, metal: 1)
        let brass = SurfaceMaterial.standard(0xc9a24a, rough: 0.3, metal: 1)
        let yellow = SurfaceMaterial.standard(0xf2bd0c, rough: 0.42)
        let red = SurfaceMaterial.standard(0xd9281e, rough: 0.4)
        let liquid: [ItemID: UInt32] = [.iron: 0x7a3fe0, .tire: 0xf3a23a, .pre: 0x3aa5f0, .shampoo: 0xf05a8a]

        func parts(_ list: [(SurfaceMaterial, (MeshBuilder) -> Void)]) -> [RoomPart] {
            list.compactMap { m, fill in
                let b = MeshBuilder(); fill(b)
                return b.indices.isEmpty ? nil : RoomPart(material: m, builder: b)
            }
        }

        // ---- pressure gun (makeGun): body + grip, lance along +Z, green fan tip or a PA foam pot
        for pot in [ItemID?.none, .pre, .shampoo] {
            var list: [(SurfaceMaterial, (MeshBuilder) -> Void)] = [
                (black, { b in
                    b.addBox(Float3(0, 0.01, 0.016), Float3(0.042, 0.06, 0.216))
                    b.addBox(Float3(0, -0.11, -0.03), Float3(0.04, 0.13, 0.045), Float4x4.translation(Float3(0, -0.11, -0.03)) * Float4x4.rotationX(-0.2) * Float4x4.translation(Float3(0, 0.11, 0.03)))
                }),
                (yellow, { b in for sx: Float in [-1, 1] { b.addBox(Float3(sx * 0.0215, 0.018, 0.02), Float3(0.004, 0.024, 0.15)) } }),
                (red, { b in b.addBox(Float3(0, -0.075, 0.04), Float3(0.016, 0.09, 0.014)) }),
                (brass, { b in b.addCylinder(.zero, radius: 0.0165, height: 0.032, segments: 14, zrot(Float3(0, 0, 0.138))) }),
                (steel, { b in b.addCylinder(.zero, radius: 0.0085, height: 0.34, segments: 14, zrot(Float3(0, 0, 0.29))) }),
                (rubber, { b in
                    b.addCylinder(.zero, radius: 0.014, height: 0.11, segments: 16, zrot(Float3(0, 0, 0.225)))
                    // the hose, hanging off the grip
                    b.addCylinder(.zero, radius: 0.0075, height: 0.5, segments: 8, Float4x4.translation(Float3(0.02, -0.42, -0.12)) * Float4x4.rotationX(0.35))
                }),
            ]
            if let pot {
                list.append((brass, { b in b.addBox(Float3(0, 0, 0.49), Float3(0.036, 0.04, 0.06)) }))
                list.append((black, { b in
                    b.addCylinder(.zero, radius: 0.018, height: 0.04, segments: 20, zrot(Float3(0, 0, 0.538)))
                    b.addCylinder(.zero, radius: 0.022, height: 0.017, segments: 16, Float4x4.translation(Float3(0, 0.033, 0.49)))
                    b.addCylinder(.zero, radius: 0.027, height: 0.026, segments: 24, Float4x4.translation(Float3(0, -0.034, 0.49)))
                }))
                var liq = SurfaceMaterial.standard(liquid[pot]!, rough: 0.15); liq.clearcoat = 1
                list.append((liq, { b in b.addCylinder(.zero, radius: 0.044, height: 0.13, segments: 28, Float4x4.translation(Float3(0, -0.135, 0.49))) }))
            } else {
                list.append((brass, { b in b.addCylinder(.zero, radius: 0.0135, height: 0.022, segments: 14, zrot(Float3(0, 0, 0.466))) }))
                list.append((SurfaceMaterial.standard(0x1f9d55, rough: 0.42), { b in b.addCylinder(.zero, radius: 0.01, height: 0.022, segments: 14, zrot(Float3(0, 0, 0.488))) }))
                list.append((steel, { b in b.addCylinder(.zero, radius: 0.004, height: 0.006, segments: 8, zrot(Float3(0, 0, 0.502))) }))
            }
            out[Key(model: .gun, pot: pot)] = parts(list)
        }

        // ---- trigger spray bottles (makeBottle), hung 0.25 m below the pivot like main.js does
        for (model, id) in [(ToolModel.bottleIron, ItemID.iron), (.bottleTire, .tire)] {
            let o = Float3(0, -0.25, 0), h: Float = 0.2
            var liq = SurfaceMaterial.standard(liquid[id]!, rough: 0.2); liq.clearcoat = 1; liq.clearcoatRoughness = 0.05
            out[Key(model: model, pot: nil)] = parts([
                (liq, { b in
                    b.addCylinder(o + Float3(0, h * 0.4, 0), radius: 0.037, height: h * 0.8, segments: 28)
                    b.addCylinder(o + Float3(0, h * 0.88, 0), radius: 0.022, height: h * 0.16, segments: 20)
                }),
                (SurfaceMaterial.standard(0xf5f3ee, rough: 0.5), { b in b.addCylinder(o + Float3(0, h * 0.448, 0), radius: 0.0375, height: h * 0.41, segments: 28) }),
                (black, { b in
                    b.addCylinder(o + Float3(0, h + 0.008, 0), radius: 0.0195, height: 0.024, segments: 18)
                    b.addBox(o + Float3(0, h + 0.05, 0.02), Float3(0.03, 0.035, 0.08))
                }),
                (SurfaceMaterial.standard(0xeeeeea, rough: 0.42), { b in
                    b.addBox(o + Float3(0, h + 0.048, 0.072), Float3(0.019, 0.019, 0.016))
                    b.addBox(o + Float3(0, h + 0.01, 0.03), Float3(0.014, 0.05, 0.012))
                }),
            ])
        }

        // ---- blower (makeBlower)
        out[Key(model: .blower, pot: nil)] = parts([
            (yellow, { b in b.addCylinder(.zero, radius: 0.072, height: 0.26, segments: 32, zrot(Float3(0, 0, 0.01))) }),
            (black, { b in
                b.addCylinder(.zero, radius: 0.0735, height: 0.05, segments: 32, zrot(Float3(0, 0, -0.03)))
                b.addCylinder(.zero, radius: 0.05, height: 0.006, segments: 28, zrot(Float3(0, 0, -0.135)))
                b.addCylinder(.zero, radius: 0.045, height: 0.024, segments: 24, zrot(Float3(0, 0, 0.176)))
                b.addBox(Float3(0, -0.13, -0.01), Float3(0.042, 0.14, 0.05))
                b.addBox(Float3(0, -0.228, -0.012), Float3(0.066, 0.052, 0.11))
            }),
            (SurfaceMaterial.standard(0x1a1b1e, rough: 0.5), { b in b.addCylinder(.zero, radius: 0.039, height: 0.23, segments: 28, zrot(Float3(0, 0, 0.285))) }),
            (SurfaceMaterial.standard(0xd9281e, rough: 0.7), { b in b.addCylinder(.zero, radius: 0.043, height: 0.012, segments: 28, zrot(Float3(0, 0, 0.4))) }),
            (red, { b in b.addBox(Float3(0, -0.1, 0.03), Float3(0.016, 0.045, 0.012)) }),
            (SurfaceMaterial.light(0.4, 1.6, 2.4), { b in b.addCylinder(.zero, radius: 0.0745, height: 0.004, segments: 40, zrot(Float3(0, 0, 0.07))) }),
        ])

        // ---- contact tools
        out[Key(model: .mitt, pot: nil)] = parts([
            (SurfaceMaterial.standard(0x9bd62a, rough: 0.95), { b in ellipsoid(b, Float3(0, 0.035, 0), Float3(0.1, 0.035, 0.13)) }),
            (SurfaceMaterial.standard(0x15161a, rough: 0.9), { b in
                ellipsoid(b, Float3(0, 0.034, -0.13), Float3(0.058, 0.03, 0.03))
            }),
        ])
        out[Key(model: .towel, pot: nil)] = parts([
            (SurfaceMaterial.standard(0x7d848c, rough: 1), { b in b.addBox(Float3(0, 0.014, 0), Float3(0.62, 0.012, 0.42)) }),
            (SurfaceMaterial.standard(0xf07a1c, rough: 0.9), { b in b.addBox(Float3(0, 0.0065, 0), Float3(0.634, 0.012, 0.434)) }),
        ])
        out[Key(model: .tbrush, pot: nil)] = parts([
            (SurfaceMaterial.standard(0xe9e2cf, rough: 0.75), { b in b.addBox(Float3(0, 0.018, 0), Float3(0.05, 0.036, 0.112)) }),
            (SurfaceMaterial.standard(0x1b6fd1, rough: 0.45), { b in
                b.addBox(Float3(0, 0.045, 0), Float3(0.064, 0.02, 0.13))
                b.addBox(.zero, Float3(0.03, 0.022, 0.2), Float4x4.translation(Float3(0, 0.085, -0.15)) * Float4x4.rotationX(0.38))
            }),
            (rubber, { b in b.addBox(.zero, Float3(0.033, 0.026, 0.1), Float4x4.translation(Float3(0, 0.11, -0.2)) * Float4x4.rotationX(0.38)) }),
        ])
        out[Key(model: .wax, pot: nil)] = parts([
            (SurfaceMaterial.standard(0x0c0c0d, rough: 1), { b in b.addBox(Float3(0, 0.015, 0), Float3(0.052, 0.03, 0.104)) }),
            (SurfaceMaterial.standard(0x14a37a, rough: 0.4), { b in
                b.addBox(Float3(0, 0.036, 0), Float3(0.056, 0.012, 0.108))
                b.addBox(.zero, Float3(0.026, 0.02, 0.17), Float4x4.translation(Float3(0, 0.08, -0.1)) * Float4x4.rotationX(0.45))
            }),
        ])
        return out
    }
}
