//
//  GLTFLoaderTests.swift
//  CarWashTests
//
//  Loads the shipped car once and reports what came out of the file.  The
//  report is printed so that it ends up in the test log; the assertions keep
//  the loader honest on the real asset (Draco, meshopt, textures).
//

import Foundation
import Testing
@testable import CarWash

struct GLTFLoaderTests {
    private func conceptCarURL() throws -> URL {
        try #require(Bundle.main.url(forResource: "carconcept", withExtension: "glb"),
                     "carconcept.glb is not in the app bundle")
    }

    @Test
    func loadsTheConceptCar() throws {
        let url = try conceptCarURL()
        var lines: [String] = []
        let scene = try GLTFLoader.load(url: url, options: .init(log: { lines.append("  log: \($0)") }))
        let bounds = scene.updateWorldTransforms()
        let nodes = scene.allNodes
        let meshes = nodes.compactMap(\.mesh)
        let primitives = meshes.flatMap(\.primitives)
        let triangles = primitives.reduce(0) { $0 + $1.triangleCount }
        let vertices = primitives.reduce(0) { $0 + $1.vertices.count }

        var report = """
        === carconcept.glb ===
        name: \(scene.name)
        extensions used: \(scene.extensionsUsed.joined(separator: ", "))
        extensions required: \(scene.extensionsRequired.joined(separator: ", "))
        nodes: \(nodes.count)  meshes: \(meshes.count)  primitives: \(primitives.count)
        vertices: \(vertices)  triangles: \(triangles)
        materials: \(scene.materials.count)  textures: \(scene.textures.count)
        bounds min: \(bounds.min)  max: \(bounds.max)  size: \(bounds.size)
        """
        report += "\n--- materials ---"
        for material in scene.materials.sorted(by: { $0.name < $1.name }) {
            let flags = [
                material.baseColorTexture != nil ? "baseColor" : nil,
                material.metallicRoughnessTexture != nil ? "metalRough" : nil,
                material.normalTexture != nil ? "normal" : nil,
                material.occlusionTexture != nil ? "occlusion" : nil,
                material.emissiveTexture != nil ? "emissive" : nil,
                material.clearcoatFactor > 0 ? "clearcoat=\(material.clearcoatFactor)" : nil,
                material.transmissionFactor > 0 ? "transmission" : nil,
                material.alphaMode != .opaque ? "\(material.alphaMode)" : nil,
                material.doubleSided ? "doubleSided" : nil,
            ].compactMap { $0 }
            report += "\n\(material.name)  [\(flags.joined(separator: " "))]"
        }
        report += "\n--- nodes with meshes ---"
        for node in nodes where node.mesh != nil {
            report += "\n\(node.path)  mesh=\(node.mesh!.name)  prims=\(node.mesh!.primitives.count)  bounds=\(node.worldBounds.size)"
        }
        if !lines.isEmpty {
            report += "\n--- loader log ---\n" + lines.joined(separator: "\n")
        }
        print(report)

        #expect(!nodes.isEmpty)
        #expect(!primitives.isEmpty)
        #expect(triangles > 1000)
        #expect(bounds.size.x > 0.5)
        #expect(bounds.size.y > 0.3)
        #expect(scene.materials.allSatisfy { !$0.name.isEmpty })
    }

    @Test
    func rejectsGarbage() {
        #expect(throws: (any Error).self) {
            _ = try GLTFLoader.load(data: Data([0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07]))
        }
    }
}
