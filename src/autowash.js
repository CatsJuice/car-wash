// Auto wash: a scripted operator that runs the whole detailing routine in about a minute.
// Each phase picks a tool, walks a path of points over the part of the car it works on, and moves the camera
// along with it. The tool is really used at the point it is aimed at (same code path as the player); on top of
// that every point of the path gets a full-strength dose, so nothing is missed however fast the tool travels.
import * as THREE from 'three';
import { MODE } from './wash.js';

const PLAN = [
  { tool: 'iron', set: 'rim', label: '轮毂喷除锈剂', dur: 4.5, mode: MODE.IRON, r: 0.12, s: 1.5, sp: 0.09, cam: 'wheel', pump: true },
  { tool: 'tire', set: 'tire', label: '轮胎喷清洁剂', dur: 4, mode: MODE.TIRECLEAN, r: 0.14, s: 2, sp: 0.12, cam: 'wheel', pump: true },
  { tool: 'tbrush', set: 'tire', label: '刷洗轮胎', dur: 5, mode: MODE.TBRUSH, r: 0.12, s: 1.5, sp: 0.1, cam: 'wheel' },
  { tool: 'pre', set: 'body', label: '全车预洗泡沫', dur: 5, mode: MODE.PRE, r: 0.35, s: 1.2, sp: 0.3, cam: 'body' },
  { tool: 'gun', set: 'all', label: '冲掉预洗液与轮毂锈水', dur: 6, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.28, cam: 'body' },
  { tool: 'shampoo', set: 'body', label: '打正洗泡沫', dur: 5, mode: MODE.SHAMPOO, r: 0.35, s: 1.0, sp: 0.3, cam: 'body' },
  { tool: 'mitt', set: 'body', label: '手套搓洗', dur: 6, mode: MODE.MITT, r: 0.32, s: 0.6, sp: 0.26, cam: 'body' },
  { tool: 'gun', set: 'all', label: '冲净全车', dur: 6, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.28, cam: 'body' },
  { tool: 'blower', set: 'body', label: '风枪赶水', dur: 3, mode: MODE.BLOW, r: 0.35, s: 0.6, sp: 0.32, cam: 'body' },
  { tool: 'towel', set: 'body', label: '毛巾收水', dur: 5, mode: MODE.TOWEL, r: 0.35, s: 0.8, sp: 0.28, cam: 'body' },
  { tool: 'wax', set: 'tire', label: '轮胎上光', dur: 4, mode: MODE.DRESS, r: 0.12, s: 1.5, sp: 0.1, cam: 'wheel' },
];
// if something is still short of done at the end, these get another quick pass
const TOUCHUP = {
  rim: { tool: 'gun', set: 'wheels', label: '补冲轮毂', dur: 3, mode: MODE.WATER, r: 0.16, s: 1.2, sp: 0.1, cam: 'wheel' },
  tire: { tool: 'gun', set: 'wheels', label: '补冲轮胎', dur: 3, mode: MODE.WATER, r: 0.16, s: 1.2, sp: 0.1, cam: 'wheel' },
  pre: { tool: 'gun', set: 'body', label: '补冲车身', dur: 3, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.3, cam: 'body' },
  main: { tool: 'gun', set: 'body', label: '补冲车身', dur: 3, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.3, cam: 'body' },
  dry: { tool: 'towel', set: 'body', label: '补擦水渍', dur: 3, mode: MODE.TOWEL, r: 0.35, s: 0.8, sp: 0.3, cam: 'body' },
  shine: { tool: 'wax', set: 'tire', label: '补涂上光', dur: 3, mode: MODE.DRESS, r: 0.12, s: 1.5, sp: 0.1, cam: 'wheel' },
};
const ORDER = ['rim', 'tire', 'pre', 'main', 'dry', 'shine'];
export const AUTO_SECONDS = PLAN.reduce((s, p) => s + p.dur, 0);

const wrap = (a) => Math.atan2(Math.sin(a), Math.cos(a));

export class AutoWash {
  constructor({ wash, car, select, pump }) {
    this.wash = wash; this.select = select; this.pump = pump;
    this.center = car.bounds.getCenter(new THREE.Vector3());
    this.half = car.bounds.getSize(new THREE.Vector3()).multiplyScalar(0.5);
    this.wheels = car.wheels;
    this.active = false; this.using = false;
    this.hit = { point: new THREE.Vector3(), face: { normal: new THREE.Vector3(0, 1, 0) } };
    this.cam = { th: 0, rho: 4, y: 2, look: new THREE.Vector3(), init: false };
    this.cache = {};
  }

  // ---------- paths ----------
  // surface voxels of one kind, thinned to about one per `sp` metres
  points(kinds, sp) {
    const W = this.wash, out = [], seen = new Set(), c = new THREE.Vector3();
    for (const k of kinds) for (const i of W.surf[k]) {
      W.center(i, c);
      const key = `${Math.floor(c.x / sp)},${Math.floor(c.y / sp)},${Math.floor(c.z / sp)}`;
      if (seen.has(key)) continue; seen.add(key);
      const n = new THREE.Vector3(W.N[i * 3], W.N[i * 3 + 1], W.N[i * 3 + 2]);
      out.push({ p: c.clone(), n, kind: k });
    }
    return out;
  }

  // go round the car, and up and down in narrow vertical strips as you go
  serpentine(pts, u, v, bins) {
    let lo = Infinity, hi = -Infinity;
    for (const q of pts) { q.u = u(q); lo = Math.min(lo, q.u); hi = Math.max(hi, q.u); }
    const w = (hi - lo) / bins || 1;
    for (const q of pts) { q.b = Math.min(bins - 1, Math.floor((q.u - lo) / w)); q.v = v(q); }
    return pts.sort((a, b) => a.b - b.b || (a.b & 1 ? a.v - b.v : b.v - a.v));
  }

  azimuth(p) { return Math.atan2(p.x - this.center.x, p.z - this.center.z); }

  nearestWheel(p) {
    let best = 0, bd = Infinity;
    this.wheels.forEach((w, k) => { const d = w.center.distanceToSquared(p); if (d < bd) { bd = d; best = k; } });
    return best;
  }

  buildPath(ph) {
    const kinds = ph.set === 'body' ? ['body'] : ph.set === 'all' ? ['body', 'rim', 'tire'] : ph.set === 'wheels' ? ['rim', 'tire'] : [ph.set];
    const key = kinds.join() + ph.sp;
    const pts = (this.cache[key] ||= this.points(kinds, ph.sp)).map((q) => ({ ...q }));
    const start = this.cam.init ? this.cam.th : this.azimuth(this.startPos);
    if (ph.cam === 'body') {
      // start on the side the camera is already looking at
      for (const q of pts) q.hidden = q.n.y < -0.45 || q.p.y < 0.08;
      return this.serpentine(pts, (q) => wrap(this.azimuth(q.p) - start + 0.2) + Math.PI, (q) => q.p.y, 64);
    }
    // wheel by wheel, going round the car
    const groups = this.wheels.map(() => []);
    for (const q of pts) {
      const k = this.nearestWheel(q.p), w = this.wheels[k];
      const out = Math.sign(w.center.x - this.center.x) || 1;
      q.wheel = k; q.hidden = q.n.x * out < -0.15;   // the inner face, towards the car's middle
      groups[k].push(q);
    }
    const order = this.wheels.map((w, k) => k).sort((a, b) => wrap(this.azimuth(this.wheels[a].center) - start + 0.4) - wrap(this.azimuth(this.wheels[b].center) - start + 0.4));
    const path = [];
    for (const k of order) path.push(...this.serpentine(groups[k], (q) => q.p.z, (q) => q.p.y, 6));
    return path;
  }

  // ---------- run ----------
  start(camera) {
    this.startPos = camera.position.clone();
    this.cam.init = false;
    this.queue = PLAN.slice(); this.touchups = 0;
    this.active = true; this.elapsed = 0;
    this.prevReact = this.wash.react; this.wash.react = 6;   // the iron remover works quicker than it would by hand
    this.next();
  }

  stop() {
    if (!this.active) return;
    this.active = false; this.using = false; this.phase = null;
    this.wash.react = this.prevReact ?? 1;
  }

  next() {
    if (!this.queue.length) {
      // anything still short gets one more quick pass, twice at most
      const p = this.wash.progress(), todo = ORDER.filter((k) => p[k] < 0.92);
      if (todo.length && this.touchups < 2) {
        this.touchups++;
        const seen = new Set();
        for (const k of todo) { const t = TOUCHUP[k]; if (!seen.has(t)) { seen.add(t); this.queue.push(t); } }
        if (todo.includes('pre') || todo.includes('main')) this.queue.push(TOUCHUP.dry);
        if (todo.includes('tire') && !todo.includes('shine')) this.queue.push(TOUCHUP.shine);
      }
    }
    const ph = this.phase = this.queue.shift() || null;
    if (!ph) { this.stop(); return; }
    this.path = this.buildPath(ph);
    this.t = 0; this.done = 0; this.pumpT = 0;
    this.select(ph.tool);
    // first visible point of the new path
    const first = this.path.find((q) => !q.hidden) || this.path[0];
    if (first && !this.cam.init) { this.hit.point.copy(first.p); this.hit.face.normal.copy(first.n); }
  }

  get label() { return this.phase?.label || ''; }
  get index() { return PLAN.length - this.queue.length; }

  update(dt) {
    if (!this.active || !this.phase) return;
    const ph = this.phase, P = this.path, n = P.length;
    this.t += dt; this.elapsed += dt;
    const f = Math.min(1, this.t / ph.dur);
    // every point whose turn has come gets its full dose
    const upto = Math.min(n, Math.floor(f * n + 1e-6) + (f >= 1 ? 0 : 1));
    while (this.done < upto) { const q = P[this.done++]; this.wash.apply(q.p, ph.r, ph.mode, ph.s); }
    // where the tool is aimed: the next visible point along the path, approached smoothly
    let k = Math.min(n - 1, Math.floor(f * n));
    for (let j = k; j < n; j++) if (!P[j].hidden) { k = j; break; }
    const q = P[k];
    if (q && !q.hidden) {
      const a = 1 - Math.exp(-dt * (ph.cam === 'wheel' ? 9 : 12));
      this.hit.point.lerp(q.p, a);
      this.hit.face.normal.lerp(q.n, a).normalize();
      this.wheel = q.wheel;
    }
    this.using = !ph.pump;
    if (ph.pump && (this.pumpT -= dt) <= 0) { this.pumpT = 0.2; this.pump(); }
    if (f >= 1) this.next();
  }

  // the camera keeps the tool in view: round the car for bodywork, close to the wheel for wheels
  driveCamera(dt, camera, controls) {
    const C = this.cam, ph = this.phase, tp = this.hit.point, ctr = this.center, h = this.half;
    let th, rho, y; const look = new THREE.Vector3();
    if (ph?.cam === 'wheel' && this.wheels[this.wheel ?? 0]) {
      const w = this.wheels[this.wheel ?? 0].center, sx = Math.sign(w.x - ctr.x) || 1, sz = Math.sign(w.z - ctr.z) || 1;
      const pos = new THREE.Vector3(w.x + sx * 1.25, w.y + 0.25, w.z + sz * 0.75);
      th = Math.atan2(pos.x - ctr.x, pos.z - ctr.z); rho = Math.hypot(pos.x - ctr.x, pos.z - ctr.z); y = pos.y;
      look.copy(w).lerp(tp, 0.4);
    } else {
      th = this.azimuth(tp);
      // an ellipse round the car, well clear of it, high enough to see the roof
      const ex = h.x + 2.6, ez = h.z + 2.5;
      rho = 1 / Math.hypot(Math.sin(th) / ex, Math.cos(th) / ez);
      y = Math.max(1.9, h.y * 2 + 0.4);
      look.set(ctr.x, h.y * 0.9, ctr.z).lerp(tp, 0.55);
    }
    if (!C.init) {
      const p = camera.position;
      C.th = Math.atan2(p.x - ctr.x, p.z - ctr.z); C.rho = Math.hypot(p.x - ctr.x, p.z - ctr.z); C.y = p.y;
      C.look.copy(controls.target); C.init = true;
    }
    const a = 1 - Math.exp(-dt * 2.6);
    C.th += wrap(th - C.th) * a; C.rho += (rho - C.rho) * a; C.y += (y - C.y) * a;
    C.look.lerp(look, 1 - Math.exp(-dt * 4));
    camera.position.set(ctr.x + Math.sin(C.th) * C.rho, C.y, ctr.z + Math.cos(C.th) * C.rho);
    camera.up.set(0, 1, 0); camera.lookAt(C.look);
    controls.target.copy(C.look);
  }
}
