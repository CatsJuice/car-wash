// Loads a car into the wash bay. Any glTF / GLB car works: it is turned to run along Z with its nose at -Z,
// scaled to a believable size, set on the floor, and every part is sorted into body / glass / rim / tyre /
// interior so the wash layers know what they are dealing with. The local-only Zeekr pack keeps its own
// hand-tuned material rebuild.
import * as THREE from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';
import { DRACOLoader } from 'three/addons/loaders/DRACOLoader.js';
import { MeshoptDecoder } from 'three/addons/libs/meshopt_decoder.module.js';
import { computeBoundsTree, disposeBoundsTree, acceleratedRaycast } from 'three-mesh-bvh';
import { patchWash } from './washShader.js';

THREE.BufferGeometry.prototype.computeBoundsTree = computeBoundsTree;
THREE.BufferGeometry.prototype.disposeBoundsTree = disposeBoundsTree;
THREE.Mesh.prototype.raycast = acceleratedRaycast;

export const KIND = { BODY: 0, GLASS: 1, RIM: 2, TIRE: 3 };
const SKIP = -1;   // interior and hidden parts: drawn as they are, never washed, not part of the collider

const BASE = import.meta.env.BASE_URL;

function gltfLoader() {
  const l = new GLTFLoader();
  const draco = new DRACOLoader(); draco.setDecoderPath(BASE + 'draco/'); draco.setDecoderConfig({ type: 'wasm' });
  l.setDRACOLoader(draco);
  l.setMeshoptDecoder(MeshoptDecoder);
  return l;
}

// ---------------------------------------------------------------- placement
// Long axis along Z, nose towards -Z, a believable length, wheels on the floor, centred on the bay.
const box = new THREE.Box3(), _v = new THREE.Vector3();
function place(root, { nose, flip }) {
  root.updateMatrixWorld(true);
  box.setFromObject(root, true);
  let size = box.getSize(new THREE.Vector3());
  if (size.x > size.z) { root.rotation.y += Math.PI / 2; root.updateMatrixWorld(true); }
  // which end is the front: parts that call themselves front / head / hood, otherwise trust the file
  if (nose) {
    box.setFromObject(root, true); const c = box.getCenter(new THREE.Vector3());
    let s = 0, n = 0;
    root.traverse((o) => {
      if (!o.isMesh || !nose.test(chainName(o))) return;
      const b = new THREE.Box3().setFromObject(o); if (b.isEmpty()) return;
      s += b.getCenter(_v).z - c.z; n++;
    });
    if (n && s > 0) { root.rotation.y += Math.PI; root.updateMatrixWorld(true); }
  }
  if (flip) { root.rotation.y += Math.PI; root.updateMatrixWorld(true); }
  box.setFromObject(root, true); size = box.getSize(size);
  // files come in metres, centimetres or anything else; real cars are 3.5 - 5.5 m long
  const len = size.z;
  if (len < 3.2 || len > 5.6) { root.scale.multiplyScalar(THREE.MathUtils.clamp(len, 3.6, 5.2) / len); root.updateMatrixWorld(true); }
  box.setFromObject(root, true);
  const c = box.getCenter(new THREE.Vector3());
  root.position.add(new THREE.Vector3(-c.x, -box.min.y, -c.z));
  root.updateMatrixWorld(true);
}

const chainName = (o) => { let s = ''; for (let p = o; p; p = p.parent) s += ' ' + (p.name || ''); return s; };

// Sketchfab-style exports often bring their own ground plane or backdrop: flat and as wide as the whole scene
function dropGround(root) {
  root.updateMatrixWorld(true);
  const all = new THREE.Box3().setFromObject(root, true), S = all.getSize(new THREE.Vector3());
  const L = Math.max(S.x, S.z);
  root.traverse((o) => {
    if (!o.isMesh) return;
    const b = new THREE.Box3().setFromObject(o, true), s = b.getSize(_v);
    if (s.y < L * 0.012 && s.x > S.x * 0.9 && s.z > S.z * 0.9) o.visible = false;
  });
}

// ---------------------------------------------------------------- generic parts
// English names plus the pinyin ones Chinese pipelines use (neishi 内饰, luntai 轮胎, lungu 轮毂, shache 刹车, deng 灯)
const RX = {
  interior: /interior|seat|dash|steer|pedal|cockpit|cabin|floormat|carpet|gauge|speedo|neish|_INS(\s|$)|^car_door|内饰|座椅|方向盘/i,
  glass: /glass|window|windshield|windscreen|lens|boli|玻璃|车窗/i,
  tire: /tire|tyre|rubber|luntai|轮胎/i,
  wheel: /wheel|rim|hub|brake|disc|caliper|lungu|shache|轮毂|刹车/i,
  light: /light|lamp|signal|deng|灯/i,
  nose: /front|head|hood|bonnet|grill|bumper_?f|车头|前/i,
};

function classify(o, mat) {
  const chain = chainName(o), mn = mat.name || '';
  if (RX.interior.test(chain) || RX.interior.test(mn)) return SKIP;
  if (mat.transmission > 0 || RX.glass.test(mn) || (mat.transparent && mat.opacity < 0.96 && !mat.alphaTest)) return KIND.GLASS;
  if (RX.tire.test(mn) || RX.tire.test(o.name || '')) return KIND.TIRE;
  if (/_Tire_/.test(chain)) return KIND.RIM;
  if ((RX.wheel.test(chain) || RX.wheel.test(mn)) && !RX.light.test(mn) && !RX.light.test(o.name || '')) return KIND.RIM;
  return KIND.BODY;
}

// glass keeps no transmission pass: a tinted, glossy, see-through shell reads right under the wash layers
function glassFrom(mat) {
  const isLamp = RX.light.test(mat.name || '');
  return new THREE.MeshPhysicalMaterial({
    name: mat.name, color: isLamp ? 0x1b1d20 : 0x07090b, metalness: 0, roughness: 0.03,
    transparent: true, depthWrite: false, envMapIntensity: 1.3, side: THREE.DoubleSide,
    // keep the file's own tint where it has one (tinted privacy glass vs. clear lamp covers)
    opacity: mat.transparent && mat.opacity < 0.99 ? THREE.MathUtils.clamp(mat.opacity, 0.25, 0.9) : isLamp ? 0.28 : 0.72,
  });
}

function toPBR(mat) {
  if (mat.isMeshStandardMaterial) return mat.clone();
  const m = new THREE.MeshStandardMaterial({ name: mat.name, color: mat.color || 0x888888, map: mat.map || null, roughness: 0.5, metalness: 0.1 });
  if (mat.transparent) { m.transparent = true; m.opacity = mat.opacity; }
  return m;
}

// a wheel part has to look like one: low on the car and clear of the bumpers (badges often reuse wheel materials)
function plausibleWheel(o, all) {
  const b = new THREE.Box3().setFromObject(o, true), H = all.max.y - all.min.y, L = all.max.z - all.min.z;
  const c = b.getCenter(_v);
  return c.y < all.min.y + H * 0.38 && b.min.y < all.min.y + H * 0.2 && b.min.z > all.min.z + L * 0.03 && b.max.z < all.max.z - L * 0.03;
}

function dressGeneric(root, { hide = [] } = {}) {
  const cache = new Map();
  const meshes = [];
  root.updateMatrixWorld(true);
  const all = new THREE.Box3().setFromObject(root, true);
  root.traverse((o) => {
    if (!o.isMesh) return;
    if (!o.visible || hide.some((h) => chainName(o).includes(h))) { o.visible = false; return; }
    let wheelOk = null;
    const fix = (mat) => {
      let kind = classify(o, mat);
      if (kind === KIND.RIM || kind === KIND.TIRE) {
        if (wheelOk === null) wheelOk = plausibleWheel(o, all);
        if (!wheelOk) kind = KIND.BODY;
      }
      const key = mat.uuid + '|' + kind;
      if (!cache.has(key)) {
        let m;
        if (kind === SKIP) m = mat;
        else if (kind === KIND.GLASS) m = patchWash(glassFrom(mat), kind);
        else {
          m = toPBR(mat);
          if (kind === KIND.TIRE) { m.metalness = 0; m.roughness = Math.max(m.roughness, 0.75); }
          if (kind === KIND.BODY && m.isMeshPhysicalMaterial && m.clearcoat > 0) {
            m.clearcoatRoughness = Math.min(m.clearcoatRoughness, 0.05);
            // metal flake under a clearcoat should only shimmer; at full strength it reads as glitter
            if (m.normalMap) m.normalScale.multiplyScalar(0.4);
          }
          patchWash(m, kind);
        }
        m.userData.kind = kind;
        cache.set(key, m);
      }
      return cache.get(key);
    };
    o.material = Array.isArray(o.material) ? o.material.map(fix) : fix(o.material);
    const kind = (Array.isArray(o.material) ? o.material[0] : o.material).userData.kind;
    o.userData.kind = kind;
    o.castShadow = kind !== KIND.GLASS && kind >= 0;
    o.receiveShadow = false;
    if (kind === KIND.GLASS) o.renderOrder = 2;
    meshes.push(o);
  });
  return meshes;
}

// Wheel centres from the rim and tyre geometry, one cluster per corner. Cars without separable wheels get
// the usual proportions instead.
function findWheels(meshes, bounds) {
  const q = [0, 1, 2, 3].map(() => new THREE.Box3());
  let any = false;
  for (const m of meshes) {
    if (m.userData.kind !== KIND.TIRE && m.userData.kind !== KIND.RIM) continue;
    const p = m.geometry.attributes.position;
    const step = Math.max(1, Math.floor(p.count / 60000));
    for (let i = 0; i < p.count; i += step) {
      _v.fromBufferAttribute(p, i).applyMatrix4(m.matrixWorld);
      q[(_v.x > 0 ? 1 : 0) + (_v.z > 0 ? 2 : 0)].expandByPoint(_v); any = true;
    }
  }
  const S = bounds.getSize(new THREE.Vector3());
  const wheels = [];
  if (any) {
    for (const b of q) {
      if (b.isEmpty()) continue;
      const s = b.getSize(new THREE.Vector3());
      if (s.y < S.y * 0.12) continue;
      wheels.push({ center: b.getCenter(new THREE.Vector3()), radius: s.y / 2 });
    }
  }
  if (wheels.length >= 2) return wheels;
  const r = Math.min(0.38, S.y * 0.24), x = S.x / 2 - 0.16, zf = bounds.min.z + S.z * 0.19, zr = bounds.max.z - S.z * 0.21;
  return [[-x, zf], [x, zf], [-x, zr], [x, zr]].map(([wx, wz]) => ({ center: new THREE.Vector3(wx, r, wz), radius: r }));
}

// ---------------------------------------------------------------- Zeekr (local pack only)
const texLoader = new THREE.TextureLoader();
const texCache = new Map();
function ztex(file, srgb = true, repeat = false) {
  if (!file || file === 'WhiteTexture.png') return null;
  const key = file + srgb;
  if (!texCache.has(key)) {
    const t = texLoader.load(BASE + 'car/img/' + encodeURIComponent(file));
    t.flipY = false;
    t.colorSpace = srgb ? THREE.SRGBColorSpace : THREE.NoColorSpace;
    t.anisotropy = 8;
    if (repeat) t.wrapS = t.wrapT = THREE.RepeatWrapping;
    texCache.set(key, t);
  }
  return texCache.get(key);
}
const col = (a) => new THREE.Color().setRGB(a[0], a[1], a[2], THREE.SRGBColorSpace);

function zeekrMaterial(name, P, kind) {
  let m;
  const t = P.tex || {};
  if (name.startsWith('car_paint')) {
    // 列装绿：偏灰的军绿色实色漆 + 高光清漆
    m = new THREE.MeshPhysicalMaterial({
      color: col(P.Pigment_Color), metalness: 0.28, roughness: 0.46,
      clearcoat: 1, clearcoatRoughness: 0.035, envMapIntensity: 1.1,
    });
    const ao = ztex(t.Occlusion_Map, false);
    if (ao) { ao.channel = 1; m.aoMap = ao; m.aoMapIntensity = 0.85; }
  } else if (name.startsWith('glass')) {
    const a = P.u_AlbedoColor ? P.u_AlbedoColor[3] : 0.9;
    m = new THREE.MeshPhysicalMaterial({
      color: name === 'glass_deng' ? 0x1b1d20 : 0x050607, metalness: 0, roughness: 0.03,
      transparent: true, opacity: name === 'glass_deng' ? 0.28 : Math.min(a, 0.9), depthWrite: false,
      envMapIntensity: 1.3, side: THREE.DoubleSide,
    });
  } else if (P.type === 'carpaintURP') {
    m = new THREE.MeshPhysicalMaterial({ color: col(P.Pigment_Color || [0, 0, 0]), metalness: 0.1, roughness: 0.22, clearcoat: 1, clearcoatRoughness: 0.05 });
    if (name === 'heisemosha_tongyong') { m.color.set(0x121314); m.roughness = 0.72; m.clearcoat = 0; }
    if (name.startsWith('heise_tongyong')) { m.color.set(0x030303); m.roughness = 0.12; }
    if (name === 'lunguhei') { m.color.set(0x0b0b0c); m.metalness = 0.7; m.roughness = 0.3; m.clearcoat = 0.6; }
    if (name === 'jinshulungu') { m.color.set(0xd9dbde); m.metalness = 1; m.roughness = 0.2; m.clearcoat = 0; }
    if (name === 'car_shachekaqian_1') { m.color.set(0xb9bcc0); m.metalness = 0.8; m.roughness = 0.35; m.clearcoat = 0; }
    if (name.startsWith('hub_red')) { m.metalness = 0.2; m.roughness = 0.3; }
  } else if (P.type === 'InsPBR') {
    m = new THREE.MeshStandardMaterial({ map: ztex(t.u_AlbedoTexture), roughness: 0.85, metalness: 0 });
  } else {
    const c = P.u_AlbedoColor || [0.5, 0.5, 0.5, 1];
    m = new THREE.MeshPhysicalMaterial({
      color: col(c), metalness: P.u_Metallic ?? 0, roughness: THREE.MathUtils.clamp(1 - (P.u_Smoothness ?? 0.5), 0.06, 1),
      map: ztex(t.u_AlbedoTexture),
    });
    if (name === 'car_hub_luntai') {
      m.color.set(0x2b2b2b); m.roughness = 0.9; m.metalness = 0;
      m.normalMap = ztex(t.u_NormalTexture, false); m.normalScale = new THREE.Vector2(1, 1);
    }
    if (name === 'car_black') { m.color.set(0x070707); m.roughness = 0.95; }
    if (name.startsWith('shachepan')) { m.metalness = 0.9; m.roughness = 0.38; }
    if (name === 'jinshu_tongyong') { m.metalness = 1; m.roughness = 0.18; }
    if (name === 'jinshulungushexian') { m.metalness = 1; m.roughness = 0.3; }
    if (name === 'deng') { m.color.set(0xdfe3e8); m.roughness = 0.25; m.metalness = 0.3; }
    if (name === 'car_light_red_A2') { m.color.set(0x8a0505); m.roughness = 0.15; m.clearcoat = 1; }
    if (name === 'wei' || name === 'car_Headlights_map') { m.roughness = 0.4; m.metalness = 0.2; }
  }
  m.name = name;
  if (kind >= 0) patchWash(m, kind);
  return m;
}

function dressZeekr(root, info) {
  const mats = new Map();
  const meshes = [];
  root.traverse((o) => {
    if (!o.isMesh) return;
    let inTire = false, inIns = false;
    for (let p = o; p; p = p.parent) {
      if (p.name && p.name.includes('_Tire_')) inTire = true;
      if (p.name && p.name.endsWith('_INS')) inIns = true;
    }
    const fix = (mat) => {
      const name = mat.name;
      let kind = KIND.BODY;
      if (inIns || /^neish|^car_door/.test(name)) kind = SKIP;
      else if (name.startsWith('glass')) kind = KIND.GLASS;
      else if (name === 'car_hub_luntai') kind = KIND.TIRE;
      else if (inTire || o.name.startsWith('hub_shachepan')) kind = KIND.RIM;
      const key = name + '|' + kind;
      if (!mats.has(key)) mats.set(key, zeekrMaterial(name, info[name] || {}, kind));
      const m = mats.get(key);
      m.userData.kind = kind;
      return m;
    };
    o.material = Array.isArray(o.material) ? o.material.map(fix) : fix(o.material);
    const kind = (Array.isArray(o.material) ? o.material[0] : o.material).userData.kind;
    o.userData.kind = kind;
    o.castShadow = kind !== KIND.GLASS && kind >= 0;
    o.receiveShadow = false;
    if (kind === KIND.GLASS) o.renderOrder = 2;
    if (o.name === 'qiandadeng_Light_white') {
      o.material = o.material.clone();
      o.material.emissive = new THREE.Color(0xdfeaff); o.material.emissiveIntensity = 2.2;
      patchWash(o.material, KIND.BODY);
    }
    meshes.push(o);
  });
  return meshes;
}

// ---------------------------------------------------------------- collider
// one merged, world-space collider with a BVH: used for tool raycasts and the exterior scan
function buildCollider(meshes) {
  const parts = meshes.filter((m) => m.userData.kind >= 0 && m.visible && !m.isSkinnedMesh);
  let vCount = 0, iCount = 0;
  for (const m of parts) { const g = m.geometry; vCount += g.attributes.position.count; iCount += g.index ? g.index.count : g.attributes.position.count; }
  const pos = new Float32Array(vCount * 3), idx = new Uint32Array(iCount);
  const ranges = [];
  let vo = 0, io = 0;
  for (const m of parts) {
    const p = m.geometry.attributes.position, ix = m.geometry.index;
    ranges.push({ start: io / 3, kind: m.userData.kind });
    for (let i = 0; i < p.count; i++) { _v.fromBufferAttribute(p, i).applyMatrix4(m.matrixWorld); pos[(vo + i) * 3] = _v.x; pos[(vo + i) * 3 + 1] = _v.y; pos[(vo + i) * 3 + 2] = _v.z; }
    const n = ix ? ix.count : p.count;
    for (let i = 0; i < n; i++) idx[io + i] = (ix ? ix.getX(i) : i) + vo;
    vo += p.count; io += n;
  }
  const cg = new THREE.BufferGeometry();
  cg.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  cg.setIndex(new THREE.BufferAttribute(idx, 1));
  cg.computeBoundsTree({ indirect: true });
  const collider = new THREE.Mesh(cg, new THREE.MeshBasicMaterial({ side: THREE.DoubleSide }));
  collider.visible = false;
  const kindOfFace = (f) => {
    let lo = 0, hi = ranges.length - 1;
    while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (ranges[mid].start <= f) lo = mid; else hi = mid - 1; }
    return ranges[lo].kind;
  };
  return { collider, kindOfFace, tris: iCount / 3 };
}

// ---------------------------------------------------------------- entry
// source: { type: 'zeekr' } | { type: 'url', url, hide } | { type: 'buffer', buffer, hide }; opts: { flip }
export async function loadCar(source, { flip = false, onProgress } = {}) {
  const loader = gltfLoader();
  const progress = (e) => onProgress && e.total && onProgress(e.loaded / e.total);
  let gltf, info = null;
  if (source.type === 'zeekr') {
    [gltf, info] = await Promise.all([
      loader.loadAsync(BASE + 'car/car.glb', progress),
      fetch(BASE + 'car/materials.json').then((r) => r.json()),
    ]);
  } else if (source.type === 'url') {
    gltf = await loader.loadAsync(source.url, progress);
  } else {
    onProgress && onProgress(1);
    gltf = await loader.parseAsync(source.buffer, '');
  }
  const root = gltf.scene;
  const car = new THREE.Group();
  car.name = 'car';
  car.add(root);
  root.traverse((o) => { if (o.isMesh) o.frustumCulled = true; });

  let meshes, wheels;
  if (info) {
    place(root, { flip });
    meshes = dressZeekr(root, info);
    wheels = [];
    root.traverse((o) => {
      if (o.name && /^Tire_21_new\d*$/.test(o.name)) {
        const b = new THREE.Box3().setFromObject(o);
        wheels.push({ center: b.getCenter(new THREE.Vector3()), radius: (b.max.y - b.min.y) / 2 });
      }
    });
  } else {
    dropGround(root);
    if (source.hide) root.traverse((o) => { if (o.isMesh && source.hide.some((h) => chainName(o).includes(h))) o.visible = false; });
    // hidden parts out of the bounds before placing
    const hidden = [];
    root.traverse((o) => { if (o.isMesh && !o.visible) hidden.push(o); });
    hidden.forEach((o) => o.removeFromParent());
    // decals that only carry someone's logo
    if (source.plain) root.traverse((o) => {
      if (!o.isMesh) return;
      for (const m of [].concat(o.material)) if (source.plain.includes(m.name) && m.map) { m.map = null; m.color.setRGB(0.012, 0.012, 0.012); m.needsUpdate = true; }
    });
    place(root, { nose: RX.nose, flip });
    meshes = dressGeneric(root);
  }
  car.updateMatrixWorld(true);
  const bounds = new THREE.Box3();
  for (const m of meshes) if (m.visible && m.userData.kind >= 0) bounds.expandByObject(m, true);
  if (!info) wheels = findWheels(meshes, bounds);
  const { collider, kindOfFace, tris } = buildCollider(meshes);
  return { car, collider, kindOfFace, bounds, wheels, tris };
}
