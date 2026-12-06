//
//  TriangleBVH.swift
//  CarWash
//
//  The car collider (car.js `buildCollider` + three-mesh-bvh): every washable
//  triangle of the car in world space, a bounding volume hierarchy over them,
//  and double-sided ray casts that report which part of the car was hit.
//

import Foundation
import simd

final class TriangleBVH: CarCollider, @unchecked Sendable {
    private struct Node {
        var bmin: SIMD3<Float>
        var bmax: SIMD3<Float>
        /// Leaf: first triangle and count > 0. Inner: start = right child, count = -(left child + 1).
        var start: Int32
        var count: Int32
    }

    private let v0: [SIMD3<Float>]
    private let e1: [SIMD3<Float>]
    private let e2: [SIMD3<Float>]
    private let kinds: [UInt8]
    private let nodes: [Node]
    private let wheels: [WheelInfo]
    let triangleCount: Int

    /// `positions` are world-space vertices; `indices` triples; `kinds` one per triangle.
    init(positions: [SIMD3<Float>], indices: [UInt32], kinds triKinds: [UInt8], wheels: [WheelInfo]) {
        let n = indices.count / 3
        triangleCount = n
        self.wheels = wheels
        var a = [SIMD3<Float>](), b = [SIMD3<Float>](), c = [SIMD3<Float>]()
        a.reserveCapacity(n); b.reserveCapacity(n); c.reserveCapacity(n)
        var centroids = [SIMD3<Float>](repeating: .zero, count: n)
        var tmin = [SIMD3<Float>](repeating: .zero, count: n)
        var tmax = [SIMD3<Float>](repeating: .zero, count: n)
        for t in 0..<n {
            let p0 = positions[Int(indices[t * 3])], p1 = positions[Int(indices[t * 3 + 1])], p2 = positions[Int(indices[t * 3 + 2])]
            a.append(p0); b.append(p1 - p0); c.append(p2 - p0)
            tmin[t] = simd_min(p0, simd_min(p1, p2))
            tmax[t] = simd_max(p0, simd_max(p1, p2))
            centroids[t] = (tmin[t] + tmax[t]) * 0.5
        }
        var order = Array(0..<n)
        var built: [Node] = []
        built.reserveCapacity(max(1, n / 2))

        func bounds(_ lo: Int, _ hi: Int) -> (SIMD3<Float>, SIMD3<Float>) {
            var mn = SIMD3<Float>(repeating: .greatestFiniteMagnitude), mx = -mn
            for i in lo..<hi { let t = order[i]; mn = simd_min(mn, tmin[t]); mx = simd_max(mx, tmax[t]) }
            return (mn, mx)
        }
        // iterative build: (node index, lo, hi)
        if n > 0 {
            var stack: [(Int, Int, Int)] = []
            let (mn, mx) = bounds(0, n)
            built.append(Node(bmin: mn, bmax: mx, start: 0, count: 0))
            stack.append((0, 0, n))
            while let (ni, lo, hi) = stack.popLast() {
                let count = hi - lo
                if count <= 4 {
                    built[ni].start = Int32(lo); built[ni].count = Int32(count)
                    continue
                }
                var cmin = SIMD3<Float>(repeating: .greatestFiniteMagnitude), cmax = -cmin
                for i in lo..<hi { let cc = centroids[order[i]]; cmin = simd_min(cmin, cc); cmax = simd_max(cmax, cc) }
                let ext = cmax - cmin
                let axis = ext.x > ext.y ? (ext.x > ext.z ? 0 : 2) : (ext.y > ext.z ? 1 : 2)
                var mid = lo
                if ext[axis] > 1e-7 {
                    let split = (cmin[axis] + cmax[axis]) * 0.5
                    var i = lo, j = hi - 1
                    while i <= j {
                        if centroids[order[i]][axis] < split { i += 1 } else { order.swapAt(i, j); j -= 1 }
                    }
                    mid = i
                }
                if mid == lo || mid == hi { mid = (lo + hi) / 2 }
                let (lmn, lmx) = bounds(lo, mid)
                let (rmn, rmx) = bounds(mid, hi)
                let left = built.count
                built.append(Node(bmin: lmn, bmax: lmx, start: 0, count: 0))
                let right = built.count
                built.append(Node(bmin: rmn, bmax: rmx, start: 0, count: 0))
                built[ni].start = Int32(right)
                built[ni].count = -Int32(left) - 1   // negative = inner node holding -(left + 1)
                stack.append((right, mid, hi))
                stack.append((left, lo, mid))
            }
        }
        // reorder triangle data so leaves index contiguous ranges
        var ra = [SIMD3<Float>](), rb = [SIMD3<Float>](), rc = [SIMD3<Float>](), rk = [UInt8]()
        ra.reserveCapacity(n); rb.reserveCapacity(n); rc.reserveCapacity(n); rk.reserveCapacity(n)
        for t in order { ra.append(a[t]); rb.append(b[t]); rc.append(c[t]); rk.append(t < triKinds.count ? triKinds[t] : 0) }
        v0 = ra; e1 = rb; e2 = rc; kinds = rk
        nodes = built
    }

    func raycast(origin: SIMD3<Float>, direction: SIMD3<Float>, maxDistance: Float) -> Hit? {
        guard !nodes.isEmpty else { return nil }
        let len = simd_length(direction)
        guard len > 1e-12 else { return nil }
        let d = direction / len
        let inv = SIMD3<Float>(1 / d.x, 1 / d.y, 1 / d.z)
        var best = maxDistance
        var bestTri = -1
        return nodes.withUnsafeBufferPointer { N in
            v0.withUnsafeBufferPointer { A in
                e1.withUnsafeBufferPointer { B in
                    e2.withUnsafeBufferPointer { C in
                      withUnsafeTemporaryAllocation(of: Int32.self, capacity: 256) { stack -> Hit? in
                        var sp = 0
                        stack[0] = 0; sp = 1
                        while sp > 0 {
                            sp -= 1
                            let node = N[Int(stack[sp])]
                            // slab test
                            let t0 = (node.bmin - origin) * inv, t1 = (node.bmax - origin) * inv
                            let tn = simd_reduce_max(simd_min(t0, t1)), tf = simd_reduce_min(simd_max(t0, t1))
                            if tf < max(tn, 0) || tn > best { continue }
                            if node.count > 0 {
                                let s = Int(node.start), e = s + Int(node.count)
                                for t in s..<e {
                                    let p = simd_cross(d, C[t])
                                    let det = simd_dot(B[t], p)
                                    if abs(det) < 1e-12 { continue }
                                    let id = 1 / det
                                    let tv = origin - A[t]
                                    let u = simd_dot(tv, p) * id
                                    if u < 0 || u > 1 { continue }
                                    let q = simd_cross(tv, B[t])
                                    let v = simd_dot(d, q) * id
                                    if v < 0 || u + v > 1 { continue }
                                    let dist = simd_dot(C[t], q) * id
                                    if dist > 0 && dist < best { best = dist; bestTri = t }
                                }
                            } else if sp + 2 <= stack.count {
                                stack[sp] = node.start; sp += 1             // right
                                stack[sp] = -node.count - 1; sp += 1       // left (visited first)
                            }
                        }
                        guard bestTri >= 0 else { return nil }
                        let n = simd_normalize(simd_cross(B[bestTri], C[bestTri]))
                        let pos = origin + d * best
                        let part = CarPartKind(rawValue: kinds[bestTri]) ?? .body
                        var wheel: Int?
                        if part == .rim || part == .tyre, !wheels.isEmpty {
                            var bd = Float.greatestFiniteMagnitude
                            for w in wheels { let dd = simd_distance_squared(w.center, pos); if dd < bd { bd = dd; wheel = w.index } }
                        }
                        return Hit(position: pos, normal: n, distance: best, part: part, wheelIndex: wheel)
                      }
                    }
                }
            }
        }
    }
}
