//
//  SceneAsset.swift
//  CarWash
//
//  The runtime result of loading a glTF file: a small scene graph whose nodes
//  hold indexed triangle primitives ready for a Metal vertex buffer, plus the
//  materials and textures they reference.
//

import CoreGraphics
import Foundation
import simd

// MARK: - Vertex

/// Interleaved vertex, 56 bytes.  The fields are stored as plain floats (not
/// SIMD types) so that the offsets used by the Metal vertex descriptor are
/// independent of Swift's SIMD alignment rules.
struct Vertex {
    var px: Float = 0, py: Float = 0, pz: Float = 0
    var nx: Float = 0, ny: Float = 1, nz: Float = 0
    var u0: Float = 0, v0: Float = 0
    var u1: Float = 0, v1: Float = 0
    var tx: Float = 1, ty: Float = 0, tz: Float = 0, tw: Float = 1

    static let stride = 14 * MemoryLayout<Float>.stride

    init() {}

    init(position: Float3, normal: Float3, uv0: Float2 = .zero, uv1: Float2 = .zero,
         tangent: Float4 = Float4(1, 0, 0, 1)) {
        px = position.x; py = position.y; pz = position.z
        nx = normal.x; ny = normal.y; nz = normal.z
        u0 = uv0.x; v0 = uv0.y
        u1 = uv1.x; v1 = uv1.y
        tx = tangent.x; ty = tangent.y; tz = tangent.z; tw = tangent.w
    }

    var position: Float3 {
        get { Float3(px, py, pz) }
        set { px = newValue.x; py = newValue.y; pz = newValue.z }
    }

    var normal: Float3 {
        get { Float3(nx, ny, nz) }
        set { nx = newValue.x; ny = newValue.y; nz = newValue.z }
    }
}

// MARK: - Texture

struct TextureSamplerInfo: Equatable {
    enum Wrap: Int {
        case clampToEdge = 33071
        case mirroredRepeat = 33648
        case repeatWrapping = 10497

        init(gltf: Int?) {
            self = Wrap(rawValue: gltf ?? 10497) ?? .repeatWrapping
        }
    }

    enum Filter: Int {
        case nearest = 9728
        case linear = 9729
        case nearestMipmapNearest = 9984
        case linearMipmapNearest = 9985
        case nearestMipmapLinear = 9986
        case linearMipmapLinear = 9987

        init?(gltf: Int?) {
            guard let gltf, let value = Filter(rawValue: gltf) else { return nil }
            self = value
        }

        var usesMipmaps: Bool {
            switch self {
            case .nearest, .linear: return false
            default: return true
            }
        }
    }

    var wrapS: Wrap = .repeatWrapping
    var wrapT: Wrap = .repeatWrapping
    var minFilter: Filter? = .linearMipmapLinear
    var magFilter: Filter? = .linear
}

/// A decoded image plus the sampler it should be bound with.  The GPU texture
/// itself is created lazily by the renderer; the same image can be used with
/// different colour spaces by different materials.
final class TextureAsset {
    let name: String
    let image: CGImage
    let sampler: TextureSamplerInfo
    let mimeType: String?

    init(name: String, image: CGImage, sampler: TextureSamplerInfo, mimeType: String?) {
        self.name = name
        self.image = image
        self.sampler = sampler
        self.mimeType = mimeType
    }

    var width: Int { image.width }
    var height: Int { image.height }
}

// MARK: - Material

enum AlphaMode {
    case opaque
    case mask
    case blend

    init(raw: String?) {
        switch raw {
        case "MASK": self = .mask
        case "BLEND": self = .blend
        default: self = .opaque
        }
    }
}

/// A glTF PBR metallic-roughness material with the extensions the sample
/// assets use (clearcoat, specular, ior, emissive strength, unlit).
final class MaterialAsset {
    let name: String

    var baseColorFactor = Float4(1, 1, 1, 1)
    var baseColorTexture: TextureAsset?
    var metallicFactor: Float = 1
    var roughnessFactor: Float = 1
    var metallicRoughnessTexture: TextureAsset?

    var normalTexture: TextureAsset?
    var normalScale: Float = 1
    var occlusionTexture: TextureAsset?
    var occlusionStrength: Float = 1
    var emissiveTexture: TextureAsset?
    var emissiveFactor = Float3.zero

    var alphaMode: AlphaMode = .opaque
    var alphaCutoff: Float = 0.5
    var doubleSided = false

    // Extensions
    var clearcoatFactor: Float = 0
    var clearcoatRoughnessFactor: Float = 0
    var clearcoatTexture: TextureAsset?
    var clearcoatRoughnessTexture: TextureAsset?
    var clearcoatNormalTexture: TextureAsset?
    var specularFactor: Float = 1
    var specularColorFactor = Float3(repeating: 1)
    var specularTexture: TextureAsset?
    var specularColorTexture: TextureAsset?
    var ior: Float = 1.5
    var emissiveStrength: Float = 1
    var transmissionFactor: Float = 0
    var unlit = false

    /// Extensions that were present but are not implemented by the renderer,
    /// kept so the loader report can mention them.
    private(set) var unsupportedExtensions: [String] = []

    init(name: String) {
        self.name = name
    }

    func noteUnsupported(_ name: String) {
        if !unsupportedExtensions.contains(name) { unsupportedExtensions.append(name) }
    }

    var isTransparent: Bool { alphaMode == .blend }
}

// MARK: - Mesh

final class PrimitiveAsset {
    let vertices: [Vertex]
    let indices: [UInt32]
    let material: MaterialAsset?
    let localBounds: BoundingBox

    init(vertices: [Vertex], indices: [UInt32], material: MaterialAsset?, localBounds: BoundingBox) {
        self.vertices = vertices
        self.indices = indices
        self.material = material
        self.localBounds = localBounds
    }

    var triangleCount: Int { indices.count / 3 }
}

final class MeshAsset {
    let name: String
    let primitives: [PrimitiveAsset]

    init(name: String, primitives: [PrimitiveAsset]) {
        self.name = name
        self.primitives = primitives
    }
}

// MARK: - Node

final class SceneNode {
    let name: String
    var localTransform: Float4x4 = .identity
    var worldTransform: Float4x4 = .identity
    weak var parent: SceneNode?
    var children: [SceneNode] = []
    var mesh: MeshAsset?
    /// The glTF `extras` object, useful for source-specific hints.
    var extras: GLTFJSON?
    /// Hidden nodes are omitted from the rendering and from the car collider.
    var isHidden = false
    /// World-space bounds of this node's mesh (empty for group nodes).
    var worldBounds: BoundingBox = .empty

    init(name: String, localTransform: Float4x4 = .identity) {
        self.name = name
        self.localTransform = localTransform
    }

    func addChild(_ node: SceneNode) {
        node.parent = self
        children.append(node)
    }

    /// Recomputes `worldTransform` for the whole subtree and `worldBounds` for
    /// every node that owns a mesh.
    @discardableResult
    func updateWorldTransform(_ parentWorld: Float4x4 = .identity) -> BoundingBox {
        let world = parentWorld * localTransform
        worldTransform = world
        var bounds = BoundingBox.empty
        if let mesh {
            for primitive in mesh.primitives {
                bounds.expand(primitive.localBounds, transform: world)
            }
        }
        for child in children {
            bounds.expand(child.updateWorldTransform(world))
        }
        worldBounds = bounds
        return bounds
    }

    var path: String {
        var parts: [String] = []
        var node: SceneNode? = self
        while let current = node {
            parts.append(current.name)
            node = current.parent
        }
        return parts.reversed().joined(separator: "/")
    }

    /// Depth-first walk including self.
    func walk(_ body: (SceneNode) -> Void) {
        body(self)
        for child in children { child.walk(body) }
    }
}

// MARK: - Scene

final class SceneAsset {
    let name: String
    let roots: [SceneNode]
    let materials: [MaterialAsset]
    let textures: [TextureAsset]
    /// Extensions declared by the file, for the load report.
    let extensionsUsed: [String]
    let extensionsRequired: [String]
    /// Non-fatal problems found while loading (missing attributes, ignored
    /// extensions, ...).  Empty when the file was perfectly understood.
    let warnings: [String]

    init(name: String, roots: [SceneNode], materials: [MaterialAsset],
         textures: [TextureAsset], extensionsUsed: [String], extensionsRequired: [String],
         warnings: [String] = []) {
        self.name = name
        self.roots = roots
        self.materials = materials
        self.textures = textures
        self.extensionsUsed = extensionsUsed
        self.extensionsRequired = extensionsRequired
        self.warnings = warnings
    }

    func updateWorldTransforms() -> BoundingBox {
        var bounds = BoundingBox.empty
        for root in roots {
            bounds.expand(root.updateWorldTransform())
        }
        return bounds
    }

    var allNodes: [SceneNode] {
        var nodes: [SceneNode] = []
        for root in roots { root.walk { nodes.append($0) } }
        return nodes
    }
}
