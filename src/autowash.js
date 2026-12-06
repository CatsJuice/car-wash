// Auto wash: a crew of helpers runs the whole detailing routine (two to ten minutes, see TIERS) by working in parallel -
// four on the wheels at once, two down the sides of the body. Nothing is sped up and the camera stays the player's.
// Each helper walks a path over their share of the car and really uses the tool at the point they aim at (same code
// as the player's hand); on top of that each point of the path gets a full dose, so nothing is missed.
import * as THREE from 'three';
import { MODE } from './wash.js';

// crew: 'wheels' = one helper per wheel, 'sides' = one helper down each side.
// rows: body work goes in horizontal passes, 'up' from the sills to the roof or 'down' from the roof to the sills.
const PLAN = [
  { tool: 'iron', crew: 'wheels', set: ['rim'], label: '四人同时给轮毂喷除锈剂', dur: 5, mode: MODE.IRON, r: 0.12, s: 1.5, sp: 0.09, pump: true },
  { tool: 'tire', crew: 'wheels', set: ['tire'], label: '四人同时喷轮胎清洁剂', dur: 5, mode: MODE.TIRECLEAN, r: 0.14, s: 2, sp: 0.12, pump: true },
  { tool: 'tbrush', crew: 'wheels', set: ['tire'], label: '四人同时刷洗轮胎', dur: 8, mode: MODE.TBRUSH, r: 0.12, s: 1.5, sp: 0.1 },
  { tool: 'pre', crew: 'sides', set: ['body'], rows: 'up', label: '两人从两侧由下往上打预洗泡沫', dur: 10, mode: MODE.PRE, r: 0.35, s: 1.2, sp: 0.3 },
  // pre-wash rinse goes bottom to top, a row at a time, taking the rims' rust water with it
  { tool: 'gun', crew: 'sides', set: ['body', 'rim', 'tire'], rows: 'up', label: '两人由下往上逐行冲掉预洗液和锈水', dur: 12, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.28 },
  { tool: 'shampoo', crew: 'sides', set: ['body'], rows: 'down', label: '两人从两侧由上往下打正洗泡沫', dur: 10, mode: MODE.SHAMPOO, r: 0.35, s: 1.0, sp: 0.3 },
  { tool: 'mitt', crew: 'sides', set: ['body'], rows: 'down', label: '两人由上往下手套搓洗', dur: 14, mode: MODE.MITT, r: 0.32, s: 0.6, sp: 0.26 },
  // the final rinse goes top to bottom, so the dirty water never runs over washed paint
  { tool: 'gun', crew: 'sides', set: ['body', 'rim', 'tire'], rows: 'down', label: '两人由上往下逐行冲净全车', dur: 12, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.28 },
  { tool: 'blower', crew: 'sides', set: ['body'], rows: 'down', label: '两人由上往下风枪赶水', dur: 8, mode: MODE.BLOW, r: 0.35, s: 0.6, sp: 0.32 },
  { tool: 'towel', crew: 'sides', set: ['body'], rows: 'down', label: '两人由上往下逐行毛巾收水', dur: 12, mode: MODE.TOWEL, r: 0.35, s: 0.8, sp: 0.28 },
  { tool: 'wax', crew: 'wheels', set: ['tire'], label: '四人同时轮胎上光', dur: 6, mode: MODE.DRESS, r: 0.12, s: 1.5, sp: 0.1 },
];
// if something is still short of done at the end, these get another quick pass
const RINSE_WHEELS = { tool: 'gun', crew: 'wheels', set: ['rim', 'tire'], label: '补冲轮毂轮胎', dur: 3, mode: MODE.WATER, r: 0.16, s: 1.2, sp: 0.1 };
const RINSE_BODY = { tool: 'gun', crew: 'sides', set: ['body'], rows: 'down', label: '补冲车身', dur: 5, mode: MODE.WATER, r: 0.35, s: 1.0, sp: 0.3 };
const TOWEL = { tool: 'towel', crew: 'sides', set: ['body'], rows: 'down', label: '补擦水渍', dur: 5, mode: MODE.TOWEL, r: 0.35, s: 0.8, sp: 0.3 };
const WAX = { tool: 'wax', crew: 'wheels', set: ['tire'], label: '补涂上光', dur: 2, mode: MODE.DRESS, r: 0.12, s: 1.5, sp: 0.1 };
const TOUCHUP = { rim: [RINSE_WHEELS], tire: [RINSE_WHEELS, WAX], pre: [RINSE_BODY, TOWEL], main: [RINSE_BODY, TOWEL], dry: [TOWEL], shine: [WAX] };
const ORDER = ['rim', 'tire', 'pre', 'main', 'dry', 'shine'];
// steps only the slower tiers take the time for
const EXTRA = {
  wheelRinse: { after: 'tbrush', step: { tool: 'gun', crew: 'wheels', set: ['rim', 'tire'], label: '四人逐个冲洗轮毂轮胎', dur: 6, mode: MODE.WATER, r: 0.16, s: 1.2, sp: 0.1 } },
  mitt2: { after: 'mitt', step: { tool: 'mitt', crew: 'sides', set: ['body'], rows: 'down', label: '两人第二遍手套细搓', dur: 12, mode: MODE.MITT, r: 0.3, s: 0.6, sp: 0.26 } },
  towel2: { after: 'towel', step: { tool: 'towel', crew: 'sides', set: ['body'], rows: 'down', label: '两人第二遍毛巾细擦', dur: 10, mode: MODE.TOWEL, r: 0.3, s: 0.8, sp: 0.28 } },
};
// Wash speeds. Slower ones are not just slowed down: passes are closer together (detail) and there are extra steps.
export const TIERS = [
  { id: 'fast', name: '极速', desc: '一遍过，赶时间', scale: 1, detail: 1, extras: [] },
  { id: 'std', name: '标准', desc: '行距更密，动作放慢', scale: 2, detail: 1.3, extras: [] },
  { id: 'fine', name: '细致', desc: '单独冲轮毂，毛巾擦两遍', scale: 3, detail: 1.6, extras: ['wheelRinse', 'towel2'] },
  { id: 'full', name: '精细', desc: '再加一遍手套细搓，最密的行距', scale: 4.5, detail: 2, extras: ['wheelRinse', 'mitt2', 'towel2'] },
];
export function buildPlan(tier) {
  const T = TIERS[tier] || TIERS[0], out = [];
  for (const st of PLAN) {
    out.push({ ...st, dur: st.dur * T.scale });
    for (const k of T.extras) if (EXTRA[k].after === st.tool && !out.some((o) => o.label === EXTRA[k].step.label)) out.push({ ...EXTRA[k].step, dur: EXTRA[k].step.dur * T.scale });
  }
  return out;
}
export const planSeconds = (tier) => buildPlan(tier).reduce((s, p) => s + p.dur, 0);
const rand = (a, b) => a + Math.random() * (b - a);

export class AutoWash {
  // crew: the helpers' hands (see main.js); setTool(hand, id) puts a tool in one; pump(hand) squeezes a sprayer
  constructor({ wash, car, crew, setTool, pump }) {
    this.wash = wash; this.crew = crew; this.setTool = setTool; this.pump = pump;
    this.center = car.bounds.getCenter(new THREE.Vector3());
    this.half = car.bounds.getSize(new THREE.Vector3()).multiplyScalar(0.5);
    this.wheels = car.wheels; this.collider = car.collider; this.top = car.bounds.max.y;
    this.ray = new THREE.Raycaster(); this.ray.firstHitOnly = true;
    this.active = false; this.elapsed = 0;
    this.workers = crew.map((hand) => ({ hand, passes: null, reached: new Set(), shake: 0, reach: 0.75, height: 1.7, hit: { point: new THREE.Vector3(), face: { normal: new THREE.Vector3(0, 1, 0) } }, path: [], done: 0, on: false, pumpT: 0, side: 1 }));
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

  // Body work, one helper per side: horizontal passes walking round their half of the car (nose, flank, tail) at one
  // height, then lengthwise passes over the bonnet, roof and boot. Going 'up' is sills first and the top last;
  // 'down' is the reverse. Each pass knows its length, so the helper moves at a steady pace.
  // No two helpers (and no two runs) are alike: row heights, where they start and how far they stand all vary a little.
  passes(side, dir) {
    const c = this.center, hx = this.half.x, zf = c.z - this.half.z, zb = c.z + this.half.z, top = this.top;
    const lows = [], tops = [];
    const D = this.detail || 1, nTop = Math.round(4 * D);
    for (let y = rand(0.15, 0.21); y < top * 0.66; y += rand(0.24, 0.29) / D) lows.push({ kind: 'low', y });
    for (let i = 0; i < nTop; i++) tops.push({ kind: 'top', x: c.x + side * hx * (0.84 - 0.8 * i / Math.max(1, nTop - 1) + rand(-0.03, 0.03)) });
    const out = dir > 0 ? [...lows, ...tops] : [...tops.reverse(), ...lows.reverse()];
    const ring = 2 * (hx + 0.75) + (zb - zf + 1.8), flip = Math.random() < 0.5 ? 1 : 0;   // nose first or tail first
    out.forEach((p, i) => { p.len = p.kind === 'low' ? ring : zb - zf; p.rev = (i + flip) & 1; });
    const total = out.reduce((a, p) => a + p.len, 0);
    let at = 0; for (const p of out) { p.f0 = at / total; at += p.len; p.f1 = at / total; }
    return out;
  }

  // where along their passes a helper is at progress f: sets their eye and the ray they aim along
  sweepAim(w, f, from, to) {
    const P = w.passes, p = P.find((q) => f < q.f1) || P[P.length - 1];
    let u = THREE.MathUtils.clamp((f - p.f0) / (p.f1 - p.f0), 0, 1); if (p.rev) u = 1 - u;
    const c = this.center, hx = this.half.x, zf = c.z - this.half.z, zb = c.z + this.half.z, s = w.side;
    if (p.kind === 'top') {
      const z = THREE.MathUtils.lerp(zf + 0.05, zb - 0.05, u);
      w.hand.eye.set(c.x + s * (hx + w.reach - 0.15), w.height, z);
      from.set(p.x + w.shake * 0.6, this.top + 0.6, z); to.set(0, -1, 0);
      return;
    }
    // round the half-perimeter: across the nose, down the flank, across the tail
    const X = hx + w.reach, a = X, b = zb - zf + 1.8, d = u * (2 * a + b);
    let ex, ez;
    if (d < a) { ex = d; ez = zf - 0.9; } else if (d < a + b) { ex = X; ez = zf - 0.9 + (d - a); } else { ex = X - (d - a - b); ez = zb + 0.9; }
    const ey = p.y < 0.6 ? p.y + 0.12 : Math.min(w.height, p.y + 0.45);
    w.hand.eye.set(c.x + s * ex, ey, ez);
    from.copy(w.hand.eye);
    to.set(c.x, p.y + w.shake, THREE.MathUtils.clamp(ez, zf + 0.8, zb - 0.8)).sub(from).normalize();
  }

  // the tool cleans exactly where it is: a stamp at the spot it touches, as strong as it needs to be at this pace
  sweep(w, f, dt, ph, stamp = true) {
    const from = new THREE.Vector3(), dir = new THREE.Vector3();
    this.sweepAim(w, f, from, dir);
    this.ray.set(from, dir); this.ray.far = 5;
    const h = this.ray.intersectObject(this.collider, false)[0];
    if (!h) return;
    const n = h.face.normal.clone(); if (n.dot(dir) > 0) n.negate();
    const a = 1 - Math.exp(-dt * 30);
    w.hit.point.lerp(h.point, a); w.hit.face.normal.lerp(n, a).normalize();
    if (!stamp) return;
    // as strong as it needs to be for the ground covered this frame, however fast or slow the helper is going
    const P = w.passes, p = P.find((q) => f < q.f1) || P[P.length - 1], R = 0.24;
    const moved = Math.max(0, f - w.lastF) * p.len / (p.f1 - p.f0); w.lastF = f;
    this.wash.apply(h.point, R, ph.mode, ph.s * 1.6 * moved / (2 * R));
    // note what has been reached, so only the leftovers get filled in at the end
    const g = 0.12, k = Math.ceil(R * 0.8 / g), cx = Math.round(h.point.x / g), cy = Math.round(h.point.y / g), cz = Math.round(h.point.z / g);
    for (let i = -k; i <= k; i++) for (let j = -k; j <= k; j++) for (let l = -k; l <= k; l++) w.reached.add(`${cx + i},${cy + j},${cz + l}`);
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
    // left side to helper 0, right side to helper 1; their path is only what to fill in afterwards
    this.workers[0].side = -1; this.workers[1].side = 1;
    for (const q of pts) paths[q.p.x < ctr.x ? 0 : 1].push(q);
    this.workers.forEach((w, i) => { if (i < 2) { w.passes = this.passes(w.side, ph.rows === 'up' ? 1 : -1); w.reached = new Set(); } });
    return paths;
  }

  // ---------- run ----------
  start(tier = 0) {
    this.tier = tier; this.detail = (TIERS[tier] || TIERS[0]).detail;
    this.queue = buildPlan(tier); this.total = planSeconds(tier); this.touchups = 0;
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
      w.path = paths[i]; w.done = 0; w.on = w.path.length > 0; w.pumpT = Math.random() * 0.3;
      // this helper's way of doing this step: a late start, their own pace, speeding up and slowing down as they go
      w.delay = rand(0, 0.9); w.pace = rand(0.84, 1.08); w.lastF = 0; w.finished = false;
      w.wob = { a: rand(0.2, 0.45), k: rand(1.2, 3.2), ph: rand(0, 6.283) }; w.shakePh = rand(0, 100);
      w.reach = rand(0.6, 0.9); w.height = rand(1.62, 1.8);
      w.hand.rig.visible = w.hand.contact.visible = w.on;
      if (!w.on) return;
      this.setTool(w.hand, ph.tool);
      const first = w.path.find((q) => !q.hidden) || w.path[0];
      w.hit.point.copy(first.p); w.hit.face.normal.copy(first.n); w.wheel = first.wheel;
      if (ph.crew === 'sides') { w.hit.point.copy(this.center); this.sweep(w, 0, 1, ph, false); }   // start on the first pass
    });
  }

  get label() { return this.phase?.label || ''; }

  // use(hand, hit, using): the hand's tool is used at `hit` this frame
  // progress through the step for one helper: starts late, goes at their own pace, unevenly
  progressOf(w, t, dur) {
    const x = THREE.MathUtils.clamp((t - w.delay) / (dur * w.pace), 0, 1), { a, k, ph } = w.wob, K = 2 * Math.PI * k;
    const g = x + a / K * (Math.sin(K * x + ph) - Math.sin(ph) - x * (Math.sin(K + ph) - Math.sin(ph)));
    return { x, f: THREE.MathUtils.clamp(g, 0, 1) };
  }

  // use(hand, hit, using): the hand's tool is used at `hit` this frame
  update(dt, use) {
    if (!this.active || !this.phase) return;
    const ph = this.phase;
    this.t += dt; this.elapsed += dt;
    let all = true;
    for (const w of this.workers) {
      if (!w.on) continue;
      const P = w.path, n = P.length, { x, f } = this.progressOf(w, this.t, ph.dur);
      const working = x > 0 && x < 1;
      if (x < 1) all = false;
      w.shake = Math.sin(this.t * 1.7 + w.shakePh) * 0.018 + Math.sin(this.t * 4.3 + w.shakePh * 2) * 0.008;   // an unsteady hand
      if (ph.crew === 'sides') {
        this.sweep(w, f, dt, ph, working);
        // done: a dose for whatever the passes could not reach (underneath, deep in the arches)
        if (x >= 1 && !w.finished) for (const q of P) { const g = 0.12; if (!w.reached.has(`${Math.round(q.p.x / g)},${Math.round(q.p.y / g)},${Math.round(q.p.z / g)}`)) this.wash.apply(q.p, ph.r, ph.mode, ph.s); }
      } else {
        // every point whose turn has come gets its full dose
        const upto = x >= 1 ? n : Math.min(n, Math.floor(f * n) + (x > 0 ? 1 : 0));
        while (w.done < upto) { const q = P[w.done++]; this.wash.apply(q.p, ph.r, ph.mode, ph.s); }
        this.aimWheel(w, f, dt);
      }
      if (x >= 1) w.finished = true;
      if (ph.pump && working && (w.pumpT -= dt) <= 0) { w.pumpT = rand(0.2, 0.34); this.pump(w.hand); }
      use(w.hand, w.hit, working && !ph.pump);
    }
    if (all) this.next();
  }

  // at a wheel: work through the path point by point, moving the tool there smoothly
  aimWheel(w, f, dt) {
    const P = w.path, n = P.length;
    let k = Math.min(n - 1, Math.floor(f * n));
    for (let j = k; j < n; j++) if (!P[j].hidden) { k = j; break; }
    const q = P[k];
    if (!q.hidden) {
      const a = 1 - Math.exp(-dt * 12);
      w.hit.point.lerp(q.p, a); w.hit.face.normal.lerp(q.n, a).normalize(); w.wheel = q.wheel;
    }
    const c = this.wheels[w.wheel ?? 0].center, ctr = this.center;
    const sx = Math.sign(c.x - ctr.x) || 1, sz = Math.sign(c.z - ctr.z) || 1;
    w.hand.eye.set(c.x + sx * (w.reach + 0.2), c.y + 0.45 + w.shake * 3, c.z + sz * (w.reach - 0.45));   // crouched beside their wheel
  }
}
