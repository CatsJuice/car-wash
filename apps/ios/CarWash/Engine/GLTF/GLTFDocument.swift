//
//  GLTFDocument.swift
//  CarWash
//
//  The glTF 2.0 JSON schema, as far as the game needs it.  Everything that is
//  not modelled here (animations, skins, cameras) is decoded generically so
//  that unknown files still parse.
//

import Foundation

// MARK: - Generic JSON

/// A minimal JSON tree, used for the `extensions` / `extras` pockets and for
/// anything the typed schema does not model.
indirect enum GLTFJSON: Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([GLTFJSON])
    case object([String: GLTFJSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([GLTFJSON].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: GLTFJSON].self) {
            self = .object(value)
        } else {
            self = .null
        }
    }

    var int: Int? {
        switch self {
        case .number(let value): return Int(value)
        case .string(let text): return Int(text)
        default: return nil
        }
    }

    var double: Double? {
        switch self {
        case .number(let value): return value
        default: return nil
        }
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var array: [GLTFJSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var object: [String: GLTFJSON]? {
        if case .object(let value) = self { return value }
        return nil
    }

    subscript(key: String) -> GLTFJSON? {
        if case .object(let value) = self { return value[key] }
        return nil
    }
}

// MARK: - Root

struct GLTFDocument: Decodable {
    struct Asset: Decodable {
        var version: String
        var generator: String?
        var copyright: String?
    }

    var asset: Asset
    var scene: Int?
    var scenes: [Scene]?
    var nodes: [Node]?
    var meshes: [Mesh]?
    var accessors: [Accessor]?
    var bufferViews: [BufferView]?
    var buffers: [Buffer]?
    var materials: [Material]?
    var textures: [Texture]?
    var images: [Image]?
    var samplers: [Sampler]?
    var skins: [GLTFJSON]?
    var animations: [GLTFJSON]?
    var cameras: [GLTFJSON]?
    var extensionsUsed: [String]?
    var extensionsRequired: [String]?
    var extensions: [String: GLTFJSON]?

    struct Scene: Decodable {
        var name: String?
        var nodes: [Int]?
    }

    struct Node: Decodable {
        var name: String?
        var children: [Int]?
        var mesh: Int?
        var skin: Int?
        var matrix: [Float]?
        var translation: [Float]?
        var rotation: [Float]?
        var scale: [Float]?
        var camera: Int?
        var extensions: [String: GLTFJSON]?
        var extras: GLTFJSON?
    }

    struct Mesh: Decodable {
        struct Primitive: Decodable {
            var attributes: [String: Int]
            var indices: Int?
            var material: Int?
            var mode: Int?
            var targets: [[String: Int]]?
            var extensions: [String: GLTFJSON]?
        }
        var name: String?
        var primitives: [Primitive]
        var weights: [Float]?
    }

    struct Accessor: Decodable {
        struct Sparse: Decodable {
            struct Indices: Decodable {
                var bufferView: Int
                var byteOffset: Int?
                var componentType: Int
            }
            struct Values: Decodable {
                var bufferView: Int
                var byteOffset: Int?
            }
            var count: Int
            var indices: Indices
            var values: Values
        }
        var bufferView: Int?
        var byteOffset: Int?
        var componentType: Int
        var normalized: Bool?
        var count: Int
        var type: String
        var max: [Float]?
        var min: [Float]?
        var sparse: Sparse?
        var name: String?
    }

    struct BufferView: Decodable {
        var buffer: Int?
        var byteOffset: Int?
        var byteLength: Int
        var byteStride: Int?
        var target: Int?
        var name: String?
        var extensions: [String: GLTFJSON]?
    }

    struct Buffer: Decodable {
        var uri: String?
        var byteLength: Int
        var name: String?
    }

    struct Material: Decodable {
        struct PBRMetallicRoughness: Decodable {
            var baseColorFactor: [Float]?
            var baseColorTexture: TextureInfo?
            var metallicFactor: Float?
            var roughnessFactor: Float?
            var metallicRoughnessTexture: TextureInfo?
        }
        struct TextureInfo: Decodable {
            var index: Int
            var texCoord: Int?
            var scale: Float?          // normalTexture
            var strength: Float?       // occlusionTexture
            var extensions: [String: GLTFJSON]?
        }
        struct NormalTextureInfo: Decodable {
            var index: Int
            var texCoord: Int?
            var scale: Float?
            var extensions: [String: GLTFJSON]?
        }
        struct OcclusionTextureInfo: Decodable {
            var index: Int
            var texCoord: Int?
            var strength: Float?
            var extensions: [String: GLTFJSON]?
        }
        var name: String?
        var pbrMetallicRoughness: PBRMetallicRoughness?
        var normalTexture: NormalTextureInfo?
        var occlusionTexture: OcclusionTextureInfo?
        var emissiveTexture: TextureInfo?
        var emissiveFactor: [Float]?
        var alphaMode: String?
        var alphaCutoff: Float?
        var doubleSided: Bool?
        var extensions: [String: GLTFJSON]?
        var extras: GLTFJSON?
    }

    struct Texture: Decodable {
        var sampler: Int?
        var source: Int?
        var name: String?
        var extensions: [String: GLTFJSON]?
    }

    struct Image: Decodable {
        var uri: String?
        var mimeType: String?
        var bufferView: Int?
        var name: String?
    }

    struct Sampler: Decodable {
        var magFilter: Int?
        var minFilter: Int?
        var wrapS: Int?
        var wrapT: Int?
        var name: String?
    }
}

// MARK: - Constants

enum GLTFComponentType: Int {
    case byte = 5120
    case unsignedByte = 5121
    case short = 5122
    case unsignedShort = 5123
    case unsignedInt = 5125
    case float = 5126

    var size: Int {
        switch self {
        case .byte, .unsignedByte: return 1
        case .short, .unsignedShort: return 2
        case .unsignedInt, .float: return 4
        }
    }
}

enum GLTFPrimitiveMode: Int {
    case points = 0
    case lines = 1
    case lineLoop = 2
    case lineStrip = 3
    case triangles = 4
    case triangleStrip = 5
    case triangleFan = 6
}

enum GLTFAccessorType {
    case scalar, vec2, vec3, vec4, mat2, mat3, mat4

    init?(raw: String) {
        switch raw {
        case "SCALAR": self = .scalar
        case "VEC2": self = .vec2
        case "VEC3": self = .vec3
        case "VEC4": self = .vec4
        case "MAT2": self = .mat2
        case "MAT3": self = .mat3
        case "MAT4": self = .mat4
        default: return nil
        }
    }

    var components: Int {
        switch self {
        case .scalar: return 1
        case .vec2: return 2
        case .vec3: return 3
        case .vec4: return 4
        case .mat2: return 4
        case .mat3: return 9
        case .mat4: return 16
        }
    }
}

// MARK: - Error

enum GLTFError: LocalizedError {
    case notFound(String)
    case badContainer(String)
    case unsupported(String)
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let what): return "glTF: \(what) not found"
        case .badContainer(let what): return "glTF: bad container (\(what))"
        case .unsupported(let what): return "glTF: unsupported \(what)"
        case .malformed(let what): return "glTF: malformed \(what)"
        }
    }
}
