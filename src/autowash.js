// Auto wash: a crew of helpers runs the whole detailing routine in about a minute by working in parallel -
// four on the wheels at once, two down the sides of the body. Nothing is sped up and the camera stays the player's.
// Each helper walks a path over their share of the car and really uses the tool at the point they aim at (same code
// as the player's hand); on top of that each point of the path gets a full dose, so nothing is missed.
import * as THREE from 'three';
import { MODE } from './wash.js';
import { KIND } from './car.js';

// crew: 'wheels' = one helper per wheel, 'sides' = one helper down each side
const PLAN = [
  { tool: 'iron', crew: 'wheels', set: ['rim'], label: '四人同时给轮毂喷除锈剂', dur: 3, mode: MODE.IRON, r: 0.12, s: 1.5, sp: 0.09, pump: true },
  { tool: 'tire', crew: 'wheels', set: ['tire'], label: '四人同时喷轮胎清洁剂', dur: 3, mode: MODE.TIRECLEAN, r: 0.14, s: 2, sp: 0.12, pump: true },
  { tool: 'tbrush', crew: 'wheels', set: ['tire'], label: '四人同时刷洗轮胎', dur: 5, mode: MODE.TBRUSH, r: 0.12, s: 1.5, sp: 0.1 },
  { tool: 'pre', crew: 'sides', set: ['body'], label: '两人从两侧打预洗泡沫', dur: 5, mode: MODE.PRE, r: 0.35, s: 1.2, sp: 0.3 },
  // the rims are left alone here: the iron remover is still working on them
  { tool: 'gun', crew: 'sides', set: ['body', 'tire'], label: '两人冲掉预洗液（轮毂还在反应）', dur: 6, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.28, skip: KIND.RIM },
  { tool: 'shampoo', crew: 'sides', set: ['body'], label: '两人从两侧打正洗泡沫', dur: 5, mode: MODE.SHAMPOO, r: 0.35, s: 1.0, sp: 0.3 },
  { tool: 'mitt', crew: 'sides', set: ['body'], label: '两人手套搓洗', dur: 7, mode: MODE.MITT, r: 0.32, s: 0.6, sp: 0.26 },
  { tool: 'gun', crew: 'sides', set: ['body', 'rim', 'tire'], label: '两人冲净全车和锈水', dur: 6, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.28 },
  { tool: 'blower', crew: 'sides', set: ['body'], label: '两人风枪赶水', dur: 4, mode: MODE.BLOW, r: 0.35, s: 0.6, sp: 0.32 },
  { tool: 'towel', crew: 'sides', set: ['body'], label: '两人毛巾收水', dur: 6, mode: MODE.TOWEL, r: 0.35, s: 0.8, sp: 0.28 },
  { tool: 'wax', crew: 'wheels', set: ['tire'], label: '四人同时轮胎上光', dur: 3, mode: MODE.DRESS, r: 0.12, s: 1.5, sp: 0.1 },
];
// if something is still short of done at the end, these get another quick pass
const RINSE_WHEELS = { tool: 'gun', crew: 'wheels', set: ['rim', 'tire'], label: '补冲轮毂轮胎', dur: 3, mode: MODE.WATER, r: 0.16, s: 1.2, sp: 0.1 };
const RINSE_BODY = { tool: 'gun', crew: 'sides', set: ['body'], label: '补冲车身', dur: 3, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.3 };
const TOWEL = { tool: 'towel', crew: 'sides', set: ['body'], label: '补擦水渍', dur: 3, mode: MODE.TOWEL, r: 0.35, s: 0.8, sp: 0.3 };
const WAX = { tool: 'wax', crew: 'wheels', set: ['tire'], label: '补涂上光', dur: 2, mode: MODE.DRESS, r: 0.12, s: 1.5, sp: 0.1 };
const TOUCHUP = { rim: [RINSE_WHEELS], tire: [RINSE_WHEELS, WAX], pre: [RINSE_BODY, TOWEL], main: [RINSE_BODY, TOWEL], dry: [TOWEL], shine: [WAX] };
const ORDER = ['rim', 'tire', 'pre', 'main', 'dry', 'shine'];
export const AUTO_SECONDS = PLAN.reduce((s, p) => s + p.dur, 0);

export class AutoWash {
  // crew: the helpers' hands (see main.js); setTool(hand, id) puts a tool in one; pump(hand) squeezes a sprayer
  constructor({ wash, car, crew, setTool, pump }) {
    this.wash = wash; this.crew = crew; this.setTool = setTool; this.pump = pump;
    this.center = car.bounds.getCenter(new THREE.Vector3());
    this.half = car.bounds.getSize(new THREE.Vector3()).multiplyScalar(0.5);
    this.wheels = car.wheels;
    this.active = false; this.elapsed = 0;
    this.workers = crew.map((hand) => ({ hand, hit: { point: new THREE.Vector3(), face: { normal: new THREE.Vector3(0, 1, 0) } }, path: [], done: 0, on: false, fresh: true, pumpT: 0, z: 0 }));
    this.cache = {};
  }

  // ---------- paths ----------
  // surface voxels of the given kinds, thinned to about one per `sp` metres
  points(kinds, sp) {
    const key = kinds.join() + sp;
    if (this.cache[key]) return this.cache[key];
    const W = this.wash, out = [], seen = new Set(), c = new THREE.Vector3();
    for (const k of kinds) for (const i of W.surf[k]) {
      W.center(i, c);
      const cell = `${Math.floor(c.x / sp)},${Math.floor(c.y / sp)},${Math.floor(c.z / sp)}`;
      if (seen.has(cell)) continue; seen.add(cell);
      out.push({ p: c.clone(), n: new THREE.Vector3(W.N[i * 3], W.N[i * 3 + 1], W.N[i * 3 + 2]) });
    }
    return (this.cache[key] = out);
  }

  // narrow vertical strips along `u`, up and down in turn, starting from the top
  serpentine(pts, u, v, width) {
    for (const q of pts) { q.b = Math.floor(u(q) / width); q.v = v(q); }
    const bins = [...new Set(pts.map((q) => q.b))].sort((a, b) => a - b), rank = new Map(bins.map((b, i) => [b, i]));
    return pts.sort((a, b) => a.b - b.b || (rank.get(a.b) & 1 ? a.v - b.v : b.v - a.v));
  }

  nearestWheel(p) {
    let best = 0, bd = Infinity;
    this.wheels.forEach((w, k) => { const d = w.center.distanceToSquared(p); if (d < bd) { bd = d; best = k; } });
    return best;
  }

  // one path per helper for this phase (an empty path: that helper sits it out)
  assign(ph) {
    const pts = this.points(ph.set, ph.sp).map((q) => ({ ...q })), ctr = this.center;
    const paths = this.crew.map(() => []);
    if (ph.crew === 'wheels') {
      for (const q of pts) {
        const k = this.nearestWheel(q.p), w = this.wheels[k].center;
        q.hidden = q.n.x * (Math.sign(w.x - ctr.x) || 1) < -0.15;   // the inner face, towards the car's middle
        q.wheel = k; paths[k % paths.length].push(q);
      }
      return paths.map((P) => this.serpentine(P, (q) => q.wheel * 100 + q.p.z, (q) => q.p.y, 0.09));
    }
    // left side to helper 0, right side to helper 1, each working front to back
    for (const q of pts) {
      q.hidden = q.n.y < -0.45 || q.p.y < 0.08;   // under the car: nobody is lying on the floor to look at it
      paths[q.p.x < ctr.x ? 0 : 1].push(q);
    }
    return paths.map((P) => this.serpentine(P, (q) => q.p.z - ctr.z + 10, (q) => q.p.y, ph.sp * 1.3));
  }

  // where a helper stands (their eye): beside their wheel, or walking along their side of the car
  eye(w, out) {
    const ctr = this.center, q = w.hit.point;
    if (this.phase.crew === 'wheels') {
      const c = this.wheels[w.wheel ?? 0].center, sx = Math.sign(c.x - ctr.x) || 1, sz = Math.sign(c.z - ctr.z) || 1;
      return out.set(c.x + sx * 0.95, c.y + 0.45, c.z + sz * 0.3);
    }
    const sx = Math.sign(q.x - ctr.x) || 1;
    return out.set(ctr.x + sx * (this.half.x + 0.75), 1.6, w.z);
  }

  // ---------- run ----------
  start() {
    this.queue = PLAN.slice(); this.touchups = 0;
    this.active = true; this.elapsed = 0;
    this.next();
  }

  stop() { this.active = false; this.phase = null; }

  next() {
    if (!this.queue.length && this.touchups < 2) {
      // anything still short gets one more quick pass, twice at most
      const p = this.wash.progress(), todo = ORDER.filter((k) => p[k] < 0.92);
      if (todo.length) { this.touchups++; this.queue.push(...new Set(todo.flatMap((k) => TOUCHUP[k]))); }
    }
    const ph = this.phase = this.queue.shift() || null;
    if (!ph) { this.stop(); return; }
    this.t = 0;
    const paths = this.assign(ph);
    this.workers.forEach((w, i) => {
      w.path = paths[i]; w.done = 0; w.on = w.path.length > 0; w.pumpT = Math.random() * 0.2;
      w.hand.rig.visible = w.hand.contact.visible = w.on;
      if (!w.on) return;
      this.setTool(w.hand, ph.tool);
      const first = w.path.find((q) => !q.hidden) || w.path[0];
      w.hit.point.copy(first.p); w.hit.face.normal.copy(first.n); w.wheel = first.wheel; w.z = first.p.z;
    });
  }

  get label() { return this.phase?.label || ''; }

  // use(hand, hit, using): the hand's tool is used at `hit` this frame
  update(dt, use) {
    if (!this.active || !this.phase) return;
    const ph = this.phase;
    this.t += dt; this.elapsed += dt;
    const f = Math.min(1, this.t / ph.dur);
    for (const w of this.workers) {
      if (!w.on) continue;
      const P = w.path, n = P.length;
      // every point whose turn has come gets its full dose
      const upto = f >= 1 ? n : Math.min(n, Math.floor(f * n) + 1);
      while (w.done < upto) { const q = P[w.done++]; this.wash.apply(q.p, ph.r, ph.mode, ph.s, null, ph.skip); }
      // aim at the next point of the path they can see, moving the tool there smoothly
      let k = Math.min(n - 1, Math.floor(f * n));
      for (let j = k; j < n; j++) if (!P[j].hidden) { k = j; break; }
      const q = P[k];
      if (!q.hidden) {
        const a = 1 - Math.exp(-dt * 12);
        w.hit.point.lerp(q.p, a); w.hit.face.normal.lerp(q.n, a).normalize(); w.wheel = q.wheel;
      }
      w.z += (w.hit.point.z - w.z) * (1 - Math.exp(-dt * 3));   // walking along beside the work
      this.eye(w, w.hand.eye);
      if (ph.pump && (w.pumpT -= dt) <= 0) { w.pumpT = 0.22 + Math.random() * 0.06; this.pump(w.hand); }
      use(w.hand, w.hit, !ph.pump);
    }
    if (f >= 1) this.next();
  }
}
