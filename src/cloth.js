// A drying towel that behaves like cloth: a small verlet grid that lies on the paint, follows the panel's curves,
// hangs over edges and dangles from the hand when lifted off the car.
import * as THREE from 'three';

function plushTexture(s = 256) {
  const cv = document.createElement('canvas'); cv.width = cv.height = s; const g = cv.getContext('2d');
  g.fillStyle = '#6f7780'; g.fillRect(0, 0, s, s);
  const sp = ['#9aa2ab', '#4f555c', '#b3bac1', '#7d858e'];
  for (let i = 0; i < 14000; i++) { g.fillStyle = sp[i % 4]; g.globalAlpha = 0.18 + Math.random() * 0.4; g.beginPath(); g.arc(Math.random() * s, Math.random() * s, 0.5 + Math.random() * 1.4, 0, 7); g.fill(); }
  const t = new THREE.CanvasTexture(cv); t.wrapS = t.wrapT = THREE.RepeatWrapping; t.colorSpace = THREE.SRGBColorSpace; return t;
}
let plush = null;

const _a = new THREE.Vector3(), _b = new THREE.Vector3(), _c = new THREE.Vector3(), _d = new THREE.Vector3();
const _inv = new THREE.Matrix4();

export class Towel {
  constructor(w = 0.6, d = 0.4, nx = 22, nz = 15) {
    this.w = w; this.d = d; this.nx = nx; this.nz = nz;
    const n = nx * nz;
    this.rest = new Float32Array(n * 2);      // where each node sits on the flat towel (local x, z)
    this.p = new Float32Array(n * 3); this.q = new Float32Array(n * 3);   // current / previous positions (world)
    this.hitP = new Float32Array(n * 3); this.hitN = new Float32Array(n * 3); this.hit = new Uint8Array(n);
    for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) {
      const k = j * nx + i; this.rest[k * 2] = (i / (nx - 1) - 0.5) * w; this.rest[k * 2 + 1] = (j / (nz - 1) - 0.5) * d;
    }
    // springs: neighbours, diagonals and every second node (the last keeps the towel from creasing into a rag)
    const L = []; const add = (a, b) => L.push(a, b, Math.hypot(this.rest[a * 2] - this.rest[b * 2], this.rest[a * 2 + 1] - this.rest[b * 2 + 1]));
    for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) {
      const k = j * nx + i;
      if (i + 1 < nx) add(k, k + 1); if (j + 1 < nz) add(k, k + nx);
      if (i + 1 < nx && j + 1 < nz) { add(k, k + nx + 1); add(k + 1, k + nx); }
      if (i + 2 < nx) add(k, k + 2); if (j + 2 < nz) add(k, k + 2 * nx);
    }
    this.links = new Float32Array(L);
    // a towel is never laid perfectly flat: soft folds across it, a lifted hem, and the palm only grips the middle
    this.fold = new Float32Array(n); this.grip = new Float32Array(n);
    const ph = Array.from({ length: 6 }, () => Math.random() * 6.3), dirs = Array.from({ length: 3 }, () => Math.random() * 3.14);
    for (let k = 0; k < n; k++) {
      const x = this.rest[k * 2], z = this.rest[k * 2 + 1], r = Math.hypot(x / w * 2, z / d * 2);
      let f = 0;
      for (let m = 0; m < 3; m++) { const u = x * Math.cos(dirs[m]) + z * Math.sin(dirs[m]); f += Math.sin(u * (9 + m * 5) + ph[m]) * (0.5 + 0.5 * Math.sin(u * 3 + ph[m + 3])); }
      const ex = Math.min(x + w / 2, w / 2 - x), ez = Math.min(z + d / 2, d / 2 - z), e = Math.min(ex, ez);
      this.fold[k] = Math.max(0, f) * 0.006 * Math.min(1, r * 1.6) + Math.max(0, 0.03 - e) / 0.03 * 0.005;
      const t = Math.min(1, Math.max(0, (Math.hypot(x, z) - 0.07) / 0.22));
      this.grip[k] = 0.4 - 0.37 * t * t * (3 - 2 * t);
    }
    this.ready = false;

    // mesh: the grid itself, with a darker binding round the edge in vertex colours
    const geo = new THREE.PlaneGeometry(w, d, nx - 1, nz - 1);
    const col = new Float32Array(n * 3);
    for (let j = 0; j < nz; j++) for (let i = 0; i < nx; i++) {
      const k = j * nx + i, edge = i === 0 || j === 0 || i === nx - 1 || j === nz - 1;
      const c = edge ? [1.25, 0.62, 0.22] : [1, 1, 1]; col.set(c, k * 3);
    }
    geo.setAttribute('color', new THREE.BufferAttribute(col, 3));
    // PlaneGeometry runs rows top to bottom; flip so vertex k matches node k
    const uv = geo.attributes.uv; for (let k = 0; k < n; k++) uv.setY(k, 1 - uv.getY(k));
    plush ??= plushTexture();
    const tx = plush.clone(); tx.needsUpdate = true; tx.repeat.set(w * 14, d * 14);
    this.mesh = new THREE.Mesh(geo, new THREE.MeshPhysicalMaterial({ map: tx, bumpMap: tx, bumpScale: 6, roughness: 1, vertexColors: true, side: THREE.DoubleSide, sheen: 1, sheenRoughness: 0.55, sheenColor: new THREE.Color(0xc8d0d8) }));
    this.mesh.frustumCulled = false;
    this.group = new THREE.Group(); this.group.add(this.mesh);
    this.group.userData.cloth = this;
  }

  // centre: where the hand is; x/y/z: the towel's frame there (y off the surface, z towards the holder);
  // onCar: whether the hand is pressing it on the paint; cast(origin, dir, far) -> hit or null
  update(dt, centre, x, y, z, onCar, cast) {
    const { nx, nz, rest, p, q } = this, n = nx * nz;
    const target = (k, out) => out.copy(centre).addScaledVector(x, rest[k * 2]).addScaledVector(z, rest[k * 2 + 1]);
    // first use, or the hand jumped across the car: lay it out fresh
    if (!this.ready || _a.set(p[0], p[1], p[2]).distanceTo(centre) > 1.2) {
      for (let k = 0; k < n; k++) { target(k, _a).addScaledVector(y, 0.01); _a.toArray(p, k * 3); _a.toArray(q, k * 3); }
      this.ready = true;
    }
    // where the paint is under each node of the flat towel: cast down through the towel's own plane
    // (the paint barely moves under it between frames, so look only every other frame)
    this.tick = (this.tick || 0) + 1;
    if (onCar && (this.tick % 2 === 0 || !this.wasOn)) {
      for (let k = 0; k < n; k++) {
        target(k, _a).addScaledVector(y, 0.22);
        const h = cast(_a, _b.copy(y).negate(), 0.5);
        if (h) { h.point.toArray(this.hitP, k * 3); _c.copy(h.face.normal).transformDirection(h.object.matrixWorld); if (_c.dot(y) < 0) _c.negate(); _c.toArray(this.hitN, k * 3); }
        this.hit[k] = h ? 1 : 0;
      }
    } else if (!onCar) this.hit.fill(0);
    this.wasOn = onCar;

    // verlet: gravity, a little air drag; nodes on the paint drag along with it (friction)
    const step = Math.min(dt, 1 / 30), g = -9.8 * step * step;
    for (let k = 0; k < n; k++) {
      const i = k * 3, on = this.hit[k];
      const damp = on ? 0.6 : 0.985;
      const vx = (p[i] - q[i]) * damp, vy = (p[i + 1] - q[i + 1]) * damp, vz = (p[i + 2] - q[i + 2]) * damp;
      q[i] = p[i]; q[i + 1] = p[i + 1]; q[i + 2] = p[i + 2];
      p[i] += vx; p[i + 1] += vy + g; p[i + 2] += vz;
      if (on) {
        // laid on the paint, a node is pulled towards where the hand is spreading it
        target(k, _a); const pull = this.grip[k];
        _b.fromArray(this.hitP, k * 3); _c.fromArray(this.hitN, k * 3);
        _a.sub(_b); _a.addScaledVector(_c, -_a.dot(_c)); _a.add(_b).addScaledVector(_c, 0.009 + this.fold[k]);   // the spread point, on the surface
        p[i] += (_a.x - p[i]) * pull; p[i + 1] += (_a.y - p[i + 1]) * pull; p[i + 2] += (_a.z - p[i + 2]) * pull;
      }
    }
    // the palm: the middle of the towel is where the hand holds it
    const pinR = onCar ? 0.11 : 0.04;
    for (let it = 0; it < 6; it++) {
      const Lk = this.links;
      for (let s = 0; s < Lk.length; s += 3) {
        const a = Lk[s] * 3, b = Lk[s + 1] * 3, r = Lk[s + 2];
        const dx = p[b] - p[a], dy = p[b + 1] - p[a + 1], dz = p[b + 2] - p[a + 2];
        const l = Math.sqrt(dx * dx + dy * dy + dz * dz) || 1e-6;
        // cloth stretches very little but folds freely
        if (l < r * 0.92 && Lk[s + 2] > 0) { if (l > r * 0.5) continue; }
        const f = (l - r) / l * 0.5;
        p[a] += dx * f; p[a + 1] += dy * f; p[a + 2] += dz * f;
        p[b] -= dx * f; p[b + 1] -= dy * f; p[b + 2] -= dz * f;
      }
      for (let k = 0; k < n; k++) {
        const i = k * 3, lx = rest[k * 2], lz = rest[k * 2 + 1];
        if (lx * lx + lz * lz < pinR * pinR) {
          target(k, _a); if (onCar && this.hit[k]) { _b.fromArray(this.hitP, i); _a.copy(_b); }
          _a.addScaledVector(onCar && this.hit[k] ? _c.fromArray(this.hitN, i) : y, 0.009);
          p[i] = _a.x; p[i + 1] = _a.y; p[i + 2] = _a.z;
        }
        // stay on the outside of the paint, and above the floor
        if (this.hit[k]) {
          _b.fromArray(this.hitP, i); _c.fromArray(this.hitN, i);
          _a.set(p[i], p[i + 1], p[i + 2]).sub(_b); const dn = _a.dot(_c);
          const lo = 0.008 + this.fold[k] * 0.5;
          if (dn < lo) { p[i] += _c.x * (lo - dn); p[i + 1] += _c.y * (lo - dn); p[i + 2] += _c.z * (lo - dn); }
        }
        if (p[i + 1] < 0.008) p[i + 1] = 0.008;
      }
    }

    // into the mesh, in the group's space
    this.group.updateWorldMatrix(true, false); _inv.copy(this.group.matrixWorld).invert();
    const pos = this.mesh.geometry.attributes.position;
    for (let k = 0; k < n; k++) { _d.fromArray(p, k * 3).applyMatrix4(_inv); pos.setXYZ(k, _d.x, _d.y, _d.z); }
    pos.needsUpdate = true; this.mesh.geometry.computeVertexNormals();
  }
}

export function makeTowelCloth() { return new Towel().group; }
