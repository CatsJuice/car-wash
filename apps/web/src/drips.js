// Lather letting go of the car's lower edges. It does not rain off: a teat swells on the lip, sinks slowly
// while the thread behind it necks down to a couple of millimetres, then the bulb tears free as a teardrop
// and the thread breaks into a few beads. Some threads reach the floor before they snap.
import * as THREE from 'three';

const FLOOR = 0.012, G = 9.8;

export class FoamDrips {
  constructor(scene, max = 900) {
    this.max = max;
    this.cells = new Map();   // one hanging drip per spot on the lip
    this.free = [];           // drops in the air
    this.pos = new Float32Array(max * 3); this.par = new Float32Array(max * 4); this.col = new Float32Array(max * 3);
    const g = new THREE.InstancedBufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(new Float32Array([-1, 0, 0, 1, 0, 0, 1, 1, 0, -1, 1, 0]), 3));
    g.setIndex([0, 1, 2, 0, 2, 3]);
    const ia = (arr, n) => new THREE.InstancedBufferAttribute(arr, n).setUsage(THREE.DynamicDrawUsage);
    g.setAttribute('iPos', ia(this.pos, 3)); g.setAttribute('iPar', ia(this.par, 4)); g.setAttribute('iCol', ia(this.col, 3));
    g.instanceCount = 0;
    const mat = new THREE.ShaderMaterial({
      transparent: true, depthWrite: false, side: THREE.DoubleSide,
      // iPos: top of the drip. iPar: total height, bulb radius, half-width at the root, half-width of the thread.
      vertexShader: `attribute vec3 iPos; attribute vec4 iPar; attribute vec3 iCol;
        varying vec2 vP; varying vec4 vPar; varying vec3 vC;
        void main(){
          vec3 toCam = vec3(cameraPosition.x-iPos.x, 0., cameraPosition.z-iPos.z);
          float l = length(toCam); toCam = l>1e-4 ? toCam/l : vec3(0.,0.,1.);
          vec3 right = vec3(toCam.z, 0., -toCam.x);
          float hw = max(iPar.y, iPar.z)*1.2 + 0.0006;
          vP = vec2(position.x*hw, position.y*iPar.x); vPar = iPar; vC = iCol;
          gl_Position = projectionMatrix*viewMatrix*vec4(iPos + right*vP.x - vec3(0.,vP.y,0.), 1.);
        }`,
      fragmentShader: `varying vec2 vP; varying vec4 vPar; varying vec3 vC;
        void main(){
          float H = vPar.x, R = vPar.y, d = vP.y, b = H - vP.y;
          // the thread: flared where it leaves the lip, necking down towards the bulb
          float L = max(0., H - 2.*R);
          float nk = 1.-smoothstep(0., clamp(max(L*0.45, vPar.z*1.7), 0.003, 0.05), d);
          float neck = mix(vPar.w, vPar.z, nk*nk*nk) * step(d, L + R);   // a short concave flare, then thread
          // the bulb: round underneath, drawn out to a point above
          float cy = b - R;
          float wb = cy < 0. ? sqrt(max(0., R*R - cy*cy)) : R*pow(max(0., 1.-cy/(2.6*R)), 1.6);
          float hw = max(neck, wb);
          float e = abs(vP.x)/max(hw, 1e-5);
          float aa = clamp(fwidth(e)*1.5, 0.02, 0.6);
          float a = 1.-smoothstep(1.-aa, 1., e);
          if(a < 0.01) discard;
          float round_ = sqrt(max(0., 1.-e*e));
          float lit = (0.6 + 0.4*round_ + 0.06*vP.x/max(hw,1e-5)) * 0.62;   // rolls off to the sides; as dim as the lather under the sills
          gl_FragColor = vec4(vC*lit, a);
        }`,
    });
    this.mesh = new THREE.Mesh(g, mat); this.mesh.frustumCulled = false; this.mesh.renderOrder = 9;
    scene.add(this.mesh);
  }

  clear() { this.cells.clear(); this.free.length = 0; this.mesh.geometry.instanceCount = 0; }

  // lather arriving at a spot on the lower edge. grime 0..1 tints it.
  // anchor(p) gives the height the drip hangs from, or null if this spot is out of sight.
  // Returns false when the lather should simply go to the floor.
  feed(p, amount, grime, anchor) {
    const key = Math.round(p.x / 0.045) + ',' + Math.round(p.z / 0.045);
    let c = this.cells.get(key);
    if (!c) {
      const y = anchor ? anchor(p) : p.y;
      this.cells.set(key, c = { x: p.x, y: y ?? 0, z: p.z, hidden: y === null, lobe: 0, acc: 0, on: false, wait: Math.random() * 1.5, grime: 0 });
    }
    if (c.hidden) return false;
    c.acc = Math.min(700, c.acc + amount); c.grime += (grime - c.grime) * 0.2;
    c.lobe = Math.min(1, c.lobe + amount / 90);   // the bead on the lip swells as lather arrives
    return true;
  }

  update(dt, onLand) {
    const free = this.free;
    for (const c of this.cells.values()) {
      if (c.hidden) continue;
      c.lobe = Math.max(0, c.lobe - dt / 40);
      if (!c.on) {
        c.wait -= dt;
        if (c.acc < 90 || c.wait > 0) continue;
        // a new teat starts to swell
        const big = Math.min(1, c.acc / 380);
        c.on = true; c.age = 0; c.L = 0; c.v = 0; c.base = 0.004 + 0.012 * c.lobe; c.mass = Math.min(c.acc, 260); c.acc -= c.mass;
        c.R = 0.003 + 0.0045 * big * (0.5 + 0.5 * Math.random()) + Math.random() * 0.001;
        c.hold = 0.5 + Math.random() * 1.6;
        c.Lmax = Math.random() < 0.6 ? 0.025 + Math.random() * 0.1 : 0.14 + Math.random() * 0.5;
        c.snap = 0;
        continue;
      }
      c.age += dt;
      if (c.snap > 0) {   // the thread left behind thins and lets go
        c.snap -= dt; if (c.snap <= 0) { c.on = false; c.wait = 0.4 + Math.random() * 1.8; }
        continue;
      }
      if (c.age > c.hold) {
        // thick lather sinks slowly at first; the longer the thread, the less it holds the bulb back
        c.v = Math.min(2.6, c.v + Math.min(G, 0.12 + 7 * c.L) * dt);
        c.L += c.v * dt;
      } else c.L = 0.004 * (c.age / c.hold);
      const bottom = c.y - c.base - c.L - 2 * c.R;
      if (bottom <= FLOOR) {             // reached the floor still attached: a string from lip to puddle
        onLand(c.x, c.z, c.mass, c.v, c.grime);
        c.snap = 0.18 + Math.random() * 0.25; c.L = c.y - c.base - FLOOR - 2 * c.R;
      } else if (c.L >= c.Lmax) {         // the bulb tears off, the thread breaks into beads
        free.push({ x: c.x, y: bottom + 2 * c.R, z: c.z, v: c.v, R: c.R, tail: Math.min(c.L * 0.35, 0.03), mass: c.mass, grime: c.grime });
        const n = c.L > 0.06 ? 1 + ((Math.random() * 3) | 0) : 0;
        for (let k = 0; k < n; k++) {
          const f = (k + 0.5 + Math.random() * 0.4) / (n + 0.5);
          free.push({ x: c.x, y: c.y - c.base - c.L * f, z: c.z, v: c.v * f, R: c.R * (0.22 + Math.random() * 0.2), tail: 0.004, mass: 0, grime: c.grime });
        }
        c.on = false; c.wait = 0.5 + Math.random() * 2.2;
      }
    }
    for (let k = free.length - 1; k >= 0; k--) {
      const d = free[k];
      d.v += G * dt; d.y -= d.v * dt;
      d.tail = Math.max(0.002, d.tail - dt * 0.05);   // the tail is drawn back into the drop
      if (d.y - 2 * d.R <= FLOOR) { if (d.mass > 0) onLand(d.x, d.z, d.mass, d.v, d.grime); free[k] = free[free.length - 1]; free.pop(); }
    }
    // write the instances
    const { pos, par, col, max } = this; let n = 0;
    const put = (x, y, z, H, R, root, tip, grime) => {
      if (n >= max) return;
      pos[n * 3] = x; pos[n * 3 + 1] = y; pos[n * 3 + 2] = z;
      par[n * 4] = H; par[n * 4 + 1] = R; par[n * 4 + 2] = root; par[n * 4 + 3] = tip;
      const g = 1 - grime * 0.45; col[n * 3] = 0.93 * g; col[n * 3 + 1] = 0.915 * g; col[n * 3 + 2] = 0.89 * g * g; n++;
    };
    for (const c of this.cells.values()) {
      if (c.hidden || c.lobe < 0.03) continue;
      // every fed spot on the lip carries a lobe of lather, part of the coat above it; drips grow out of that
      const root = 0.004 + 0.011 * c.lobe, lobeLen = 0.004 + 0.012 * c.lobe;
      if (!c.on) { const r = 0.0012 + 0.002 * c.lobe; put(c.x, c.y + 0.006, c.z, lobeLen + 2 * r + 0.006, r, root, r * 0.9, c.grime); continue; }
      if (c.snap > 0) { const t = Math.min(1, c.snap / 0.3); put(c.x, c.y + 0.006, c.z, c.base + c.L + 0.006, 0.0005, root, c.R * 0.18 * t, c.grime); continue; }
      const grow = Math.min(1, c.age / (c.hold * 0.7)), R = c.R * (0.35 + 0.65 * grow);
      const tip = R * Math.max(0.2, 0.55 / (1 + c.L * 22));
      put(c.x, c.y + 0.006, c.z, c.base + c.L + 2 * R + 0.006, R, root, tip, c.grime);
    }
    for (const d of free) put(d.x, d.y + 1.6 * d.R + d.tail, d.z, 3.6 * d.R + d.tail, d.R, d.R * 0.1, d.R * 0.1, d.grime);
    const g = this.mesh.geometry; g.instanceCount = n;
    g.attributes.iPos.needsUpdate = true; g.attributes.iPar.needsUpdate = true; g.attributes.iCol.needsUpdate = true;
  }
}
