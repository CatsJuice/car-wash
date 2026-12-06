// Water beads that the air gun has knocked loose. Each one is a real object glued to the body: the air shoves
// it along the paint, it follows the curvature of the panel, and it only goes away when it runs off an edge
// or drops into a panel gap. A bead that comes to rest soaks back into the wash state where it stopped.
import * as THREE from 'three';

const _m = new THREE.Matrix4(), _x = new THREE.Vector3(), _y = new THREE.Vector3(), _z = new THREE.Vector3();
const _p = new THREE.Vector3(), _d = new THREE.Vector3(), _a = new THREE.Vector3(), _o = new THREE.Vector3();

export class Beads {
  constructor(scene, collider, { max = 2200, onLeave, onSettle } = {}) {
    this.max = max; this.collider = collider; this.onLeave = onLeave; this.onSettle = onSettle;
    this.pos = new Float32Array(max * 3); this.nor = new Float32Array(max * 3); this.vel = new Float32Array(max * 3);
    this.size = new Float32Array(max); this.idle = new Float32Array(max); this.alive = new Uint8Array(max);
    this.count = 0; this.cursor = 0;
    this.ray = new THREE.Raycaster(); this.ray.firstHitOnly = true;
    // same look as the beads the paint shader draws: a clear dome that only darkens the paint a touch and
    // carries sharp reflections - so no body colour of its own, just highlights laid over what is behind it
    const mat = new THREE.MeshStandardMaterial({ color: 0x000000, roughness: 0.03, metalness: 0, transparent: true, opacity: 0.22, premultipliedAlpha: true, envMapIntensity: 1.5, depthWrite: false });
    mat.onBeforeCompile = (sh) => { sh.fragmentShader = sh.fragmentShader.replace('#include <premultiplied_alpha_fragment>', ''); };
    this.mesh = new THREE.InstancedMesh(new THREE.SphereGeometry(1, 10, 7), mat, max);
    this.mesh.frustumCulled = false; this.mesh.count = 0; this.mesh.renderOrder = 5;
    this.mesh.instanceMatrix.setUsage(THREE.DynamicDrawUsage);
    scene.add(this.mesh);
  }

  clear() { this.alive.fill(0); this.count = 0; this.mesh.count = 0; }

  spawn(p, n, size) {
    let i = -1;
    for (let k = 0; k < this.max; k++) { const j = (this.cursor + k) % this.max; if (!this.alive[j]) { i = j; break; } }
    if (i < 0) return false;
    this.cursor = (i + 1) % this.max;
    this.pos[i * 3] = p.x; this.pos[i * 3 + 1] = p.y; this.pos[i * 3 + 2] = p.z;
    this.nor[i * 3] = n.x; this.nor[i * 3 + 1] = n.y; this.nor[i * 3 + 2] = n.z;
    this.vel[i * 3] = this.vel[i * 3 + 1] = this.vel[i * 3 + 2] = 0;
    this.size[i] = size; this.idle[i] = 0; this.alive[i] = 1; this.count++;
    return true;
  }

  // airs: null, or a list of { aim, dir, radius } - where each air gun lands, which way it runs along the panel, how far it reaches
  update(dt, airs) {
    const { pos, nor, vel, size, idle, alive } = this;
    let drawn = 0;
    for (let i = 0; i < this.max; i++) {
      if (!alive[i]) continue;
      const j = i * 3;
      _p.set(pos[j], pos[j + 1], pos[j + 2]); _y.set(nor[j], nor[j + 1], nor[j + 2]); _d.set(vel[j], vel[j + 1], vel[j + 2]);
      // forces, all taken along the surface
      _a.set(0, 0, 0);
      if (airs) for (const air of airs) {
        _o.copy(_p).sub(air.aim); const dist = _o.length();
        if (dist < air.radius) {
          const k = 1 - dist / air.radius;
          if (dist > 1e-4) _o.multiplyScalar(0.7 / dist);          // air fans out from where it lands...
          _o.addScaledVector(air.dir, 1.0);                        // ...and mostly runs the way the gun is pointing
          _o.addScaledVector(_y, -_o.dot(_y));
          const l = _o.length(); if (l > 1e-4) _a.addScaledVector(_o, (20 * k * (0.35 + 0.65 * k)) / l);
        }
      }
      let sp = _d.length();
      if (sp > 0.03 || _a.lengthSq() > 0) { _a.y -= 6.5; _a.addScaledVector(_y, -_a.dot(_y)); }   // a rolling bead also runs downhill
      _d.addScaledVector(_a, dt).multiplyScalar(Math.exp(-5.5 * dt));
      _d.addScaledVector(_y, -_d.dot(_y));
      sp = _d.length();
      if (sp < 0.025) {
        _d.set(0, 0, 0);
        idle[i] += dt;
        if (idle[i] > 1.4 && !airs) { alive[i] = 0; this.count--; this.onSettle && this.onSettle(_p, size[i]); continue; }
      } else {
        idle[i] = 0;
        _p.addScaledVector(_d, dt);
        // stay glued to the body: look for the paint just under the new position
        _o.copy(_p).addScaledVector(_y, 0.03);
        this.ray.set(_o, _x.copy(_y).negate()); this.ray.far = 0.075;
        const h = this.ray.intersectObject(this.collider, false)[0];
        if (!h || h.distance > 0.052) {     // ran off an edge, or the surface fell away into a gap
          alive[i] = 0; this.count--; this.onLeave && this.onLeave(_p, _d, _y, !!h); continue;
        }
        _p.copy(h.point); _z.copy(h.face.normal); if (_z.dot(_y) < 0) _z.negate();
        _y.lerp(_z, 0.6).normalize();
      }
      pos[j] = _p.x; pos[j + 1] = _p.y; pos[j + 2] = _p.z; nor[j] = _y.x; nor[j + 1] = _y.y; nor[j + 2] = _y.z; vel[j] = _d.x; vel[j + 1] = _d.y; vel[j + 2] = _d.z;
      // a flattened dome, drawn out into a streak while it is moving
      if (sp > 1e-3) _x.copy(_d).multiplyScalar(1 / sp); else { _x.set(1, 0, 0); if (Math.abs(_y.x) > 0.9) _x.set(0, 0, 1); _x.addScaledVector(_y, -_x.dot(_y)).normalize(); }
      _z.crossVectors(_x, _y);
      const s = size[i], st = 1 + Math.min(0.9, sp * 0.5);
      _m.makeBasis(_x, _y, _z); _m.scale(_o.set(s * st, s * 0.55, s / Math.sqrt(st))); _m.setPosition(_p);
      this.mesh.setMatrixAt(drawn++, _m);
    }
    this.mesh.count = drawn;
    this.mesh.instanceMatrix.needsUpdate = true;
  }
}
