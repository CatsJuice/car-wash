import Foundation
import simd

/// The camera the director produces each frame. Look from `position` at `target` with world up (0,1,0),
/// then roll about the view axis by `roll` radians. `fov` is vertical degrees, already widened for screens
/// narrower than 16:9. `fade` is the black overlay opacity 0…1.
public struct ShowcaseCamera: Sendable, Equatable {
    public var position: SIMD3<Double>
    public var target: SIMD3<Double>
    public var fov: Double
    public var roll: Double
    public var fade: Double
}

public enum ShotType: String, CaseIterable, Sendable { case orbit, pushIn, reveal, track, macro, crane, flyover, tele, hero
    public var isWide: Bool { switch self { case .orbit, .crane, .flyover, .tele, .hero: return true; default: return false } }
}
public enum ShotExit: String, Sendable { case cut, blend, dip }

/// Room extents (room.js ROOM).
public struct RoomSize: Sendable { public var W = 9.0, L = 12.5, H = 3.7; public init() {} }

/// showcase.js: an automatic camera director (pure camera-path math; seedable).
public final class ShowcaseDirector {
    struct Frame { var p = Vec3.zero, t = Vec3.zero, fov = 40.0, roll = 0.0 }
    struct Feature { var p: Vec3; var out: Vec3; var name: String }
    struct Geo { var cx, cz, hx, hz, H, zf, zb: Double; var F: [Feature] }
    final class Shot {
        let type: ShotType
        let dur: Double
        let at: (Double, inout Frame) -> Void
        var shake = 0.0
        var ph: [Double] = []
        var exit: ShotExit = .cut
        var blend = 1.8
        init(_ type: ShotType, _ dur: Double, _ at: @escaping (Double, inout Frame) -> Void) { self.type = type; self.dur = dur; self.at = at }
    }

    public let room: RoomSize
    public private(set) var active = false
    public private(set) var history: [ShotType] = []
    public var currentShot: ShotType? { cur?.type }
    public var currentExit: ShotExit? { cur?.exit }
    public var currentDuration: Double? { cur?.dur }
    /// Where the camera looks; on exit hand it to the orbit controls.
    public private(set) var target = Vec3.zero
    var rng: SimRandom
    private var g: Geo!
    private var cur: Shot?
    private var lastKind: Bool?   // isWide
    private var time = 0.0
    private var prev: (shot: Shot, time: Double, t: Double)?
    private var fadeIn = 0.0, fadeInT = 0.0

    public init(room: RoomSize = RoomSize(), seed: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)) {
        self.room = room; rng = SimRandom(seed: seed)
    }

    static func E(_ u: Double) -> Double { u <= 1 ? lerpD(u, 0.5 - 0.5 * cos(Double.pi * u), 0.65) : 1 + (u - 1) * 0.35 }
    private func rand(_ a: Double, _ b: Double) -> Double { rng.range(a, b) }
    private func sgn() -> Double { rng.sign() }

    // MARK: the car, as seen by the director

    func measure(_ car: CarDescription) {
        let bmin = vec3(car.bounds.min), bmax = vec3(car.bounds.max)
        let cx = (bmin.x + bmax.x) / 2, cz = (bmin.z + bmax.z) / 2, hx = (bmax.x - bmin.x) / 2, hz = (bmax.z - bmin.z) / 2
        let H = bmax.y, zf = bmin.z, zb = bmax.z
        var F: [Feature] = []
        var wheels = car.wheels.map { vec3($0.center) }
        if wheels.isEmpty { for sx in [-1.0, 1] { for sz in [-1.0, 1] { wheels.append(Vec3(cx + sx * (hx - 0.16), 0.34, sz < 0 ? zf + 0.95 : zb - 1.05)) } } }
        for c in wheels {
            let sx = jsSign(c.x - cx) == 0 ? 1 : jsSign(c.x - cx)
            F.append(Feature(p: c, out: simd_normalize(Vec3(sx, 0, 0.3 * jsSign(c.z - cz))), name: "wheel"))
        }
        for s in [-1.0, 1] {
            F.append(Feature(p: Vec3(cx + s * hx * 0.7, H * 0.5, zf + 0.12), out: simd_normalize(Vec3(s * 0.6, 0, -1)), name: "nose"))
            F.append(Feature(p: Vec3(cx + s * hx * 0.7, H * 0.58, zb - 0.1), out: simd_normalize(Vec3(s * 0.6, 0, 1)), name: "tail"))
            F.append(Feature(p: Vec3(cx + s * hx * 0.92, H * 0.5, cz + rand(-0.4, 0.4)), out: simd_normalize(Vec3(s, 0, rand(-0.25, 0.25))), name: "door"))
            F.append(Feature(p: Vec3(cx + s * hx * 0.78, H * 0.8, zf + hz * 0.75), out: simd_normalize(Vec3(s, 0, -0.35)), name: "shoulder"))
        }
        g = Geo(cx: cx, cz: cz, hx: hx, hz: hz, H: H, zf: zf, zb: zb, F: F)
    }

    /// A point at clearance d round the footprint (superellipse, exponent 4). th = 0 looks at the nose.
    func around(_ th: Double, _ d: Double, _ y: Double) -> Vec3 {
        let a = g.hx + d, b = g.hz + d
        let sx = sin(th), cz_ = -cos(th)
        let r = 1 / pow(pow(abs(sx) / a, 4) + pow(abs(cz_) / b, 4), 0.25)
        return Vec3(g.cx + sx * r, y, g.cz + cz_ * r)
    }

    /// Keep the lens out of the body and inside the room.
    public func safe(_ q: SIMD3<Double>) -> SIMD3<Double> {
        var p = q
        let m = 0.32, top = g.H + 0.28
        let dx = p.x - g.cx, dz = p.z - g.cz, s = pow(dx / (g.hx + m), 4) + pow(dz / (g.hz + m), 4)
        if s < 1 && p.y < top {
            let k = pow(max(s, 1e-6), -0.25), side = hypot(dx, dz) * (k - 1)
            if side < top - p.y && s > 1e-3 { p.x = g.cx + dx * k; p.z = g.cz + dz * k } else { p.y = top }
        }
        p.x = clampD(p.x, -room.W / 2 + 0.4, room.W / 2 - 0.4)
        p.z = clampD(p.z, -room.L / 2 + 0.4, room.L / 2 - 0.4)
        p.y = clampD(p.y, 0.1, room.H - 0.55)
        return p
    }

    private static func rotY(_ v: Vec3, _ a: Double) -> Vec3 {   // Vector3.applyAxisAngle((0,1,0), a)
        Vec3(v.x * cos(a) + v.z * sin(a), v.y, -v.x * sin(a) + v.z * cos(a))
    }
    private static func perp(_ v: Vec3) -> Vec3 { Vec3(-v.z, 0, v.x) }

    private func feature(_ names: [String]) -> Feature {
        let f = g.F.filter { names.contains($0.name) }
        return f[Int(rng.next() * Double(f.count))]
    }

    // MARK: the shot library

    func make(_ type: ShotType) -> Shot {
        let G = g!
        let (cx, cz, hx, hz, H, zf, zb) = (G.cx, G.cz, G.hx, G.hz, G.H, G.zf, G.zb)
        let C = Vec3(cx, H * 0.45, cz)
        switch type {
        case .orbit:
            let th0 = rand(0, .pi * 2), dth = sgn() * rand(0.45, 1.0), d0 = rand(1.2, 2.3), d1 = d0 + rand(-0.6, 0.4)
            let y0 = rand(0.45, 1.6), y1 = clampD(y0 + rand(-0.4, 0.5), 0.35, 2.4), ty = H * rand(0.35, 0.55), f0 = rand(32, 42), f1 = f0 + rand(-4, 4)
            return Shot(.orbit, rand(8, 11)) { [unowned self] u, o in
                let e = Self.E(u); o.p = self.around(th0 + dth * e, lerpD(d0, d1, e), lerpD(y0, y1, e))
                o.t = Vec3(cx + (o.p.x - cx) * 0.08, ty, cz + (o.p.z - cz) * 0.12); o.fov = lerpD(f0, f1, e); o.roll = 0
            }
        case .pushIn:
            let f = feature(["wheel", "wheel", "nose", "tail", "shoulder", "door"])
            let out = Self.rotY(f.out, rand(-0.45, 0.45)), side = Self.perp(out)
            let d0 = rand(1.6, 2.4), d1 = rand(0.45, 0.75), h0 = rand(0.1, 0.6), h1 = rand(-0.05, 0.2), drift = rand(-0.35, 0.35)
            let t0 = f.p + (C - f.p) * 0.25, f0 = rand(32, 38), f1 = f0 - rand(0, 6)
            return Shot(.pushIn, rand(6, 8)) { u, o in
                let e = Self.E(u)
                o.p = f.p + out * lerpD(d0, d1, e) + side * (drift * e); o.p.y += lerpD(h0, h1, e)
                o.t = t0 + (f.p - t0) * min(1, e); o.fov = lerpD(f0, f1, e); o.roll = 0
            }
        case .reveal:
            let f = feature(["wheel", "nose", "tail", "shoulder"])
            let out = Self.rotY(f.out, rand(-0.3, 0.3)), side = Self.perp(out)
            let d0 = rand(0.6, 0.85), d1 = rand(2.2, 3.0), y1 = rand(0.9, 1.8), drift = rand(-0.6, 0.6)
            return Shot(.reveal, rand(7, 9)) { u, o in
                let e = Self.E(u)
                o.p = f.p + out * lerpD(d0, d1, e) + side * (drift * e); o.p.y = lerpD(f.p.y + 0.05, y1, e)
                o.t = f.p + (C - f.p) * smooth01(min(1, e)); o.fov = lerpD(30, 40, e); o.roll = 0
            }
        case .track:
            let s = sgn(), dir = sgn(), off = rand(0.8, 1.5), y = rand(0.2, 0.6), len = rand(1.8, 3.0)
            let z0 = cz - dir * rand(0.6, 1) * (hz - 0.2), lead = rand(0.7, 1.5), roll = s * dir * rand(0, 0.03), fov = rand(30, 36)
            return Shot(.track, rand(6, 8)) { u, o in
                let e = Self.E(u), z = z0 + dir * len * e
                o.p = Vec3(cx + s * (hx + off), y, z); o.t = Vec3(cx + s * hx * 0.3, H * 0.42, z + dir * lead); o.fov = fov; o.roll = roll
            }
        case .macro:
            let s = sgn(), dir = sgn(), y = H * rand(0.4, 0.7), off = rand(0.36, 0.55), len = rand(0.9, 1.4)
            let z0 = cz + rand(-0.5, 0.5) * hz - dir * len / 2, fov = rand(28, 34)
            return Shot(.macro, rand(5, 7)) { u, o in
                let e = Self.E(u), z = z0 + dir * len * e
                o.p = Vec3(cx + s * (hx + off), y + 0.06, z); o.t = Vec3(cx + s * hx * 0.75, y - 0.04, z + dir * 0.55); o.fov = fov; o.roll = 0
            }
        case .crane:
            let th0 = (rng.next() < 0.5 ? 0 : Double.pi) + sgn() * rand(0.4, 0.9), dth = sgn() * rand(0.15, 0.45)
            let d0 = rand(0.9, 1.4), d1 = d0 + rand(0.3, 0.9), y0 = rand(0.2, 0.4), y1 = min(rand(2.5, 3.0), room.H - 0.6)
            let a0 = around(th0, 0, H * 0.3), t0 = a0 + (C - a0) * 0.3, t1 = Vec3(cx, H * 0.5, cz)
            return Shot(.crane, rand(7, 9)) { [unowned self] u, o in
                let e = Self.E(u); o.p = self.around(th0 + dth * e, lerpD(d0, d1, e), lerpD(y0, y1, smooth01(min(1, e))))
                o.t = t0 + (t1 - t0) * smooth01(min(1, e)); o.fov = lerpD(38, 46, e); o.roll = 0
            }
        case .flyover:
            let dir = sgn(), x = cx + sgn() * rand(0, 0.7), y = min(H + rand(0.8, 1.3), room.H - 0.6)
            let za = dir > 0 ? zf - 0.6 : zb + 0.6, len = rand(2.4, 3.4), lead = rand(1.3, 2)
            return Shot(.flyover, rand(6, 8)) { u, o in
                let e = Self.E(u), z = za + dir * len * e
                o.p = Vec3(x, y, z); o.t = Vec3(cx, H * 0.5, z + dir * lead); o.fov = 46; o.roll = 0
            }
        case .tele:
            let th = rand(0, .pi * 2), dth = sgn() * rand(0.08, 0.18), d = rand(2.4, 3.0), y = rand(0.5, 1.3), fov = rand(18, 24)
            let v = simd_normalize(around(th, 0, 0) - Vec3(cx, 0, cz))
            let across = Self.perp(v), pan = rand(0.5, 1.0) * sgn(), ty = H * rand(0.36, 0.5)
            return Shot(.tele, rand(7, 9)) { [unowned self] u, o in
                let e = Self.E(u); o.p = self.around(th + dth * e, d, y)
                o.t = Vec3(cx, ty, cz) + across * (pan * (e - 0.5)); o.fov = fov; o.roll = 0
            }
        case .hero:
            let th0 = (rng.next() < 0.6 ? 0 : Double.pi) + sgn() * rand(0.45, 0.85), dth = sgn() * rand(0.1, 0.22)
            let d0 = rand(1.1, 1.7), d1 = d0 - rand(0.2, 0.5), y = rand(0.12, 0.22), roll = sgn() * rand(0.01, 0.035)
            let end: Double = cos(th0) > 0 ? -1 : 1, t = Vec3(cx, H * 0.55, cz + end * hz * 0.35)
            return Shot(.hero, rand(6, 8)) { [unowned self] u, o in
                let e = Self.E(u); o.p = self.around(th0 + dth * e, lerpD(d0, d1, e), y)
                o.t = t; o.fov = lerpD(34, 30, e); o.roll = roll
            }
        }
    }

    func pickShot(first: Bool) -> Shot {
        let last3 = history.suffix(3)
        var names: [ShotType] = first ? [.orbit, .crane, .hero, .tele, .reveal] : ShotType.allCases
        names = names.filter { !last3.contains($0) }
        let w = names.map { n -> Double in (!history.isEmpty && n.isWide == lastKind) ? 1 : 2.6 }
        var r = rng.next() * w.reduce(0, +), i = 0
        while true { r -= w[i]; if r > 0 && i < w.count - 1 { i += 1 } else { break } }
        let shot = make(names[i])
        history.append(shot.type); if history.count > 6 { history.removeFirst() }
        lastKind = shot.type.isWide
        shot.shake = rng.next() < 0.6 ? rand(0.003, 0.012) : 0
        shot.ph = (0..<12).map { _ in rand(0, 100) }
        let r2 = rng.next()
        shot.exit = r2 < 0.5 ? .cut : (r2 < 0.8 ? .blend : .dip)
        shot.blend = rand(1.4, 2.2)
        return shot
    }

    func evalShot(_ s: Shot, _ time: Double) -> Frame {
        var o = Frame()
        s.at(time / s.dur, &o)
        if s.shake > 0 {
            let k = s.shake, ph = s.ph, T = time
            func w(_ i: Int, _ f: Double) -> Double { sin(T * f + ph[i]) * 0.6 + sin(T * f * 2.3 + ph[i + 6]) * 0.4 }
            o.p.x += w(0, 1.3) * k; o.p.y += w(1, 1.7) * k; o.p.z += w(2, 1.1) * k
            o.t.x += w(3, 0.9) * k * 0.7; o.t.y += w(4, 1.4) * k * 0.7; o.t.z += w(5, 1.2) * k * 0.7
        }
        return o
    }

    // MARK: running it

    public func start(car: CarDescription) {
        measure(car)
        history.removeAll(); lastKind = nil
        cur = pickShot(first: true); time = 0; prev = nil
        fadeIn = 0.9; fadeInT = 0
        active = true
    }

    public func stop() { active = false }

    func next() {
        guard let old = cur else { return }
        let nxt = pickShot(first: false)
        var how = old.exit
        if how == .blend {
            let a = evalShot(old, time).p, b = evalShot(nxt, 0).p
            let mid = (a + b) * 0.5, chk = safe(mid)
            if simd_distance(a, b) > 2.8 || simd_distance(chk, mid) > 0.05 { how = .cut }
        }
        prev = how == .blend ? (old, time, 0) : nil
        cur = nxt; time = 0
        if how == .dip { fadeIn = 0.5; fadeInT = 0 }
    }

    /// Advance and return the camera. `aspect` = width / height of the view.
    public func update(dt: Double, aspect: Double) -> ShowcaseCamera {
        guard var c = cur else { return ShowcaseCamera(position: .zero, target: .zero, fov: 42, roll: 0, fade: 0) }
        time += dt
        var fade = 0.0
        if c.exit == .dip { fade = smooth01(clampD((time - (c.dur - 0.4)) / 0.4, 0, 1)) }
        if time >= c.dur { next(); c = cur! }
        if fadeIn > 0 {
            fadeInT += dt; fade = max(fade, 1 - smooth01(min(1, fadeInT / fadeIn)))
            if fadeInT >= fadeIn { fadeIn = 0 }
        }
        var A = evalShot(c, time)
        if var P = prev {
            P.time += dt; P.t += dt
            let w = smooth01(min(1, P.t / c.blend)), B = evalShot(P.shot, P.time)
            A.p = B.p + (A.p - B.p) * w; A.t = B.t + (A.t - B.t) * w
            A.fov = lerpD(B.fov, A.fov, w); A.roll = lerpD(B.roll, A.roll, w)
            prev = w >= 1 ? nil : P
        }
        A.p = safe(A.p)
        target = A.t
        return ShowcaseCamera(position: A.p, target: A.t, fov: Self.fovFor(A.fov, aspect: aspect), roll: A.roll, fade: fade)
    }

    /// Shots are framed for 16:9; narrower screens keep the same horizontal coverage (max 75°).
    public static func fovFor(_ fov: Double, aspect: Double) -> Double {
        guard aspect < 16.0 / 9.0 else { return fov }
        let r = Double.pi / 180
        return min(75, 2 * atan(tan(fov * r / 2) * (16.0 / 9.0) / aspect) / r)
    }
}
