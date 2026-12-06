// Procedural props: chemical bottles and wash tools. Spray tools point along +Z, contact tools sit on y = 0.
import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';

export const CHEMS = {
  iron: { name: '除锈剂', en: 'IRON REMOVER', sub: '铁粉 · 刹车粉尘', color: '#6d3bd1', liquid: 0x7a3fe0, ink: '#fff' },
  tire: { name: '轮胎清洁剂', en: 'TIRE CLEANER', sub: '泡沫型 · 去黄去污', color: '#f08a1c', liquid: 0xf3a23a, ink: '#1a1208' },
  pre: { name: '预洗液', en: 'PRE-WASH', sub: '免擦 · 软化泥沙', color: '#1e8fe0', liquid: 0x3aa5f0, ink: '#fff' },
  shampoo: { name: '正洗液', en: 'SHAMPOO', sub: '中性 · 高泡润滑', color: '#e2356b', liquid: 0xf05a8a, ink: '#fff' },
  shine: { name: '轮胎上光剂', en: 'TIRE SHINE', sub: '釉面 · 长效黑亮', color: '#14a37a', liquid: 0x111111, ink: '#fff' },
};

const M = (o) => new THREE.MeshStandardMaterial(o);
const black = M({ color: 0x111214, roughness: 0.45 });
const rubber = M({ color: 0x18191b, roughness: 0.9 });
const steel = M({ color: 0xc9ccd0, roughness: 0.25, metalness: 1 });
const brass = M({ color: 0xc9a24a, roughness: 0.3, metalness: 1 });

function labelTexture(c, wide = false) {
  const cv = document.createElement('canvas'); cv.width = wide ? 768 : 640; cv.height = 640;
  const g = cv.getContext('2d'); const W = cv.width, H = cv.height;
  g.fillStyle = '#f5f3ee'; g.fillRect(0, 0, W, H);
  const gr = g.createLinearGradient(0, 0, 0, 260); gr.addColorStop(0, c.color); gr.addColorStop(1, shade(c.color, -0.18));
  g.fillStyle = gr; g.fillRect(0, 0, W, 258);
  g.fillStyle = '#111'; g.fillRect(0, 258, W, 14);
  g.fillStyle = c.ink; g.textAlign = 'center'; g.textBaseline = 'middle';
  // brand mark
  g.lineWidth = 5; g.strokeStyle = c.ink; g.beginPath(); g.moveTo(W / 2 - 150, 52); g.lineTo(W / 2 - 128, 30); g.lineTo(W / 2 - 106, 52); g.lineTo(W / 2 - 128, 74); g.closePath(); g.stroke();
  g.font = '700 40px "PingFang SC", "Helvetica Neue", sans-serif'; g.fillText('净界 DETAIL LAB', W / 2 + 26, 54);
  g.font = `900 ${c.name.length > 3 ? 104 : 136}px "PingFang SC", sans-serif`; g.fillText(c.name, W / 2, 170);
  g.fillStyle = '#111'; g.font = '800 62px "Helvetica Neue", Arial, sans-serif'; g.fillText(c.en, W / 2, 338);
  g.font = '500 40px "PingFang SC", sans-serif'; g.fillStyle = '#444'; g.fillText(c.sub, W / 2, 410);
  g.fillStyle = c.color; g.fillRect(60, 458, W - 120, 8);
  // dilution scale, hazard diamond, volume
  g.fillStyle = '#555'; g.font = '500 26px "Helvetica Neue", Arial'; g.textAlign = 'left';
  g.fillText('pH 7.0  ·  1:10 – 1:500', 60, 506); g.fillText('500 ml  ·  PROFESSIONAL USE ONLY', 60, 548); g.fillText('使用前摇匀 · 避免阳光直射 · 勿入眼', 60, 590);
  g.save(); g.translate(W - 96, 540); g.rotate(Math.PI / 4); g.strokeStyle = '#d3261c'; g.lineWidth = 7; g.strokeRect(-34, -34, 68, 68); g.restore();
  g.fillStyle = '#111'; g.textAlign = 'center'; g.font = '900 44px Arial'; g.fillText('!', W - 96, 542);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 8;
  return t;
}
function shade(hex, k) { const c = new THREE.Color(hex); c.offsetHSL(0, 0, k); return '#' + c.getHexString(); }
function backLabelTexture() {
  const cv = document.createElement('canvas'); cv.width = 384; cv.height = 512; const g = cv.getContext('2d');
  g.fillStyle = '#f5f3ee'; g.fillRect(0, 0, 384, 512);
  g.fillStyle = '#222'; g.font = '700 26px "PingFang SC", sans-serif'; g.fillText('使用方法 DIRECTIONS', 24, 44);
  g.fillStyle = '#666';
  for (let i = 0; i < 13; i++) g.fillRect(24, 70 + i * 22, 180 + ((i * 97) % 150), 7);
  for (let i = 0, x = 24; x < 300; i++) { const w = 2 + ((i * 7) % 4) * 2; g.fillStyle = '#111'; g.fillRect(x, 392, w, 78); x += w + 3 + (i % 3); }
  g.font = '500 18px Arial'; g.fillText('6 9 7 1 0 0 1  2 0 2 6 5', 24, 494);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 4; return t;
}
let _back; const backLabel = () => (_back ||= backLabelTexture());
const labelCache = {};
const label = (id, wide) => (labelCache[id + wide] ||= labelTexture(CHEMS[id], wide));

function lathe(points, seg = 44) { return new THREE.LatheGeometry(points.map(([r, y]) => new THREE.Vector2(r, y)), seg); }
const shadows = (g) => { g.traverse((o) => { if (o.isMesh) o.castShadow = true; }); return g; };
const white = M({ color: 0xeeeeea, roughness: 0.42 });
const red = M({ color: 0xd9281e, roughness: 0.4 });
const yellow = M({ color: 0xf2bd0c, roughness: 0.42 });
const plastic = (color, roughness = 0.42) => M({ color, roughness });

// a side-view outline (z forward, y up) given thickness across x, with softened edges
function sideExtrude(pts, width, bevel = 0.003, mat = black) {
  const sh = new THREE.Shape(); pts.forEach(([z, y], i) => (i ? sh.lineTo(z, y) : sh.moveTo(z, y))); sh.closePath();
  const geo = new THREE.ExtrudeGeometry(sh, { depth: width - bevel * 2, bevelEnabled: true, bevelThickness: bevel, bevelSize: bevel, bevelSegments: 3, curveSegments: 8 });
  geo.translate(0, 0, -(width - bevel * 2) / 2); geo.rotateY(-Math.PI / 2);
  return new THREE.Mesh(geo, mat);
}
const cyl = (r0, r1, h, mat, seg = 24) => new THREE.Mesh(new THREE.CylinderGeometry(r0, r1, h, seg), mat);
const zcyl = (r0, r1, h, mat, seg = 24) => { const m = cyl(r0, r1, h, mat, seg); m.rotation.x = Math.PI / 2; return m; };   // axis along z, r0 at +z
// ribbed / knurled ring: flat-shaded low-segment cylinder reads as grip ridges
function knurl(r, h, mat, seg = 18) { const m = new THREE.Mesh(new THREE.CylinderGeometry(r, r, h, seg), mat.clone()); m.material.flatShading = true; return m; }

export function triggerHead(color = 0x111214, accent = 0xeeeeea) {
  const g = new THREE.Group(); const m = plastic(color), a = plastic(accent);
  const collar = knurl(0.0195, 0.024, m, 22); collar.position.y = 0.012; g.add(collar);
  const shroud = sideExtrude([[-0.02, 0.022], [-0.026, 0.044], [-0.02, 0.062], [0.0, 0.069], [0.04, 0.068], [0.062, 0.06], [0.066, 0.046], [0.052, 0.04], [0.022, 0.037], [0.014, 0.022]], 0.03, 0.005, m); g.add(shroud);
  const nozzle = new THREE.Mesh(new RoundedBoxGeometry(0.019, 0.019, 0.016, 2, 0.003), a); nozzle.position.set(0, 0.052, 0.072); g.add(nozzle);
  const orifice = zcyl(0.0035, 0.0035, 0.004, black, 10); orifice.position.set(0, 0.052, 0.081); g.add(orifice);
  const trig = sideExtrude([[0.02, 0.036], [0.034, 0.036], [0.04, 0.012], [0.036, -0.02], [0.03, -0.038], [0.022, -0.036], [0.027, -0.016], [0.028, 0.01]], 0.014, 0.003, a); g.add(trig);
  const piston = zcyl(0.005, 0.005, 0.02, a, 10); piston.position.set(0, 0.03, 0.012); g.add(piston);
  const tip = new THREE.Object3D(); tip.position.set(0, 0.052, 0.086); g.add(tip); g.userData.nozzle = tip;
  return g;
}

const BOTTLE = (r, h) => [[0, 0.004], [r * 0.7, 0.002], [r * 0.93, 0], [r, 0.007], [r, h * 0.2], [r * 0.955, h * 0.235], [r * 0.955, h * 0.66], [r, h * 0.69], [r, h * 0.73], [r * 0.9, h * 0.83], [r * 0.62, h * 0.92], [0.0185, h * 0.955], [0.0175, h * 0.965], [0.0175, h]];

// trigger spray bottle (iron remover, tire cleaner) or flip-cap bottle (tire shine); origin at the base
export function makeBottle(id) {
  const c = CHEMS[id]; const g = new THREE.Group();
  const clear = id !== 'shine';
  const h = 0.2, r = 0.037, prof = BOTTLE(r, h);
  if (clear) {
    // liquid seen through a clear PET shell
    const fill = prof.filter(([, y]) => y <= h * 0.8).map(([pr, y]) => [pr * 0.93, Math.max(0.004, y)]); fill.push([0, h * 0.8]);
    const liquid = new THREE.Mesh(lathe(fill), new THREE.MeshPhysicalMaterial({ color: c.liquid, roughness: 0.2, transparent: true, opacity: 0.9 })); g.add(liquid);
    const shell = new THREE.Mesh(lathe(prof), new THREE.MeshPhysicalMaterial({ color: 0xffffff, roughness: 0.06, transparent: true, opacity: 0.22, clearcoat: 1, depthWrite: false })); shell.renderOrder = 2; g.add(shell);
    const tube = cyl(0.0022, 0.0022, h * 0.93, M({ color: 0xffffff, roughness: 0.3, transparent: true, opacity: 0.55 }), 6); tube.position.set(0.004, h * 0.52, 0); tube.rotation.z = 0.03; g.add(tube);
  } else g.add(new THREE.Mesh(lathe(prof), M({ color: 0x0c0c0d, roughness: 0.28 })));
  const lr = r * 0.955 + 0.0008, lh = h * 0.41;
  const lab = new THREE.Mesh(new THREE.CylinderGeometry(lr, lr, lh, 36, 1, true, -1.3, 2.6), M({ map: label(id), roughness: 0.5 })); lab.position.y = h * 0.448; g.add(lab);
  const back = new THREE.Mesh(new THREE.CylinderGeometry(lr, lr, lh, 24, 1, true, Math.PI - 0.85, 1.7), M({ map: backLabel(), roughness: 0.5 })); back.position.y = h * 0.448; g.add(back);
  if (clear) { const head = triggerHead(); head.position.y = h - 0.004; g.add(head); g.userData.nozzle = head.userData.nozzle; }
  else {
    const cap = knurl(0.0205, 0.03, plastic(c.color), 26); cap.position.y = h + 0.011; g.add(cap);
    const lid = cyl(0.0185, 0.0205, 0.006, plastic(c.color)); lid.position.y = h + 0.029; g.add(lid);
    const tab = new THREE.Mesh(new RoundedBoxGeometry(0.012, 0.004, 0.008, 1, 0.0015), plastic(c.color)); tab.position.set(0, h + 0.026, 0.021); g.add(tab);
  }
  return shadows(g);
}

// generic shelf-filler bottle: o = { color, cap, h, r, type: 'trigger' | 'cap' | 'pump', label: [name, en] }
const propLabels = {};
function propLabel(o) {
  const k = o.label.join('|') + o.band; if (propLabels[k]) return propLabels[k];
  const cv = document.createElement('canvas'); cv.width = 384; cv.height = 384; const g = cv.getContext('2d');
  g.fillStyle = o.paper || '#f2f0ea'; g.fillRect(0, 0, 384, 384); g.fillStyle = o.band; g.fillRect(0, 0, 384, 120); g.fillRect(0, 330, 384, 54);
  g.fillStyle = '#fff'; g.textAlign = 'center'; g.textBaseline = 'middle'; g.font = '900 62px "PingFang SC", sans-serif'; g.fillText(o.label[0], 192, 62);
  g.fillStyle = '#16181b'; g.font = '800 44px "Helvetica Neue", Arial'; g.fillText(o.label[1], 192, 190); g.fillStyle = '#777'; g.font = '500 24px Arial'; g.fillText('净界 DETAIL LAB · 500 ml', 192, 250); g.fillRect(60, 285, 264, 4);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 4; return (propLabels[k] = t);
}
export function makePropBottle(o) {
  const g = new THREE.Group(); const h = o.h || 0.19, r = o.r || 0.034;
  g.add(new THREE.Mesh(lathe(BOTTLE(r, h), 28), o.clear ? new THREE.MeshPhysicalMaterial({ color: o.color, roughness: 0.12, transparent: true, opacity: 0.82, clearcoat: 1 }) : M({ color: o.color, roughness: 0.35 })));
  const lr = r * 0.955 + 0.0008; const lab = new THREE.Mesh(new THREE.CylinderGeometry(lr, lr, h * 0.41, 28, 1, true, -1.3, 2.6), M({ map: propLabel(o), roughness: 0.5 })); lab.position.y = h * 0.448; g.add(lab);
  if (o.type === 'trigger') { const hd = triggerHead(o.cap ?? 0x111214, o.accent ?? 0xeeeeea); hd.position.y = h - 0.004; g.add(hd); }
  else if (o.type === 'pump') {
    const m = plastic(o.cap ?? 0x111214); const c = knurl(0.019, 0.02, m, 20); c.position.y = h + 0.006; g.add(c);
    const st = cyl(0.005, 0.005, 0.04, m, 8); st.position.y = h + 0.034; g.add(st);
    const hd = new THREE.Mesh(new RoundedBoxGeometry(0.02, 0.012, 0.046, 2, 0.004), m); hd.position.set(0, h + 0.056, 0.012); g.add(hd);
  } else { const c = knurl(0.0205, 0.028, plastic(o.cap ?? 0x111214), 24); c.position.y = h + 0.01; g.add(c); }
  return shadows(g);
}

// 2 L concentrate jug for pre-wash / shampoo: blow-moulded can with a moulded-through handle
export function makeJug(id) {
  const c = CHEMS[id]; const g = new THREE.Group();
  const w = 0.132, h = 0.205, d = 0.082, rr = 0.016;
  const sh = new THREE.Shape();
  sh.moveTo(-w / 2 + rr, 0); sh.lineTo(w / 2 - rr, 0); sh.quadraticCurveTo(w / 2, 0, w / 2, rr); sh.lineTo(w / 2, h - 0.03); sh.quadraticCurveTo(w / 2, h, w / 2 - 0.03, h);
  sh.lineTo(-0.006, h); sh.lineTo(-0.012, h + 0.012); sh.lineTo(-0.052, h + 0.012); sh.lineTo(-w / 2, h - 0.016); sh.lineTo(-w / 2, rr); sh.quadraticCurveTo(-w / 2, 0, -w / 2 + rr, 0);
  const hole = new THREE.Path(); hole.moveTo(0.006, h - 0.022); hole.lineTo(0.044, h - 0.022); hole.quadraticCurveTo(0.052, h - 0.022, 0.052, h - 0.03); hole.lineTo(0.052, h - 0.066); hole.quadraticCurveTo(0.052, h - 0.078, 0.04, h - 0.074); hole.lineTo(0.006, h - 0.05); hole.closePath(); sh.holes.push(hole);
  const geo = new THREE.ExtrudeGeometry(sh, { depth: d - 0.02, bevelEnabled: true, bevelThickness: 0.01, bevelSize: 0.008, bevelSegments: 4, curveSegments: 10 }); geo.translate(0, 0.008, -(d - 0.02) / 2);
  const body = new THREE.Mesh(geo, new THREE.MeshPhysicalMaterial({ color: c.liquid, roughness: 0.32, clearcoat: 0.25 })); g.add(body);
  const neck = cyl(0.02, 0.02, 0.016, body.material); neck.position.set(-0.032, h + 0.026, 0); g.add(neck);
  const cap = knurl(0.024, 0.024, plastic(0x15171a, 0.5), 28); cap.position.set(-0.032, h + 0.042, 0); g.add(cap);
  const ring = cyl(0.0245, 0.0245, 0.004, plastic(0xe9e9e4)); ring.position.set(-0.032, h + 0.03, 0); g.add(ring);
  const lm = M({ map: label(id, true), roughness: 0.5 });
  const lab = new THREE.Mesh(new THREE.PlaneGeometry(0.112, 0.112 * 0.833), lm); lab.position.set(0, 0.078, d / 2 + 0.0006); g.add(lab);
  const lab2 = new THREE.Mesh(new THREE.PlaneGeometry(0.085, 0.113), M({ map: backLabel(), roughness: 0.5 })); lab2.position.set(0, 0.078, -d / 2 - 0.0006); lab2.rotation.y = Math.PI; g.add(lab2);
  // level window with graduation marks
  const win = new THREE.Mesh(new THREE.PlaneGeometry(0.008, 0.13), M({ color: 0xffffff, roughness: 0.2, transparent: true, opacity: 0.35 })); win.position.set(-w / 2 - 0.0085, 0.09, 0); win.rotation.y = -Math.PI / 2; g.add(win);
  return shadows(g);
}

// foam cannon ("PA pot"): brass block, mixture knob, adjustable fan nozzle and a 1 L bottle
export function makePAPot(chemId) {
  const g = new THREE.Group();
  const block = new THREE.Mesh(new RoundedBoxGeometry(0.036, 0.04, 0.06, 2, 0.004), brass); g.add(block);
  const stem = zcyl(0.011, 0.011, 0.03, steel, 14); stem.position.z = -0.042; g.add(stem);
  const qc = knurl(0.014, 0.016, steel, 14); qc.rotation.x = Math.PI / 2; qc.position.z = -0.03; g.add(qc);
  const kn = knurl(0.017, 0.022, black, 16); kn.position.y = 0.033; g.add(kn);
  const dot = cyl(0.004, 0.004, 0.002, red, 8); dot.position.set(0, 0.045, 0.01); g.add(dot);
  const barrel = zcyl(0.018, 0.016, 0.04, black, 20); barrel.position.z = 0.048; g.add(barrel);
  const ringM = knurl(0.021, 0.014, black, 20); ringM.rotation.x = Math.PI / 2; ringM.position.z = 0.062; g.add(ringM);
  for (const sx of [-1, 1]) { const fin = new THREE.Mesh(new RoundedBoxGeometry(0.003, 0.03, 0.022, 1, 0.001), black); fin.position.set(sx * 0.012, 0, 0.078); fin.rotation.y = sx * 0.12; g.add(fin); }
  const neck = knurl(0.027, 0.026, black, 26); neck.position.y = -0.034; g.add(neck);
  const liquid = new THREE.MeshPhysicalMaterial({ color: chemId ? CHEMS[chemId].liquid : 0xffffff, roughness: 0.15, transparent: true, opacity: 0.9 });
  const prof = [[0, -0.2], [0.04, -0.2], [0.046, -0.193], [0.046, -0.085], [0.04, -0.066], [0.026, -0.05], [0.024, -0.045]];
  const fill = new THREE.Mesh(lathe(prof.filter(([, y]) => y < -0.07).map(([r, y]) => [r * 0.94, y + 0.003]).concat([[0, -0.085]]), 32), liquid); g.add(fill);
  const pot = new THREE.Mesh(lathe(prof, 32), new THREE.MeshPhysicalMaterial({ color: 0xffffff, roughness: 0.08, transparent: true, opacity: 0.25, clearcoat: 1, depthWrite: false })); pot.renderOrder = 2; g.add(pot);
  for (let i = 0; i < 5; i++) { const mk = new THREE.Mesh(new THREE.PlaneGeometry(i % 2 ? 0.008 : 0.014, 0.0012), M({ color: 0x222222 })); mk.position.set(0, -0.185 + i * 0.022, 0.0465); g.add(mk); }
  const tube = cyl(0.003, 0.003, 0.15, M({ color: 0xffffff, transparent: true, opacity: 0.5, roughness: 0.3 }), 6); tube.position.y = -0.12; g.add(tube);
  g.userData.liquid = liquid;
  const tip = new THREE.Object3D(); tip.position.z = 0.09; g.add(tip); g.userData.nozzle = tip;
  return g;
}

// short pressure-washer trigger gun with a stainless lance; `hose` adds the high-pressure line on the held one
export function makeGun({ hose = true } = {}) {
  const g = new THREE.Group();
  const body = sideExtrude([[-0.092, 0.03], [-0.07, 0.04], [0.1, 0.04], [0.124, 0.024], [0.124, -0.012], [0.07, -0.026], [0.03, -0.026], [0.012, -0.05], [-0.012, -0.17], [-0.024, -0.182], [-0.066, -0.176], [-0.07, -0.16], [-0.046, -0.05], [-0.092, -0.02]], 0.042, 0.007, black); g.add(body);
  for (const sx of [-1, 1]) {
    const ins = sideExtrude([[-0.05, 0.03], [0.09, 0.03], [0.106, 0.016], [0.02, 0.006], [-0.05, 0.006]], 0.004, 0.001, yellow); ins.position.x = sx * 0.0215; g.add(ins);
    const gp = sideExtrude([[-0.03, -0.062], [0.0, -0.06], [-0.02, -0.16], [-0.055, -0.158]], 0.004, 0.001, rubber); gp.position.x = sx * 0.0215; g.add(gp);
  }
  const trig = sideExtrude([[0.036, -0.03], [0.05, -0.03], [0.05, -0.07], [0.034, -0.13], [0.024, -0.128], [0.034, -0.07]], 0.016, 0.003, red); g.add(trig);
  const guard = sideExtrude([[0.062, -0.026], [0.07, -0.026], [0.066, -0.12], [0.026, -0.158], [0.006, -0.15], [0.01, -0.143], [0.026, -0.148], [0.058, -0.116]], 0.012, 0.002, black); g.add(guard);
  const lock = new THREE.Mesh(new RoundedBoxGeometry(0.046, 0.01, 0.014, 1, 0.003), red); lock.position.set(0, -0.004, -0.06); g.add(lock);
  const sw = knurl(0.0135, 0.03, brass, 12); sw.position.set(0, -0.196, -0.047); sw.rotation.x = 0.12; g.add(sw);
  if (hose) {
    const curve = new THREE.CatmullRomCurve3([new THREE.Vector3(0, -0.21, -0.049), new THREE.Vector3(0, -0.36, -0.07), new THREE.Vector3(0.02, -0.56, -0.16), new THREE.Vector3(0.05, -0.78, -0.34), new THREE.Vector3(0.08, -1.0, -0.62)]);
    const hz = new THREE.Mesh(new THREE.TubeGeometry(curve, 28, 0.0075, 8), M({ color: 0x141518, roughness: 0.6 })); g.add(hz);
    const fer = cyl(0.0095, 0.0095, 0.03, steel, 12); fer.position.set(0, -0.228, -0.051); fer.rotation.x = 0.12; g.add(fer);
  }
  const coupler = knurl(0.0165, 0.032, brass, 14); coupler.rotation.x = Math.PI / 2; coupler.position.z = 0.138; g.add(coupler);
  const lance = zcyl(0.0085, 0.0085, 0.34, steel, 14); lance.position.z = 0.29; g.add(lance);
  const sleeve = zcyl(0.014, 0.014, 0.11, rubber, 16); sleeve.position.z = 0.225; g.add(sleeve);
  for (let i = 0; i < 5; i++) { const rb = new THREE.Mesh(new THREE.TorusGeometry(0.0145, 0.0018, 6, 16), rubber); rb.position.z = 0.185 + i * 0.02; g.add(rb); }
  const nozzle = new THREE.Group(); nozzle.position.z = 0.46; g.add(nozzle);
  const qc = knurl(0.0135, 0.022, brass, 14); qc.rotation.x = Math.PI / 2; qc.position.z = 0.006; nozzle.add(qc);
  const nz = zcyl(0.0085, 0.011, 0.022, plastic(0x1f9d55), 14); nz.position.z = 0.028; nozzle.add(nz);     // green 25° fan tip
  const or = zcyl(0.004, 0.004, 0.004, steel, 8); or.position.z = 0.04; nozzle.add(or);
  const tip = new THREE.Object3D(); tip.position.z = 0.045; nozzle.add(tip);
  const pa = makePAPot(null); pa.position.z = 0.49; pa.visible = false; g.add(pa);
  g.userData = { nozzleWater: tip, nozzleFoam: pa.userData.nozzle, pa, waterTip: nozzle };
  // liquid: the colour in the pot (defaults to the chemical's own)
  g.userData.setFoam = (chemId, liquid) => {
    pa.visible = !!chemId; nozzle.visible = !chemId;
    if (chemId) pa.userData.liquid.color.set(liquid ?? CHEMS[chemId].liquid);
    g.userData.nozzle = chemId ? pa.userData.nozzle : tip;
  };
  g.userData.setFoam(null);
  return shadows(g);
}

// cordless car-drying blower: turbine housing, intake grille, rubber-tipped nozzle and a slide-on battery
export function makeBlower() {
  const g = new THREE.Group();
  const shell = new THREE.Mesh(lathe([[0.0, -0.13], [0.05, -0.13], [0.066, -0.118], [0.072, -0.09], [0.072, 0.06], [0.066, 0.1], [0.05, 0.14], [0.042, 0.17]], 40), yellow); shell.rotation.x = Math.PI / 2; g.add(shell);
  // intake grille on the back
  const grille = zcyl(0.05, 0.05, 0.004, black, 32); grille.position.z = -0.132; g.add(grille);
  for (const r of [0.012, 0.024, 0.036, 0.048]) { const t = new THREE.Mesh(new THREE.TorusGeometry(r, 0.0022, 6, 32), plastic(0x2a2c30)); t.position.z = -0.135; g.add(t); }
  for (let i = 0; i < 6; i++) { const sp = new THREE.Mesh(new THREE.BoxGeometry(0.1, 0.003, 0.004), plastic(0x2a2c30)); sp.rotation.z = i * Math.PI / 6; sp.position.z = -0.135; g.add(sp); }
  // black mid band with cooling slots and a logo plate
  const band = zcyl(0.0735, 0.0735, 0.05, black, 40); band.position.z = -0.03; g.add(band);
  for (let i = 0; i < 14; i++) { const a = i / 14 * Math.PI * 2; const sl = new THREE.Mesh(new THREE.BoxGeometry(0.004, 0.003, 0.034), plastic(0x050506, 0.8)); sl.position.set(Math.cos(a) * 0.0738, Math.sin(a) * 0.0738, -0.03); sl.rotation.z = a + Math.PI / 2; g.add(sl); }
  const plate = new THREE.Mesh(new RoundedBoxGeometry(0.003, 0.03, 0.07, 1, 0.001), plastic(0x16181b)); plate.position.set(0.0725, 0, 0.045); g.add(plate);
  const plate2 = plate.clone(); plate2.position.x = -0.0725; g.add(plate2);
  // nozzle
  const tube = new THREE.Mesh(new THREE.CylinderGeometry(0.036, 0.042, 0.23, 28, 1, true), M({ color: 0x1a1b1e, roughness: 0.5, side: THREE.DoubleSide })); tube.rotation.x = Math.PI / 2; tube.position.z = 0.285; g.add(tube);
  const lock = knurl(0.045, 0.024, black, 24); lock.rotation.x = Math.PI / 2; lock.position.z = 0.176; g.add(lock);
  const tipR = new THREE.Mesh(new THREE.TorusGeometry(0.037, 0.0065, 10, 28), plastic(0xd9281e, 0.7)); tipR.position.z = 0.4; g.add(tipR);
  const led = new THREE.Mesh(new THREE.TorusGeometry(0.0725, 0.002, 6, 40), new THREE.MeshBasicMaterial({ color: new THREE.Color(0.4, 1.6, 2.4), toneMapped: false })); led.position.z = 0.07; g.add(led);
  // handle, trigger, battery
  const grip = sideExtrude([[-0.03, -0.06], [0.02, -0.06], [0.012, -0.2], [-0.04, -0.2]], 0.042, 0.008, black); g.add(grip);
  for (const sx of [-1, 1]) { const gp = sideExtrude([[-0.024, -0.085], [0.01, -0.085], [0.004, -0.19], [-0.032, -0.19]], 0.004, 0.001, rubber); gp.position.x = sx * 0.0215; g.add(gp); }
  const trig = sideExtrude([[0.018, -0.075], [0.03, -0.08], [0.026, -0.125], [0.014, -0.125]], 0.016, 0.003, red); g.add(trig);
  const dial = knurl(0.012, 0.006, black, 14); dial.rotation.z = Math.PI / 2; dial.position.set(0.024, -0.07, -0.02); g.add(dial);
  const batt = new THREE.Mesh(new RoundedBoxGeometry(0.066, 0.052, 0.11, 3, 0.01), black); batt.position.set(0, -0.228, -0.012); g.add(batt);
  const clip = new THREE.Mesh(new RoundedBoxGeometry(0.068, 0.014, 0.03, 1, 0.004), yellow); clip.position.set(0, -0.214, 0.036); g.add(clip);
  for (let i = 0; i < 4; i++) { const l = new THREE.Mesh(new THREE.BoxGeometry(0.006, 0.004, 0.001), new THREE.MeshBasicMaterial({ color: i < 3 ? new THREE.Color(0.3, 2.2, 0.6) : 0x223322, toneMapped: false })); l.position.set(-0.014 + i * 0.009, -0.235, 0.0435); g.add(l); }
  const tip = new THREE.Object3D(); tip.position.z = 0.4; g.add(tip); g.userData.nozzle = tip;
  return shadows(g);
}

function fuzzTexture(base, speck, n = 5000, s = 256) {
  const cv = document.createElement('canvas'); cv.width = cv.height = s; const g = cv.getContext('2d');
  g.fillStyle = base; g.fillRect(0, 0, s, s);
  for (let i = 0; i < n; i++) { g.fillStyle = speck[i % speck.length]; g.globalAlpha = 0.25 + Math.random() * 0.4; g.beginPath(); g.arc(Math.random() * s, Math.random() * s, 0.6 + Math.random() * 1.6, 0, 7); g.fill(); }
  const t = new THREE.CanvasTexture(cv); t.wrapS = t.wrapT = THREE.RepeatWrapping; t.colorSpace = THREE.SRGBColorSpace; return t;
}

// chenille wash mitt; palm faces down (-Y)
export function makeMitt(color = 0x9bd62a) {
  const g = new THREE.Group();
  const base = new THREE.Mesh(new THREE.SphereGeometry(1, 24, 16), M({ color, roughness: 0.95 })); base.scale.set(0.095, 0.03, 0.125); base.position.y = 0.03; g.add(base);
  const cuff = new THREE.Mesh(new THREE.CylinderGeometry(0.055, 0.06, 0.05, 20), M({ color: 0x15161a, roughness: 0.9 })); cuff.rotation.x = Math.PI / 2; cuff.scale.y = 1; cuff.scale.z = 0.5; cuff.position.set(0, 0.032, -0.13); g.add(cuff);
  const n = 620; const noodle = new THREE.InstancedMesh(new THREE.CapsuleGeometry(0.0062, 0.022, 3, 8), M({ color, roughness: 1 }), n);
  const d = new THREE.Object3D(); const cc = new THREE.Color();
  for (let i = 0; i < n; i++) {
    const u = Math.random() * Math.PI * 2, v = Math.acos(2 * Math.random() - 1);
    const nx = Math.sin(v) * Math.cos(u), ny = Math.cos(v), nz = Math.sin(v) * Math.sin(u);
    d.position.set(nx * 0.095, 0.03 + ny * 0.03, nz * 0.125);
    d.lookAt(d.position.x + nx / 0.095, d.position.y + ny / 0.03, d.position.z + nz / 0.125); d.rotateX(Math.PI / 2);
    d.rotateZ((Math.random() - 0.5) * 0.8); d.updateMatrix(); noodle.setMatrixAt(i, d.matrix);
    noodle.setColorAt(i, cc.set(color).multiplyScalar(0.8 + Math.random() * 0.35));
  }
  g.add(noodle);
  for (let i = 0; i < 4; i++) { const rb = new THREE.Mesh(new THREE.TorusGeometry(0.058, 0.004, 6, 24), M({ color: 0x1d1f23, roughness: 0.95 })); rb.scale.y = 0.5; rb.position.set(0, 0.032, -0.112 - i * 0.012); g.add(rb); }
  const tagM = new THREE.Mesh(new THREE.PlaneGeometry(0.018, 0.03), M({ color: 0xf2f0ea, roughness: 0.8, side: THREE.DoubleSide })); tagM.position.set(0.05, 0.034, -0.15); tagM.rotation.x = -Math.PI / 2; g.add(tagM);
  g.traverse((o) => { if (o.isMesh) o.castShadow = true; });
  return g;
}

export function makeTowel(w = 0.62, d = 0.42) {
  const g = new THREE.Group();
  const geo = new THREE.PlaneGeometry(w, d, 24, 16); geo.rotateX(-Math.PI / 2);
  const p = geo.attributes.position;
  for (let i = 0; i < p.count; i++) p.setY(i, 0.016 + Math.sin(p.getX(i) * 14) * 0.004 + Math.cos(p.getZ(i) * 17) * 0.004);
  geo.computeVertexNormals();
  const tx = fuzzTexture('#7d848c', ['#9aa1a9', '#666c74', '#b4bac0']); tx.repeat.set(9, 6);
  const top = new THREE.Mesh(geo, M({ map: tx, bumpMap: tx, bumpScale: 2, roughness: 1, side: THREE.DoubleSide })); g.add(top);
  const edge = new THREE.Mesh(new THREE.BoxGeometry(w + 0.012, 0.005, d + 0.012), M({ color: 0xf07a1c, roughness: 0.9 })); edge.position.y = 0.0035; g.add(edge);
  const bm = M({ color: 0xf07a1c, roughness: 0.95 });
  for (const [bw, bd, bx, bz] of [[w + 0.014, 0.014, 0, d / 2], [w + 0.014, 0.014, 0, -d / 2], [0.014, d + 0.014, w / 2, 0], [0.014, d + 0.014, -w / 2, 0]]) { const b = new THREE.Mesh(new RoundedBoxGeometry(bw, 0.012, bd, 2, 0.005), bm); b.position.set(bx, 0.015, bz); g.add(b); }
  const tg = new THREE.Mesh(new THREE.PlaneGeometry(0.03, 0.045), M({ color: 0x111214, roughness: 0.7, side: THREE.DoubleSide })); tg.rotation.x = -Math.PI / 2; tg.position.set(w / 2 - 0.05, 0.022, d / 2 + 0.02); g.add(tg);
  g.traverse((o) => { if (o.isMesh) o.castShadow = true; });
  return g;
}

function bristles(w, l, h, color, n) {
  const im = new THREE.InstancedMesh(new THREE.CylinderGeometry(0.0022, 0.003, h, 4), M({ color, roughness: 0.8 }), n);
  const d = new THREE.Object3D();
  for (let i = 0; i < n; i++) { d.position.set((Math.random() - 0.5) * w, h / 2, (Math.random() - 0.5) * l); d.rotation.set((Math.random() - 0.5) * 0.3, 0, (Math.random() - 0.5) * 0.3); d.updateMatrix(); im.setMatrixAt(i, d.matrix); }
  return im;
}

// tufts set in rows, the way a real brush block is drilled
function tufts(w, l, h, color, nx, nz, per = 7) {
  const n = nx * nz * per; const im = new THREE.InstancedMesh(new THREE.CylinderGeometry(0.0012, 0.0019, h, 4), M({ color, roughness: 0.75 }), n);
  const d = new THREE.Object3D(); let k = 0;
  for (let ix = 0; ix < nx; ix++) for (let iz = 0; iz < nz; iz++) for (let p = 0; p < per; p++) {
    const cx = (ix / (nx - 1) - 0.5) * w, cz = (iz / (nz - 1) - 0.5) * l;
    const lean = 0.22, ax = (Math.random() - 0.5) * lean + (cz / l) * 0.25, az = (Math.random() - 0.5) * lean - (cx / w) * 0.25;
    d.position.set(cx + (Math.random() - 0.5) * 0.004, h / 2, cz + (Math.random() - 0.5) * 0.004); d.rotation.set(ax, 0, az); d.scale.y = 0.85 + Math.random() * 0.25; d.updateMatrix(); im.setMatrixAt(k++, d.matrix);
  }
  return im;
}

export function makeTireBrush() {
  const g = new THREE.Group(); const blue = plastic(0x1b6fd1, 0.45);
  g.add(tufts(0.05, 0.112, 0.036, 0xe9e2cf, 5, 11));
  const head = new THREE.Mesh(new RoundedBoxGeometry(0.064, 0.02, 0.13, 3, 0.008), blue); head.position.y = 0.045; g.add(head);
  const bumper = new THREE.Mesh(new RoundedBoxGeometry(0.068, 0.008, 0.134, 2, 0.004), rubber); bumper.position.y = 0.037; g.add(bumper);
  const handle = sideExtrude([[-0.05, 0.05], [-0.07, 0.066], [-0.2, 0.118], [-0.25, 0.124], [-0.262, 0.112], [-0.25, 0.098], [-0.2, 0.094], [-0.09, 0.05], [-0.06, 0.036]], 0.03, 0.008, blue); g.add(handle);
  const gripM = sideExtrude([[-0.12, 0.09], [-0.2, 0.122], [-0.245, 0.127], [-0.245, 0.095], [-0.2, 0.09], [-0.135, 0.066]], 0.033, 0.008, rubber); g.add(gripM);
  const eye = new THREE.Mesh(new THREE.TorusGeometry(0.008, 0.0025, 6, 14), blue); eye.rotation.y = Math.PI / 2; eye.position.set(0, 0.112, -0.266); g.add(eye);
  return shadows(g);
}

export function makeWaxBrush() {
  const g = new THREE.Group(); const green = plastic(0x14a37a, 0.4);
  const foam = new THREE.Mesh(new RoundedBoxGeometry(0.052, 0.03, 0.104, 5, 0.014), M({ color: 0x0c0c0d, roughness: 1, bumpMap: fuzzTexture('#555', ['#000', '#999'], 3000, 128), bumpScale: 1.5 })); foam.position.y = 0.015; g.add(foam);
  const plate = new THREE.Mesh(new RoundedBoxGeometry(0.056, 0.012, 0.108, 3, 0.005), green); plate.position.y = 0.036; g.add(plate);
  const handle = sideExtrude([[-0.02, 0.04], [-0.05, 0.062], [-0.15, 0.118], [-0.185, 0.122], [-0.19, 0.108], [-0.15, 0.094], [-0.06, 0.042]], 0.026, 0.008, green); g.add(handle);
  const gripM = sideExtrude([[-0.09, 0.076], [-0.15, 0.121], [-0.182, 0.124], [-0.182, 0.106], [-0.15, 0.092], [-0.1, 0.064]], 0.029, 0.008, rubber); g.add(gripM);
  return shadows(g);
}
