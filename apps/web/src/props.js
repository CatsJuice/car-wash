// Set dressing for the wash bay: everything that makes it read as a working detailing studio.
import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import * as P from './models.js';

const M = (o) => new THREE.MeshStandardMaterial(o);
const mat = {
  black: M({ color: 0x131417, roughness: 0.5 }), rubber: M({ color: 0x17181a, roughness: 0.92 }),
  steel: M({ color: 0xc4c8cc, roughness: 0.28, metalness: 1 }), brushed: M({ color: 0x9aa0a6, roughness: 0.42, metalness: 0.9 }),
  dark: M({ color: 0x23262a, roughness: 0.6, metalness: 0.5 }), red: M({ color: 0xcf2a1f, roughness: 0.4 }),
  yellow: M({ color: 0xf2bd0c, roughness: 0.45 }), white: M({ color: 0xe9eaea, roughness: 0.5 }), blue: M({ color: 0x1b6fd1, roughness: 0.42 }),
  grey: M({ color: 0x6d737a, roughness: 0.6 }), orange: M({ color: 0xf0661c, roughness: 0.55 }),
};
const box = (w, h, d, m, r = 0) => new THREE.Mesh(r ? new RoundedBoxGeometry(w, h, d, 3, r) : new THREE.BoxGeometry(w, h, d), m);
const cyl = (r0, r1, h, m, seg = 24, open = false) => new THREE.Mesh(new THREE.CylinderGeometry(r0, r1, h, seg, 1, open), m);
const at = (o, x, y, z) => { o.position.set(x, y, z); return o; };
const add = (g, o, x = 0, y = 0, z = 0) => { o.position.set(x, y, z); g.add(o); return o; };
const shadows = (g) => { g.traverse((o) => { if (o.isMesh) { o.castShadow = true; o.receiveShadow = true; } }); return g; };
const tube = (pts, r, m, seg = 40) => new THREE.Mesh(new THREE.TubeGeometry(new THREE.CatmullRomCurve3(pts.map((p) => new THREE.Vector3(...p))), seg, r, 8), m);

function sign(w, h, draw, emissive = 0) {
  const cv = document.createElement('canvas'); cv.width = Math.round(512 * Math.max(1, w / h)); cv.height = Math.round(512 * Math.max(1, h / w));
  draw(cv.getContext('2d'), cv.width, cv.height);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 8;
  const m = emissive ? new THREE.MeshBasicMaterial({ map: t, color: new THREE.Color(emissive, emissive, emissive), toneMapped: false }) : M({ map: t, roughness: 0.55 });
  return new THREE.Mesh(new THREE.PlaneGeometry(w, h), m);
}

function caster(r = 0.035) {
  const g = new THREE.Group();
  const w = cyl(r, r, 0.022, mat.rubber, 16); w.rotation.z = Math.PI / 2; w.position.y = r; g.add(w);
  add(g, box(0.03, 0.012, 0.05, mat.brushed), 0, r * 2 + 0.006, 0.01);
  for (const s of [-1, 1]) add(g, box(0.003, r * 1.3, 0.03, mat.brushed), s * 0.014, r * 1.4, 0.005);
  return g;
}

// ---- three-tier detailing cart, stocked
function cart() {
  const g = new THREE.Group(); const W = 0.72, D = 0.42;
  for (const sx of [-1, 1]) for (const sz of [-1, 1]) { add(g, cyl(0.012, 0.012, 0.82, mat.brushed, 10), sx * (W / 2 - 0.02), 0.5, sz * (D / 2 - 0.02)); add(g, caster(), sx * (W / 2 - 0.02), 0, sz * (D / 2 - 0.02)); }
  for (const y of [0.16, 0.5, 0.86]) {
    add(g, box(W, 0.012, D, mat.dark, 0.004), 0, y, 0);
    for (const [w, d, x, z] of [[W, 0.012, 0, D / 2 - 0.006], [W, 0.012, 0, -D / 2 + 0.006], [0.012, D, W / 2 - 0.006, 0], [0.012, D, -W / 2 + 0.006, 0]]) add(g, box(w, 0.05, d, mat.dark), x, y + 0.03, z);
    add(g, box(W - 0.03, 0.003, D - 0.03, mat.rubber), 0, y + 0.008, 0);
  }
  const handle = tube([[W / 2, 0.86, -D / 2 + 0.03], [W / 2 + 0.08, 0.95, -D / 2 + 0.03], [W / 2 + 0.08, 0.95, D / 2 - 0.03], [W / 2, 0.86, D / 2 - 0.03]], 0.011, mat.brushed, 24); g.add(handle);
  // stock
  const stock = [
    { color: 0x2f9be0, clear: true, type: 'trigger', label: ['玻璃清洁', 'GLASS'], band: '#1d6fb0' }, { color: 0xf2f0ea, type: 'trigger', label: ['内饰清洁', 'INTERIOR'], band: '#3d8f5c' },
    { color: 0xe0b020, clear: true, type: 'trigger', label: ['快速釉', 'QUICK DETAIL'], band: '#b07a10' }, { color: 0x1c1d20, type: 'cap', cap: 0xcf2a1f, label: ['镀膜蜡', 'CERAMIC WAX'], band: '#8c1d16' },
    { color: 0xd94a8c, clear: true, type: 'pump', label: ['润滑液', 'CLAY LUBE'], band: '#a02a62' }, { color: 0xf2f0ea, type: 'cap', cap: 0x1b6fd1, label: ['研磨剂', 'COMPOUND'], band: '#1b4f96' },
  ];
  stock.forEach((o, i) => { const b = P.makePropBottle(o); b.rotation.y = Math.PI / 2 + (Math.random() - 0.5) * 0.7; add(g, b, -0.27 + i * 0.105, 0.872, -0.1 + (i % 2) * 0.05); });
  add(g, polisher(), 0.1, 0.9, 0.11).rotation.y = 0.5;
  for (let i = 0; i < 5; i++) add(g, box(0.26, 0.022, 0.2, M({ color: [0x3a78c9, 0x7d848c, 0xf07a1c, 0x7d848c, 0xd9d43a][i], roughness: 1 }), 0.009), -0.2 + (i % 2) * 0.008, 0.523 + i * 0.023, 0).rotation.y = (Math.random() - 0.5) * 0.12;
  for (let i = 0; i < 4; i++) add(g, pad([0xe8662a, 0xf2f2f2, 0x15171a, 0x2d6fd1][i]), 0.19, 0.525 + i * 0.027, 0.02);
  add(g, box(0.2, 0.09, 0.12, M({ color: 0x2e63b8, roughness: 0.7 }), 0.006), 0.2, 0.555, -0.13);     // glove box
  add(g, bucket(0x16181b, 0.13, 0.22), -0.2, 0.172, 0); add(g, sprayerPump(), 0.18, 0.172, 0.02);
  return shadows(g);
}

function pad(color, r = 0.075) {
  const g = new THREE.Group();
  add(g, cyl(r, r * 0.93, 0.022, M({ color, roughness: 1 }), 28), 0, 0.011, 0);
  add(g, cyl(r * 0.8, r * 0.8, 0.003, M({ color: 0x1a1a1a, roughness: 1 }), 24), 0, 0.0235, 0);
  return g;
}

// dual-action polisher
function polisher() {
  const g = new THREE.Group();
  const body = cyl(0.03, 0.034, 0.26, mat.black, 20); body.rotation.z = Math.PI / 2; add(g, body, 0, 0.03, 0);
  const grip = cyl(0.031, 0.031, 0.1, mat.rubber, 20); grip.rotation.z = Math.PI / 2; add(g, grip, -0.05, 0.03, 0);
  add(g, box(0.09, 0.07, 0.07, mat.red, 0.02), 0.12, 0.03, 0);
  add(g, cyl(0.022, 0.03, 0.05, mat.brushed, 16), 0.13, -0.02, 0);
  add(g, pad(0xe8662a, 0.07), 0.13, -0.07, 0);
  const cord = tube([[-0.13, 0.03, 0], [-0.2, 0.02, 0.02], [-0.27, -0.02, 0.06]], 0.005, mat.rubber, 12); g.add(cord);
  return g;
}

function sprayerPump() {      // 2 L pump-up pressure sprayer
  const g = new THREE.Group();
  const body = new THREE.Mesh(new THREE.LatheGeometry([[0, 0], [0.07, 0], [0.078, 0.01], [0.078, 0.17], [0.06, 0.21], [0.03, 0.23]].map(([r, y]) => new THREE.Vector2(r, y)), 28), M({ color: 0xf0f0ec, roughness: 0.35 })); g.add(body);
  add(g, cyl(0.032, 0.032, 0.03, mat.orange, 20), 0, 0.245, 0); add(g, cyl(0.008, 0.008, 0.06, mat.orange, 8), 0, 0.29, 0);
  const h = box(0.1, 0.02, 0.025, mat.orange, 0.008); add(g, h, 0, 0.32, 0);
  g.add(tube([[0.03, 0.23, 0], [0.09, 0.26, 0], [0.12, 0.2, 0.02]], 0.004, mat.black, 12));
  return g;
}

// wash bucket with handle, rim and grit guard; `suds` fills it with lather
function bucket(color, r = 0.17, h = 0.3, suds = false) {
  const g = new THREE.Group(); const m = M({ color, roughness: 0.4, side: THREE.DoubleSide });
  add(g, cyl(r, r * 0.8, h, m, 32, true), 0, h / 2, 0);
  add(g, cyl(r * 0.8, r * 0.8, 0.006, m, 32), 0, 0.003, 0);
  const rim = new THREE.Mesh(new THREE.TorusGeometry(r + 0.004, 0.007, 8, 36), m); rim.rotation.x = Math.PI / 2; add(g, rim, 0, h, 0);
  for (const y of [h * 0.82, h * 0.72]) { const rb = new THREE.Mesh(new THREE.TorusGeometry(r * (0.8 + 0.2 * y / h) + 0.002, 0.004, 6, 36), m); rb.rotation.x = Math.PI / 2; add(g, rb, 0, y, 0); }
  const R = r + 0.012, th = Math.PI / 2 + 1.2;       // bail handle resting against the side
  const hd = new THREE.Mesh(new THREE.TorusGeometry(R, 0.004, 6, 28, Math.PI), mat.steel); hd.rotation.x = th; add(g, hd, 0, h - 0.02, 0);
  const gripM = cyl(0.011, 0.011, 0.09, mat.white, 10); gripM.rotation.z = Math.PI / 2; add(g, gripM, 0, h - 0.02 + R * Math.cos(th), R * Math.sin(th));
  if (suds) {
    const geo = new THREE.SphereGeometry(r * 0.94, 24, 12, 0, Math.PI * 2, 0, Math.PI / 2); const p = geo.attributes.position;
    for (let i = 0; i < p.count; i++) p.setY(i, p.getY(i) * 0.22 + Math.sin(p.getX(i) * 60) * Math.cos(p.getZ(i) * 55) * 0.006);
    geo.computeVertexNormals(); add(g, new THREE.Mesh(geo, M({ color: 0xf6f8fa, roughness: 0.9 })), 0, h * 0.8, 0);
  } else if (r > 0.15) {
    const w = new THREE.Mesh(new THREE.CircleGeometry(r * 0.93, 32), M({ color: 0xb9d2de, roughness: 0.04, transparent: true, opacity: 0.8 })); w.rotation.x = -Math.PI / 2; add(g, w, 0, h * 0.74, 0);
  }
  return g;
}

// rolling detailer's stool with a tool tray
function stool() {
  const g = new THREE.Group();
  add(g, cyl(0.19, 0.19, 0.07, M({ color: 0x1a1b1e, roughness: 0.75 }), 32), 0, 0.44, 0);
  add(g, cyl(0.2, 0.2, 0.012, mat.red, 32), 0, 0.4, 0);
  add(g, cyl(0.022, 0.022, 0.24, mat.steel, 14), 0, 0.28, 0); add(g, cyl(0.035, 0.035, 0.1, mat.black, 14), 0, 0.2, 0);
  add(g, cyl(0.24, 0.24, 0.035, mat.dark, 32), 0, 0.13, 0); add(g, cyl(0.245, 0.245, 0.02, mat.dark, 32, true), 0, 0.155, 0);
  for (let i = 0; i < 5; i++) { const a = i / 5 * Math.PI * 2; const c = caster(0.03); c.rotation.y = a; add(g, c, Math.cos(a) * 0.21, 0, Math.sin(a) * 0.21); const arm = box(0.21, 0.02, 0.03, mat.dark); arm.rotation.y = -a; add(g, arm, Math.cos(a) * 0.11, 0.085, Math.sin(a) * 0.11); }
  return shadows(g);
}

// wet / dry shop vacuum
function vacuum() {
  const g = new THREE.Group();
  add(g, cyl(0.2, 0.2, 0.42, mat.steel, 32), 0, 0.33, 0);
  for (const y of [0.16, 0.5]) { const rb = new THREE.Mesh(new THREE.TorusGeometry(0.202, 0.006, 6, 36), mat.brushed); rb.rotation.x = Math.PI / 2; add(g, rb, 0, y, 0); }
  add(g, cyl(0.17, 0.205, 0.16, mat.black, 32), 0, 0.62, 0); add(g, cyl(0.1, 0.17, 0.05, mat.black, 32), 0, 0.725, 0);
  add(g, box(0.16, 0.03, 0.04, mat.red, 0.012), 0, 0.77, 0);
  for (let i = 0; i < 4; i++) { const a = i / 4 * Math.PI * 2 + 0.78; const c = caster(0.03); add(g, c, Math.cos(a) * 0.22, 0, Math.sin(a) * 0.22); add(g, box(0.07, 0.03, 0.05, mat.black), Math.cos(a) * 0.2, 0.1, Math.sin(a) * 0.2).rotation.y = -a; }
  add(g, cyl(0.032, 0.032, 0.05, mat.black, 14), 0.2, 0.3, 0).rotation.z = Math.PI / 2;
  const hoseM = M({ color: 0x1b1c1f, roughness: 0.7 });
  const pts = [[0.22, 0.3, 0], [0.42, 0.26, 0.05], [0.56, 0.06, 0.2], [0.42, 0.04, 0.46], [0.12, 0.04, 0.5], [-0.1, 0.05, 0.38], [-0.18, 0.3, 0.3], [-0.2, 0.62, 0.26]];
  g.add(tube(pts, 0.022, hoseM, 60));
  const wand = cyl(0.016, 0.016, 0.5, mat.brushed, 12); wand.rotation.z = 0.08; add(g, wand, -0.2, 0.86, 0.26);
  return shadows(g);
}

// horizontal-tank air compressor
function compressor() {
  const g = new THREE.Group();
  const tank = cyl(0.17, 0.17, 0.62, mat.red, 28); tank.rotation.z = Math.PI / 2; add(g, tank, 0, 0.3, 0);
  for (const s of [-1, 1]) { const cap = new THREE.Mesh(new THREE.SphereGeometry(0.17, 24, 12), mat.red); cap.scale.x = 0.45; add(g, cap, s * 0.31, 0.3, 0); }
  add(g, box(0.26, 0.16, 0.2, mat.black, 0.02), -0.08, 0.56, 0); add(g, cyl(0.07, 0.07, 0.16, mat.dark, 20), 0.14, 0.56, 0).rotation.x = Math.PI / 2;
  for (let i = 0; i < 6; i++) add(g, box(0.27, 0.006, 0.21, mat.dark), -0.08, 0.5 + i * 0.024, 0);
  add(g, cyl(0.035, 0.035, 0.015, mat.white, 20), 0.28, 0.5, 0.11).rotation.x = Math.PI / 2;      // gauge
  for (const s of [-1, 1]) { const w = cyl(0.09, 0.09, 0.04, mat.rubber, 20); w.rotation.x = Math.PI / 2; add(g, w, 0.22, 0.09, s * 0.2); add(g, box(0.03, 0.12, 0.03, mat.black), -0.24, 0.06, s * 0.1); }
  g.add(tube([[-0.3, 0.42, -0.1], [-0.4, 0.6, -0.1], [-0.4, 0.75, 0.1], [-0.3, 0.42, 0.1]], 0.012, mat.black, 20));
  const coil = M({ color: 0xf0661c, roughness: 0.5 });
  for (let i = 0; i < 7; i++) { const t = new THREE.Mesh(new THREE.TorusGeometry(0.1, 0.008, 6, 24), coil); t.rotation.y = Math.PI / 2; add(g, t, 0.36 + i * 0.017, 0.52, -0.02); }
  return shadows(g);
}

function tireStack() {
  const g = new THREE.Group(); const tm = M({ color: 0x151618, roughness: 0.92 });
  const prof = [[0.2, -0.085], [0.215, -0.1], [0.27, -0.112], [0.315, -0.11], [0.338, -0.09], [0.343, -0.05], [0.343, 0.05], [0.338, 0.09], [0.315, 0.11], [0.27, 0.112], [0.215, 0.1], [0.2, 0.085]].map(([r, y]) => new THREE.Vector2(r, y));
  const geo = new THREE.LatheGeometry(prof, 48);
  for (let i = 0; i < 4; i++) {
    const ox = (i % 2) * 0.02 - 0.01, oz = ((i * 7) % 3) * 0.014, y = 0.113 + i * 0.226;
    add(g, new THREE.Mesh(geo, tm), ox, y, oz).rotation.y = i * 1.3;
    // tread grooves and the bead
    for (const r of [0.3445, 0.3445, 0.3445]) for (const dy of [-0.05, 0, 0.05]) { const t = new THREE.Mesh(new THREE.TorusGeometry(r, 0.0035, 4, 48), M({ color: 0x050506, roughness: 1 })); t.rotation.x = Math.PI / 2; add(g, t, ox, y + dy, oz); }
    add(g, cyl(0.2, 0.2, 0.17, M({ color: 0x0b0b0c, roughness: 0.8, side: THREE.BackSide }), 32, true), ox, y, oz);
  }
  // an alloy wheel still in the top tyre
  const top = 0.113 + 3 * 0.226, ox = 0.01, oz = 0.014;
  add(g, cyl(0.2, 0.2, 0.012, mat.dark, 32), ox, top + 0.07, oz); add(g, cyl(0.045, 0.045, 0.03, mat.brushed, 20), ox, top + 0.085, oz);
  const rimR = new THREE.Mesh(new THREE.TorusGeometry(0.195, 0.01, 8, 40), mat.brushed); rimR.rotation.x = Math.PI / 2; add(g, rimR, ox, top + 0.085, oz);
  for (let k = 0; k < 10; k++) { const a = k / 10 * Math.PI * 2; const sp = box(0.15, 0.014, 0.022, mat.brushed, 0.004); sp.rotation.y = -a; add(g, sp, ox + Math.cos(a) * 0.115, top + 0.082, oz + Math.sin(a) * 0.115); }
  return shadows(g);
}

function cone() {
  const g = new THREE.Group();
  add(g, box(0.3, 0.025, 0.3, mat.rubber, 0.01), 0, 0.0125, 0);
  add(g, cyl(0.025, 0.11, 0.52, mat.orange, 24), 0, 0.285, 0);
  add(g, cyl(0.062, 0.084, 0.12, mat.white, 24), 0, 0.33, 0);
  return shadows(g);
}

function wetFloorSign() {
  const g = new THREE.Group();
  const face = () => sign(0.3, 0.62, (c, w, h) => {
    c.fillStyle = '#f2c21a'; c.fillRect(0, 0, w, h); c.fillStyle = '#111'; c.textAlign = 'center'; c.font = `900 ${w * 0.2}px "PingFang SC", sans-serif`; c.fillText('小心地滑', w / 2, h * 0.2);
    c.font = `800 ${w * 0.12}px Arial`; c.fillText('CAUTION', w / 2, h * 0.3); c.fillText('WET FLOOR', w / 2, h * 0.9);
    c.lineWidth = w * 0.035; c.beginPath(); c.moveTo(w / 2, h * 0.38); c.lineTo(w * 0.86, h * 0.76); c.lineTo(w * 0.14, h * 0.76); c.closePath(); c.stroke(); c.font = `900 ${w * 0.3}px Arial`; c.fillText('!', w / 2, h * 0.72);
  });
  for (const s of [-1, 1]) { const f = face(); f.material.side = THREE.DoubleSide; f.rotation.x = -s * 0.24; if (s < 0) f.rotation.y = Math.PI; add(g, f, 0, 0.3, s * 0.075); }
  return shadows(g);
}

// stainless workbench with a lower shelf, stocked
function workbench() {
  const g = new THREE.Group(); const W = 2.2, D = 0.6, H = 0.9;
  add(g, box(W, 0.04, D, mat.brushed, 0.008), 0, H, 0); add(g, box(W, 0.12, 0.02, mat.brushed), 0, H + 0.08, -D / 2 + 0.01);
  add(g, box(W - 0.1, 0.025, D - 0.08, mat.brushed), 0, 0.22, 0);
  for (const sx of [-1, 1]) for (const sz of [-1, 1]) add(g, box(0.045, H, 0.045, mat.brushed), sx * (W / 2 - 0.05), H / 2, sz * (D / 2 - 0.05));
  // drawers
  for (let i = 0; i < 3; i++) { add(g, box(0.5, 0.15, D - 0.06, mat.dark, 0.006), -0.75, 0.79 - i * 0.165, 0.01); add(g, box(0.2, 0.014, 0.02, mat.steel), -0.75, 0.82 - i * 0.165, D / 2 - 0.01); }
  // on top: toolbox, polisher, pads, bottles, towels, tablet
  const tb = new THREE.Group(); add(tb, box(0.46, 0.2, 0.22, mat.red, 0.015), 0, 0.1, 0); add(tb, box(0.47, 0.04, 0.23, mat.black, 0.01), 0, 0.215, 0); add(tb, box(0.18, 0.02, 0.03, mat.steel, 0.008), 0, 0.25, 0);
  for (const s of [-1, 1]) add(tb, box(0.035, 0.05, 0.01, mat.steel), s * 0.14, 0.17, 0.112);
  add(g, tb, 0.75, H + 0.02, -0.08).rotation.y = -0.15;
  add(g, polisher(), 0.15, H + 0.11, 0.05).rotation.y = -0.4;
  for (let i = 0; i < 5; i++) add(g, pad([0xf2f2f2, 0xe8662a, 0x15171a, 0x2d6fd1, 0xd9d43a][i], 0.08), -0.3, H + 0.02 + i * 0.027, -0.1);
  const row = [{ color: 0x9be03a, clear: true, type: 'trigger', label: ['轮毂清洁', 'WHEEL'], band: '#4f8f12' }, { color: 0xf2f0ea, type: 'pump', label: ['皮革护理', 'LEATHER'], band: '#7a4a22' }, { color: 0x2f9be0, clear: true, type: 'trigger', label: ['玻璃清洁', 'GLASS'], band: '#1d6fb0' }, { color: 0x1c1d20, type: 'cap', cap: 0xf2bd0c, label: ['抛光蜡', 'POLISH'], band: '#8a6a08' }];
  row.forEach((o, i) => { const b = P.makePropBottle(o); b.rotation.y = (Math.random() - 0.5) * 0.8; add(g, b, -0.02 + i * 0.1, H + 0.02, -0.2); });
  for (let i = 0; i < 6; i++) add(g, box(0.3, 0.024, 0.22, M({ color: [0x7d848c, 0x3a78c9, 0x7d848c, 0xf07a1c, 0x7d848c, 0xd9d43a][i], roughness: 1 }), 0.01), -0.78, H + 0.032 + i * 0.025, 0).rotation.y = (Math.random() - 0.5) * 0.1;
  const tab = sign(0.26, 0.18, (c, w, h) => { c.fillStyle = '#0d1114'; c.fillRect(0, 0, w, h); c.fillStyle = '#8fb39c'; c.font = `700 ${h * 0.1}px "PingFang SC", sans-serif`; c.fillText('今日工单  精洗 · 全车', w * 0.06, h * 0.16); c.fillStyle = '#39424a'; for (let i = 0; i < 6; i++) { c.fillRect(w * 0.06, h * (0.26 + i * 0.11), w * 0.88, h * 0.07); } c.fillStyle = '#8fb39c'; for (let i = 0; i < 6; i++) c.fillRect(w * 0.06, h * (0.26 + i * 0.11), w * (0.2 + ((i * 37) % 60) / 100), h * 0.07); }, 1.1);
  tab.rotation.x = -0.35; add(g, tab, 0.38, H + 0.12, -0.2); add(g, box(0.27, 0.19, 0.01, mat.black, 0.004), 0.38, H + 0.119, -0.204).rotation.x = -0.35;
  // lower shelf: jugs, bucket, boxes
  ['pre', 'shampoo', 'pre'].forEach((id, i) => add(g, P.makeJug(id), 0.2 + i * 0.17, 0.233, 0.02).rotation.y = (Math.random() - 0.5) * 0.3);
  add(g, bucket(0x16181b, 0.15, 0.27), 0.86, 0.233, 0); add(g, box(0.4, 0.26, 0.3, M({ color: 0xa98356, roughness: 0.9 })), -0.2, 0.363, 0);
  return shadows(g);
}

function extinguisher() {
  const g = new THREE.Group();
  add(g, cyl(0.065, 0.065, 0.42, mat.red, 24), 0, 0.21, 0); const top = new THREE.Mesh(new THREE.SphereGeometry(0.065, 20, 10, 0, Math.PI * 2, 0, Math.PI / 2), mat.red); add(g, top, 0, 0.42, 0);
  add(g, cyl(0.018, 0.018, 0.05, mat.steel, 12), 0, 0.5, 0); add(g, box(0.03, 0.02, 0.12, mat.black, 0.006), 0, 0.535, 0.03); add(g, box(0.03, 0.015, 0.1, mat.black, 0.005), 0, 0.5, 0.045);
  g.add(tube([[0, 0.5, -0.02], [0, 0.46, -0.09], [0, 0.2, -0.085]], 0.01, mat.black, 12));
  const lb = sign(0.1, 0.14, (c, w, h) => { c.fillStyle = '#f2f0ea'; c.fillRect(0, 0, w, h); c.fillStyle = '#cf2a1f'; c.font = `900 ${w * 0.22}px "PingFang SC",sans-serif`; c.textAlign = 'center'; c.fillText('灭火器', w / 2, h * 0.3); c.fillStyle = '#333'; for (let i = 0; i < 5; i++) c.fillRect(w * 0.15, h * (0.45 + i * 0.09), w * 0.7, h * 0.03); });
  add(g, lb, 0, 0.24, 0.0655);
  return shadows(g);
}

function door() {
  const g = new THREE.Group();
  add(g, box(1.0, 2.1, 0.05, M({ color: 0x3a3e44, roughness: 0.55, metalness: 0.3 })), 0, 1.05, 0);
  for (const [w, h, x, y] of [[1.12, 0.07, 0, 2.135], [0.07, 2.17, -0.53, 1.085], [0.07, 2.17, 0.53, 1.085]]) add(g, box(w, h, 0.09, mat.dark), x, y, 0);
  add(g, box(0.34, 0.5, 0.012, M({ color: 0x0c1014, roughness: 0.08, metalness: 0.3 })), 0, 1.55, 0.026);
  add(g, box(0.03, 0.14, 0.02, mat.steel), 0.4, 1.02, 0.035); add(g, box(0.13, 0.022, 0.03, mat.steel, 0.008), 0.35, 1.05, 0.06);
  add(g, box(0.8, 0.22, 0.008, mat.brushed), 0, 0.13, 0.027);
  const ex = sign(0.44, 0.17, (c, w, h) => { c.fillStyle = '#0e8a4a'; c.fillRect(0, 0, w, h); c.fillStyle = '#fff'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.font = `900 ${h * 0.52}px "PingFang SC", sans-serif`; c.fillText('安全出口  EXIT', w / 2, h / 2); }, 1.6);
  add(g, ex, 0, 2.33, 0.03); add(g, box(0.46, 0.19, 0.04, mat.black), 0, 2.33, 0.005);
  return g;
}

// ---- pegboard extras (local frame of the board: x along the wall, y up, z out of the wall)
export function dressPegboard(g, hook) {
  const hung = (o, x, y, z = 0.03) => { add(g, o, x, y, z); return o; };
  // detailing brushes of different sizes
  for (let i = 0; i < 6; i++) {
    const b = new THREE.Group(); const c = [0xcf2a1f, 0x16181b, 0xf2bd0c, 0x16181b, 0x1b6fd1, 0x16181b][i]; const r = 0.008 + (i % 3) * 0.003;
    add(b, cyl(0.007, 0.009, 0.16, M({ color: c, roughness: 0.45 }), 10), 0, -0.08, 0); add(b, cyl(r, r * 0.9, 0.022, mat.steel, 12), 0, -0.17, 0);
    add(b, cyl(r * 1.25, r * 0.95, 0.05, M({ color: i % 2 ? 0x2a2420 : 0xe9dfc8, roughness: 0.9 }), 12), 0, -0.205, 0);
    hung(b, 0.3 + i * 0.07, 0.62); hook(0.3 + i * 0.07, 0.625, 0.05);
  }
  // polishing pads on long pegs
  for (let k = 0; k < 3; k++) for (let i = 0; i < 3; i++) { const p = pad([0xe8662a, 0xf2f2f2, 0x2d6fd1][k], 0.07); p.rotation.x = Math.PI / 2; hung(p, 1.15 + k * 0.2, 0.33, 0.03 + i * 0.026); if (!i) hook(1.15 + k * 0.2, 0.33, 0.12); }
  // masking tape rolls
  for (let i = 0; i < 4; i++) { const t = new THREE.Mesh(new THREE.TorusGeometry(0.04, 0.014, 8, 24), M({ color: [0xe9dfa8, 0x2d6fd1, 0xe9dfa8, 0x3d8f5c][i], roughness: 0.8 })); hung(t, 0.3 + (i % 2) * 0.005, 0.2, 0.03 + i * 0.03); } hook(0.3, 0.235, 0.14);
  // spare triggers, clay bar tin, scraper set in a small bin
  const bin = new THREE.Group(); add(bin, box(0.3, 0.1, 0.11, M({ color: 0x1b6fd1, roughness: 0.5 }), 0.008), 0, 0, 0.06); add(bin, box(0.28, 0.02, 0.1, mat.black), 0, 0.045, 0.06);
  for (let i = 0; i < 4; i++) { const h = P.triggerHead(0x111214, i % 2 ? 0xcf2a1f : 0xeeeeea); h.rotation.set(0.4, i * 1.3, 0.3); add(bin, h, -0.09 + i * 0.06, 0.03, 0.06); }
  hung(bin, 0.72, 0.24, 0);
  // a row of extra product on a short shelf
  const extra = [{ color: 0x9be03a, clear: true, type: 'trigger', label: ['轮毂清洁', 'WHEEL'], band: '#4f8f12' }, { color: 0x2f9be0, clear: true, type: 'trigger', label: ['玻璃清洁', 'GLASS'], band: '#1d6fb0' }, { color: 0xf2f0ea, type: 'trigger', label: ['内饰清洁', 'INTERIOR'], band: '#3d8f5c' }, { color: 0xe0b020, clear: true, type: 'trigger', label: ['快速釉', 'QUICK DETAIL'], band: '#b07a10' }, { color: 0x1c1d20, type: 'cap', cap: 0xcf2a1f, label: ['镀膜蜡', 'CERAMIC WAX'], band: '#8c1d16' }, { color: 0xf2f0ea, type: 'pump', label: ['皮革护理', 'LEATHER'], band: '#7a4a22' }, { color: 0xd94a8c, clear: true, type: 'pump', label: ['润滑液', 'CLAY LUBE'], band: '#a02a62' }];
  extra.forEach((o, i) => { const b = P.makePropBottle(o); b.rotation.y = (Math.random() - 0.5) * 0.5; hung(b, -2.3 + i * 0.105, 1.483, 0.095); });
  for (const id of ['shine', 'iron', 'tire']) for (let i = 0; i < 2; i++) { const b = P.makeBottle(id); b.rotation.y = (Math.random() - 0.5) * 0.5; hung(b, -1.45 + ['shine', 'iron', 'tire'].indexOf(id) * 0.27 + i * 0.1, 1.483, 0.095); }
}

// ---- everything on the floor and walls of the bay
export function dressRoom(g, R) {
  const { W, L, H } = R; const xr = W / 2, zb = -L / 2, zf = L / 2;

  add(g, cart(), -xr + 0.75, 0, -3.55).rotation.y = Math.PI / 2 + 0.12;
  add(g, stool(), -2.75, 0, 2.7);
  add(g, vacuum(), xr - 0.85, 0, 4.1).rotation.y = 2.2;
  add(g, compressor(), xr - 0.55, 0, -2.6).rotation.y = Math.PI / 2;
  add(g, tireStack(), -xr + 0.55, 0, -5.4);
  add(g, cone(), 2.5, 0, 5.2); add(g, cone(), -2.6, 0, 5.3).rotation.y = 0.5;
  add(g, wetFloorSign(), 2.95, 0, 4.2).rotation.y = 0.6;
  add(g, workbench(), xr - 0.36, 0, 1.6).rotation.y = -Math.PI / 2;
  add(g, extinguisher(), -xr + 0.14, 0, 5.3).rotation.y = Math.PI / 2;

  // wash buckets: one rinse, one with suds
  add(g, shadows(bucket(0x1b6fd1, 0.17, 0.3)), -xr + 0.7, 0, 3.6); add(g, shadows(bucket(0xcf2a1f, 0.17, 0.3, true)), -xr + 1.15, 0, 3.78);
  const kn = box(0.46, 0.035, 0.26, M({ color: 0x2b2e33, roughness: 0.95 }), 0.015); add(g, kn, -xr + 1.7, 0.02, 3.5).rotation.y = 0.3; kn.castShadow = true;
  // step stool
  const st = new THREE.Group(); add(st, box(0.42, 0.03, 0.26, mat.grey, 0.01), 0, 0.42, -0.06); add(st, box(0.42, 0.03, 0.2, mat.grey, 0.01), 0, 0.21, 0.14);
  for (const s of [-1, 1]) { add(st, box(0.025, 0.42, 0.025, mat.brushed), s * 0.2, 0.21, -0.17).rotation.x = -0.1; add(st, box(0.025, 0.46, 0.025, mat.brushed), s * 0.2, 0.21, 0.2).rotation.x = 0.35; }
  add(g, shadows(st), -xr + 0.6, 0, 2.6).rotation.y = Math.PI / 2;
  // squeegee and mop leaning on the wall, trash bin
  const sq = new THREE.Group(); add(sq, cyl(0.013, 0.013, 1.4, M({ color: 0xc9ccd0, roughness: 0.35, metalness: 1 }), 10), 0, 0.7, 0); add(sq, box(0.6, 0.04, 0.03, mat.black), 0, 0.02, 0); add(sq, box(0.6, 0.03, 0.008, mat.rubber), 0, 0.0, 0.012);
  sq.rotation.set(0, 0, 0.16); add(g, shadows(sq), xr - 0.3, 0.02, 3.2).rotation.y = Math.PI / 2;
  const bin = new THREE.Group(); add(bin, cyl(0.2, 0.16, 0.6, mat.dark, 28), 0, 0.3, 0); add(bin, cyl(0.21, 0.21, 0.04, mat.black, 28), 0, 0.62, 0); add(bin, cyl(0.09, 0.09, 0.042, M({ color: 0x050505 }), 20), 0, 0.622, 0);
  add(g, shadows(bin), -xr + 0.4, 0, -4.4);

  // ---- walls
  const trim = M({ color: 0x1b1d20, roughness: 0.5, metalness: 0.5 });
  // baseboards, splash-panel seams and the cap rail on top of the panels
  for (const [w, d, x, z] of [[0.03, L, -xr + 0.015, 0], [0.03, L, xr - 0.015, 0], [W, 0.03, 0, zb + 0.015]]) add(g, box(w, 0.1, d, trim), x, 0.05, z);
  add(g, box(0.025, 0.03, L, mat.brushed), xr - 0.02, 1.5, 0); add(g, box(W, 0.03, 0.025, mat.brushed), 0, 1.5, zb + 0.02); add(g, box(0.025, 0.03, L, mat.brushed), -xr + 0.02, 0.8, 0);
  for (let z = -L / 2 + 1.2; z < L / 2; z += 1.2) { add(g, box(0.012, 1.5, 0.02, mat.brushed), xr - 0.012, 0.75, z); add(g, box(0.012, 0.8, 0.02, mat.brushed), -xr + 0.012, 0.4, z); }
  for (let x = -W / 2 + 1.2; x < W / 2; x += 1.2) add(g, box(0.02, 1.5, 0.012, mat.brushed), x, 0.75, zb + 0.012);
  for (const sx of [-1, 1]) add(g, box(0.06, H, 0.06, trim), sx * (xr - 0.03), H / 2, zb + 0.03);
  // back wall: illuminated shop sign, service menu, door, clock
  const logo = sign(2.6, 0.62, (c, w, h) => {
    c.fillStyle = '#0b0d0f'; c.fillRect(0, 0, w, h); c.strokeStyle = '#eafff2'; c.lineWidth = h * 0.035; c.strokeRect(h * 0.08, h * 0.08, w - h * 0.16, h - h * 0.16);
    c.fillStyle = '#eafff2'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.font = `900 ${h * 0.46}px "PingFang SC", sans-serif`; c.fillText('净界', w * 0.2, h * 0.5);
    c.font = `800 ${h * 0.3}px "Helvetica Neue", Arial`; c.fillText('DETAIL LAB', w * 0.6, h * 0.4); c.font = `500 ${h * 0.13}px "Helvetica Neue", Arial`; c.fillText('PREMIUM  HAND  WASH  ·  CERAMIC  ·  PPF', w * 0.6, h * 0.7);
  }, 1.7);
  add(g, logo, -0.4, 2.05, zb + 0.056); add(g, box(2.68, 0.7, 0.06, trim), -0.4, 2.05, zb + 0.02);
  const menu = sign(1.0, 1.3, (c, w, h) => {
    c.fillStyle = '#14171a'; c.fillRect(0, 0, w, h); c.fillStyle = '#8fb39c'; c.font = `900 ${w * 0.085}px "PingFang SC", sans-serif`; c.fillText('精洗服务 SERVICE MENU', w * 0.07, h * 0.09); c.fillRect(w * 0.07, h * 0.115, w * 0.86, h * 0.006);
    const rows = [['标准精洗', '¥ 128'], ['轮毂深度除铁粉', '¥ 98'], ['内饰深度清洁', '¥ 380'], ['漆面去污打蜡', '¥ 480'], ['镀晶 9H', '¥ 2,980'], ['全车隐形车衣', '¥ 12,800'], ['发动机舱清洗', '¥ 198'], ['玻璃镀膜', '¥ 298']];
    rows.forEach(([a, b], i) => { const y = h * (0.2 + i * 0.092); c.fillStyle = '#e8ecef'; c.font = `600 ${w * 0.062}px "PingFang SC", sans-serif`; c.textAlign = 'left'; c.fillText(a, w * 0.07, y); c.textAlign = 'right'; c.fillStyle = '#f2c21a'; c.fillText(b, w * 0.93, y); c.fillStyle = '#2c3237'; c.fillRect(w * 0.07, y + h * 0.022, w * 0.86, h * 0.003); });
    c.textAlign = 'left'; c.fillStyle = '#7b848c'; c.font = `500 ${w * 0.042}px "PingFang SC", sans-serif`; c.fillText('营业时间 09:00 – 21:00 · 预约优先', w * 0.07, h * 0.95);
  });
  add(g, menu, 2.3, 1.75, zb + 0.046); add(g, box(1.06, 1.36, 0.04, trim), 2.3, 1.75, zb + 0.02);
  add(g, door(), -3.2, 0, zb + 0.03);
  const clock = sign(0.42, 0.42, (c, w) => { const r = w / 2; c.fillStyle = '#f2f0ea'; c.beginPath(); c.arc(r, r, r, 0, 7); c.fill(); c.strokeStyle = '#16181b'; c.lineWidth = w * 0.05; c.beginPath(); c.arc(r, r, r * 0.94, 0, 7); c.stroke(); c.lineWidth = w * 0.02; for (let i = 0; i < 12; i++) { const a = i / 12 * Math.PI * 2; c.beginPath(); c.moveTo(r + Math.cos(a) * r * 0.74, r + Math.sin(a) * r * 0.74); c.lineTo(r + Math.cos(a) * r * 0.86, r + Math.sin(a) * r * 0.86); c.stroke(); } c.lineWidth = w * 0.035; c.beginPath(); c.moveTo(r, r); c.lineTo(r + r * 0.42, r - r * 0.25); c.stroke(); c.lineWidth = w * 0.025; c.beginPath(); c.moveTo(r, r); c.lineTo(r - r * 0.1, r - r * 0.7); c.stroke(); });
  clock.geometry = new THREE.CircleGeometry(0.21, 40); add(g, clock, 3.5, 2.75, zb + 0.04); add(g, cyl(0.225, 0.225, 0.03, trim, 40), 3.5, 2.75, zb + 0.02).rotation.x = Math.PI / 2;
  // right wall: electrical panel with conduit, safety notice, hose reel plumbing
  const ep = new THREE.Group(); add(ep, box(0.5, 0.7, 0.14, mat.grey, 0.01), 0, 0, 0); add(ep, box(0.44, 0.64, 0.01, M({ color: 0x7c838a, roughness: 0.5 })), 0, 0, 0.072); add(ep, box(0.03, 0.09, 0.02, mat.black), 0.18, 0, 0.085);
  add(ep, sign(0.12, 0.1, (c, w, h) => { c.fillStyle = '#f2c21a'; c.fillRect(0, 0, w, h); c.fillStyle = '#111'; c.beginPath(); c.moveTo(w * 0.55, h * 0.1); c.lineTo(w * 0.35, h * 0.55); c.lineTo(w * 0.5, h * 0.55); c.lineTo(w * 0.42, h * 0.92); c.lineTo(w * 0.68, h * 0.42); c.lineTo(w * 0.52, h * 0.42); c.closePath(); c.fill(); }), -0.1, 0.2, 0.079);
  add(ep, cyl(0.015, 0.015, 1.6, mat.brushed, 10), -0.15, 1.15, 0); add(ep, cyl(0.015, 0.015, 1.6, mat.brushed, 10), 0.12, 1.15, 0);
  add(g, ep, xr - 0.08, 1.75, -4.4).rotation.y = -Math.PI / 2;
  const notice = sign(0.6, 0.8, (c, w, h) => {
    c.fillStyle = '#f2f0ea'; c.fillRect(0, 0, w, h); c.fillStyle = '#1b6fd1'; c.fillRect(0, 0, w, h * 0.16); c.fillStyle = '#fff'; c.font = `900 ${w * 0.1}px "PingFang SC", sans-serif`; c.textAlign = 'center'; c.fillText('施工规范 SOP', w / 2, h * 0.11);
    c.textAlign = 'left'; c.fillStyle = '#222'; c.font = `600 ${w * 0.062}px "PingFang SC", sans-serif`;
    ['① 先轮毂 后车身', '② 预洗 软化泥沙', '③ 两桶法 手套正洗', '④ 自上而下 冲净', '⑤ 风枪 + 毛巾收水', '⑥ 轮胎上光 交车检查'].forEach((t, i) => c.fillText(t, w * 0.08, h * (0.28 + i * 0.105)));
  });
  add(g, notice, xr - 0.02, 2.2, -1.2).rotation.y = -Math.PI / 2;
  const ppe = sign(0.9, 0.3, (c, w, h) => { c.fillStyle = '#1b6fd1'; c.fillRect(0, 0, w, h); c.fillStyle = '#fff'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.font = `900 ${h * 0.34}px "PingFang SC", sans-serif`; c.fillText('请佩戴手套与护目镜', w / 2, h * 0.36); c.font = `700 ${h * 0.2}px Arial`; c.fillText('WEAR GLOVES & EYE PROTECTION', w / 2, h * 0.72); });
  add(g, ppe, xr - 0.02, 2.25, 4.2).rotation.y = -Math.PI / 2;
  // water supply along the right wall down to the pressure washer and reel
  const pipe = M({ color: 0x2b62b0, roughness: 0.4, metalness: 0.3 });
  add(g, cyl(0.022, 0.022, L - 1, pipe, 12), xr - 0.06, 3.05, 0).rotation.x = Math.PI / 2;
  for (let z = -L / 2 + 1; z < L / 2; z += 1.5) add(g, box(0.05, 0.06, 0.03, mat.brushed), xr - 0.04, 3.05, z);
  add(g, cyl(0.022, 0.022, 1.5, pipe, 12), xr - 0.06, 2.3, zb + 1.6);
  const valve = cyl(0.03, 0.03, 0.02, mat.red, 16); add(g, valve, xr - 0.1, 2.0, zb + 1.6).rotation.z = Math.PI / 2;
  // hose reel: back plate, arm, hose running to the washer and a short lead hanging down
  add(g, box(0.02, 0.5, 0.36, mat.dark), xr - 0.03, 1.5, zb + 1.6);
  for (let i = 0; i < 5; i++) { const t = new THREE.Mesh(new THREE.TorusGeometry(0.2 - i * 0.004, 0.012, 8, 40), M({ color: 0x1a1b1d, roughness: 0.7 })); t.rotation.y = Math.PI / 2; add(g, t, xr - 0.2 + i * 0.022, 1.5, zb + 1.6); }
  for (const s of [-1, 1]) add(g, cyl(0.24, 0.24, 0.012, mat.red, 32), xr - 0.155 + s * 0.075, 1.5, zb + 1.6).rotation.z = Math.PI / 2;
  g.add(tube([[xr - 0.16, 1.3, zb + 1.6], [xr - 0.2, 0.7, zb + 1.45], [xr - 0.35, 0.12, zb + 1.2], [xr - 0.5, 0.06, zb + 0.95]], 0.011, M({ color: 0x151618, roughness: 0.7 }), 30));
  g.add(tube([[xr - 0.16, 1.32, zb + 1.72], [xr - 0.3, 0.5, zb + 2.0], [xr - 0.7, 0.04, zb + 2.5], [xr - 1.4, 0.03, zb + 2.9], [xr - 1.9, 0.03, zb + 2.5], [xr - 2.3, 0.03, zb + 2.8]], 0.011, M({ color: 0x151618, roughness: 0.7 }), 60));

  // ---- ceiling: ventilation duct, sprinkler line, cable tray, light rails
  const ductM = M({ color: 0x8e949a, roughness: 0.45, metalness: 0.9 });
  add(g, cyl(0.22, 0.22, L - 0.6, ductM, 24), -xr + 0.9, H - 0.42, 0).rotation.x = Math.PI / 2;
  for (let z = -L / 2 + 0.8; z < L / 2; z += 1.2) { const fl = new THREE.Mesh(new THREE.TorusGeometry(0.225, 0.012, 6, 28), ductM); add(g, fl, -xr + 0.9, H - 0.42, z); add(g, cyl(0.006, 0.006, 0.2, mat.steel, 6), -xr + 0.9, H - 0.1, z); }
  for (const z of [-3.6, 0, 3.6]) { add(g, box(0.36, 0.05, 0.5, mat.dark), -xr + 0.9, H - 0.66, z); for (let i = 0; i < 6; i++) add(g, box(0.34, 0.006, 0.02, ductM), -xr + 0.9, H - 0.69, z - 0.2 + i * 0.08); }
  const spr = M({ color: 0xb5281c, roughness: 0.45, metalness: 0.4 });
  add(g, cyl(0.025, 0.025, L - 0.4, spr, 10), xr - 1.2, H - 0.16, 0).rotation.x = Math.PI / 2;
  for (let z = -4.5; z <= 4.5; z += 3) { add(g, cyl(0.012, 0.012, 0.12, spr, 8), xr - 1.2, H - 0.24, z); add(g, cyl(0.03, 0.012, 0.02, mat.steel, 12), xr - 1.2, H - 0.31, z); }
  add(g, box(0.3, 0.05, L - 0.4, mat.dark), xr - 0.4, H - 0.2, 0);
  for (let z = -L / 2 + 0.6; z < L / 2; z += 0.5) add(g, box(0.3, 0.012, 0.02, mat.brushed), xr - 0.4, H - 0.17, z);
  for (const x of [-2.2, 2.2]) for (let z = -4.5; z <= 4.5; z += 3) add(g, cyl(0.004, 0.004, 0.36, mat.steel, 6), x, H - 0.18, z);

  // floor drain: slotted stainless cover over the existing channel
  for (let z = -L / 2 + 1.1; z < L / 2 - 1; z += 0.06) add(g, box(0.16, 0.004, 0.012, M({ color: 0x1a1b1d, roughness: 0.8 })), xr - 1.0, 0.011, z);
}
