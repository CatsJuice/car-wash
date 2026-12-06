// Voxel wash state wrapped around the car, with a surface-flow simulation.
// tex1 (0..255): R dirt, G foam, B water, A static chem (body: pre-wash soak, tire: dressing)
// tex3 (0..255): RGB the colour of the foam here (white is 255,255,255), carried along wherever the foam goes
// tex2 (0..255): R iron-remover liquid, G how far that liquid has reacted (redness), B grime carried by the foam,
//                 A which way the foam here was last wiped (0 = untouched, see WDIRS in washShader)
import * as THREE from 'three';
import { washUniforms, WDIRS, WIPE_STEP } from './washShader.js';
import { KIND } from './car.js';

export const MODE = { WATER: 0, PRE: 1, SHAMPOO: 2, MITT: 3, IRON: 4, TIRECLEAN: 5, TBRUSH: 6, BLOW: 7, TOWEL: 8, DRESS: 9 };
export const DRIP = { WATER: 0, FOAM: 1, IRON: 2 };

const hash = (x, y, z) => { const s = Math.sin(x * 127.1 + y * 311.7 + z * 74.7) * 43758.5453; return s - Math.floor(s); };
function vnoise(x, y, z) {
  const ix = Math.floor(x), iy = Math.floor(y), iz = Math.floor(z);
  let fx = x - ix, fy = y - iy, fz = z - iz;
  fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy); fz = fz * fz * (3 - 2 * fz);
  const l = (a, b, t) => a + (b - a) * t;
  return l(l(l(hash(ix, iy, iz), hash(ix + 1, iy, iz), fx), l(hash(ix, iy + 1, iz), hash(ix + 1, iy + 1, iz), fx), fy),
    l(l(hash(ix, iy, iz + 1), hash(ix + 1, iy, iz + 1), fx), l(hash(ix, iy + 1, iz + 1), hash(ix + 1, iy + 1, iz + 1), fx), fy), fz);
}
const OFF = [];
for (let dz = -1; dz <= 1; dz++) for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) if (dx || dy || dz) OFF.push([dx, dy, dz, 1 / Math.hypot(dx, dy, dz)]);

const STAY = -2, FALL = -1;
const STEP = 1 / 30;

export class WashState {
  constructor(carInfo, onDrip) {
    const b = carInfo.bounds.clone().expandByScalar(0.12);
    this.min = b.min.clone();
    this.size = b.getSize(new THREE.Vector3());
    const vox = 0.033;
    this.nx = Math.ceil(this.size.x / vox); this.ny = Math.ceil(this.size.y / vox); this.nz = Math.ceil(this.size.z / vox);
    this.vx = this.size.x / this.nx; this.vy = this.size.y / this.ny; this.vz = this.size.z / this.nz;
    this.n = this.nx * this.ny * this.nz;
    const mk = () => {
      const buf = new ArrayBuffer(this.n * 4);
      const tex = new THREE.Data3DTexture(new Uint8Array(buf), this.nx, this.ny, this.nz);
      tex.format = THREE.RGBAFormat; tex.type = THREE.UnsignedByteType;
      tex.minFilter = tex.magFilter = THREE.LinearFilter;
      tex.wrapS = tex.wrapT = tex.wrapR = THREE.ClampToEdgeWrapping; tex.unpackAlignment = 1;
      return [new Uint8ClampedArray(buf), tex];
    };
    [this.data, this.tex] = mk(); [this.data2, this.tex2] = mk(); [this.data3, this.tex3] = mk();
    // colour of each foam, 0..255 per channel (set from the foam colour menu)
    this.foamTint = { pre: [255, 255, 255], shampoo: [255, 255, 255], tire: [255, 255, 255] };
    this.kind = new Uint8Array(this.n);
    washUniforms.uWash.value = this.tex; washUniforms.uWash2.value = this.tex2; washUniforms.uWash3.value = this.tex3;
    washUniforms.uWashMin.value.copy(this.min);
    washUniforms.uWashInv.value.set(1 / this.size.x, 1 / this.size.y, 1 / this.size.z);
    washUniforms.uWashSize.value.set(this.nx, this.ny, this.nz);
    this.wheels = carInfo.wheels;
    this.onDrip = onDrip || (() => {});
    this.dirty = true; this.acc = 0; this.stepN = 0; this.seed = 12345;
    this.scratch = 0;
    this.flags = { mittNoFoam: 0, dressBlocked: 0 };
    this.scan(carInfo);
    this.reset();
  }

  idx(x, y, z) { return x + this.nx * (y + this.ny * z); }
  center(i, out) {
    const x = i % this.nx, y = Math.floor(i / this.nx) % this.ny, z = Math.floor(i / (this.nx * this.ny));
    return out.set(this.min.x + (x + 0.5) * this.vx, this.min.y + (y + 0.5) * this.vy, this.min.z + (z + 0.5) * this.vz);
  }

  // Shoot rays at the car from outside: gives the reachable surface voxels, their normals,
  // and from those the direction every bit of fluid will run in.
  scan(carInfo) {
    const { collider, kindOfFace, bounds } = carInfo;
    const { nx, ny, nz, n } = this;
    const ray = new THREE.Raycaster(); ray.firstHitOnly = true;
    const surf = new Uint8Array(n), N = new Float32Array(n * 3);
    const c = bounds.getCenter(new THREE.Vector3());
    const dirs = [[1, 0, 0], [-1, 0, 0], [0, 0, 1], [0, 0, -1], [0, -1, 0], [1, -1, 0], [-1, -1, 0], [0, -1, 1], [0, -1, -1], [1, 0, 1], [1, 0, -1], [-1, 0, 1], [-1, 0, -1], [1, -0.35, 0.6], [1, -0.35, -0.6], [-1, -0.35, 0.6], [-1, -0.35, -0.6]];
    const d = new THREE.Vector3(), u = new THREE.Vector3(), v = new THREE.Vector3(), o = new THREE.Vector3();
    const step = 0.03, R = bounds.getSize(new THREE.Vector3()).length() / 2;
    const corners = [];
    for (let i = 0; i < 8; i++) corners.push(new THREE.Vector3(i & 1 ? bounds.max.x : bounds.min.x, i & 2 ? bounds.max.y : bounds.min.y, i & 4 ? bounds.max.z : bounds.min.z).sub(c));
    for (const dir of dirs) {
      d.set(...dir).normalize();
      u.set(0, 1, 0); if (Math.abs(d.y) > 0.9) u.set(1, 0, 0);
      u.cross(d).normalize(); v.crossVectors(d, u).normalize();
      let u0 = Infinity, u1 = -Infinity, v0 = Infinity, v1 = -Infinity;
      for (const k of corners) { const a = k.dot(u), bb = k.dot(v); u0 = Math.min(u0, a); u1 = Math.max(u1, a); v0 = Math.min(v0, bb); v1 = Math.max(v1, bb); }
      for (let a = u0; a <= u1; a += step) for (let bb = v0; bb <= v1; bb += step) {
        o.copy(c).addScaledVector(d, -R - 1).addScaledVector(u, a).addScaledVector(v, bb);
        ray.set(o, d);
        const hit = ray.intersectObject(collider, false)[0];
        if (!hit) continue;
        const p = hit.point;
        const x = Math.floor((p.x - this.min.x) / this.vx), y = Math.floor((p.y - this.min.y) / this.vy), z = Math.floor((p.z - this.min.z) / this.vz);
        if (x < 1 || y < 1 || z < 1 || x >= nx - 1 || y >= ny - 1 || z >= nz - 1) continue;
        const i = this.idx(x, y, z), fn = hit.face.normal, s = fn.dot(d) > 0 ? -1 : 1;
        surf[i] = 1; N[i * 3] += fn.x * s; N[i * 3 + 1] += fn.y * s; N[i * 3 + 2] += fn.z * s;
        const k = kindOfFace(hit.faceIndex);
        if (k === KIND.RIM || k === KIND.TIRE) this.kind[i] = k;
      }
    }
    this.N = N;
    const lists = { body: [], rim: [], tire: [] };
    for (let i = 0; i < n; i++) if (surf[i]) (this.kind[i] === KIND.RIM ? lists.rim : this.kind[i] === KIND.TIRE ? lists.tire : lists.body).push(i);
    this.surf = { body: Int32Array.from(lists.body), rim: Int32Array.from(lists.rim), tire: Int32Array.from(lists.tire) };

    // the fluid shell: surface voxels plus two rings around them (so trilinear sampling never leaves it)
    const shell = this.shell = surf.slice();
    let front = [];
    for (let i = 0; i < n; i++) if (surf[i]) { const l = Math.hypot(N[i * 3], N[i * 3 + 1], N[i * 3 + 2]) || 1; N[i * 3] /= l; N[i * 3 + 1] /= l; N[i * 3 + 2] /= l; front.push(i); }
    const sxy = nx * ny;
    for (let pass = 0; pass < 2; pass++) {
      const next = [];
      for (const i of front) {
        const x = i % nx, y = Math.floor(i / nx) % ny, z = Math.floor(i / sxy);
        for (const [dx, dy, dz] of OFF) {
          const X = x + dx, Y = y + dy, Z = z + dz;
          if (X < 0 || Y < 0 || Z < 0 || X >= nx || Y >= ny || Z >= nz) continue;
          const j = X + nx * (Y + ny * Z);
          if (shell[j]) continue;
          shell[j] = 1; N[j * 3] = N[i * 3]; N[j * 3 + 1] = N[i * 3 + 1]; N[j * 3 + 2] = N[i * 3 + 2];
          if (!this.kind[j]) this.kind[j] = this.kind[i];
          next.push(j);
        }
      }
      front = next;
    }
    // bottom-up processing order, and where each voxel drains to
    const order = [];
    for (let y = 0; y < ny; y++) for (let z = 0; z < nz; z++) for (let x = 0; x < nx; x++) { const i = x + nx * (y + ny * z); if (shell[i]) order.push(i); }
    this.order = Int32Array.from(order);
    const down = this.down = new Int32Array(n).fill(STAY), rate = this.rate = new Float32Array(n);
    for (const i of order) {
      const x = i % nx, y = Math.floor(i / nx) % ny, z = Math.floor(i / sxy);
      const nX = N[i * 3], nY = N[i * 3 + 1], nZ = N[i * 3 + 2];
      const len = Math.sqrt(Math.max(0, 1 - nY * nY));
      if (nY < -0.3) { down[i] = FALL; rate[i] = 1; continue; }   // nothing clings to an overhang: it lets go at the lower edge
      if (len < 0.2) { down[i] = nY > 0 ? STAY : FALL; rate[i] = nY > 0 ? 0 : 1; continue; }
      const dx = nX * nY / len, dy = (nY * nY - 1) / len, dz = nZ * nY / len;   // gravity projected onto the surface
      rate[i] = Math.min(1, len * 1.15);
      const X = x + Math.round(dx), Y = y + Math.round(dy), Z = z + Math.round(dz);
      let t = -1;
      if (X >= 0 && Y >= 0 && Z >= 0 && X < nx && Y < ny && Z < nz) { const j = X + nx * (Y + ny * Z); if (shell[j] && j !== i) t = j; }
      if (t < 0) {
        let best = 0.35;
        for (const [ox, oy, oz, inv] of OFF) {
          if (oy > 0) continue;
          const X2 = x + ox, Y2 = y + oy, Z2 = z + oz;
          if (X2 < 0 || Y2 < 0 || Z2 < 0 || X2 >= nx || Y2 >= ny || Z2 >= nz) continue;
          const j = X2 + nx * (Y2 + ny * Z2); if (!shell[j]) continue;
          const sc = (ox * dx + oy * dy + oz * dz) * inv; if (sc > best) { best = sc; t = j; }
        }
      }
      down[i] = t >= 0 ? t : (nY > 0.55 ? STAY : FALL);
    }
    // lather does not slide as one sheet: it finds columns and runs down those, which is what draws it into fingers
    const frate = this.frate = new Float32Array(n);
    for (const i of order) {
      const x = i % nx, z = Math.floor(i / sxy);
      const c = vnoise((this.min.x + x * this.vx) * 17, 3.1, (this.min.z + z * this.vz) * 17);
      frate[i] = rate[i] * (0.25 + 2.2 * c * c);
    }
  }

  reset() {
    this.mittLoad = 0;
    const D = this.data;
    this.data2.fill(0); this.data3.fill(255);
    for (let z = 0; z < this.nz; z++) for (let y = 0; y < this.ny; y++) for (let x = 0; x < this.nx; x++) {
      const i = this.idx(x, y, z), k = this.kind[i];
      const wx = this.min.x + (x + 0.5) * this.vx, wy = this.min.y + (y + 0.5) * this.vy, wz = this.min.z + (z + 0.5) * this.vz;
      const hN = wy / this.size.y;
      // Paint and glass: 0..0.6 is a film of road dust, light up top and heavy along the sills; above that is
      // mud (see washShader). Only broad shapes are stored here - the shader adds the fine speckle.
      let d = 0.3 + 0.32 * Math.pow(1 - hN, 1.5) + 0.12 * (vnoise(wx * 1.6, wy * 1.6, wz * 1.6) - 0.5);
      d = Math.min(0.58, Math.max(0.26, d));
      let m = 0;
      for (const w of this.wheels) {
        if (Math.abs(wx - w.center.x) > 0.5) continue;
        const R = w.radius, dz = wz - w.center.z, r = Math.hypot(dz, wy - w.center.y);
        // caked round the arch lip
        if (r > R * 0.9 && r < R * 1.6) m = Math.max(m, 0.85 * (1 - (r - R * 0.9) / (R * 0.7)));
        // the fan the tyre throws backwards along the side: tall right behind the wheel, sinking with distance
        const t = (dz + R * 0.2) / 2.1;
        if (t > 0 && t < 1) {
          const top = Math.min(w.center.y + R * 1.45, this.size.y * 0.6) * (1 - 0.55 * t);
          if (wy < top) m = Math.max(m, 1.15 * Math.pow(1 - t, 0.5) * Math.min(1, (top - wy) / (top * 0.6)));
        }
      }
      if (wy < 0.42) m = Math.max(m, 0.75 * (1 - wy / 0.42));                                      // sills
      if (wz > this.min.z + this.size.z - 0.42 && wy < 0.85) m = Math.max(m, 0.7 * (1 - wy / 0.85));   // road spray up the tail
      m *= 0.55 + 0.9 * vnoise(wx * 4.5, wy * 4.5, wz * 4.5);
      if (m > 0.06) d = Math.max(d, 0.56 + 0.44 * Math.min(1, m));
      if (k === KIND.RIM) d = 0.88 + 0.12 * vnoise(wx * 14, wy * 14, wz * 14);
      if (k === KIND.TIRE) d = 0.8 + 0.2 * vnoise(wx * 10, wy * 10, wz * 10);
      D[i * 4] = d * 255; D[i * 4 + 1] = 0; D[i * 4 + 2] = 0; D[i * 4 + 3] = 0;
    }
    this.scratch = 0;
    this.init = this.averages();
    this.dirty = true;
  }

  // dir (optional): world-space stroke / airflow direction along the surface, used to push fluid around
  apply(p, radius, mode, strength, dir) {
    const D = this.data, E = this.data2, K = this.kind, S = this.shell, F = this.flags;
    const push = dir ? Math.round(dir.x * 2) + this.nx * (Math.round(dir.y * 2) + this.ny * Math.round(dir.z * 2)) : 0;
    const bx = dir ? dir.x * 0.8 : 0, by = dir ? dir.y * 0.8 : 0, bz = dir ? dir.z * 0.8 : 0;
    const x0 = Math.max(0, Math.floor((p.x - radius - this.min.x) / this.vx)), x1 = Math.min(this.nx - 1, Math.ceil((p.x + radius - this.min.x) / this.vx));
    const y0 = Math.max(0, Math.floor((p.y - radius - this.min.y) / this.vy)), y1 = Math.min(this.ny - 1, Math.ceil((p.y + radius - this.min.y) / this.vy));
    const z0 = Math.max(0, Math.floor((p.z - radius - this.min.z) / this.vz)), z1 = Math.min(this.nz - 1, Math.ceil((p.z + radius - this.min.z) / this.vz));
    const r2 = radius * radius;
    for (let z = z0; z <= z1; z++) {
      const dz = this.min.z + (z + 0.5) * this.vz - p.z;
      for (let y = y0; y <= y1; y++) {
        const dy = this.min.y + (y + 0.5) * this.vy - p.y;
        for (let x = x0; x <= x1; x++) {
          const dx = this.min.x + (x + 0.5) * this.vx - p.x;
          const d2 = dx * dx + dy * dy + dz * dz;
          if (d2 > r2) continue;
          const f = 1 - d2 / r2, a = f * strength * 255;
          const vi = this.idx(x, y, z), i = vi * 4, k = K[vi], sh = S[vi];
          switch (mode) {
            case MODE.WATER: {
              if (sh) { D[i + 2] = Math.max(D[i + 2], f * 380); D[i + 1] -= a * 3.5; E[i] -= a * 3; }
              if (k === KIND.RIM) {
                if (D[i] < 120) D[i] -= a * 4; else if (D[i] > 135) D[i] = Math.max(135, D[i] - a);
              } else if (k === KIND.TIRE) {
                if (D[i] > 150) D[i] = Math.max(150, D[i] - a);
              } else {
                const floor = D[i + 3] > 90 ? 62 : 138;
                if (D[i] > floor) D[i] = Math.max(floor, D[i] - a * 2.2);
              }
              break;
            }
            case MODE.PRE:
              if (!sh) break;
              if (D[i + 1] < 185) { const g0 = D[i + 1]; D[i + 1] = Math.min(185, g0 + a * 1.6); this.tint(i, g0, D[i + 1] - g0, this.foamTint.pre); }
              if (D[i + 1] > 110) E[i + 3] = 0;
              D[i + 2] = Math.max(D[i + 2], f * 110);
              if (k < KIND.RIM) D[i + 3] += a * 2.2;
              break;
            case MODE.SHAMPOO:
              if (!sh) break;
              { const g0 = D[i + 1]; D[i + 1] += a * 2.2; this.tint(i, g0, D[i + 1] - g0, this.foamTint.shampoo); }
              D[i + 2] = Math.max(D[i + 2], f * 110);
              if (D[i + 1] > 110) E[i + 3] = 0;
              break;
            case MODE.MITT: {
              // the mitt takes most of the lather with it and combs what is left into streaks along the stroke
              if (k >= KIND.RIM) break;
              const soapy = D[i + 1] > 12 || (this.mittLoad > 0 && D[i + 2] > 20);
              if (soapy || !sh) {
                if (D[i] > 150 && f > 0.5 && sh) this.scratch += (f - 0.5) * strength;
                if (D[i] > 30) E[i + 2] += a * 0.5;
                D[i] -= a * 5;
                if (D[i + 1] > 0) { this.mittLoad = Math.min(4000, (this.mittLoad || 0) + Math.min(D[i + 1], a * 5)); D[i + 2] = Math.max(D[i + 2], 95); }
                else this.mittLoad = Math.max(0, (this.mittLoad || 0) - a * 0.15);
                this.smear(vi, a * 5, push, 40, 0.3);
                if (sh && dir && D[i + 1] < 150) E[i + 3] = this.wipeAxis(vi, dir);
              } else if (D[i] > 30) F.mittNoFoam += f;
              break;
            }
            case MODE.IRON: if (sh) E[i] += a; break;
            case MODE.TIRECLEAN: if (sh && D[i + 1] < 235) { const g0 = D[i + 1]; D[i + 1] = Math.min(235, g0 + a); this.tint(i, g0, D[i + 1] - g0, this.foamTint.tire); } break;
            case MODE.TBRUSH:
              if (D[i + 1] > 40) {
                if (k === KIND.TIRE) { if (D[i] > 10) E[i + 2] += a * 3; D[i] -= a * 2.6; } else if (k === KIND.RIM && D[i] > 100) D[i] = Math.max(100, D[i] - a);
                this.smear(vi, a * 1.2, push);
                if (sh && dir && D[i + 1] < 150) E[i + 3] = this.wipeAxis(vi, dir);
              }
              break;
            case MODE.BLOW: {
              // the air only breaks the water loose here; main.js turns it into beads that slide along the panel
              const w = D[i + 2]; if (!w || !sh) break;
              D[i + 2] = w - Math.min(w, a * 3 + 1);
              break;
            }
            case MODE.TOWEL:
              if (D[i] > 150 && f > 0.5) this.scratch += (f - 0.5) * strength * 0.5;
              D[i + 2] -= a * 5; D[i + 1] -= a * 2; E[i] -= a * 2;
              break;
            case MODE.DRESS:
              if (k !== KIND.TIRE) break;
              if (D[i + 1] < 25 && D[i] < 95) D[i + 3] += a * 2.6; else F.dressBlocked += f;
              break;
          }
        }
      }
    }
    this.dirty = true;
  }

  // the axis the streaks of a wipe lie across: the stroke turned 90 degrees on the panel, snapped to WDIRS
  wipeAxis(vi, dir) {
    const N = this.N, a = N[vi * 3], b = N[vi * 3 + 1], c = N[vi * 3 + 2];
    const mx = b * dir.z - c * dir.y, my = c * dir.x - a * dir.z, mz = a * dir.y - b * dir.x;
    let best = 0, bd = -1;
    for (let k = 0; k < WDIRS.length; k++) { const w = WDIRS[k], d = Math.abs(mx * w[0] + my * w[1] + mz * w[2]); if (d > bd) { bd = d; best = k; } }
    return (best + 1) * WIPE_STEP;
  }

  // a wiping tool drags foam along with it: thin it here, pile it up ahead of the stroke
  // a bead that came to rest soaks back in where it stopped
  wet(p, amount) {
    const x = Math.floor((p.x - this.min.x) / this.vx), y = Math.floor((p.y - this.min.y) / this.vy), z = Math.floor((p.z - this.min.z) / this.vz);
    if (x < 0 || y < 0 || z < 0 || x >= this.nx || y >= this.ny || z >= this.nz) return;
    const i = this.idx(x, y, z) * 4 + 2; if (this.data[i] < 110) this.data[i] = Math.min(110, this.data[i] + amount);
  }

  smear(vi, amount, push, keep = 52, carry = 0.85) {
    const D = this.data, E = this.data2, i = vi * 4, g = D[i + 1];
    const take = Math.min(g - keep, amount);
    if (take <= 0) return;
    D[i + 1] = g - take;
    const t = vi + push;
    if (push && t >= 0 && t < this.n && this.shell[t]) {
      const tj = t * 4, gt = D[tj + 1], mv = Math.min(take * carry, 255 - gt);
      if (mv > 0) { E[tj + 2] = (E[tj + 2] * gt + E[i + 2] * mv) / (gt + mv); this.carry(tj, i, gt, mv); D[tj + 1] = gt + mv; }
    }
  }

  // foam of colour c (0..255 rgb) added to voxel byte offset i, which held g0 of foam: the colours mix by amount
  tint(i, g0, add, c) {
    if (add <= 0) return;
    const T = this.data3, w = add / (g0 + add);
    T[i] += (c[0] - T[i]) * w; T[i + 1] += (c[1] - T[i + 1]) * w; T[i + 2] += (c[2] - T[i + 2]) * w;
  }
  // mv of foam moving from voxel offset j into voxel offset tj, which held gt
  carry(tj, j, gt, mv) {
    const T = this.data3, w = mv / (gt + mv);
    T[tj] += (T[j] - T[tj]) * w; T[tj + 1] += (T[j + 1] - T[tj + 1]) * w; T[tj + 2] += (T[j + 2] - T[tj + 2]) * w;
  }

  update(dt) {
    this.acc = Math.min(this.acc + dt, STEP * 2);
    while (this.acc >= STEP) { this.acc -= STEP; this.step(); }
  }

  // One flow step: every shell voxel hands part of its fluid to the voxel downhill of it.
  // Voxels are visited bottom-up so nothing moves more than one cell per step.
  step() {
    const D = this.data, E = this.data2, down = this.down, rate = this.rate, frate = this.frate, K = this.kind, order = this.order;
    const slow = ++this.stepN % 90 === 0;   // lather pops slowly: it is still there minutes later
    let s = this.seed;
    for (let o = 0, len = order.length; o < len; o++) {
      const i = order[o], j = i * 4;
      if (!(D[j + 1] | D[j + 2] | E[j])) continue;
      const t = down[i], r = rate[i], tj = t * 4;
      s = (Math.imul(s, 1664525) + 1013904223) >>> 0; const rnd = s / 4294967296;

      // water: anything above a film of beads sheets off quickly and takes foam and chemicals with it
      const b = D[j + 2];
      if (b > 120) {
        if (t === STAY) D[j + 2] = b - 2;
        else {
          const m = ((b - 120) * 0.4 * r + rnd) | 0;
          if (m > 0) {
            D[j + 2] = b - m;
            // running water takes the lather with it as a milky curtain rather than dissolving it on the spot
            const g0 = D[j + 1], carry = Math.min(g0, m * 1.3);
            if (carry > 0) D[j + 1] = g0 - carry;
            if (t >= 0) {
              D[tj + 2] += m * 2.5; E[tj] -= m * 0.6;
              if (carry > 0) { const gt = D[tj + 1], mv = Math.min(carry * 0.8, 255 - gt); if (mv > 0) { E[tj + 2] = (E[tj + 2] * gt + E[j + 2] * mv) / (gt + mv); this.carry(tj, j, gt, mv); D[tj + 1] = gt + mv; } }
            } else { this.onDrip(i, DRIP.WATER, m, 0); if (carry > 6) this.onDrip(i, DRIP.FOAM, carry, E[j + 2]); }
          }
        }
      }
      // foam: slides slowly, leaves a thin clinging film that pops over time
      const g = D[j + 1];
      if (g > 0) {
        if (slow) D[j + 1] = g - (t === STAY && g > 70 ? 3 : 1);
        if (g > 60 && t !== STAY) {
          // it keeps creeping for minutes: panels thin out from the top while the lather piles up along
          // the lower edge, which holds on to a thick bead before letting go
          const m = ((g - 60) * (t >= 0 ? 0.004 : 0.002) * frate[i] + rnd * 0.9) | 0;
          if (m > 0) {
            if (t >= 0) {
              const gt = D[tj + 1], mv = Math.min(m, 255 - gt);
              if (mv > 0) { E[tj + 2] = (E[tj + 2] * gt + E[j + 2] * mv) / (gt + mv); this.carry(tj, j, gt, mv); D[tj + 1] = gt + mv; D[j + 1] -= mv; if (gt + mv > 120) E[tj + 3] = 0; }
            } else { D[j + 1] -= m; this.onDrip(i, DRIP.FOAM, m, E[j + 2]); }
          }
        }
        if (D[j + 1] === 0) { E[j + 2] = 0; E[j + 3] = 0; const T = this.data3; T[j] = T[j + 1] = T[j + 2] = 255; }
      }
      // iron remover: reacts with brake dust on the rim, turns deep red and runs
      const L = E[j];
      if (L > 0) {
        if (K[i] === KIND.RIM && L > 25 && D[j] > 28) { if (rnd < 0.34) E[j + 1] += 1; if (rnd > 0.72) D[j] -= 1; }
        if (L > 55 && t !== STAY) {
          const m = ((L - 55) * 0.07 * r + rnd) | 0;
          if (m > 0) {
            if (t >= 0) {
              const lt = E[tj], mv = Math.min(m, 255 - lt);
              if (mv > 0) { E[tj + 1] = (E[tj + 1] * lt + E[j + 1] * mv) / (lt + mv); E[tj] = lt + mv; E[j] -= mv; }
            } else { E[j] -= m; this.onDrip(i, DRIP.IRON, m, E[j + 1]); }
          }
        }
        if (E[j] === 0) E[j + 1] = 0;
      }
    }
    this.seed = s;
    this.dirty = true;
  }

  averages() {
    const D = this.data, E = this.data2, out = {};
    for (const key of ['body', 'rim', 'tire']) {
      const L = this.surf[key]; let r = 0, g = 0, b = 0, a = 0, e = 0;
      for (let n = 0; n < L.length; n++) { const j = L[n] * 4; r += D[j]; g += D[j + 1]; b += D[j + 2]; a += D[j + 3]; e += E[j]; }
      const m = 1 / (255 * Math.max(1, L.length));
      out[key] = { dirt: r * m, foam: g * m, wet: b * m, chem: a * m, iron: e * m };
    }
    return out;
  }

  progress() {
    const A = this.averages(), I = this.init, c = THREE.MathUtils.clamp;
    const main = c((0.26 - A.body.dirt) / 0.22, 0, 1);
    return {
      rim: c(1 - (A.rim.dirt - 0.03) / (I.rim.dirt - 0.03), 0, 1) * c(1.15 - A.rim.iron * 2.5, 0, 1),
      tire: c(1 - (A.tire.dirt - 0.04) / (I.tire.dirt - 0.04), 0, 1) * c(1.1 - A.tire.foam * 2, 0, 1),
      pre: c((I.body.dirt - A.body.dirt) / (I.body.dirt - 0.27), 0, 1),
      main: main * c(1.1 - A.body.foam * 2.5, 0, 1),
      dry: main > 0.85 ? c(1 - (A.body.wet - 0.03) / 0.4, 0, 1) : 0,
      shine: A.tire.foam < 0.08 ? c(A.tire.chem / 0.8, 0, 1) : 0,
      raw: A,
    };
  }

  upload() { if (this.dirty) { this.tex.needsUpdate = true; this.tex2.needsUpdate = true; this.tex3.needsUpdate = true; this.dirty = false; } }
}
