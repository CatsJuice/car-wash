//
//  CarPreparation.swift
//  CarWash
//
//  car.js for the generic (glTF) path: drop ground planes and hidden parts, turn
//  the car to run along Z with its nose at -Z, scale it to a believable length,
//  set it on the floor, sort every primitive into body / glass / rim / tyre /
//  interior, find the four wheels and build the collider.
//

import Foundation
import simd

/// One primitive to draw, already in world space.
struct CarDrawItem {
    let primitive: PrimitiveAsset
    let world: Float4x4
    let kind: CarPartKind
    /// Glass and lamp covers get car.js `glassFrom`: tinted, glossy, see-through.
    let glassOpacity: Float
    let isLamp: Bool
    /// `plain` materials: texture dropped, near-black (tyre lettering / logos).
    let plain: Bool
    /// car.js clamps body clearcoat roughness to 0.05 and tyre roughness to ≥ 0.75.
    let roughnessOverride: Float?
    let metallicOverride: Float?
}

struct PreparedCar {
    let name: String
    let items: [CarDrawItem]
    let bounds: BoundingBox
    let wheels: [WheelInfo]
    let collider: TriangleBVH
    var description: CarDescription {
        CarDescription(bounds: SimBox(min: bounds.min, max: bounds.max), wheels: wheels, name: name)
    }
}

enum CarPreparation {
    struct Options {
        var hide: [String] = []
        var plain: [String] = []
        var flip = false
    }

    /// Built-in car: hide the licence plate (Khronos / 3D Commerce logos) and the steering-wheel emblem,
    /// blank the tyre-sidewall lettering.
    static let builtInOptions = Options(hide: ["License Plate", "InteriorSteeringEmblem"], plain: ["Tireside"])

    // car.js RX
    private static func rx(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
    nonisolated(unsafe) private static let rxInterior = rx("interior|seat|dash|steer|pedal|cockpit|cabin|floormat|carpet|gauge|speedo|neish|_INS(\\s|$)|^car_door|内饰|座椅|方向盘")
    nonisolated(unsafe) private static let rxGlass = rx("glass|window|windshield|windscreen|lens|boli|玻璃|车窗")
    nonisolated(unsafe) private static let rxTire = rx("tire|tyre|rubber|luntai|轮胎")
    nonisolated(unsafe) private static let rxWheel = rx("wheel|rim|hub|brake|disc|caliper|lungu|shache|轮毂|刹车")
    nonisolated(unsafe) private static let rxLight = rx("light|lamp|signal|deng|灯")
    nonisolated(unsafe) private static let rxNose = rx("front|head|hood|bonnet|grill|bumper_?f|车头|前")

    private static func test(_ r: NSRegularExpression, _ s: String) -> Bool {
        r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// car.js chainName: " name parentName grandParentName …"
    private static func chainName(_ node: SceneNode) -> String {
        var s = ""
        var n: SceneNode? = node
        while let c = n { s += " " + c.name; n = c.parent }
        return s
    }

    private struct MeshRef {
        let node: SceneNode
        let primitive: PrimitiveAsset
        var world: Float4x4
        var bounds: BoundingBox
    }

    static func prepare(scene: SceneAsset, name: String, options: Options) -> PreparedCar {
        _ = scene.updateWorldTransforms()
        var refs: [MeshRef] = []
        for node in scene.allNodes {
            guard let mesh = node.mesh else { continue }
            let chain = chainName(node)
            if node.isHidden || options.hide.contains(where: { chain.contains($0) }) { continue }
            for p in mesh.primitives where !p.vertices.isEmpty && !p.indices.isEmpty {
                let b = exactBounds(p, node.worldTransform)
                refs.append(MeshRef(node: node, primitive: p, world: node.worldTransform, bounds: b))
            }
        }
        // dropGround: flat meshes as wide as the scene
        var all = BoundingBox.empty
        for r in refs { all.expand(r.bounds) }
        if !all.isEmpty {
            let S = all.size, L = max(S.x, S.z)
            refs.removeAll { r in
                let s = r.bounds.size
                return s.y < L * 0.012 && s.x > S.x * 0.9 && s.z > S.z * 0.9
            }
        }

        // place(): orientation, nose, flip, scale, ground and centre.
        // `r.bounds` are exact (every vertex, like three's `Box3.setFromObject(o, true)`), and `m` only
        // turns about Y by quarter turns, scales uniformly and translates, so moving those boxes by their
        // corners stays exact. Transforming the *local* box's corners through a node's own rotation would
        // not: a wheel spun 45° about its axle grows a box ~40 % taller than the tyre and the car floats.
        func box(_ m: Float4x4) -> BoundingBox {
            var b = BoundingBox.empty
            for r in refs { b.expand(r.bounds, transform: m) }
            return b
        }
        var root = Float4x4.identity
        var b = box(root)
        if b.size.x > b.size.z { root = Float4x4.rotationY(.pi / 2) * root; b = box(root) }
        do {
            let c = b.center
            var s: Float = 0, n = 0
            for r in refs where test(rxNose, chainName(r.node)) {
                var rb = BoundingBox.empty
                rb.expand(r.bounds, transform: root)
                if rb.isEmpty { continue }
                s += rb.center.z - c.z; n += 1
            }
            if n > 0 && s > 0 { root = Float4x4.rotationY(.pi) * root; b = box(root) }
        }
        if options.flip { root = Float4x4.rotationY(.pi) * root; b = box(root) }
        let len = b.size.z
        if len > 0 && (len < 3.2 || len > 5.6) {
            let k = min(max(len, 3.6), 5.2) / len
            root = Float4x4.scale(Float3(repeating: k)) * root
            b = box(root)
        }
        let c = b.center
        root = Float4x4.translation(Float3(-c.x, -b.min.y, -c.z)) * root
        for i in refs.indices {
            refs[i].world = root * refs[i].world
            refs[i].bounds = exactBounds(refs[i].primitive, refs[i].world)
        }
        all = BoundingBox.empty
        for r in refs { all.expand(r.bounds) }

        // dressGeneric: classify
        var items: [CarDrawItem] = []
        var wheelOk: [ObjectIdentifier: Bool] = [:]
        for r in refs {
            let chain = chainName(r.node)
            let mat = r.primitive.material
            let mn = mat?.name ?? ""
            var kind: CarPartKind
            let transparentish = mat.map { $0.alphaMode == .blend && $0.baseColorFactor.w < 0.96 } ?? false
            if test(rxInterior, chain) || test(rxInterior, mn) {
                kind = .interior
            } else if (mat?.transmissionFactor ?? 0) > 0 || test(rxGlass, mn) || transparentish {
                kind = .glass
            } else if test(rxTire, mn) || test(rxTire, r.node.name) {
                kind = .tyre
            } else if chain.contains("_Tire_") {
                kind = .rim
            } else if (test(rxWheel, chain) || test(rxWheel, mn)) && !test(rxLight, mn) && !test(rxLight, r.node.name) {
                kind = .rim
            } else {
                kind = .body
            }
            if kind == .rim || kind == .tyre {
                let id = ObjectIdentifier(r.node)
                let ok = wheelOk[id] ?? plausibleWheel(r.bounds, all: all)
                wheelOk[id] = ok
                if !ok { kind = .body }
            }
            let isLamp = test(rxLight, mn)
            var opacity: Float = 1
            if kind == .glass {
                let a = mat?.baseColorFactor.w ?? 1
                opacity = (mat?.alphaMode == .blend && a < 0.99) ? min(max(a, 0.25), 0.9) : (isLamp ? 0.28 : 0.72)
            }
            var rough: Float?
            var metal: Float?
            if kind == .tyre { metal = 0; rough = max(mat?.roughnessFactor ?? 1, 0.75) }
            items.append(CarDrawItem(primitive: r.primitive, world: r.world, kind: kind, glassOpacity: opacity, isLamp: isLamp,
                                     plain: options.plain.contains(mn), roughnessOverride: rough, metallicOverride: metal))
        }

        // bounds over washable parts
        var bounds = BoundingBox.empty
        for (i, r) in refs.enumerated() where items[i].kind != .interior { bounds.expand(r.bounds) }
        if bounds.isEmpty { bounds = all.isEmpty ? BoundingBox(min: Float3(-0.9, 0, -2.2), max: Float3(0.9, 1.4, 2.2)) : all }

        let wheels = findWheels(items: items, bounds: bounds)

        // collider: every washable primitive, world space
        var pos: [SIMD3<Float>] = []
        var idx: [UInt32] = []
        var kinds: [UInt8] = []
        for it in items where it.kind != .interior {
            let base = UInt32(pos.count)
            for v in it.primitive.vertices { pos.append(it.world.transformPoint(v.position)) }
            for i in it.primitive.indices { idx.append(i + base) }
            kinds.append(contentsOf: repeatElement(it.kind.rawValue, count: it.primitive.indices.count / 3))
        }
        let bvh = TriangleBVH(positions: pos, indices: idx, kinds: kinds, wheels: wheels)
        return PreparedCar(name: name, items: items, bounds: bounds, wheels: wheels, collider: bvh)
    }

    /// World-space box of a primitive's actual vertices (not of its transformed local box).
    static func exactBounds(_ p: PrimitiveAsset, _ m: Float4x4) -> BoundingBox {
        var b = BoundingBox.empty
        for v in p.vertices { b.expand(m.transformPoint(Float3(v.px, v.py, v.pz))) }
        return b
    }

    private static func plausibleWheel(_ b: BoundingBox, all: BoundingBox) -> Bool {
        let H = all.max.y - all.min.y, L = all.max.z - all.min.z
        let c = b.center
        return c.y < all.min.y + H * 0.38 && b.min.y < all.min.y + H * 0.2 && b.min.z > all.min.z + L * 0.03 && b.max.z < all.max.z - L * 0.03
    }

    /// car.js findWheels: one cluster per corner from rim / tyre vertices, else the usual proportions.
    private static func findWheels(items: [CarDrawItem], bounds: BoundingBox) -> [WheelInfo] {
        var q = [BoundingBox](repeating: .empty, count: 4)
        var any = false
        for it in items where it.kind == .tyre || it.kind == .rim {
            let vs = it.primitive.vertices
            let step = max(1, vs.count / 60000)
            var i = 0
            while i < vs.count {
                let p = it.world.transformPoint(vs[i].position)
                q[(p.x > 0 ? 1 : 0) + (p.z > 0 ? 2 : 0)].expand(p)
                any = true
                i += step
            }
        }
        let S = bounds.size
        var wheels: [WheelInfo] = []
        if any {
            for b in q where !b.isEmpty {
                let s = b.size
                if s.y < S.y * 0.12 { continue }
                wheels.append(WheelInfo(center: b.center, radius: s.y / 2, axis: Float3(1, 0, 0), width: s.x, index: wheels.count))
            }
        }
        if wheels.count >= 2 { return wheels }
        let r = min(0.38, S.y * 0.24), x = S.x / 2 - 0.16, zf = bounds.min.z + S.z * 0.19, zr = bounds.max.z - S.z * 0.21
        return [(-x, zf), (x, zf), (-x, zr), (x, zr)].enumerated().map { i, p in
            WheelInfo(center: Float3(p.0, r, p.1), radius: r, index: i)
        }
    }
}
