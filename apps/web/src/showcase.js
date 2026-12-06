// Showcase mode: an automatic camera director. It strings together shots from a small library of real
// camera moves — orbits, push-ins on a detail, reveals, low tracking passes, crane-ups, fly-overs, long-lens
// slides — each with freshly rolled framing, side, speed and lens, so no two runs play out the same.
// Shots change by hard cut, by a dip through black, or by blending one move into the next.
import * as THREE from 'three';

const V3 = THREE.Vector3, lerp = THREE.MathUtils.lerp;
const rand = (a, b) => a + Math.random() * (b - a);
const sgn = () => (Math.random() < 0.5 ? -1 : 1);
const smooth = (x) => x * x * (3 - 2 * x);
// camera moves ease in and out, but never come to a dead stop; past the end they keep drifting
const E = (u) => (u <= 1 ? lerp(u, 0.5 - 0.5 * Math.cos(Math.PI * u), 0.65) : 1 + (u - 1) * 0.35);

export class Showcase {
  constructor({ camera, room, getCar }) {
    this.camera = camera; this.room = room; this.getCar = getCar;
    this.active = false;
    this.target = new V3();
    this.A = { p: new V3(), t: new V3(), fov: 40, roll: 0 };
    this.B = { p: new V3(), t: new V3(), fov: 40, roll: 0 };
    this.history = [];
    this.fadeEl = null;
  }

  // ---------- the car, as seen by the director ----------
  measure() {
    const car = this.getCar(), b = car.bounds;
    const g = { cx: (b.min.x + b.max.x) / 2, cz: (b.min.z + b.max.z) / 2, hx: (b.max.x - b.min.x) / 2, hz: (b.max.z - b.min.z) / 2, H: b.max.y, zf: b.min.z, zb: b.max.z };
    const { cx, cz, hx, hz, H, zf, zb } = g;
    // things worth looking at, each with the direction it is best seen from
    const F = [];
    const wheels = car.wheels?.length ? car.wheels.map((w) => w.center) : [];
    if (!wheels.length) for (const sx of [-1, 1]) for (const sz of [-1, 1]) wheels.push(new V3(cx + sx * (hx - 0.16), 0.34, sz < 0 ? zf + 0.95 : zb - 1.05));
    for (const c of wheels) F.push({ p: c.clone(), out: new V3(Math.sign(c.x - cx) || 1, 0, 0.3 * Math.sign(c.z - cz)).normalize(), name: 'wheel' });
    for (const s of [-1, 1]) {
      F.push({ p: new V3(cx + s * hx * 0.7, H * 0.5, zf + 0.12), out: new V3(s * 0.6, 0, -1).normalize(), name: 'nose' });
      F.push({ p: new V3(cx + s * hx * 0.7, H * 0.58, zb - 0.1), out: new V3(s * 0.6, 0, 1).normalize(), name: 'tail' });
      F.push({ p: new V3(cx + s * hx * 0.92, H * 0.5, cz + rand(-0.4, 0.4)), out: new V3(s, 0, rand(-0.25, 0.25)).normalize(), name: 'door' });
      F.push({ p: new V3(cx + s * hx * 0.78, H * 0.8, zf + hz * 0.75), out: new V3(s, 0, -0.35).normalize(), name: 'shoulder' });
    }
    g.F = F;
    this.g = g;
  }

  // a point at clearance d all the way round the car's footprint (a rounded box). th = 0 looks at the nose.
  around(th, d, y, out) {
    const { cx, cz, hx, hz } = this.g, a = hx + d, b = hz + d;
    const sx = Math.sin(th), cz_ = -Math.cos(th);
    const r = 1 / Math.pow(Math.pow(Math.abs(sx) / a, 4) + Math.pow(Math.abs(cz_) / b, 4), 0.25);
    return out.set(cx + sx * r, y, cz + cz_ * r);
  }

  // keep the lens out of the body: inside the footprint and below the roof, step out sideways or up,
  // whichever is the smaller move; and inside the room
  safe(p) {
    const { cx, cz, hx, hz, H } = this.g, m = 0.32, top = H + 0.28;
    const dx = p.x - cx, dz = p.z - cz, s = (dx / (hx + m)) ** 4 + (dz / (hz + m)) ** 4;
    if (s < 1 && p.y < top) {
      const k = Math.pow(Math.max(s, 1e-6), -0.25), side = Math.hypot(dx, dz) * (k - 1);
      if (side < top - p.y && s > 1e-3) { p.x = cx + dx * k; p.z = cz + dz * k; } else p.y = top;
    }
    const R = this.room;
    p.x = THREE.MathUtils.clamp(p.x, -R.W / 2 + 0.4, R.W / 2 - 0.4);
    p.z = THREE.MathUtils.clamp(p.z, -R.L / 2 + 0.4, R.L / 2 - 0.4);
    p.y = THREE.MathUtils.clamp(p.y, 0.1, R.H - 0.55);
    return p;
  }

  // ---------- the shot library ----------
  // each returns { type, kind: 'w' wide | 'c' close, dur, at(u, out) }
  shots() {
    const g = this.g, { cx, cz, hx, hz, H, zf, zb } = g, self = this;
    const C = new V3(cx, H * 0.45, cz);
    const featureOf = (names) => { const f = g.F.filter((x) => names.includes(x.name)); return f[(Math.random() * f.length) | 0]; };
    const perp = (v) => new V3(-v.z, 0, v.x);
    return {
      // a slow sweep round the car, drifting in or out, rising or sinking
      orbit() {
        const th0 = rand(0, Math.PI * 2), dth = sgn() * rand(0.45, 1.0), d0 = rand(1.2, 2.3), d1 = d0 + rand(-0.6, 0.4);
        const y0 = rand(0.45, 1.6), y1 = THREE.MathUtils.clamp(y0 + rand(-0.4, 0.5), 0.35, 2.4), ty = H * rand(0.35, 0.55), f0 = rand(32, 42), f1 = f0 + rand(-4, 4);
        return { type: 'orbit', kind: 'w', dur: rand(8, 11), at(u, o) {
          const e = E(u); self.around(th0 + dth * e, lerp(d0, d1, e), lerp(y0, y1, e), o.p);
          o.t.set(cx + (o.p.x - cx) * 0.08, ty, cz + (o.p.z - cz) * 0.12); o.fov = lerp(f0, f1, e); o.roll = 0;
        } };
      },
      // creep in on a detail until it fills the frame
      pushIn() {
        const f = featureOf(['wheel', 'wheel', 'nose', 'tail', 'shoulder', 'door']);
        const out = f.out.clone().applyAxisAngle(new V3(0, 1, 0), rand(-0.45, 0.45)), side = perp(out);
        const d0 = rand(1.6, 2.4), d1 = rand(0.45, 0.75), h0 = rand(0.1, 0.6), h1 = rand(-0.05, 0.2), drift = rand(-0.35, 0.35);
        const t0 = f.p.clone().lerp(C, 0.25), f0 = rand(32, 38), f1 = f0 - rand(0, 6);
        return { type: 'pushIn', kind: 'c', dur: rand(6, 8), at(u, o) {
          const e = E(u);
          o.p.copy(f.p).addScaledVector(out, lerp(d0, d1, e)).addScaledVector(side, drift * e); o.p.y += lerp(h0, h1, e);
          o.t.lerpVectors(t0, f.p, Math.min(1, e)); o.fov = lerp(f0, f1, e); o.roll = 0;
        } };
      },
      // start tight on a detail, pull back and up until the whole car is in frame
      reveal() {
        const f = featureOf(['wheel', 'nose', 'tail', 'shoulder']);
        const out = f.out.clone().applyAxisAngle(new V3(0, 1, 0), rand(-0.3, 0.3)), side = perp(out);
        const d0 = rand(0.6, 0.85), d1 = rand(2.2, 3.0), y1 = rand(0.9, 1.8), drift = rand(-0.6, 0.6);
        return { type: 'reveal', kind: 'c', dur: rand(7, 9), at(u, o) {
          const e = E(u);
          o.p.copy(f.p).addScaledVector(out, lerp(d0, d1, e)).addScaledVector(side, drift * e); o.p.y = lerp(f.p.y + 0.05, y1, e);
          o.t.lerpVectors(f.p, C, smooth(Math.min(1, e))); o.fov = lerp(30, 40, e); o.roll = 0;
        } };
      },
      // low along the flank, like a car commercial tracking shot, looking a little ahead
      track() {
        const s = sgn(), dir = sgn(), off = rand(0.8, 1.5), y = rand(0.2, 0.6), len = rand(1.8, 3.0);
        const z0 = cz - dir * rand(0.6, 1) * (hz - 0.2), lead = rand(0.7, 1.5), roll = s * dir * rand(0, 0.03), fov = rand(30, 36);
        return { type: 'track', kind: 'c', dur: rand(6, 8), at(u, o) {
          const e = E(u), z = z0 + dir * len * e;
          o.p.set(cx + s * (hx + off), y, z);
          o.t.set(cx + s * hx * 0.3, H * 0.42, z + dir * lead); o.fov = fov; o.roll = roll;
        } };
      },
      // macro pass sliding along a panel, close enough to read the foam and the water
      macro() {
        const s = sgn(), dir = sgn(), y = H * rand(0.4, 0.7), off = rand(0.36, 0.55), len = rand(0.9, 1.4);
        const z0 = cz + rand(-0.5, 0.5) * hz - dir * len / 2, fov = rand(28, 34);
        return { type: 'macro', kind: 'c', dur: rand(5, 7), at(u, o) {
          const e = E(u), z = z0 + dir * len * e;
          o.p.set(cx + s * (hx + off), y + 0.06, z);
          o.t.set(cx + s * hx * 0.75, y - 0.04, z + dir * 0.55); o.fov = fov; o.roll = 0;
        } };
      },
      // from near the floor at a corner up over the car, ending on the roof
      crane() {
        const th0 = (Math.random() < 0.5 ? 0 : Math.PI) + sgn() * rand(0.4, 0.9), dth = sgn() * rand(0.15, 0.45);
        const d0 = rand(0.9, 1.4), d1 = d0 + rand(0.3, 0.9), y0 = rand(0.2, 0.4), y1 = Math.min(rand(2.5, 3.0), self.room.H - 0.6);
        const t0 = new V3(), t1 = new V3(cx, H * 0.5, cz);
        self.around(th0, 0, H * 0.3, t0).lerp(C, 0.3);
        return { type: 'crane', kind: 'w', dur: rand(7, 9), at(u, o) {
          const e = E(u); self.around(th0 + dth * e, lerp(d0, d1, e), lerp(y0, y1, smooth(Math.min(1, e))), o.p);
          o.t.lerpVectors(t0, t1, smooth(Math.min(1, e))); o.fov = lerp(38, 46, e); o.roll = 0;
        } };
      },
      // over the roof from nose to tail or back, looking ahead and down
      flyover() {
        const dir = sgn(), x = cx + sgn() * rand(0, 0.7), y = Math.min(H + rand(0.8, 1.3), self.room.H - 0.6);
        const za = dir > 0 ? zf - 0.6 : zb + 0.6, len = rand(2.4, 3.4), lead = rand(1.3, 2);
        return { type: 'flyover', kind: 'w', dur: rand(6, 8), at(u, o) {
          const e = E(u), z = za + dir * len * e;
          o.p.set(x, y, z); o.t.set(cx, H * 0.5, z + dir * lead); o.fov = 46; o.roll = 0;
        } };
      },
      // far back on a long lens, the car compressed and sliding across the frame
      tele() {
        const th = rand(0, Math.PI * 2), dth = sgn() * rand(0.08, 0.18), d = rand(2.4, 3.0), y = rand(0.5, 1.3), fov = rand(18, 24);
        const v = new V3(); self.around(th, 0, 0, v).sub(new V3(cx, 0, cz)).normalize();
        const across = perp(v), pan = rand(0.5, 1.0) * sgn(), ty = H * rand(0.36, 0.5);
        return { type: 'tele', kind: 'w', dur: rand(7, 9), at(u, o) {
          const e = E(u); self.around(th + dth * e, d, y, o.p);
          o.t.set(cx, ty, cz).addScaledVector(across, pan * (e - 0.5)); o.fov = fov; o.roll = 0;
        } };
      },
      // down by the floor off a front or rear three-quarter, looking up at the car
      hero() {
        const th0 = (Math.random() < 0.6 ? 0 : Math.PI) + sgn() * rand(0.45, 0.85), dth = sgn() * rand(0.1, 0.22);
        const d0 = rand(1.1, 1.7), d1 = d0 - rand(0.2, 0.5), y = rand(0.12, 0.22), roll = sgn() * rand(0.01, 0.035);
        const end = Math.cos(th0) > 0 ? -1 : 1, t = new V3(cx, H * 0.55, cz + end * hz * 0.35);
        return { type: 'hero', kind: 'w', dur: rand(6, 8), at(u, o) {
          const e = E(u); self.around(th0 + dth * e, lerp(d0, d1, e), y, o.p);
          o.t.copy(t); o.fov = lerp(34, 30, e); o.roll = roll;
        } };
      },
    };
  }

  pickShot(first) {
    const lib = this.shots(), last = this.history.at(-1);
    let names = first ? ['orbit', 'crane', 'hero', 'tele', 'reveal'] : Object.keys(lib);
    names = names.filter((n) => !this.history.slice(-3).includes(n));
    const w = names.map((n) => {
      const s = n === 'orbit' || n === 'crane' || n === 'flyover' || n === 'tele' || n === 'hero' ? 'w' : 'c';
      return last && s === this.lastKind ? 1 : 2.6;   // cut wide against close
    });
    let r = Math.random() * w.reduce((a, b) => a + b, 0), i = 0;
    while ((r -= w[i]) > 0) i++;
    const shot = lib[names[i]]();
    this.history.push(shot.type); if (this.history.length > 6) this.history.shift();
    this.lastKind = shot.kind;
    shot.shake = Math.random() < 0.6 ? rand(0.003, 0.012) : 0;   // some shots handheld, some locked off
    shot.ph = Array.from({ length: 12 }, () => rand(0, 100));
    const r2 = Math.random();
    shot.exit = r2 < 0.5 ? 'cut' : r2 < 0.8 ? 'blend' : 'dip';
    shot.blend = rand(1.4, 2.2);
    return shot;
  }

  evalShot(s, time, o) {
    s.at(time / s.dur, o);
    if (s.shake) {
      const k = s.shake, ph = s.ph, T = time;
      const w = (i, f) => Math.sin(T * f + ph[i]) * 0.6 + Math.sin(T * f * 2.3 + ph[i + 6]) * 0.4;
      o.p.x += w(0, 1.3) * k; o.p.y += w(1, 1.7) * k; o.p.z += w(2, 1.1) * k;
      o.t.x += w(3, 0.9) * k * 0.7; o.t.y += w(4, 1.4) * k * 0.7; o.t.z += w(5, 1.2) * k * 0.7;
    }
    return o;
  }

  // ---------- running it ----------
  start(fadeEl) {
    if (!this.getCar()) return false;
    this.measure(); this.fadeEl = fadeEl;
    this.history.length = 0; this.lastKind = null;
    this.cur = this.pickShot(true); this.time = 0; this.prev = null;
    this.fadeIn = 0.9; this.fadeInT = 0;   // open from black
    this.active = true;
    return true;
  }

  stop() { this.active = false; if (this.fadeEl) this.fadeEl.style.opacity = 0; }

  next() {
    const old = this.cur, nxt = this.pickShot(false);
    let how = old.exit;
    if (how === 'blend') {
      // only blend between moves that start near where this one is; otherwise the camera would sweep
      // through the car on the way
      const a = this.evalShot(old, this.time, this.B).p.clone(), b = this.evalShot(nxt, 0, this.A).p.clone();
      const mid = a.clone().lerp(b, 0.5), chk = this.safe(mid.clone());
      if (a.distanceTo(b) > 2.8 || chk.distanceTo(mid) > 0.05) how = 'cut';
    }
    this.prev = how === 'blend' ? { shot: old, time: this.time, t: 0 } : null;
    this.cur = nxt; this.time = 0;
    if (how === 'dip') { this.fadeIn = 0.5; this.fadeInT = 0; }
  }

  update(dt) {
    const cam = this.camera, cur = this.cur;
    this.time += dt;
    // a dip through black starts before the cut
    let fade = 0;
    if (cur.exit === 'dip') fade = smooth(THREE.MathUtils.clamp((this.time - (cur.dur - 0.4)) / 0.4, 0, 1));
    if (this.time >= cur.dur) this.next();
    if (this.fadeIn > 0) {   // opening up again after black
      this.fadeInT += dt; fade = Math.max(fade, 1 - smooth(Math.min(1, this.fadeInT / this.fadeIn)));
      if (this.fadeInT >= this.fadeIn) this.fadeIn = 0;
    }
    if (this.fadeEl) this.fadeEl.style.opacity = fade.toFixed(3);

    const A = this.evalShot(this.cur, this.time, this.A);
    if (this.prev) {
      const P = this.prev; P.time += dt; P.t += dt;
      const w = smooth(Math.min(1, P.t / this.cur.blend)), B = this.evalShot(P.shot, P.time, this.B);
      A.p.lerpVectors(B.p, A.p, w); A.t.lerpVectors(B.t, A.t, w); A.fov = lerp(B.fov, A.fov, w); A.roll = lerp(B.roll, A.roll, w);
      if (w >= 1) this.prev = null;
    }
    this.safe(A.p);
    cam.position.copy(A.p); cam.up.set(0, 1, 0); cam.lookAt(A.t); cam.rotateZ(A.roll);
    // shots are framed for a 16:9 screen; on a narrower one keep the same horizontal coverage
    const fov = cam.aspect < 16 / 9 ? Math.min(75, 2 * THREE.MathUtils.radToDeg(Math.atan(Math.tan(THREE.MathUtils.degToRad(A.fov) / 2) * (16 / 9) / cam.aspect))) : A.fov;
    if (Math.abs(cam.fov - fov) > 0.01) { cam.fov = fov; cam.updateProjectionMatrix(); }
    this.target.copy(A.t);
  }
}
