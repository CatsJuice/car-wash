// What ends up on the ground: a 2D map of red runoff (R), foam (G) and water (B) drawn into the floor material.
import * as THREE from 'three';

const W = 6.4, L = 8.4, RES = 0.025;

export class FloorFluid {
  constructor() {
    this.nx = Math.round(W / RES); this.nz = Math.round(L / RES);
    const buf = new ArrayBuffer(this.nx * this.nz * 4);
    this.data = new Uint8ClampedArray(buf);
    this.tex = new THREE.DataTexture(new Uint8Array(buf), this.nx, this.nz, THREE.RGBAFormat);
    this.tex.minFilter = this.tex.magFilter = THREE.LinearFilter; this.tex.needsUpdate = true;
    this.uniforms = { uFloor: { value: this.tex }, uFloorMin: { value: new THREE.Vector2(-W / 2, -L / 2) }, uFloorInv: { value: new THREE.Vector2(1 / W, 1 / L) }, uTime: { value: 0 } };
    this.dirty = false; this.clock = 0; this.row = 0; this.box = { x0: 1e9, x1: -1, z0: 1e9, z1: -1 };
  }

  reset() { this.data.fill(0); this.dirty = true; this.box = { x0: 1e9, x1: -1, z0: 1e9, z1: -1 }; }

  // ch: 0 red runoff, 1 foam, 2 water. rad in texels.
  deposit(x, z, ch, amount, rad = 1) {
    const cx = Math.floor((x + W / 2) / RES), cz = Math.floor((z + L / 2) / RES), D = this.data;
    for (let dz = -rad; dz <= rad; dz++) for (let dx = -rad; dx <= rad; dx++) {
      const X = cx + dx, Z = cz + dz; if (X < 0 || Z < 0 || X >= this.nx || Z >= this.nz) continue;
      const f = 1 - (dx * dx + dz * dz) / (rad * rad + 1); if (f <= 0) continue;
      const i = (X + Z * this.nx) * 4;
      D[i + ch] += amount * f;
      if (ch === 2) { D[i + 1] -= amount * f * 0.5; D[i] -= amount * f * 0.25; }   // water rinses the floor too
    }
    const b = this.box; b.x0 = Math.min(b.x0, cx - rad); b.x1 = Math.max(b.x1, cx + rad); b.z0 = Math.min(b.z0, cz - rad); b.z1 = Math.max(b.z1, cz + rad);
    this.dirty = true;
  }

  // fluids sink through the grating: foam collapses, puddles shrink to a damp patch
  update(dt) {
    this.clock += dt;
    if (this.clock > 0.1) {
      this.clock = 0;
      const D = this.data, rows = Math.ceil(this.nz / 12);
      for (let n = 0; n < rows; n++) {
        const z = this.row; this.row = (this.row + 1) % this.nz;
        for (let x = 0, i = z * this.nx * 4; x < this.nx; x++, i += 4) {
          if (D[i + 1]) D[i + 1] -= D[i + 1] > 120 ? 4 : 2;
          if (D[i + 2] > 70) D[i + 2] -= 3;
          if (D[i] && D[i + 2] < 90) D[i] -= 1;
        }
      }
      this.spread();
      this.dirty = true;
    }
    if (this.dirty) { this.tex.needsUpdate = true; this.dirty = false; }
  }

  // puddles creep outwards: a cell that holds more than its neighbour hands some over
  spread() {
    const D = this.data, nx = this.nx, nz = this.nz, b = this.box;
    if (b.x1 < b.x0) return;
    const x0 = Math.max(1, b.x0 - 1), x1 = Math.min(nx - 2, b.x1 + 1), z0 = Math.max(1, b.z0 - 1), z1 = Math.min(nz - 2, b.z1 + 1);
    const off = [4, -4, nx * 4, -nx * 4];
    for (let z = z0; z <= z1; z++) for (let x = x0; x <= x1; x++) {
      const i = (x + z * nx) * 4;
      for (let ch = 0; ch < 3; ch++) {
        const v = D[i + ch]; if (v < (ch === 1 ? 110 : 60)) continue;
        const j = i + off[(Math.random() * 4) | 0], d = v - D[j + ch];
        if (d < 24) continue;
        const m = d * (ch === 1 ? 0.12 : 0.3);
        D[i + ch] = v - m; D[j + ch] += m * 0.96;
      }
    }
    b.x0 = x0; b.x1 = x1; b.z0 = z0; b.z1 = z1;
  }

  patch(material) {
    material.onBeforeCompile = (shader) => {
      Object.assign(shader.uniforms, this.uniforms);
      shader.vertexShader = shader.vertexShader
        .replace('#include <common>', '#include <common>\nvarying vec2 vFloorXZ;')
        .replace('#include <project_vertex>', '#include <project_vertex>\nvFloorXZ = (modelMatrix*vec4(transformed,1.)).xz;');
      shader.fragmentShader = shader.fragmentShader
        .replace('#include <common>', `#include <common>
          uniform sampler2D uFloor; uniform vec2 uFloorMin; uniform vec2 uFloorInv; uniform float uTime; varying vec2 vFloorXZ;
          float fh(vec2 p){ vec3 q=fract(vec3(p.xyx)*.1031); q+=dot(q,q.yzx+33.33); return fract((q.x+q.y)*q.z); }
          float fn(vec2 p){ vec2 i=floor(p), f=fract(p); f=f*f*(3.-2.*f); return mix(mix(fh(i),fh(i+vec2(1,0)),f.x), mix(fh(i+vec2(0,1)),fh(i+vec2(1,1)),f.x), f.y); }`)
        .replace('#include <map_fragment>', `#include <map_fragment>
          vec2 fuv = (vFloorXZ-uFloorMin)*uFloorInv;
          vec4 ff = (fuv.x<0.||fuv.y<0.||fuv.x>1.||fuv.y>1.) ? vec4(0.) : texture2D(uFloor, fuv);
          float fN = fn(vFloorXZ*26.)*.6 + fn(vFloorXZ*71.)*.4, fN2 = fn(vFloorXZ*140.+7.);
          // liquid sits on the bars of the grating and drains through the holes
          float fBar = smoothstep(0.012, 0.03, dot(diffuseColor.rgb, vec3(0.333)));
          float fSpl = fn(vFloorXZ*190.+3.)*.55 + fN*.45;          // breaks thin deposits into separate drops
          // thin it is spatters sitting on the bars; once it pools it is one smooth white sheet that bridges the holes
          float fPool = smoothstep(0.35,0.8, ff.g);
          float fFoam = smoothstep(0.3,0.75, ff.g*1.5 + (fN-0.5)*0.9*(1.-0.7*fPool) + (fSpl-0.5)*0.6*(1.-fPool)) * mix(0.3+0.7*fBar, 1., fPool) * step(0.01, ff.g);
          float fWet = smoothstep(0.04,0.5, ff.b*(0.8+0.5*fN));
          float fRed = smoothstep(0.34,0.62, ff.r*1.5 + fSpl*0.42 - 0.08) * step(0.012, ff.r);
          float fRedDeep = smoothstep(0.25,0.85, ff.r*(0.8+0.5*fN2));`)
        .replace('#include <color_fragment>', `#include <color_fragment>
          diffuseColor.rgb *= 1.-0.45*fWet;
          vec3 fStain = mix(vec3(0.115,0.012,0.008), vec3(0.03,0.0,0.002), fRedDeep);
          fStain = mix(fStain, vec3(0.13,0.045,0.012), fN2*fN2*0.5*(1.-fRedDeep));    // rusty brown where it is thin
          diffuseColor.rgb = mix(diffuseColor.rgb, fStain, fRed*(0.35+0.6*fBar)*(0.55+0.45*fRedDeep));
          diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.95,0.94,0.92)*mix(0.68+0.2*fN2*fN+0.14*fN, 0.86+0.06*fN, fPool), fFoam*0.95);`)
        .replace('#include <roughnessmap_fragment>', `#include <roughnessmap_fragment>
          roughnessFactor = mix(roughnessFactor, 0.06, max(fWet, fRed)*0.95);
          roughnessFactor = mix(roughnessFactor, 0.6, fFoam);`);
    };
    material.needsUpdate = true;
  }
}
