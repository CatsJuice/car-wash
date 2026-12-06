//
//  OrbitCamera.swift
//  CarWash
//
//  OrbitControls as main.js configures them (damping 0.08, distance 0.8–7.5,
//  max polar 1.53, rotate 0.6, pan 1.1, screen-space panning), the quick-view
//  flights (0.85 s easeInOutCubic with an arc) and the showcase override.
//

import CoreGraphics
import Foundation
import simd

struct CameraState {
    var position: Float3
    var target: Float3
    var fovDegrees: Float
    var roll: Float = 0
}

@MainActor
final class OrbitCamera {
    static let fov: Float = 42
    var target = Float3(0, 0.75, 0)
    var position = Float3(3.5, 1.55, -4.5)
    private var dTheta: Float = 0, dPhi: Float = 0
    private var panOffset = Float3.zero
    private var scale: Float = 1
    let minDistance: Float = 0.8, maxDistance: Float = 7.5, maxPolar: Float = 1.53

    private struct Flight {
        var fromTarget: Float3, toTarget: Float3
        var fromR: Float, toR: Float
        var fromTheta: Float, dTheta: Float
        var fromPhi: Float, toPhi: Float
        var travel: Float
        var t: Float = 0
        let duration: Float
    }
    private var flight: Flight?
    /// Reduce Motion: cut with a short fade instead of flying.
    private var cut: (pos: Float3, target: Float3, t: Float)?
    private(set) var fade: Float = 0

    var isFlying: Bool { flight != nil }

    // MARK: input

    func orbit(delta: CGSize, viewHeight: CGFloat) {
        let h = Float(max(1, viewHeight))
        dTheta -= 2 * .pi * Float(delta.width) / h * 0.6
        dPhi -= 2 * .pi * Float(delta.height) / h * 0.6
    }

    func pan(delta: CGSize, viewHeight: CGFloat) {
        let h = Float(max(1, viewHeight))
        let offset = position - target
        let dist = simd_length(offset) * tan(Self.fov / 2 * .pi / 180)
        let (right, up) = basis()
        panOffset += (-right * Float(delta.width) + up * Float(delta.height)) * (2 * dist / h) * 1.1
    }

    func zoom(scale s: CGFloat) {
        guard s > 0 else { return }
        scale /= Float(s)
    }

    func cancelFlight() { flight = nil }

    private func basis() -> (Float3, Float3) {
        let f = simd_normalize(target - position)
        var r = simd_cross(f, Float3(0, 1, 0))
        if simd_length_squared(r) < 1e-8 { r = Float3(1, 0, 0) }
        r = simd_normalize(r)
        return (r, simd_cross(r, f))
    }

    // MARK: spherical helpers (three.js Spherical: theta about +Y from +Z, phi from +Y)

    private static func spherical(_ v: Float3) -> (r: Float, theta: Float, phi: Float) {
        let r = simd_length(v)
        guard r > 1e-6 else { return (0, 0, 0) }
        return (r, atan2(v.x, v.z), acos(min(max(v.y / r, -1), 1)))
    }

    private static func vector(_ r: Float, _ theta: Float, _ phi: Float) -> Float3 {
        Float3(r * sin(phi) * sin(theta), r * cos(phi), r * sin(phi) * cos(theta))
    }

    // MARK: flights

    func fly(to pos: Float3, target tgt: Float3, reduceMotion: Bool) {
        if reduceMotion {
            cut = (pos, tgt, 0)
            flight = nil
            return
        }
        let a = Self.spherical(position - target), b = Self.spherical(pos - tgt)
        var dth = b.theta - a.theta
        while dth > .pi { dth -= 2 * .pi }
        while dth < -.pi { dth += 2 * .pi }
        let travel = abs(dth) + simd_distance(target, tgt) * 0.8
        flight = Flight(fromTarget: target, toTarget: tgt, fromR: a.r, toR: b.r, fromTheta: a.theta, dTheta: dth,
                        fromPhi: a.phi, toPhi: b.phi, travel: travel, duration: 0.85)
        dTheta = 0; dPhi = 0; panOffset = .zero; scale = 1
    }

    private static func easeInOutCubic(_ t: Float) -> Float { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }

    // MARK: update

    func update(dt: Float) {
        if var c = cut {
            c.t += dt
            let half: Float = 0.1
            if c.t < half { fade = c.t / half } else {
                if c.t - dt < half { position = c.pos; target = c.target; dTheta = 0; dPhi = 0; panOffset = .zero; scale = 1 }
                fade = max(0, 1 - (c.t - half) / half)
            }
            cut = c.t >= half * 2 ? nil : c
            if cut == nil { fade = 0 }
        }
        if var f = flight {
            f.t += dt
            let u = min(1, f.t / f.duration)
            let e = Self.easeInOutCubic(u)
            target = f.fromTarget + (f.toTarget - f.fromTarget) * e
            var r = f.fromR + (f.toR - f.fromR) * e
            let th = f.fromTheta + f.dTheta * e
            var ph = f.fromPhi + (f.toPhi - f.fromPhi) * e
            let arc = sin(.pi * e)
            r += arc * min(3.2, f.travel * 1.2)
            ph = max(0.3, ph - arc * min(0.45, f.travel * 0.15))
            position = target + Self.vector(r, th, ph)
            flight = u >= 1 ? nil : f
            return
        }
        // OrbitControls.update with damping
        let damping: Float = 0.08
        var s = Self.spherical(position - target)
        s.theta += dTheta * damping
        s.phi += dPhi * damping
        s.phi = min(max(s.phi, 0.000001), min(maxPolar, .pi - 0.000001))
        s.r = min(max(s.r * scale, minDistance), maxDistance)
        target += panOffset * damping
        // keep the pivot inside the bay
        target.x = min(max(target.x, -RoomBuilder.W / 2 + 0.5), RoomBuilder.W / 2 - 0.5)
        target.z = min(max(target.z, -RoomBuilder.L / 2 + 0.5), RoomBuilder.L / 2 - 0.5)
        target.y = min(max(target.y, 0), RoomBuilder.H - 0.3)
        position = target + Self.vector(s.r, s.theta, s.phi)
        position.y = min(position.y, RoomBuilder.H - 0.1)
        dTheta *= 1 - damping
        dPhi *= 1 - damping
        panOffset *= 1 - damping
        scale = 1
    }

    var state: CameraState { CameraState(position: position, target: target, fovDegrees: Self.fov) }

    // MARK: quick views (main.js VIEWS)

    static func view(_ id: QuickViewID, bounds b: BoundingBox, wheels: [WheelInfo]) -> (pos: Float3, target: Float3) {
        let H = b.max.y, zf = b.min.z, zb = b.max.z
        func corner(_ sx: Float, _ sz: Float) -> Float3 {
            if wheels.isEmpty { return Float3(sx * (b.max.x - 0.16), 0.36, sz > 0 ? zb - 1.05 : zf + 0.95) }
            func sgn(_ v: Float) -> Float { v > 0 ? 1 : (v < 0 ? -1 : 0) }
            var best = wheels[0].center, score = Float.greatestFiniteMagnitude
            for w in wheels {
                let c = w.center
                let sc = (sgn(c.x) != sx ? 9 : 0) + (sgn(c.z) != sz ? 9 : 0) + abs(c.z)
                if sc < score { score = sc; best = c }
            }
            if sgn(best.x) != sx { best.x = -best.x }
            if sgn(best.z) != sz { best.z = -best.z }
            return best
        }
        func wheelView(_ sx: Float, _ sz: Float) -> (Float3, Float3) {
            let c = corner(sx, sz)
            return (c + Float3(sx * 1.21, 0.08, sz * 0.69), c)
        }
        switch id {
        case .overview: return (Float3(3.5, 1.55, -4.5), Float3(0, H * 0.48, 0))
        case .wfl: return wheelView(-1, -1)
        case .wfr: return wheelView(1, -1)
        case .wrl: return wheelView(-1, 1)
        case .wrr: return wheelView(1, 1)
        case .hood: return (Float3(0.6, H * 0.55 + 1.2, zf + 1.14 - 2.05), Float3(0, H * 0.55, zf + 1.14))
        case .roof: return (Float3(2.4, min(RoomBuilder.H - 0.7, H * 0.8 + 1.5), -0.4), Float3(0, H * 0.8, 0.2))
        case .left: return (Float3(-4.1, H * 0.74, 0.1), Float3(0, H * 0.45, 0))
        case .right: return (Float3(4.1, H * 0.74, 0.1), Float3(0, H * 0.45, 0))
        case .front: return (Float3(0.35, H * 0.74, zf - 2.7), Float3(0, H * 0.42, zf + 1.5))
        case .back: return (Float3(0.35, H * 0.8, zb + 2.8), Float3(0, H * 0.48, zb - 1.5))
        }
    }
}
