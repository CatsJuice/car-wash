import * as THREE from 'three';

// Pooled, instanced camera-facing quads. Each one can be stretched along its velocity (water streaks)
// or left round and soft (mist, foam). One draw call for every spray effect in the game.
export class Particles {
  constructor(scene, max = 14000) {
    this.max = max; this.cursor = 0;
    this.pos = new Float32Array(max * 3); this.vel = new Float32Array(max * 3); this.col = new Float32Array(max * 4);
    this.par = new Float32Array(max * 3);   // size, stretch (seconds of motion blur), softness
    this.life = new Float32Array(max); this.ttl = new Float32Array(max);
    this.grav = new Float32Array(max); this.drag = new Float32Array(max); this.grow = new Float32Array(max); this.a0 = new Float32Array(max);
    const g = new THREE.InstancedBufferGeometry();
    g.setAttribute('position', new THREE.BufferAttribute(new Float32Array([-1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0]), 3));
    g.setIndex([0, 1, 2, 0, 2, 3]);
    const ia = (arr, n) => new THREE.InstancedBufferAttribute(arr, n).setUsage(THREE.DynamicDrawUsage);
    g.setAttribute('iPos', ia(this.pos, 3)); g.setAttribute('iVel', ia(this.vel, 3)); g.setAttribute('iCol', ia(this.col, 4)); g.setAttribute('iPar', ia(this.par, 3));
    g.instanceCount = max;
    const mat = new THREE.ShaderMaterial({
      transparent: true, depthWrite: false, side: THREE.DoubleSide,
      vertexShader: `attribute vec3 iPos; attribute vec3 iVel; attribute vec4 iCol; attribute vec3 iPar;
        varying vec4 vC; varying vec2 vUv; varying float vSoft;
        void main(){
          vC=iCol; vUv=position.xy; vSoft=iPar.z;
          vec4 mv = viewMatrix*vec4(iPos,1.);
          vec3 vv = (viewMatrix*vec4(iVel,0.)).xyz;
          float sp = length(vv.xy);
          vec2 dir = sp>1e-3 ? vv.xy/sp : vec2(0.,1.);
          float len = iPar.x + iPar.y*sp;
          mv.xy += dir*position.y*len + vec2(-dir.y,dir.x)*position.x*iPar.x;
          gl_Position = projectionMatrix*mv;
        }`,
      fragmentShader: `varying vec4 vC; varying vec2 vUv; varying float vSoft;
        void main(){ float r=dot(vUv,vUv); if(r>1.) discard;
          float a = mix(1.-smoothstep(0.55,1.,r),(1.-r)*(1.-r), vSoft);
          gl_FragColor = vec4(vC.rgb*(0.9+0.2*vUv.y), vC.a*a); }`,
    });
    this.mesh = new THREE.Mesh(g, mat); this.mesh.frustumCulled = false; this.mesh.renderOrder = 10;
    scene.add(this.mesh);
  }

  // o: r g b a size life, optional stretch soft gravity drag grow
  emit(p, v, o) {
    const i = this.cursor; this.cursor = (this.cursor + 1) % this.max;
    this.pos[i * 3] = p.x; this.pos[i * 3 + 1] = p.y; this.pos[i * 3 + 2] = p.z;
    this.vel[i * 3] = v.x; this.vel[i * 3 + 1] = v.y; this.vel[i * 3 + 2] = v.z;
    this.col[i * 4] = o.r; this.col[i * 4 + 1] = o.g; this.col[i * 4 + 2] = o.b; this.col[i * 4 + 3] = o.a; this.a0[i] = o.a;
    this.par[i * 3] = o.size; this.par[i * 3 + 1] = o.stretch ?? 0; this.par[i * 3 + 2] = o.soft ?? 0;
    this.life[i] = this.ttl[i] = o.life; this.grav[i] = o.gravity ?? 9.8; this.drag[i] = o.drag ?? 0; this.grow[i] = o.grow ?? 0;
  }

  update(dt) {
    const { pos, vel, life, ttl, col, par } = this;
    for (let i = 0; i < this.max; i++) {
      if (life[i] <= 0) continue;
      life[i] -= dt;
      const k = Math.max(0, 1 - this.drag[i] * dt);
      vel[i * 3] *= k; vel[i * 3 + 2] *= k; vel[i * 3 + 1] = vel[i * 3 + 1] * k - this.grav[i] * dt;
      pos[i * 3] += vel[i * 3] * dt; pos[i * 3 + 1] += vel[i * 3 + 1] * dt; pos[i * 3 + 2] += vel[i * 3 + 2] * dt;
      if (pos[i * 3 + 1] < 0.008) life[i] = 0;   // nothing skitters along the floor
      if (life[i] <= 0) { col[i * 4 + 3] = 0; par[i * 3] = 0; continue; }
      par[i * 3] += this.grow[i] * dt;
      const t = life[i] / ttl[i];
      col[i * 4 + 3] = this.a0[i] * Math.min(1, t * 3.5) * Math.min(1, (1 - t) * 12 + 0.6);
    }
    const a = this.mesh.geometry.attributes;
    a.iPos.needsUpdate = true; a.iVel.needsUpdate = true; a.iCol.needsUpdate = true; a.iPar.needsUpdate = true;
  }
}
