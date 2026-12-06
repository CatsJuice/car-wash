//
//  Renderer.swift
//  CarWash
//
//  The Metal side of the bay: HDR half-float target with 4x MSAA, one
//  directional shadow map with PCF, PBR (metal/rough + clearcoat) for the car
//  and the room, the wash volumes and floor map, instanced particles / beads /
//  drips, then bloom and ACES (exposure 0.95) into the drawable.
//

import CoreGraphics
import Foundation
import ImageIO
import Metal
import MetalKit
import QuartzCore
import simd
import UniformTypeIdentifiers

struct FrameUniforms {
    var viewProj = Float4x4.identity
    var view = Float4x4.identity
    var proj = Float4x4.identity
    var lightViewProj = Float4x4.identity
    var cameraPos = Float4.zero
    var lightDir = Float4.zero
    var washMin = Float4.zero
    var washInv = Float4(1, 1, 1, 0)
    var washSize = Float4(1, 1, 1, 0)
    var jetA = Float4.zero
    var jetB = Float4.zero
    var floorRect = Float4.zero
    var viewport = Float4.zero
    var envParams = Float4.zero     // x = baked cube ready, y = last mip, z = face size
}

/// main.js jetSheet uniforms (Shaders.metal JetSheetUniforms).
private struct JetSheetUniforms {
    var nozzle = Float4.zero        // w = half angle
    var dir = Float4.zero           // w = time
    var fanU = Float4.zero          // w = uOn
    var len: (Float4, Float4, Float4) = (.zero, .zero, .zero)
}

struct ObjectUniforms {
    var model = Float4x4.identity
    var baseColor = Float4(1, 1, 1, 1)
    var emissive = Float4.zero
    var pbr = Float4(0, 1, 0, 0)
    var misc = Float4(-1, 1, 1, 0)
    var flags = Float4.zero
    var flags2 = Float4(0, 1, 1, 0)
}

/// Hands a non-Sendable Metal object to a completion handler.
final class UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

private struct CompositeParams { var exposure: Float; var bloomStrength: Float; var fade: Float; var pad: Float = 0 }

/// What one frame draws, handed over by the engine.
struct RenderFrameInput {
    var camera: CameraState
    var fade: Float
    var time: Float
    var jet: JetState?
}

/// Live simulation buffers the renderer reads each frame.
@MainActor
protocol RenderSimulationSource: AnyObject {
    var renderSession: WashSession? { get }
}

@MainActor
final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let textureLoader: MTKTextureLoader

    private var pbrOpaque: MTLRenderPipelineState!
    private var pbrBlend: MTLRenderPipelineState!
    private var particlePSO: MTLRenderPipelineState!
    private var beadPSO: MTLRenderPipelineState!
    private var dripPSO: MTLRenderPipelineState!
    private var jetPSO: MTLRenderPipelineState!
    private var bakePSO: MTLRenderPipelineState!
    private var shadowPSO: MTLRenderPipelineState!
    private var prefilterPSO: MTLRenderPipelineState!
    private var downPSO: MTLRenderPipelineState!
    private var blurPSO: MTLRenderPipelineState!
    private var compositePSO: MTLRenderPipelineState!

    private var depthWrite: MTLDepthStencilState!
    private var depthRead: MTLDepthStencilState!
    private var shadowDepth: MTLDepthStencilState!
    private var texSampler: MTLSamplerState!
    private var clampSampler: MTLSamplerState!
    private var compareSampler: MTLSamplerState!
    private var envSampler: MTLSamplerState!

    private var white2D: MTLTexture!
    private var flatNormal: MTLTexture!
    private var empty3D: MTLTexture!
    private var shadowMap: MTLTexture!
    private var black2D: MTLTexture!
    /// room.js bakeEnvironment: the bay rendered once into a cube from (0, 1.1, 0), box-filtered mips
    private var envCube: MTLTexture!
    private var envBaked = false
    private var dummyCube: MTLTexture!
    private static let envSize = 256

    // size-dependent targets
    private var msaaColor: MTLTexture?
    private var msaaDepth: MTLTexture?
    private var hdr: MTLTexture?
    private var bloom: [MTLTexture] = []      // 1/2, 1/4, 1/8
    private var bloomTmp: [MTLTexture] = []
    private var targetSize = CGSize.zero

    // scene
    private final class GPUMesh {
        let vb: MTLBuffer, ib: MTLBuffer, count: Int
        init(vb: MTLBuffer, ib: MTLBuffer, count: Int) { self.vb = vb; self.ib = ib; self.count = count }
    }
    private struct Draw {
        let mesh: GPUMesh
        var uniforms: ObjectUniforms
        var textures: [MTLTexture?]    // base, mr, normal, emissive, occlusion
        var transparent: Bool
        var castsShadow: Bool
        var doubleSided: Bool
    }
    private var roomDraws: [Draw] = []
    private var carDraws: [Draw] = []
    private var sphere: GPUMesh!
    private var toolDraws: [ToolModels.Key: [Draw]] = [:]
    private var textureCache: [String: MTLTexture] = [:]

    // simulation textures
    private var wash1: MTLTexture?
    private var wash2: MTLTexture?
    private var washGrid: WashGrid?
    private var floorTex: MTLTexture?
    private var floorRect = Float4.zero

    // per-frame instance buffers
    private let inFlight = DispatchSemaphore(value: 3)
    private var frameIndex = 0
    private var particleBuffers: [MTLBuffer] = []
    private var beadBuffers: [MTLBuffer] = []
    private var dripBuffers: [MTLBuffer] = []
    private static let maxParticles = 14000, maxBeads = 2200, maxDrips = 1200

    /// Called every frame before drawing; returns what to draw.
    var onFrame: ((Double) -> RenderFrameInput?)?
    weak var simulation: (any RenderSimulationSource)?
    private var lastTime: CFTimeInterval = 0

    // thumbnail capture
    private var captureRequests: [CheckedContinuation<Data?, Never>] = []

    init?(view: MTKView) {
        guard let device = view.device ?? MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        self.device = device
        self.queue = queue
        self.library = library
        self.textureLoader = MTKTextureLoader(device: device)
        super.init()
        view.device = device
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .invalid
        view.sampleCount = 1
        view.framebufferOnly = false
        view.clearColor = MTLClearColor(red: 0.031, green: 0.035, blue: 0.039, alpha: 1)
        view.preferredFramesPerSecond = 60
        do { try buildPipelines(view: view) } catch {
            NSLog("CarWash renderer: pipeline error \(error)")
            return nil
        }
        buildStaticResources()
        buildRoom()
    }

    // MARK: setup

    private func vertexDescriptor() -> MTLVertexDescriptor {
        let d = MTLVertexDescriptor()
        let f = MemoryLayout<Float>.stride
        let fmt: [(MTLVertexFormat, Int)] = [(.float3, 0), (.float3, 3 * f), (.float2, 6 * f), (.float2, 8 * f), (.float4, 10 * f)]
        for (i, (format, offset)) in fmt.enumerated() {
            d.attributes[i].format = format
            d.attributes[i].offset = offset
            d.attributes[i].bufferIndex = 0
        }
        d.layouts[0].stride = Vertex.stride
        return d
    }

    private func buildPipelines(view: MTKView) throws {
        func fn(_ name: String) throws -> MTLFunction {
            guard let f = library.makeFunction(name: name) else { throw NSError(domain: "CarWash", code: 1, userInfo: [NSLocalizedDescriptionKey: "missing \(name)"]) }
            return f
        }
        func premultiplied(_ c: MTLRenderPipelineColorAttachmentDescriptor) {
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        let vd = vertexDescriptor()
        func scenePSO(_ v: String, _ f: String, blend: Bool, vertexDesc: Bool = true, samples: Int = 4) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = try fn(v)
            d.fragmentFunction = try fn(f)
            if vertexDesc { d.vertexDescriptor = vd }
            d.colorAttachments[0].pixelFormat = .rgba16Float
            d.depthAttachmentPixelFormat = .depth32Float
            d.rasterSampleCount = samples
            if blend { premultiplied(d.colorAttachments[0]) }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        pbrOpaque = try scenePSO("pbr_vertex", "pbr_fragment", blend: false)
        pbrBlend = try scenePSO("pbr_vertex", "pbr_fragment", blend: true)
        particlePSO = try scenePSO("particle_vertex", "particle_fragment", blend: true, vertexDesc: false)
        beadPSO = try scenePSO("bead_vertex", "bead_fragment", blend: true)
        dripPSO = try scenePSO("drip_vertex", "drip_fragment", blend: true, vertexDesc: false)
        jetPSO = try scenePSO("jet_vertex", "jet_fragment", blend: true, vertexDesc: false)
        bakePSO = try scenePSO("pbr_vertex", "pbr_fragment", blend: false, samples: 1)

        let sd = MTLRenderPipelineDescriptor()
        sd.vertexFunction = try fn("shadow_vertex")
        sd.vertexDescriptor = vd
        sd.depthAttachmentPixelFormat = .depth32Float
        shadowPSO = try device.makeRenderPipelineState(descriptor: sd)

        func postPSO(_ f: String, format: MTLPixelFormat) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = try fn("fullscreen_vertex")
            d.fragmentFunction = try fn(f)
            d.colorAttachments[0].pixelFormat = format
            return try device.makeRenderPipelineState(descriptor: d)
        }
        prefilterPSO = try postPSO("bloom_prefilter", format: .rgba16Float)
        downPSO = try postPSO("bloom_down", format: .rgba16Float)
        blurPSO = try postPSO("bloom_blur", format: .rgba16Float)
        compositePSO = try postPSO("composite_fragment", format: view.colorPixelFormat)

        let dw = MTLDepthStencilDescriptor()
        dw.depthCompareFunction = .less; dw.isDepthWriteEnabled = true
        depthWrite = device.makeDepthStencilState(descriptor: dw)
        let dr = MTLDepthStencilDescriptor()
        dr.depthCompareFunction = .less; dr.isDepthWriteEnabled = false
        depthRead = device.makeDepthStencilState(descriptor: dr)
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .lessEqual; ds.isDepthWriteEnabled = true
        shadowDepth = device.makeDepthStencilState(descriptor: ds)

        let s = MTLSamplerDescriptor()
        s.minFilter = .linear; s.magFilter = .linear; s.mipFilter = .linear
        s.sAddressMode = .repeat; s.tAddressMode = .repeat
        s.maxAnisotropy = 8
        texSampler = device.makeSamplerState(descriptor: s)
        let c = MTLSamplerDescriptor()
        c.minFilter = .linear; c.magFilter = .linear
        c.sAddressMode = .clampToEdge; c.tAddressMode = .clampToEdge; c.rAddressMode = .clampToEdge
        clampSampler = device.makeSamplerState(descriptor: c)
        let k = MTLSamplerDescriptor()
        k.minFilter = .linear; k.magFilter = .linear
        k.sAddressMode = .clampToEdge; k.tAddressMode = .clampToEdge
        k.compareFunction = .less
        compareSampler = device.makeSamplerState(descriptor: k)
        let e = MTLSamplerDescriptor()
        e.minFilter = .linear; e.magFilter = .linear; e.mipFilter = .linear
        e.sAddressMode = .clampToEdge; e.tAddressMode = .clampToEdge; e.rAddressMode = .clampToEdge
        envSampler = device.makeSamplerState(descriptor: e)
    }

    private func solidTexture(_ rgba: [UInt8]) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        let t = device.makeTexture(descriptor: d)!
        t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: rgba, bytesPerRow: 4)
        return t
    }

    private func buildStaticResources() {
        white2D = solidTexture([255, 255, 255, 255])
        flatNormal = solidTexture([128, 128, 255, 255])
        black2D = solidTexture([0, 0, 0, 0])
        let cd = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: Self.envSize, mipmapped: true)
        cd.usage = [.renderTarget, .shaderRead]; cd.storageMode = .private
        envCube = device.makeTexture(descriptor: cd)
        let dc = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: 1, mipmapped: false)
        dc.usage = .shaderRead; dc.storageMode = .private
        dummyCube = device.makeTexture(descriptor: dc)
        let d3 = MTLTextureDescriptor()
        d3.textureType = .type3D; d3.pixelFormat = .rgba8Unorm; d3.width = 1; d3.height = 1; d3.depth = 1
        empty3D = device.makeTexture(descriptor: d3)!
        empty3D.replace(region: MTLRegionMake3D(0, 0, 0, 1, 1, 1), mipmapLevel: 0, slice: 0, withBytes: [UInt8](repeating: 0, count: 4), bytesPerRow: 4, bytesPerImage: 4)

        let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 2048, height: 2048, mipmapped: false)
        sd.usage = [.renderTarget, .shaderRead]
        sd.storageMode = .private
        shadowMap = device.makeTexture(descriptor: sd)

        let s = MeshBuilder.sphere()
        sphere = makeMesh(s.vertices, s.indices)

        for _ in 0..<3 {
            particleBuffers.append(device.makeBuffer(length: Self.maxParticles * MemoryLayout<ParticleInstance>.stride, options: .storageModeShared)!)
            beadBuffers.append(device.makeBuffer(length: Self.maxBeads * MemoryLayout<BeadInstance>.stride, options: .storageModeShared)!)
            dripBuffers.append(device.makeBuffer(length: Self.maxDrips * MemoryLayout<DripInstance>.stride, options: .storageModeShared)!)
        }
    }

    private func makeMesh(_ vertices: [Vertex], _ indices: [UInt32]) -> GPUMesh? {
        guard !vertices.isEmpty, !indices.isEmpty,
              let vb = vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }),
              let ib = indices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        else { return nil }
        return GPUMesh(vb: vb, ib: ib, count: indices.count)
    }

    private func uniforms(for m: SurfaceMaterial, model: Float4x4 = .identity, washKind: Int = -1) -> ObjectUniforms {
        var u = ObjectUniforms()
        u.model = model
        u.baseColor = m.baseColor
        u.emissive = Float4(m.emissive, m.unlit ? 1 : 0)
        u.pbr = Float4(m.metallic, m.roughness, m.clearcoat, m.clearcoatRoughness)
        u.misc = Float4(Float(washKind), 1, m.envIntensity, Float(m.pattern))
        u.flags2 = Float4(0, 1, m.receivesShadow ? 1 : 0, 0)
        return u
    }

    private func buildRoom() {
        let room = RoomBuilder.build()
        roomPicks = room.picks
        for p in room.parts {
            guard let mesh = makeMesh(p.builder.vertices, p.builder.indices) else { continue }
            roomDraws.append(Draw(mesh: mesh, uniforms: uniforms(for: p.material), textures: [nil, nil, nil, nil, nil],
                                  transparent: p.material.transparent, castsShadow: p.material.castsShadow, doubleSided: true))
        }
        for (key, parts) in ToolModels.build() {
            toolDraws[key] = parts.compactMap { p in
                guard let mesh = makeMesh(p.builder.vertices, p.builder.indices) else { return nil }
                var u = uniforms(for: p.material)
                u.flags2.z = 0
                return Draw(mesh: mesh, uniforms: u, textures: [nil, nil, nil, nil, nil],
                            transparent: p.material.transparent, castsShadow: false, doubleSided: true)
            }
        }
    }

    // MARK: environment

    /// Renders the room into the six faces of `envCube` and box-filters the mips (room.js bakeEnvironment;
    /// the car is never in it). Metal cube faces are left-handed, so each face's view is a mirror and the
    /// winding flips: front faces are clockwise here.
    private func bakeEnvironment(_ cmd: MTLCommandBuffer, frame base: FrameUniforms) {
        let n = Self.envSize
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: n, height: n, mipmapped: false)
        dd.usage = .renderTarget; dd.storageMode = .private
        guard let depth = device.makeTexture(descriptor: dd) else { return }
        // (forward, image right, image up) per face, from the cube sampling rules
        let faces: [(Float3, Float3, Float3)] = [
            (Float3(1, 0, 0), Float3(0, 0, -1), Float3(0, 1, 0)), (Float3(-1, 0, 0), Float3(0, 0, 1), Float3(0, 1, 0)),
            (Float3(0, 1, 0), Float3(1, 0, 0), Float3(0, 0, -1)), (Float3(0, -1, 0), Float3(1, 0, 0), Float3(0, 0, 1)),
            (Float3(0, 0, 1), Float3(1, 0, 0), Float3(0, 1, 0)), (Float3(0, 0, -1), Float3(-1, 0, 0), Float3(0, 1, 0)),
        ]
        let eye = Float3(0, 1.1, 0)
        let proj = Float4x4.perspective(fovYRadians: .pi / 2, aspect: 1, near: 0.05, far: 30)
        let opaque = roomDraws.filter { !$0.transparent }
        for (i, (f, r, u)) in faces.enumerated() {
            let view = Float4x4(Float4(r.x, u.x, -f.x, 0), Float4(r.y, u.y, -f.y, 0), Float4(r.z, u.z, -f.z, 0),
                                Float4(-simd_dot(r, eye), -simd_dot(u, eye), simd_dot(f, eye), 1))
            var F = base
            F.view = view; F.proj = proj; F.viewProj = proj * view
            F.cameraPos = Float4(eye, base.cameraPos.w)
            F.envParams = .zero
            F.jetA = .zero; F.jetB = .zero
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = envCube
            rp.colorAttachments[0].slice = i
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].storeAction = .store
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0.0024, green: 0.0027, blue: 0.0030, alpha: 1)
            rp.depthAttachment.texture = depth
            rp.depthAttachment.loadAction = .clear
            rp.depthAttachment.storeAction = .dontCare
            rp.depthAttachment.clearDepth = 1
            guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
            enc.setRenderPipelineState(bakePSO)
            enc.setDepthStencilState(depthWrite)
            enc.setFrontFacing(.clockwise)
            enc.setCullMode(.none)
            enc.setVertexBytes(&F, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            enc.setFragmentBytes(&F, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            enc.setFragmentTexture(empty3D, index: 5)
            enc.setFragmentTexture(empty3D, index: 6)
            enc.setFragmentTexture(black2D, index: 7)
            enc.setFragmentTexture(shadowMap, index: 8)
            enc.setFragmentTexture(dummyCube, index: 9)   // not sampled: envParams.x = 0 keeps the analytic stand-in
            enc.setFragmentSamplerState(texSampler, index: 0)
            enc.setFragmentSamplerState(clampSampler, index: 1)
            enc.setFragmentSamplerState(compareSampler, index: 2)
            enc.setFragmentSamplerState(envSampler, index: 3)
            for d in opaque {
                var ou = d.uniforms
                enc.setVertexBuffer(d.mesh.vb, offset: 0, index: 0)
                enc.setVertexBytes(&ou, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                enc.setFragmentBytes(&ou, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                for k in 0..<5 { enc.setFragmentTexture(k == 2 ? flatNormal : white2D, index: k) }
                enc.drawIndexedPrimitives(type: .triangle, indexCount: d.mesh.count, indexType: .uint32, indexBuffer: d.mesh.ib, indexBufferOffset: 0)
            }
            enc.endEncoding()
        }
        if let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: envCube)
            blit.endEncoding()
        }
        envBaked = true
    }

    private(set) var roomPicks: [WallPick] = []

    // MARK: car

    private func gpuTexture(_ asset: TextureAsset?, srgb: Bool) -> MTLTexture? {
        guard let asset else { return nil }
        let key = "\(ObjectIdentifier(asset).hashValue)|\(srgb)"
        if let t = textureCache[key] { return t }
        let opts: [MTKTextureLoader.Option: Any] = [
            .SRGB: srgb,
            .generateMipmaps: true,
            .allocateMipmaps: true,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue,
            .textureStorageMode: MTLStorageMode.private.rawValue,
        ]
        // MTKTextureLoader refuses indexed-colour (palette) and some grey/1-bit PNGs; the concept car's
        // emissive mask is one. Redraw anything it cannot take into plain RGBA8 first.
        let t = (try? textureLoader.newTexture(cgImage: asset.image, options: opts))
            ?? Self.rgba8(asset.image).flatMap { try? textureLoader.newTexture(cgImage: $0, options: opts) }
        guard let t else {
            NSLog("CarWash renderer: texture \(asset.name) could not be uploaded")
            return nil
        }
        textureCache[key] = t
        return t
    }

    nonisolated private static func rgba8(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    func setCar(_ car: PreparedCar?) {
        carDraws.removeAll()
        textureCache.removeAll()
        guard let car else { return }
        var meshCache: [ObjectIdentifier: GPUMesh] = [:]
        for item in car.items {
            let p = item.primitive
            let id = ObjectIdentifier(p)
            let mesh: GPUMesh
            if let m = meshCache[id] { mesh = m } else {
                guard let m = makeMesh(p.vertices, p.indices) else { continue }
                meshCache[id] = m; mesh = m
            }
            let mat = p.material
            var u = ObjectUniforms()
            u.model = item.world
            var textures: [MTLTexture?] = [nil, nil, nil, nil, nil]
            var transparent = false
            if item.kind == .glass {
                // car.js glassFrom: tinted, glossy, see-through, double-sided
                let c = item.isLamp ? SurfaceMaterial.srgb(0x1b1d20) : SurfaceMaterial.srgb(0x07090b)
                u.baseColor = Float4(c.x, c.y, c.z, item.glassOpacity)
                u.pbr = Float4(0, 0.03, 0, 0)
                u.misc = Float4(1, 1, 1.3, 0)
                transparent = true
            } else {
                u.baseColor = mat?.baseColorFactor ?? Float4(0.5, 0.5, 0.5, 1)
                u.pbr = Float4(item.metallicOverride ?? mat?.metallicFactor ?? 0.1,
                               item.roughnessOverride ?? mat?.roughnessFactor ?? 0.5,
                               mat?.clearcoatFactor ?? 0,
                               item.kind == .body ? min(mat?.clearcoatRoughnessFactor ?? 0, 0.05) : (mat?.clearcoatRoughnessFactor ?? 0))
                if let mat {
                    if item.plain {
                        u.baseColor = Float4(0.012, 0.012, 0.012, mat.baseColorFactor.w)
                    } else if let t = gpuTexture(mat.baseColorTexture, srgb: true) { textures[0] = t; u.flags.x = 1 }
                    if let t = gpuTexture(mat.metallicRoughnessTexture, srgb: false) { textures[1] = t; u.flags.y = 1 }
                    if let t = gpuTexture(mat.normalTexture, srgb: false) { textures[2] = t; u.flags.z = 1 }
                    if let t = gpuTexture(mat.emissiveTexture, srgb: true) { textures[3] = t; u.flags.w = 1 }
                    let emissiveLost = mat.emissiveTexture != nil && textures[3] == nil
                    if let t = gpuTexture(mat.occlusionTexture, srgb: false) { textures[4] = t; u.flags2.x = 1; u.flags2.y = mat.occlusionStrength }
                    // a declared emissive map that failed to load must not turn into a full-strength glow
                    u.emissive = Float4(emissiveLost ? .zero : mat.emissiveFactor * mat.emissiveStrength, mat.unlit ? 1 : 0)
                    u.misc.y = mat.normalScale
                    if mat.alphaMode == .mask { u.flags2.w = mat.alphaCutoff }
                    transparent = mat.alphaMode == .blend
                }
                u.misc.x = item.kind == .interior ? -1 : Float(item.kind.rawValue)
                u.misc.z = 1
            }
            u.flags2.z = 1
            carDraws.append(Draw(mesh: mesh, uniforms: u, textures: textures, transparent: transparent,
                                 castsShadow: item.kind != .glass, doubleSided: item.kind == .glass || (mat?.doubleSided ?? false)))
        }
    }

    // MARK: simulation textures

    func setWash(grid: WashGrid?) {
        washGrid = grid
        wash1 = nil; wash2 = nil
        guard let grid else { return }
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba8Unorm
        d.width = grid.nx; d.height = grid.ny; d.depth = grid.nz
        d.usage = .shaderRead
        d.storageMode = .shared
        wash1 = device.makeTexture(descriptor: d)
        wash2 = device.makeTexture(descriptor: d)
    }

    private func uploadSimulation(_ session: WashSession) {
        let v = session.volume
        if washGrid == nil || washGrid != v.grid { setWash(grid: v.grid); uploadAll(v) }
        if let slabs = v.takeDirtySlabs(), let t1 = wash1, let t2 = wash2 {
            let g = v.grid
            let slice = g.nx * g.ny * 4
            v.withVolumeBytes { a, b in
                let region = MTLRegionMake3D(0, 0, slabs.lowerBound, g.nx, g.ny, slabs.count)
                t1.replace(region: region, mipmapLevel: 0, slice: 0, withBytes: a.baseAddress! + slabs.lowerBound * slice,
                           bytesPerRow: g.nx * 4, bytesPerImage: slice)
                t2.replace(region: region, mipmapLevel: 0, slice: 0, withBytes: b.baseAddress! + slabs.lowerBound * slice,
                           bytesPerRow: g.nx * 4, bytesPerImage: slice)
            }
        }
        let f = session.floor
        if floorTex == nil || floorTex!.width != f.nx || floorTex!.height != f.nz {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: f.nx, height: f.nz, mipmapped: false)
            d.storageMode = .shared
            floorTex = device.makeTexture(descriptor: d)
            _ = f.takeDirty()
            uploadFloor(f)
        } else if f.takeDirty() {
            uploadFloor(f)
        }
        floorRect = Float4(f.shaderMin.x, f.shaderMin.y, f.shaderInv.x, f.shaderInv.y)
    }

    private func uploadAll(_ v: WashVolume) {
        guard let t1 = wash1, let t2 = wash2 else { return }
        let g = v.grid
        v.withVolumeBytes { a, b in
            let region = MTLRegionMake3D(0, 0, 0, g.nx, g.ny, g.nz)
            t1.replace(region: region, mipmapLevel: 0, slice: 0, withBytes: a.baseAddress!, bytesPerRow: g.nx * 4, bytesPerImage: g.nx * g.ny * 4)
            t2.replace(region: region, mipmapLevel: 0, slice: 0, withBytes: b.baseAddress!, bytesPerRow: g.nx * 4, bytesPerImage: g.nx * g.ny * 4)
        }
        _ = v.takeDirtySlabs()
    }

    private func uploadFloor(_ f: FloorFluid) {
        guard let t = floorTex else { return }
        f.data.withUnsafeBytes { p in
            t.replace(region: MTLRegionMake2D(0, 0, f.nx, f.nz), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: f.nx * 4)
        }
    }

    // MARK: targets

    private func ensureTargets(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != targetSize else { return }
        targetSize = size
        let w = Int(size.width), h = Int(size.height)
        let mc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        mc.textureType = .type2DMultisample; mc.sampleCount = 4; mc.usage = .renderTarget; mc.storageMode = .private
        msaaColor = device.makeTexture(descriptor: mc)
        let md = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
        md.textureType = .type2DMultisample; md.sampleCount = 4; md.usage = .renderTarget; md.storageMode = .private
        msaaDepth = device.makeTexture(descriptor: md)
        let hd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        hd.usage = [.renderTarget, .shaderRead]; hd.storageMode = .private
        hdr = device.makeTexture(descriptor: hd)
        bloom = []; bloomTmp = []
        for k in 1...3 {
            let bd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, w >> k), height: max(1, h >> k), mipmapped: false)
            bd.usage = [.renderTarget, .shaderRead]; bd.storageMode = .private
            bloom.append(device.makeTexture(descriptor: bd)!)
            bloomTmp.append(device.makeTexture(descriptor: bd)!)
        }
    }

    // MARK: MTKViewDelegate

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { self.render(in: view) }
    }

    private var lastCamera: (view: Float4x4, proj: Float4x4, pos: Float3)?

    private func render(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastTime == 0 ? 1.0 / 60 : min(0.1, now - lastTime)
        lastTime = now
        guard let input = onFrame?(dt) else { return }
        let size = view.drawableSize
        ensureTargets(size)
        guard let msaaColor, let msaaDepth, let hdr, bloom.count == 3 else { return }

        inFlight.wait()
        frameIndex = (frameIndex + 1) % 3
        guard let cmd = queue.makeCommandBuffer() else { inFlight.signal(); return }
        let sem = inFlight
        cmd.addCompletedHandler { _ in sem.signal() }

        let session = simulation?.renderSession
        if let session { uploadSimulation(session) }

        // ---- frame uniforms
        var F = FrameUniforms()
        let aspect = Float(size.width / max(1, size.height))
        let cam = input.camera
        let proj = Float4x4.perspective(fovYRadians: cam.fovDegrees * .pi / 180, aspect: aspect, near: 0.05, far: 60)
        var viewM = Float4x4.lookAt(eye: cam.position, target: cam.target, up: Float3(0, 1, 0))
        if abs(cam.roll) > 1e-5 { viewM = Float4x4.rotationZ(cam.roll) * viewM }
        F.view = viewM; F.proj = proj; F.viewProj = proj * viewM
        F.cameraPos = Float4(cam.position, input.time)
        let lightPos = Float3(1.5, 7, 2)
        F.lightDir = Float4(simd_normalize(lightPos), 1.6)
        let lightView = Float4x4.lookAt(eye: lightPos, target: .zero, up: Float3(0, 1, 0))
        let lightProj = Float4x4.orthographic(left: -4, right: 4, bottom: -5, top: 5, near: 1, far: 12)
        F.lightViewProj = lightProj * lightView
        if let g = washGrid {
            F.washMin = Float4(g.shaderMin, 0); F.washInv = Float4(g.shaderInvSize, 0); F.washSize = Float4(g.shaderDims, 0)
        }
        if let j = input.jet {
            F.jetA = Float4(j.impactA, j.impact); F.jetB = Float4(j.impactB, 0)
        }
        F.floorRect = floorRect
        F.viewport = Float4(Float(size.width), Float(size.height), 1 / Float(max(1, size.width)), 1 / Float(max(1, size.height)))
        let bakeNow = !envBaked
        lastCamera = (viewM, proj, cam.position)

        // ---- shadow pass
        let sp = MTLRenderPassDescriptor()
        sp.depthAttachment.texture = shadowMap
        sp.depthAttachment.loadAction = .clear
        sp.depthAttachment.storeAction = .store
        sp.depthAttachment.clearDepth = 1
        if let enc = cmd.makeRenderCommandEncoder(descriptor: sp) {
            enc.setRenderPipelineState(shadowPSO)
            enc.setDepthStencilState(shadowDepth)
            enc.setCullMode(.none)
            enc.setDepthBias(0.0004, slopeScale: 1.5, clamp: 0.01)
            enc.setVertexBytes(&F, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            for d in carDraws + roomDraws where d.castsShadow && !d.transparent {
                var u = d.uniforms
                enc.setVertexBuffer(d.mesh.vb, offset: 0, index: 0)
                enc.setVertexBytes(&u, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                enc.drawIndexedPrimitives(type: .triangle, indexCount: d.mesh.count, indexType: .uint32, indexBuffer: d.mesh.ib, indexBufferOffset: 0)
            }
            enc.endEncoding()
        }
        if bakeNow { bakeEnvironment(cmd, frame: F) }
        F.envParams = Float4(envBaked ? 1 : 0, Float(envCube.mipmapLevelCount - 1), Float(Self.envSize), 0)

        // ---- main HDR pass (4x MSAA, resolved into `hdr`)
        let mp = MTLRenderPassDescriptor()
        mp.colorAttachments[0].texture = msaaColor
        mp.colorAttachments[0].resolveTexture = hdr
        mp.colorAttachments[0].loadAction = .clear
        mp.colorAttachments[0].storeAction = .multisampleResolve
        mp.colorAttachments[0].clearColor = MTLClearColor(red: 0.0024, green: 0.0027, blue: 0.0030, alpha: 1)   // #08090a linear
        mp.depthAttachment.texture = msaaDepth
        mp.depthAttachment.loadAction = .clear
        mp.depthAttachment.storeAction = .dontCare
        mp.depthAttachment.clearDepth = 1
        if let enc = cmd.makeRenderCommandEncoder(descriptor: mp) {
            enc.setVertexBytes(&F, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            enc.setFragmentBytes(&F, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            enc.setFragmentTexture(wash1 ?? empty3D, index: 5)
            enc.setFragmentTexture(wash2 ?? empty3D, index: 6)
            enc.setFragmentTexture(floorTex ?? black2D, index: 7)
            enc.setFragmentTexture(shadowMap, index: 8)
            enc.setFragmentTexture(envCube, index: 9)
            enc.setFragmentSamplerState(texSampler, index: 0)
            enc.setFragmentSamplerState(clampSampler, index: 1)
            enc.setFragmentSamplerState(compareSampler, index: 2)
            enc.setFragmentSamplerState(envSampler, index: 3)
            enc.setFrontFacing(.counterClockwise)

            func drawList(_ list: [Draw]) {
                for d in list {
                    var u = d.uniforms
                    enc.setCullMode(d.doubleSided ? .none : .back)
                    enc.setVertexBuffer(d.mesh.vb, offset: 0, index: 0)
                    enc.setVertexBytes(&u, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                    enc.setFragmentBytes(&u, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                    enc.setFragmentTexture(d.textures[0] ?? white2D, index: 0)
                    enc.setFragmentTexture(d.textures[1] ?? white2D, index: 1)
                    enc.setFragmentTexture(d.textures[2] ?? flatNormal, index: 2)
                    enc.setFragmentTexture(d.textures[3] ?? white2D, index: 3)
                    enc.setFragmentTexture(d.textures[4] ?? white2D, index: 4)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: d.mesh.count, indexType: .uint32, indexBuffer: d.mesh.ib, indexBufferOffset: 0)
                }
            }
            enc.setRenderPipelineState(pbrOpaque)
            enc.setDepthStencilState(depthWrite)
            drawList(roomDraws.filter { !$0.transparent })
            drawList(carDraws.filter { !$0.transparent })

            // the held tool (main.js rig / contact), placed by the session's pose
            var toolGlass: [Draw] = []
            if let session, !session.showcaseActive, session.pose.visible, simd_length_squared(session.pose.position) > 1e-8 {
                let pose = session.pose
                let b = pose.basis
                let m = Float4x4(Float4(b.columns.0, 0), Float4(b.columns.1, 0), Float4(b.columns.2, 0), Float4(pose.position, 1))
                let parts = toolDraws[ToolModels.Key(model: pose.model, pot: pose.foamPot)] ?? []
                let placed = parts.map { d -> Draw in var d = d; d.uniforms.model = m * d.uniforms.model; return d }
                drawList(placed.filter { !$0.transparent })
                toolGlass = placed.filter { $0.transparent }
            }

            // transparent: car glass, back to front by draw centre
            enc.setRenderPipelineState(pbrBlend)
            enc.setDepthStencilState(depthRead)
            let camPos = cam.position
            let glass = carDraws.filter { $0.transparent }.sorted {
                simd_distance_squared(Float3($0.uniforms.model.columns.3.x, $0.uniforms.model.columns.3.y, $0.uniforms.model.columns.3.z), camPos) >
                simd_distance_squared(Float3($1.uniforms.model.columns.3.x, $1.uniforms.model.columns.3.y, $1.uniforms.model.columns.3.z), camPos)
            }
            drawList(roomDraws.filter { $0.transparent } + toolGlass + glass)

            // the pressure washer's fan sheet
            if let j = input.jet, j.sheetOn > 0.01 {
                var J = JetSheetUniforms()
                J.nozzle = Float4(j.nozzle, j.half)
                J.dir = Float4(j.dir, input.time)
                J.fanU = Float4(j.fanU, j.sheetOn)
                var l = j.lengths + [Float](repeating: 2.6, count: max(0, 12 - j.lengths.count))
                l = Array(l.prefix(12))
                J.len = (Float4(l[0], l[1], l[2], l[3]), Float4(l[4], l[5], l[6], l[7]), Float4(l[8], l[9], l[10], l[11]))
                enc.setRenderPipelineState(jetPSO)
                enc.setCullMode(.none)
                enc.setVertexBytes(&J, length: MemoryLayout<JetSheetUniforms>.stride, index: 4)
                enc.setFragmentBytes(&J, length: MemoryLayout<JetSheetUniforms>.stride, index: 4)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 8 * 14 * 6)
            }

            if let session {
                enc.setCullMode(.none)
                // beads
                let beads = session.beads.instances
                if !beads.isEmpty, let sphere {
                    let n = min(beads.count, Self.maxBeads)
                    let buf = beadBuffers[frameIndex]
                    beads.withUnsafeBytes { memcpy(buf.contents(), $0.baseAddress!, n * MemoryLayout<BeadInstance>.stride) }
                    enc.setRenderPipelineState(beadPSO)
                    enc.setVertexBuffer(sphere.vb, offset: 0, index: 0)
                    enc.setVertexBuffer(buf, offset: 0, index: 3)
                    enc.drawIndexedPrimitives(type: .triangle, indexCount: sphere.count, indexType: .uint32, indexBuffer: sphere.ib, indexBufferOffset: 0, instanceCount: n)
                }
                // drips
                let drips = session.drips.instances
                if !drips.isEmpty {
                    let n = min(drips.count, Self.maxDrips)
                    let buf = dripBuffers[frameIndex]
                    drips.withUnsafeBytes { memcpy(buf.contents(), $0.baseAddress!, n * MemoryLayout<DripInstance>.stride) }
                    enc.setRenderPipelineState(dripPSO)
                    enc.setVertexBuffer(buf, offset: 0, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: n)
                }
                // particles (live ones only)
                let parts = session.particles.liveInstances()
                if !parts.isEmpty {
                    let n = min(parts.count, Self.maxParticles)
                    let buf = particleBuffers[frameIndex]
                    parts.withUnsafeBytes { memcpy(buf.contents(), $0.baseAddress!, n * MemoryLayout<ParticleInstance>.stride) }
                    enc.setRenderPipelineState(particlePSO)
                    enc.setVertexBuffer(buf, offset: 0, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: n)
                }
            }
            enc.endEncoding()
        }

        // ---- bloom (threshold 1.0, strength 0.28)
        func pass(_ target: MTLTexture, _ pso: MTLRenderPipelineState, _ src: MTLTexture, dir: SIMD2<Float>? = nil) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = target
            d.colorAttachments[0].loadAction = .dontCare
            d.colorAttachments[0].storeAction = .store
            guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
            e.setRenderPipelineState(pso)
            e.setFragmentTexture(src, index: 0)
            e.setFragmentSamplerState(clampSampler, index: 0)
            if var dir { e.setFragmentBytes(&dir, length: MemoryLayout<SIMD2<Float>>.stride, index: 0) }
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        pass(bloom[0], prefilterPSO, hdr)
        pass(bloom[1], downPSO, bloom[0])
        pass(bloom[2], downPSO, bloom[1])
        for i in 0..<3 {
            pass(bloomTmp[i], blurPSO, bloom[i], dir: SIMD2(1, 0))
            pass(bloom[i], blurPSO, bloomTmp[i], dir: SIMD2(0, 1))
        }

        // ---- composite into the drawable
        guard let drawable = view.currentDrawable, let rpd = view.currentRenderPassDescriptor else {
            cmd.commit(); return
        }
        rpd.colorAttachments[0].loadAction = .dontCare
        rpd.colorAttachments[0].storeAction = .store
        if let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) {
            var P = CompositeParams(exposure: 0.95, bloomStrength: 0.28, fade: input.fade)
            enc.setRenderPipelineState(compositePSO)
            enc.setFragmentTexture(hdr, index: 0)
            enc.setFragmentTexture(bloom[0], index: 1)
            enc.setFragmentTexture(bloom[1], index: 2)
            enc.setFragmentTexture(bloom[2], index: 3)
            enc.setFragmentSamplerState(clampSampler, index: 0)
            enc.setFragmentBytes(&P, length: MemoryLayout<CompositeParams>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        if !captureRequests.isEmpty {
            let requests = captureRequests
            captureRequests.removeAll()
            let tex = drawable.texture
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: tex.pixelFormat, width: tex.width, height: tex.height, mipmapped: false)
            d.storageMode = .shared
            d.usage = .shaderRead
            if let copy = device.makeTexture(descriptor: d), let blit = cmd.makeBlitCommandEncoder() {
                blit.copy(from: tex, to: copy)
                blit.endEncoding()
                let box = UncheckedBox(copy)
                cmd.addCompletedHandler { _ in
                    let data = Renderer.thumbnailJPEG(box.value)
                    Task { @MainActor in for r in requests { r.resume(returning: data) } }
                }
            } else {
                for r in requests { r.resume(returning: nil) }
            }
        }
        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: thumbnail

    func captureThumbnail() async -> Data? {
        await withCheckedContinuation { c in captureRequests.append(c) }
    }

    nonisolated private static func thumbnailJPEG(_ tex: MTLTexture) -> Data? {
        let w = tex.width, h = tex.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let full = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                                 provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        // centre 16:9 crop, scaled to 320 x 180
        var cw = w, ch = w * 9 / 16
        if ch > h { ch = h; cw = h * 16 / 9 }
        guard let crop = full.cropping(to: CGRect(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch)),
              let ctx = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 320, height: 180))
        guard let small = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    // MARK: picking helpers

    /// World ray through a point in view points.
    func ray(at point: CGPoint, viewSize: CGSize) -> (origin: Float3, direction: Float3)? {
        guard let cam = lastCamera, viewSize.width > 0, viewSize.height > 0 else { return nil }
        let x = Float(point.x / viewSize.width) * 2 - 1
        let y = 1 - Float(point.y / viewSize.height) * 2
        let inv = (cam.proj * cam.view).inverse
        let p0 = inv * Float4(x, y, 0, 1), p1 = inv * Float4(x, y, 1, 1)
        let a = Float3(p0.x, p0.y, p0.z) / p0.w, b = Float3(p1.x, p1.y, p1.z) / p1.w
        return (cam.pos, simd_normalize(b - a))
    }

    var cameraBasis: (right: Float3, up: Float3)? {
        guard let v = lastCamera?.view else { return nil }
        return (Float3(v.columns.0.x, v.columns.1.x, v.columns.2.x), Float3(v.columns.0.y, v.columns.1.y, v.columns.2.y))
    }
}
