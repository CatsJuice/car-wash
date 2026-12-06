//
//  CarGroundingTests.swift
//  CarWashTests
//
//  The car has to stand on the floor (y = 0): the lowest real vertex lands on 0, whatever rotation the
//  file puts on its wheel nodes. A wheel spun about its axle used to be measured by its transformed local
//  box, which is taller than the tyre, and the whole car floated.
//

import Foundation
import simd
import Testing
@testable import CarWash

struct CarGroundingTests {
    /// Box primitive centred on the origin.
    private static func box(_ h: Float3) -> PrimitiveAsset {
        var vs: [Vertex] = []
        for i in 0..<8 {
            let p = Float3(i & 1 != 0 ? h.x : -h.x, i & 2 != 0 ? h.y : -h.y, i & 4 != 0 ? h.z : -h.z)
            vs.append(Vertex(position: p, normal: Float3(0, 1, 0)))
        }
        let idx: [UInt32] = [0, 1, 3, 0, 3, 2, 4, 6, 7, 4, 7, 5, 0, 4, 5, 0, 5, 1, 2, 3, 7, 2, 7, 6, 0, 2, 6, 0, 6, 4, 1, 5, 7, 1, 7, 3]
        return prim(vs, idx)
    }

    /// Tyre: a ring of radius r around the X axle, width w.
    private static func tyre(r: Float, w: Float, segments: Int = 48) -> PrimitiveAsset {
        var vs: [Vertex] = []
        var idx: [UInt32] = []
        for i in 0..<segments {
            let a = Float(i) / Float(segments) * 2 * .pi
            for x in [-w / 2, w / 2] { vs.append(Vertex(position: Float3(x, r * cos(a), r * sin(a)), normal: Float3(0, cos(a), sin(a)))) }
            let a0 = UInt32(i * 2), b0 = UInt32(((i + 1) % segments) * 2)
            idx += [a0, a0 + 1, b0 + 1, a0, b0 + 1, b0]
        }
        return prim(vs, idx)
    }

    private static func prim(_ vs: [Vertex], _ idx: [UInt32]) -> PrimitiveAsset {
        var b = BoundingBox.empty
        for v in vs { b.expand(v.position) }
        return PrimitiveAsset(vertices: vs, indices: idx, material: nil, localBounds: b)
    }

    /// A 4.4 m car with the wheel nodes spun 30° / 45° / 70° about their axles (like carconcept.glb),
    /// the whole file sitting 0.7 m below its own origin and turned sideways.
    private static func scene() -> SceneAsset {
        let root = SceneNode(name: "Car", localTransform: Float4x4.translation(Float3(0.3, -0.7, 0.2)) * Float4x4.rotationY(.pi / 2))
        let body = SceneNode(name: "Body", localTransform: Float4x4.translation(Float3(0, 0.75, 0)))
        body.mesh = MeshAsset(name: "body", primitives: [box(Float3(0.9, 0.45, 2.2))])
        root.addChild(body)
        let tyreMesh = MeshAsset(name: "tyre", primitives: [tyre(r: 0.34, w: 0.24)])
        let placements: [(Float, Float, Float)] = [(-0.85, -1.4, 30), (0.85, -1.4, 45), (-0.85, 1.4, 70), (0.85, 1.4, 45)]
        for (i, (x, z, spin)) in placements.enumerated() {
            let n = SceneNode(name: "Wheel\(i)",
                              localTransform: Float4x4.translation(Float3(x, 0.34, z)) * Float4x4.rotationX(spin * .pi / 180))
            n.mesh = tyreMesh
            root.addChild(n)
        }
        return SceneAsset(name: "test", roots: [root], materials: [], textures: [], extensionsUsed: [], extensionsRequired: [])
    }

    private static func lowestVertex(_ car: PreparedCar) -> Float {
        car.items.reduce(Float.greatestFiniteMagnitude) { m, it in
            it.primitive.vertices.reduce(m) { Swift.min($0, it.world.transformPoint($1.position).y) }
        }
    }

    @Test func rotatedWheelsStandOnTheFloor() {
        let car = CarPreparation.prepare(scene: Self.scene(), name: "test", options: .init())
        #expect(abs(Self.lowestVertex(car)) < 0.001, "lowest vertex \(Self.lowestVertex(car))")
        #expect(abs(car.bounds.min.y) < 0.001)
        // the car was turned to run along Z and the wheels sit on the floor too
        #expect(car.bounds.size.z > car.bounds.size.x)
        #expect(car.wheels.count == 4)
        for w in car.wheels { #expect(abs(w.center.y - w.radius) < 0.01, "wheel bottom \(w.center.y - w.radius)") }
    }

    @Test func builtInCarStandsOnTheFloor() throws {
        let url = try #require(Bundle.main.url(forResource: "carconcept", withExtension: "glb"))
        let car = CarPreparation.prepare(scene: try GLTFLoader.load(url: url), name: "concept", options: CarPreparation.builtInOptions)
        let low = Self.lowestVertex(car)
        print("carconcept lowest vertex y = \(low), bounds \(car.bounds.min) … \(car.bounds.max)")
        #expect(abs(low) < 0.002)
        #expect(abs(car.bounds.min.y) < 0.002)
        for w in car.wheels { #expect(abs(w.center.y - w.radius) < 0.02, "wheel bottom \(w.center.y - w.radius)") }
    }
}
