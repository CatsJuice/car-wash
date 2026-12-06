//
//  GLTFLoader.swift
//  CarWash
//
//  A glTF 2.0 loader for the game: .glb and single-file .gltf (data URIs),
//  KHR_draco_mesh_compression and EXT_meshopt_compression, PNG/JPEG images via
//  ImageIO, and the KHR_materials_* extensions the sample cars use.
//
//  The loader is deliberately synchronous: the game loads one car while the
//  loading card is up, and decoding a 12 MB asset takes a moment on the main
//  thread.  A future change can move it to a background queue by making
//  `SceneAsset` Sendable.
//

import CoreGraphics
import Foundation
import ImageIO
import simd

final class GLTFLoader {
    struct Options {
        var loadTextures = true
        /// Receives one line per notable event (skipped primitives, fallbacks).
        var log: ((String) -> Void)?
    }

    /// Loads a .glb or .gltf file from disk.
    static func load(url: URL, options: Options = Options()) throws -> SceneAsset {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw GLTFError.notFound(url.lastPathComponent)
        }
        return try load(data: data, baseURL: url.deletingLastPathComponent(),
                        name: url.deletingPathExtension().lastPathComponent, options: options)
    }

    /// Loads a glTF file from memory.  `baseURL` resolves external buffers and
    /// images; it may be nil for fully self-contained files.
    static func load(data: Data, baseURL: URL? = nil, name: String? = nil,
                     options: Options = Options()) throws -> SceneAsset {
        let container = try GLBContainer.parse(data)
        let document: GLTFDocument
        do {
            document = try JSONDecoder().decode(GLTFDocument.self, from: container.json)
        } catch {
            throw GLTFError.malformed("JSON: \(error.localizedDescription)")
        }
        let impl = LoaderImpl(document: document, binChunk: container.bin,
                              baseURL: baseURL, options: options)
        return try impl.run(name: name)
    }
}

// MARK: - Container

enum GLBContainer {
    struct Result {
        var json: Data
        var bin: Data?
    }

    static let magic: UInt32 = 0x46546C67    // "glTF"
    static let jsonChunk: UInt32 = 0x4E4F534A // "JSON"
    static let binChunk: UInt32 = 0x004E4942  // "BIN\0"

    static func parse(_ data: Data) throws -> Result {
        guard data.count >= 12 else { throw GLTFError.malformed("file is too short") }
        let magicValue = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
        guard magicValue == magic else {
            // Plain .gltf
            return Result(json: data, bin: nil)
        }
        let version = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }
        guard version == 2 else {
            throw GLTFError.unsupported("GLB version \(version)")
        }
        let totalLength = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) })
        var offset = 12
        var json: Data?
        var bin: Data?
        while offset + 8 <= min(totalLength, data.count) {
            let chunkLength = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) })
            let chunkType = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self) }
            let start = offset + 8
            let end = start + chunkLength
            guard end <= data.count else { throw GLTFError.malformed("truncated GLB chunk") }
            let chunk = data.subdata(in: start..<end)
            switch chunkType {
            case jsonChunk: json = chunk
            case binChunk: bin = chunk
            default: break
            }
            offset = end + ((4 - (chunkLength % 4)) % 4)
        }
        guard let json else { throw GLTFError.malformed("GLB has no JSON chunk") }
        return Result(json: json, bin: bin)
    }
}

// MARK: - Safe subscript

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Loader implementation

private final class LoaderImpl {
    private let document: GLTFDocument
    private let binChunk: Data?
    private let baseURL: URL?
    private let options: GLTFLoader.Options

    private var buffers: [Data?] = []
    private var bufferViewCache: [Int: Data] = [:]
    private var textureCache: [Int: TextureAsset?] = [:]
    private var materialCache: [Int: MaterialAsset] = [:]
    private var meshCache: [Int: MeshAsset] = [:]
    private var imageCache: [Int: CGImage?] = [:]
    private var warnings: [String] = []
    private var defaultMaterial: MaterialAsset?

    private static let supportedRequiredExtensions: Set<String> = [
        "KHR_draco_mesh_compression",
        "EXT_meshopt_compression",
        "KHR_materials_clearcoat",
        "KHR_materials_specular",
        "KHR_materials_ior",
        "KHR_materials_emissive_strength",
        "KHR_materials_transmission",
        "KHR_materials_unlit",
        "KHR_texture_transform",
        "KHR_mesh_quantization"
    ]

    init(document: GLTFDocument, binChunk: Data?, baseURL: URL?, options: GLTFLoader.Options) {
        self.document = document
        self.binChunk = binChunk
        self.baseURL = baseURL
        self.options = options
    }

    private func log(_ message: String) {
        warnings.append(message)
        options.log?(message)
    }

    // MARK: Entry point

    func run(name: String?) throws -> SceneAsset {
        let used = document.extensionsUsed ?? []
        let required = document.extensionsRequired ?? []
        for extensionName in required where !Self.supportedRequiredExtensions.contains(extensionName) {
            log("required extension \(extensionName) is not implemented")
        }

        // Buffers first: a corrupt buffer list makes everything else meaningless.
        try loadBuffers()

        // Textures and materials are shared by all meshes.
        if options.loadTextures {
            _ = loadAllTextures()
        }
        for index in (document.materials ?? []).indices {
            _ = material(index)
        }

        let roots = try buildNodes()
        let asset = SceneAsset(
            name: name ?? document.asset.generator ?? "glTF",
            roots: roots,
            materials: Array(materialCache.values),
            textures: textureCache.values.compactMap { $0 },
            extensionsUsed: used,
            extensionsRequired: required,
            warnings: warnings
        )
        asset.updateWorldTransforms()
        return asset
    }

    // MARK: Buffers

    private func loadBuffers() throws {
        let count = document.buffers?.count ?? 0
        buffers = Array(repeating: nil, count: count)
        for index in 0..<count {
            buffers[index] = try readBuffer(index)
        }
    }

    private func readBuffer(_ index: Int) throws -> Data {
        guard let buffer = document.buffers?[safe: index] else {
            throw GLTFError.malformed("buffer \(index) missing")
        }
        if let uri = buffer.uri {
            if let inline = Self.decodeDataURI(uri) {
                return inline
            }
            guard let baseURL else {
                throw GLTFError.notFound("buffer \(index) (\(uri)) has no base URL")
            }
            let url = baseURL.appendingPathComponent(uri.removingPercentEncoding ?? uri)
            guard let data = try? Data(contentsOf: url) else {
                throw GLTFError.notFound(uri)
            }
            return data
        }
        guard let binChunk else {
            throw GLTFError.malformed("buffer \(index) expects the GLB binary chunk")
        }
        return binChunk
    }

    /// Decodes `data:[mime][;base64],payload`.
    static func decodeDataURI(_ uri: String) -> Data? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = uri[uri.startIndex..<comma]
        let payload = String(uri[uri.index(after: comma)...])
        if header.hasSuffix(";base64") {
            return Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
        }
        return payload.removingPercentEncoding?.data(using: .utf8)
    }

    // MARK: Buffer views

    /// Returns the bytes of a buffer view (decoding EXT_meshopt_compression
    /// first if the view uses it) and its byte stride.
    private func bufferView(_ index: Int) throws -> (data: Data, stride: Int?) {
        if let cached = bufferViewCache[index] {
            return (cached, document.bufferViews?[safe: index]?.byteStride)
        }
        guard let view = document.bufferViews?[safe: index] else {
            throw GLTFError.malformed("bufferView \(index) missing")
        }
        var data: Data
        if let extensionJSON = view.extensions?["EXT_meshopt_compression"] {
            data = try decodeMeshopt(view: view, extensionJSON: extensionJSON)
        } else {
            guard let bufferIndex = view.buffer, let source = buffers[safe: bufferIndex] ?? nil else {
                throw GLTFError.malformed("bufferView \(index) has no buffer")
            }
            let offset = view.byteOffset ?? 0
            let length = view.byteLength
            guard offset >= 0, length >= 0, offset + length <= source.count else {
                throw GLTFError.malformed("bufferView \(index) out of range")
            }
            data = source.subdata(in: offset..<(offset + length))
        }
        bufferViewCache[index] = data
        return (data, view.byteStride)
    }

    private func decodeMeshopt(view: GLTFDocument.BufferView,
                               extensionJSON: GLTFJSON) throws -> Data {
        guard let bufferIndex = extensionJSON["buffer"]?.int,
              let byteOffset = extensionJSON["byteOffset"]?.int,
              let byteLength = extensionJSON["byteLength"]?.int,
              let count = extensionJSON["count"]?.int,
              let mode = extensionJSON["mode"]?.string else {
            throw GLTFError.malformed("EXT_meshopt_compression object")
        }
        let stride = extensionJSON["byteStride"]?.int ?? view.byteStride ?? 0
        guard let source = buffers[safe: bufferIndex] ?? nil else {
            throw GLTFError.malformed("meshopt source buffer \(bufferIndex)")
        }
        guard byteOffset >= 0, byteLength >= 0, byteOffset + byteLength <= source.count else {
            throw GLTFError.malformed("meshopt source range")
        }

        var output = Data(count: view.byteLength)
        let status: Int32 = source.withUnsafeBytes { sourceBytes -> Int32 in
            guard let sourceBase = sourceBytes.baseAddress else { return 3 }
            let start = sourceBase.advanced(by: byteOffset)
            return output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) -> Int32 in
                guard let destinationBase = destination.baseAddress else { return 3 }
                switch mode {
                case "ATTRIBUTES":
                    return CWMeshoptDecodeVertex(destinationBase, count, stride, start, byteLength)
                case "TRIANGLES", "INDICES":
                    return CWMeshoptDecodeIndex(destinationBase, count, stride, start, byteLength)
                default:
                    return 3
                }
            }
        }
        guard status == 0 else {
            throw GLTFError.malformed("meshopt decode (\(mode)) failed with \(status)")
        }

        if let filter = extensionJSON["filter"]?.string, filter != "NONE" {
            let kind: UInt32
            switch filter {
            case "OCTAHEDRAL": kind = UInt32(CWMESHOPT_FILTER_OCTAHEDRAL)
            case "QUATERNION": kind = UInt32(CWMESHOPT_FILTER_QUATERNION)
            case "EXPONENTIAL": kind = UInt32(CWMESHOPT_FILTER_EXPONENTIAL)
            default: kind = 0
            }
            if kind != 0 {
                let filterStatus = output.withUnsafeMutableBytes { destination -> Int32 in
                    guard let base = destination.baseAddress else { return 3 }
                    return CWMeshoptDecodeFilter(kind, base, count, stride)
                }
                guard filterStatus == 0 else {
                    throw GLTFError.malformed("meshopt filter \(filter) failed")
                }
            }
        }
        return output
    }

    // MARK: Accessors

    private struct AccessorData {
        var components: Int
        var count: Int
        var values: [Float]
    }

    private static func readScalar(_ bytes: UnsafeRawBufferPointer, at offset: Int,
                                   type: GLTFComponentType, normalized: Bool) -> Float {
        switch type {
        case .byte:
            let v = bytes.loadUnaligned(fromByteOffset: offset, as: Int8.self)
            return normalized ? max(Float(v) / 127, -1) : Float(v)
        case .unsignedByte:
            let v = bytes.loadUnaligned(fromByteOffset: offset, as: UInt8.self)
            return normalized ? Float(v) / 255 : Float(v)
        case .short:
            let v = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
            return normalized ? max(Float(v) / 32767, -1) : Float(v)
        case .unsignedShort:
            let v = bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
            return normalized ? Float(v) / 65535 : Float(v)
        case .unsignedInt:
            let v = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            return Float(v)
        case .float:
            return bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
        }
    }

    private func accessorFloats(_ index: Int) throws -> AccessorData {
        guard let accessor = document.accessors?[safe: index],
              let type = GLTFAccessorType(raw: accessor.type),
              let componentType = GLTFComponentType(rawValue: accessor.componentType) else {
            throw GLTFError.malformed("accessor \(index)")
        }
        let components = type.components
        let normalized = accessor.normalized ?? false
        var values = [Float](repeating: 0, count: accessor.count * components)

        if let viewIndex = accessor.bufferView {
            let (data, strideValue) = try bufferView(viewIndex)
            let stride = strideValue ?? components * componentType.size
            let baseOffset = accessor.byteOffset ?? 0
            let required = baseOffset + (accessor.count - 1) * stride + components * componentType.size
            guard accessor.count == 0 || required <= data.count else {
                throw GLTFError.malformed("accessor \(index) out of range")
            }
            data.withUnsafeBytes { bytes in
                guard bytes.baseAddress != nil else { return }
                for element in 0..<accessor.count {
                    let elementBase = baseOffset + element * stride
                    for component in 0..<components {
                        values[element * components + component] = Self.readScalar(
                            bytes, at: elementBase + component * componentType.size,
                            type: componentType, normalized: normalized)
                    }
                }
            }
        }

        // Sparse overwrite.
        if let sparse = accessor.sparse {
            let indexType = GLTFComponentType(rawValue: sparse.indices.componentType) ?? .unsignedInt
            let (indexData, indexStride) = try bufferView(sparse.indices.bufferView)
            let indexStrideValue = indexStride ?? indexType.size
            let indexOffset = sparse.indices.byteOffset ?? 0
            let (valueData, valueStride) = try bufferView(sparse.values.bufferView)
            let valueStrideValue = valueStride ?? components * componentType.size
            let valueOffset = sparse.values.byteOffset ?? 0
            guard sparse.count <= accessor.count else {
                throw GLTFError.malformed("sparse accessor \(index)")
            }
            for i in 0..<sparse.count {
                let targetIndex = indexData.withUnsafeBytes { bytes -> Int in
                    Int(Self.readScalar(bytes, at: indexOffset + i * indexStrideValue,
                                        type: indexType, normalized: false))
                }
                guard targetIndex >= 0, targetIndex < accessor.count else {
                    throw GLTFError.malformed("sparse index out of range")
                }
                valueData.withUnsafeBytes { bytes in
                    guard bytes.baseAddress != nil else { return }
                    for component in 0..<components {
                        values[targetIndex * components + component] = Self.readScalar(
                            bytes, at: valueOffset + i * valueStrideValue + component * componentType.size,
                            type: componentType, normalized: normalized)
                    }
                }
            }
        }

        return AccessorData(components: components, count: accessor.count, values: values)
    }

    private func accessorIndices(_ index: Int) throws -> [UInt32] {
        guard let accessor = document.accessors?[safe: index] else {
            throw GLTFError.malformed("accessor \(index)")
        }
        guard accessor.type == "SCALAR",
              let componentType = GLTFComponentType(rawValue: accessor.componentType) else {
            throw GLTFError.malformed("index accessor \(index)")
        }
        guard let viewIndex = accessor.bufferView else {
            return (0..<UInt32(accessor.count)).map { $0 }
        }
        let (data, strideValue) = try bufferView(viewIndex)
        let stride = strideValue ?? componentType.size
        let baseOffset = accessor.byteOffset ?? 0
        var indices = [UInt32](repeating: 0, count: accessor.count)
        data.withUnsafeBytes { bytes in
            guard bytes.baseAddress != nil else { return }
            for i in 0..<accessor.count {
                let offset = baseOffset + i * stride
                switch componentType {
                case .unsignedByte:
                    indices[i] = UInt32(bytes.loadUnaligned(fromByteOffset: offset, as: UInt8.self))
                case .unsignedShort:
                    indices[i] = UInt32(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                case .unsignedInt:
                    indices[i] = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                default:
                    indices[i] = UInt32(max(0, Self.readScalar(bytes, at: offset,
                                                              type: componentType, normalized: false)))
                }
            }
        }
        return indices
    }

    // MARK: Images and textures

    private func loadAllTextures() -> [TextureAsset] {
        var result: [TextureAsset] = []
        for index in (document.textures ?? []).indices {
            if let texture = texture(index) { result.append(texture) }
        }
        return result
    }

    private func texture(_ index: Int) -> TextureAsset? {
        if let cached = textureCache[index] { return cached }
        guard let definition = document.textures?[safe: index] else {
            textureCache[index] = nil
            return nil
        }
        var samplerInfo = TextureSamplerInfo()
        if let samplerIndex = definition.sampler,
           let sampler = document.samplers?[safe: samplerIndex] {
            samplerInfo = TextureSamplerInfo(wrapS: TextureSamplerInfo.Wrap(gltf: sampler.wrapS),
                                             wrapT: TextureSamplerInfo.Wrap(gltf: sampler.wrapT),
                                             minFilter: TextureSamplerInfo.Filter(gltf: sampler.minFilter),
                                             magFilter: TextureSamplerInfo.Filter(gltf: sampler.magFilter))
        }
        var asset: TextureAsset?
        if let imageIndex = definition.source, let image = image(imageIndex) {
            asset = TextureAsset(name: definition.name ?? "texture \(index)",
                                 image: image,
                                 sampler: samplerInfo,
                                 mimeType: document.images?[safe: imageIndex]?.mimeType)
        } else {
            log("texture \(index) has no decodable image")
        }
        textureCache[index] = asset
        return asset
    }

    private func image(_ index: Int) -> CGImage? {
        if let cached = imageCache[index] { return cached }
        var result: CGImage?
        if let definition = document.images?[safe: index] {
            do {
                let data = try imageData(definition)
                if let source = CGImageSourceCreateWithData(data as CFData, nil) {
                    result = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
                } else {
                    log("image \(index) is not a readable PNG/JPEG")
                }
            } catch {
                log("image \(index): \(error.localizedDescription)")
            }
        }
        imageCache[index] = result
        return result
    }

    private func imageData(_ image: GLTFDocument.Image) throws -> Data {
        if let uri = image.uri {
            if let inline = Self.decodeDataURI(uri) { return inline }
            guard let baseURL else { throw GLTFError.notFound("image \(uri)") }
            return try Data(contentsOf: baseURL.appendingPathComponent(uri))
        }
        guard let viewIndex = image.bufferView else {
            throw GLTFError.malformed("image has neither uri nor bufferView")
        }
        return try bufferView(viewIndex).data
    }

    // MARK: Materials

    private func material(_ index: Int) -> MaterialAsset {
        if let cached = materialCache[index] { return cached }
        guard let definition = document.materials?[safe: index] else {
            let fallback = defaultMaterialValue()
            materialCache[index] = fallback
            return fallback
        }
        let material = MaterialAsset(name: definition.name ?? "material \(index)")
        if let pbr = definition.pbrMetallicRoughness {
            if let factor = pbr.baseColorFactor, factor.count >= 4 {
                material.baseColorFactor = Float4(factor[0], factor[1], factor[2], factor[3])
            }
            material.baseColorTexture = textureAsset(pbr.baseColorTexture)
            material.metallicFactor = pbr.metallicFactor ?? 1
            material.roughnessFactor = pbr.roughnessFactor ?? 1
            material.metallicRoughnessTexture = textureAsset(pbr.metallicRoughnessTexture)
        }
        if let normal = definition.normalTexture {
            material.normalTexture = textureAsset(index: normal.index, texCoord: normal.texCoord,
                                                  extensionJSON: normal.extensions)
            material.normalScale = normal.scale ?? 1
        }
        if let occlusion = definition.occlusionTexture {
            material.occlusionTexture = textureAsset(index: occlusion.index, texCoord: occlusion.texCoord,
                                                     extensionJSON: occlusion.extensions)
            material.occlusionStrength = occlusion.strength ?? 1
        }
        if let emissive = definition.emissiveTexture {
            material.emissiveTexture = textureAsset(emissive)
        }
        if let factor = definition.emissiveFactor, factor.count >= 3 {
            material.emissiveFactor = Float3(factor[0], factor[1], factor[2])
        }
        material.alphaMode = AlphaMode(raw: definition.alphaMode)
        material.alphaCutoff = definition.alphaCutoff ?? 0.5
        material.doubleSided = definition.doubleSided ?? false

        if let extensions = definition.extensions {
            for (extensionName, json) in extensions {
                switch extensionName {
                case "KHR_materials_clearcoat":
                    material.clearcoatFactor = json["clearcoatFactor"]?.double.map(Float.init) ?? 0
                    material.clearcoatRoughnessFactor = json["clearcoatRoughnessFactor"]?.double.map(Float.init) ?? 0
                    material.clearcoatTexture = textureAsset(json["clearcoatTexture"])
                    material.clearcoatRoughnessTexture = textureAsset(json["clearcoatRoughnessTexture"])
                    material.clearcoatNormalTexture = textureAsset(json["clearcoatNormalTexture"])
                case "KHR_materials_specular":
                    material.specularFactor = json["specularFactor"]?.double.map(Float.init) ?? 1
                    if let color = json["specularColorFactor"]?.array, color.count >= 3 {
                        material.specularColorFactor = Float3(color[0].double.map(Float.init) ?? 1,
                                                              color[1].double.map(Float.init) ?? 1,
                                                              color[2].double.map(Float.init) ?? 1)
                    }
                    material.specularTexture = textureAsset(json["specularTexture"])
                    material.specularColorTexture = textureAsset(json["specularColorTexture"])
                case "KHR_materials_ior":
                    material.ior = json["ior"]?.double.map(Float.init) ?? 1.5
                case "KHR_materials_emissive_strength":
                    material.emissiveStrength = json["emissiveStrength"]?.double.map(Float.init) ?? 1
                case "KHR_materials_transmission":
                    material.transmissionFactor = json["transmissionFactor"]?.double.map(Float.init) ?? 0
                case "KHR_materials_unlit":
                    material.unlit = true
                case "KHR_texture_transform":
                    log("material \(material.name): KHR_texture_transform ignored")
                case "KHR_materials_volume", "KHR_materials_sheen", "KHR_materials_iridescence",
                     "KHR_materials_anisotropy", "KHR_materials_dispersion",
                     "KHR_materials_diffuse_transmission":
                    material.noteUnsupported(extensionName)
                default:
                    log("material \(material.name): unknown extension \(extensionName)")
                }
            }
        }
        materialCache[index] = material
        return material
    }

    private func defaultMaterialValue() -> MaterialAsset {
        if let defaultMaterial { return defaultMaterial }
        let material = MaterialAsset(name: "default")
        defaultMaterial = material
        return material
    }

    private func textureAsset(_ info: GLTFDocument.Material.TextureInfo?) -> TextureAsset? {
        guard let info else { return nil }
        return textureAsset(index: info.index, texCoord: info.texCoord, extensionJSON: info.extensions)
    }

    private func textureAsset(index: Int, texCoord: Int?, extensionJSON: [String: GLTFJSON]?) -> TextureAsset? {
        if let texCoord, texCoord != 0 {
            log("texture \(index) uses texCoord \(texCoord); only TEXCOORD_0 is sampled")
        }
        if let extensionJSON, extensionJSON["KHR_texture_transform"] != nil {
            log("KHR_texture_transform on texture \(index) ignored")
        }
        return texture(index)
    }

    private func textureAsset(_ json: GLTFJSON?) -> TextureAsset? {
        guard let json, let index = json["index"]?.int else { return nil }
        return textureAsset(index: index, texCoord: json["texCoord"]?.int, extensionJSON: nil)
    }

    // MARK: Nodes

    private func buildNodes() throws -> [SceneNode] {
        guard let definitions = document.nodes, !definitions.isEmpty else { return [] }
        var nodes: [SceneNode] = []
        nodes.reserveCapacity(definitions.count)
        for (index, definition) in definitions.enumerated() {
            let node = SceneNode(name: definition.name ?? "node_\(index)",
                                 localTransform: Self.localMatrix(definition))
            node.extras = definition.extras
            nodes.append(node)
        }
        for (index, definition) in definitions.enumerated() {
            for childIndex in definition.children ?? [] {
                if let child = nodes[safe: childIndex] {
                    nodes[index].addChild(child)
                } else {
                    log("node \(index) references missing child \(childIndex)")
                }
            }
            if let meshIndex = definition.mesh {
                nodes[index].mesh = try mesh(meshIndex)
            }
            if let skinIndex = definition.skin, document.skins?[safe: skinIndex] != nil {
                log("node \(nodes[index].name): skinned meshes are drawn in bind pose")
            }
        }

        var childIndices = Set<Int>()
        for definition in definitions {
            for child in definition.children ?? [] { childIndices.insert(child) }
        }

        let sceneIndex = document.scene ?? 0
        if let scene = document.scenes?[safe: sceneIndex], let rootIndices = scene.nodes {
            return rootIndices.compactMap { nodes[safe: $0] }
        }
        return (0..<nodes.count).filter { !childIndices.contains($0) }.map { nodes[$0] }
    }

    private static func localMatrix(_ node: GLTFDocument.Node) -> Float4x4 {
        if let matrix = node.matrix, matrix.count == 16 {
            return Float4x4(columns: (Float4(matrix[0], matrix[1], matrix[2], matrix[3]),
                                      Float4(matrix[4], matrix[5], matrix[6], matrix[7]),
                                      Float4(matrix[8], matrix[9], matrix[10], matrix[11]),
                                      Float4(matrix[12], matrix[13], matrix[14], matrix[15])))
        }
        let translation = node.translation.flatMap { $0.count >= 3 ? Float3($0[0], $0[1], $0[2]) : nil } ?? .zero
        var rotation = simd_quatf(angle: 0, axis: Float3(0, 1, 0))
        if let q = node.rotation, q.count >= 4 {
            rotation = simd_quatf(ix: q[0], iy: q[1], iz: q[2], r: q[3])
            rotation = simd_normalize(rotation)
        }
        let scale = node.scale.flatMap { $0.count >= 3 ? Float3($0[0], $0[1], $0[2]) : nil } ?? Float3(repeating: 1)
        return Float4x4.trs(translation, rotation, scale)
    }

    // MARK: Meshes

    private func mesh(_ index: Int) throws -> MeshAsset? {
        if let cached = meshCache[index] { return cached }
        guard let definition = document.meshes?[safe: index] else {
            log("mesh \(index) missing")
            return nil
        }
        let name = definition.name ?? "mesh_\(index)"
        var primitives: [PrimitiveAsset] = []
        for (primitiveIndex, primitive) in definition.primitives.enumerated() {
            if let asset = try buildPrimitive(primitive, meshIndex: index, primitiveIndex: primitiveIndex) {
                primitives.append(asset)
            }
        }
        guard !primitives.isEmpty else {
            log("mesh \(name) has no drawable triangles")
            meshCache[index] = nil
            return nil
        }
        let asset = MeshAsset(name: name, primitives: primitives)
        meshCache[index] = asset
        return asset
    }

    private struct RawGeometry {
        var vertexCount: Int
        var positions: [Float]
        var normals: [Float]?
        var tangents: [Float]?
        var uv0: [Float]?
        var uv1: [Float]?
        var indices: [UInt32]
        var mode: GLTFPrimitiveMode
    }

    private func buildPrimitive(_ primitive: GLTFDocument.Mesh.Primitive,
                                meshIndex: Int, primitiveIndex: Int) throws -> PrimitiveAsset? {
        let mode = GLTFPrimitiveMode(rawValue: primitive.mode ?? 4) ?? .triangles
        guard mode == .triangles || mode == .triangleStrip || mode == .triangleFan else {
            log("mesh \(meshIndex): primitive \(primitiveIndex) uses mode \(primitive.mode ?? 0); skipped")
            return nil
        }

        var geometry: RawGeometry
        if let dracoExtension = primitive.extensions?["KHR_draco_mesh_compression"] {
            geometry = try decodeDracoPrimitive(primitive, extensionJSON: dracoExtension,
                                                meshIndex: meshIndex)
        } else {
            geometry = try decodeAccessorPrimitive(primitive, meshIndex: meshIndex)
        }

        guard geometry.vertexCount > 0 else {
            log("mesh \(meshIndex): primitive \(primitiveIndex) has no vertices")
            return nil
        }

        var indices = Self.triangulate(geometry.indices, mode: geometry.mode)
        guard !indices.isEmpty else {
            log("mesh \(meshIndex): primitive \(primitiveIndex) has no triangles")
            return nil
        }
        // Drop triangles that point outside the vertex array (corrupt files).
        indices = indices.filter { $0 < UInt32(geometry.vertexCount) }
        guard indices.count >= 3 else { return nil }
        if indices.count % 3 != 0 { indices.removeLast(indices.count % 3) }

        let vertexCount = geometry.vertexCount
        let positions = geometry.positions
        var normals = geometry.normals
        if normals == nil || normals!.count < vertexCount * 3 {
            normals = Self.computeNormals(positions: positions, indices: indices, vertexCount: vertexCount)
        }
        var tangents = geometry.tangents
        if tangents == nil {
            tangents = Self.computeTangents(positions: positions, normals: normals!,
                                            uvs: geometry.uv0, indices: indices, vertexCount: vertexCount)
        }

        var vertices = [Vertex]()
        vertices.reserveCapacity(vertexCount)
        let uv0 = geometry.uv0 ?? []
        let uv1 = geometry.uv1 ?? []
        let tangent = tangents ?? []
        for i in 0..<vertexCount {
            var vertex = Vertex()
            vertex.px = positions[i * 3 + 0]
            vertex.py = positions[i * 3 + 1]
            vertex.pz = positions[i * 3 + 2]
            vertex.nx = normals![i * 3 + 0]
            vertex.ny = normals![i * 3 + 1]
            vertex.nz = normals![i * 3 + 2]
            if uv0.count >= (i + 1) * 2 {
                vertex.u0 = uv0[i * 2]
                vertex.v0 = uv0[i * 2 + 1]
            }
            if uv1.count >= (i + 1) * 2 {
                vertex.u1 = uv1[i * 2]
                vertex.v1 = uv1[i * 2 + 1]
            }
            if tangent.count >= (i + 1) * 4 {
                vertex.tx = tangent[i * 4 + 0]
                vertex.ty = tangent[i * 4 + 1]
                vertex.tz = tangent[i * 4 + 2]
                vertex.tw = tangent[i * 4 + 3]
            } else {
                vertex.tx = 1; vertex.ty = 0; vertex.tz = 0; vertex.tw = 1
            }
            vertices.append(vertex)
        }

        var bounds = BoundingBox()
        for i in 0..<vertexCount {
            bounds.expand(Float3(vertices[i].px, vertices[i].py, vertices[i].pz))
        }

        var primitiveMaterial = defaultMaterialValue()
        if let materialIndex = primitive.material, document.materials?[safe: materialIndex] != nil {
            primitiveMaterial = self.material(materialIndex)
        }
        return PrimitiveAsset(vertices: vertices, indices: indices,
                              material: primitiveMaterial, localBounds: bounds)
    }

    private func decodeAccessorPrimitive(_ primitive: GLTFDocument.Mesh.Primitive,
                                         meshIndex: Int) throws -> RawGeometry {
        func floats(_ semantic: String) throws -> [Float]? {
            guard let accessorIndex = primitive.attributes[semantic] else { return nil }
            return try accessorFloats(accessorIndex).values
        }
        guard let positionAccessor = primitive.attributes["POSITION"] else {
            throw GLTFError.malformed("mesh \(meshIndex) primitive has no POSITION")
        }
        let positionData = try accessorFloats(positionAccessor)
        guard positionData.components == 3 else {
            throw GLTFError.malformed("POSITION is not VEC3")
        }
        let indices: [UInt32]
        if let indexAccessor = primitive.indices {
            indices = try accessorIndices(indexAccessor)
        } else {
            indices = []
        }
        return RawGeometry(
            vertexCount: positionData.count,
            positions: positionData.values,
            normals: try floats("NORMAL"),
            tangents: try floats("TANGENT"),
            uv0: try floats("TEXCOORD_0"),
            uv1: try floats("TEXCOORD_1"),
            indices: indices,
            mode: GLTFPrimitiveMode(rawValue: primitive.mode ?? 4) ?? .triangles
        )
    }

    private func decodeDracoPrimitive(_ primitive: GLTFDocument.Mesh.Primitive,
                                      extensionJSON: GLTFJSON,
                                      meshIndex: Int) throws -> RawGeometry {
        guard let viewIndex = extensionJSON["bufferView"]?.int else {
            throw GLTFError.malformed("Draco extension without bufferView")
        }
        let attributes = extensionJSON["attributes"]?.object ?? [:]
        let (data, _) = try bufferView(viewIndex)

        var handle: OpaquePointer?
        data.withUnsafeBytes { bytes in
            handle = CWDracoOpen(bytes.baseAddress, bytes.count)
        }
        guard let draco = handle else {
            let message = String(cString: CWDracoLastError())
            throw GLTFError.malformed("Draco: \(message)")
        }
        defer { CWDracoClose(draco) }

        let vertexCount = Int(CWDracoVertexCount(draco))
        let triangleCount = Int(CWDracoTriangleCount(draco))

        func attribute(_ semantic: String, components: Int) -> [Float]? {
            guard let id = attributes[semantic]?.int, id >= 0 else { return nil }
            var values = [Float](repeating: 0, count: vertexCount * components)
            let status = values.withUnsafeMutableBufferPointer { buffer -> Int32 in
                CWDracoReadAttribute(draco, Int32(id), Int32(components), buffer.baseAddress)
            }
            if status != 0 {
                log("Draco attribute \(semantic) unreadable (\(status))")
                return nil
            }
            return values
        }

        var indices = [UInt32](repeating: 0, count: triangleCount * 3)
        indices.withUnsafeMutableBufferPointer { buffer in
            CWDracoReadIndices(draco, buffer.baseAddress)
        }

        guard let positions = attribute("POSITION", components: 3) else {
            throw GLTFError.malformed("Draco stream has no POSITION")
        }

        return RawGeometry(
            vertexCount: vertexCount,
            positions: positions,
            normals: attribute("NORMAL", components: 3),
            tangents: attribute("TANGENT", components: 4),
            uv0: attribute("TEXCOORD_0", components: 2),
            uv1: attribute("TEXCOORD_1", components: 2),
            indices: indices,
            mode: .triangles
        )
    }

    // MARK: Geometry helpers

    private static func triangulate(_ indices: [UInt32], mode: GLTFPrimitiveMode) -> [UInt32] {
        switch mode {
        case .triangles:
            return indices
        case .triangleStrip:
            var result: [UInt32] = []
            guard indices.count >= 3 else { return result }
            result.reserveCapacity((indices.count - 2) * 3)
            for i in 0..<(indices.count - 2) {
                if i % 2 == 0 {
                    result.append(contentsOf: [indices[i], indices[i + 1], indices[i + 2]])
                } else {
                    result.append(contentsOf: [indices[i + 1], indices[i], indices[i + 2]])
                }
            }
            return result
        case .triangleFan:
            var result: [UInt32] = []
            guard indices.count >= 3 else { return result }
            result.reserveCapacity((indices.count - 2) * 3)
            for i in 1..<(indices.count - 1) {
                result.append(contentsOf: [indices[0], indices[i], indices[i + 1]])
            }
            return result
        default:
            return []
        }
    }

    private static func computeNormals(positions: [Float], indices: [UInt32],
                                       vertexCount: Int) -> [Float] {
        var normals = [Float](repeating: 0, count: vertexCount * 3)
        func position(_ index: UInt32) -> Float3 {
            let i = Int(index) * 3
            return Float3(positions[i], positions[i + 1], positions[i + 2])
        }
        var triangle = 0
        while triangle + 2 < indices.count {
            let ia = indices[triangle], ib = indices[triangle + 1], ic = indices[triangle + 2]
            let a = position(ia), b = position(ib), c = position(ic)
            let n = simd_cross(b - a, c - a)
            for index in [ia, ib, ic] {
                let i = Int(index) * 3
                normals[i] += n.x
                normals[i + 1] += n.y
                normals[i + 2] += n.z
            }
            triangle += 3
        }
        for v in 0..<vertexCount {
            let i = v * 3
            var n = Float3(normals[i], normals[i + 1], normals[i + 2])
            let length = simd_length(n)
            n = length > 1e-12 ? n / length : Float3(0, 1, 0)
            normals[i] = n.x; normals[i + 1] = n.y; normals[i + 2] = n.z
        }
        return normals
    }

    private static func computeTangents(positions: [Float], normals: [Float],
                                        uvs: [Float]?, indices: [UInt32],
                                        vertexCount: Int) -> [Float] {
        var tangents = [Float](repeating: 0, count: vertexCount * 4)
        var bitangents = [Float](repeating: 0, count: vertexCount * 3)
        guard let uvs, uvs.count >= vertexCount * 2 else {
            for v in 0..<vertexCount {
                let i = v * 4
                tangents[i] = 1; tangents[i + 1] = 0; tangents[i + 2] = 0; tangents[i + 3] = 1
            }
            return tangents
        }
        func position(_ index: UInt32) -> Float3 {
            let i = Int(index) * 3
            return Float3(positions[i], positions[i + 1], positions[i + 2])
        }
        func uv(_ index: UInt32) -> Float2 {
            let i = Int(index) * 2
            return Float2(uvs[i], uvs[i + 1])
        }
        var triangle = 0
        while triangle + 2 < indices.count {
            let ia = indices[triangle], ib = indices[triangle + 1], ic = indices[triangle + 2]
            let p0 = position(ia), p1 = position(ib), p2 = position(ic)
            let w0 = uv(ia), w1 = uv(ib), w2 = uv(ic)
            let e1 = p1 - p0, e2 = p2 - p0
            let d1 = w1 - w0, d2 = w2 - w0
            let determinant = d1.x * d2.y - d2.x * d1.y
            if abs(determinant) > 1e-12 {
                let r = 1 / determinant
                let t = (e1 * d2.y - e2 * d1.y) * r
                let b = (e2 * d1.x - e1 * d2.x) * r
                for index in [ia, ib, ic] {
                    let i = Int(index)
                    tangents[i * 4] += t.x
                    tangents[i * 4 + 1] += t.y
                    tangents[i * 4 + 2] += t.z
                    bitangents[i * 3] += b.x
                    bitangents[i * 3 + 1] += b.y
                    bitangents[i * 3 + 2] += b.z
                }
            }
            triangle += 3
        }
        for v in 0..<vertexCount {
            let i = v * 4
            let n = Float3(normals[v * 3], normals[v * 3 + 1], normals[v * 3 + 2])
            var t = Float3(tangents[i], tangents[i + 1], tangents[i + 2])
            t = t - n * simd_dot(n, t)
            if simd_length_squared(t) < 1e-12 {
                // Pick any direction perpendicular to the normal.
                t = simd_cross(n, abs(n.y) < 0.9 ? Float3(0, 1, 0) : Float3(1, 0, 0))
            }
            t = simd_normalize(t)
            let b = Float3(bitangents[v * 3], bitangents[v * 3 + 1], bitangents[v * 3 + 2])
            let w: Float = simd_dot(simd_cross(n, t), b) < 0 ? -1 : 1
            tangents[i] = t.x; tangents[i + 1] = t.y; tangents[i + 2] = t.z; tangents[i + 3] = w
        }
        return tangents
    }
}
