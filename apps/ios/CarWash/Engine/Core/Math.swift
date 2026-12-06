//
//  Math.swift
//  CarWash
//
//  Small math helpers shared by the loader, the car preparation code and the
//  renderer.  Column-major matrices, metres, Y up, radians.
//

import Foundation
import simd

typealias Float3 = SIMD3<Float>
typealias Float4 = SIMD4<Float>
typealias Float2 = SIMD2<Float>
typealias Float4x4 = simd_float4x4

extension Float4x4 {
    static let identity = matrix_identity_float4x4

    static func translation(_ t: Float3) -> Float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = Float4(t.x, t.y, t.z, 1)
        return m
    }

    static func scale(_ s: Float3) -> Float4x4 {
        var m = matrix_identity_float4x4
        m.columns.0.x = s.x
        m.columns.1.y = s.y
        m.columns.2.z = s.z
        return m
    }

    static func rotationX(_ angle: Float) -> Float4x4 {
        let c = cos(angle), s = sin(angle)
        return Float4x4(Float4(1, 0, 0, 0),
                        Float4(0, c, s, 0),
                        Float4(0, -s, c, 0),
                        Float4(0, 0, 0, 1))
    }

    static func rotationY(_ angle: Float) -> Float4x4 {
        let c = cos(angle), s = sin(angle)
        return Float4x4(Float4(c, 0, -s, 0),
                        Float4(0, 1, 0, 0),
                        Float4(s, 0, c, 0),
                        Float4(0, 0, 0, 1))
    }

    static func rotationZ(_ angle: Float) -> Float4x4 {
        let c = cos(angle), s = sin(angle)
        return Float4x4(Float4(c, s, 0, 0),
                        Float4(-s, c, 0, 0),
                        Float4(0, 0, 1, 0),
                        Float4(0, 0, 0, 1))
    }

    static func trs(_ translation: Float3, _ rotation: simd_quatf, _ scale: Float3) -> Float4x4 {
        var m = Float4x4(rotation)
        m.columns.0 *= scale.x
        m.columns.1 *= scale.y
        m.columns.2 *= scale.z
        m.columns.3 = Float4(translation, 1)
        return m
    }

    static func perspective(fovYRadians: Float, aspect: Float, near: Float, far: Float) -> Float4x4 {
        let y = 1 / tan(fovYRadians * 0.5)
        let x = y / max(aspect, 0.0001)
        let z = far / (near - far)
        return Float4x4(Float4(x, 0, 0, 0),
                        Float4(0, y, 0, 0),
                        Float4(0, 0, z, -1),
                        Float4(0, 0, z * near, 0))
    }

    /// Right-handed look-at, matching the camera convention used by the game.
    static func lookAt(eye: Float3, target: Float3, up: Float3) -> Float4x4 {
        let forward = simd_normalize(target - eye)
        var right = simd_cross(forward, up)
        if simd_length_squared(right) < 1e-8 {
            right = simd_cross(forward, Float3(0, 0, 1))
        }
        right = simd_normalize(right)
        let trueUp = simd_cross(right, forward)
        return Float4x4(Float4(right.x, trueUp.x, -forward.x, 0),
                        Float4(right.y, trueUp.y, -forward.y, 0),
                        Float4(right.z, trueUp.z, -forward.z, 0),
                        Float4(-simd_dot(right, eye), -simd_dot(trueUp, eye), simd_dot(forward, eye), 1))
    }

    /// Orthographic projection in Metal's clip convention (z in [0, 1]).
    static func orthographic(left: Float, right: Float, bottom: Float, top: Float,
                             near: Float, far: Float) -> Float4x4 {
        let rl = 1 / (right - left)
        let tb = 1 / (top - bottom)
        let fn = 1 / (far - near)
        return Float4x4(Float4(2 * rl, 0, 0, 0),
                        Float4(0, 2 * tb, 0, 0),
                        Float4(0, 0, -fn, 0),
                        Float4(-(right + left) * rl, -(top + bottom) * tb, -near * fn, 1))
    }

    var upperLeft3x3: simd_float3x3 {
        simd_float3x3(columns: (Float3(columns.0.x, columns.0.y, columns.0.z),
                                Float3(columns.1.x, columns.1.y, columns.1.z),
                                Float3(columns.2.x, columns.2.y, columns.2.z)))
    }

    func transformPoint(_ p: Float3) -> Float3 {
        let v = self * Float4(p, 1)
        return Float3(v.x, v.y, v.z)
    }

    func transformDirection(_ d: Float3) -> Float3 {
        let v = self * Float4(d, 0)
        return Float3(v.x, v.y, v.z)
    }
}

extension Float3 {
    var length: Float { simd_length(self) }
    var normalized: Float3 {
        let l = simd_length(self)
        return l > 0 ? self / l : self
    }
}

// MARK: - Bounds

struct BoundingBox: Equatable {
    var min: Float3
    var max: Float3

    static let empty = BoundingBox(min: Float3(repeating: .greatestFiniteMagnitude),
                                   max: Float3(repeating: -.greatestFiniteMagnitude))

    init() { self = .empty }
    init(min: Float3, max: Float3) { self.min = min; self.max = max }

    var isEmpty: Bool { min.x > max.x || min.y > max.y || min.z > max.z }

    var center: Float3 { (min + max) * 0.5 }
    var size: Float3 { max - min }
    var extent: Float3 { size }

    mutating func expand(_ p: Float3) {
        min = simd_min(min, p)
        max = simd_max(max, p)
    }

    mutating func expand(_ other: BoundingBox) {
        guard !other.isEmpty else { return }
        min = simd_min(min, other.min)
        max = simd_max(max, other.max)
    }

    mutating func expand(_ other: BoundingBox, transform: Float4x4) {
        guard !other.isEmpty else { return }
        for i in 0..<8 {
            let corner = Float3((i & 1) != 0 ? other.max.x : other.min.x,
                                (i & 2) != 0 ? other.max.y : other.min.y,
                                (i & 4) != 0 ? other.max.z : other.min.z)
            expand(transform.transformPoint(corner))
        }
    }

    var halfExtents: Float3 { size * 0.5 }
    var diagonal: Float { simd_length(size) }

    func contains(_ p: Float3) -> Bool {
        p.x >= min.x && p.x <= max.x && p.y >= min.y && p.y <= max.y && p.z >= min.z && p.z <= max.z
    }
}

// MARK: - Transform decomposition

struct TRS {
    var translation: Float3 = .zero
    var rotation: simd_quatf = simd_quatf(angle: 0, axis: Float3(0, 1, 0))
    var scale: Float3 = Float3(repeating: 1)

    var matrix: Float4x4 { Float4x4.trs(translation, rotation, scale) }
}
