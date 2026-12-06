// The wash bay: grating floor, walls, hexagon LED ceiling, light strips and the pegboard chemical wall.
import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';
import * as P from './models.js';
import { dressRoom, dressPegboard } from './props.js';

export const ROOM = { W: 9, L: 12.5, H: 3.7 };
const M = (o) => new THREE.MeshStandardMaterial(o);

function canvasTex(size, draw, repeat) {
  const cv = document.createElement('canvas'); cv.width = cv.height = size;
  draw(cv.getContext('2d'), size);
  const t = new THREE.CanvasTexture(cv); t.wrapS = t.wrapT = THREE.RepeatWrapping; t.anisotropy = 16;
  if (repeat) t.repeat.set(repeat[0], repeat[1]);
  return t;
}

function floorTextures() {
  // interlocking PP grating tiles, 40 cm each
  const draw = (g, s, mode) => {
    g.fillStyle = mode === 'col' ? '#3b3e43' : mode === 'bump' ? '#b0b0b0' : '#707070';
    g.fillRect(0, 0, s, s);
    const cell = s / 12;
    for (let y = 0; y < 12; y++) for (let x = 0; x < 12; x++) {
      const px = x * cell, py = y * cell, pad = cell * 0.16;
      g.fillStyle = mode === 'col' ? '#17181b' : mode === 'bump' ? '#000' : '#d0d0d0';
      g.beginPath(); g.roundRect(px + pad, py + pad, cell - pad * 2, cell - pad * 2, cell * 0.12); g.fill();
    }
    g.strokeStyle = mode === 'col' ? '#222427' : mode === 'bump' ? '#404040' : '#909090'; g.lineWidth = s * 0.012; g.strokeRect(0, 0, s, s);
  };
  const rep = [ROOM.W / 0.4, ROOM.L / 0.4];
  const map = canvasTex(512, (g, s) => draw(g, s, 'col'), rep); map.colorSpace = THREE.SRGBColorSpace;
  const bump = canvasTex(512, (g, s) => draw(g, s, 'bump'), rep);
  const rough = canvasTex(512, (g, s) => draw(g, s, 'rough'), rep);
  return { map, bump, rough };
}

function pegTexture(wm, hm) {
  const t = canvasTex(256, (g, s) => {
    g.fillStyle = '#eceae4'; g.fillRect(0, 0, s, s);
    const n = 4, c = s / n;
    for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
      const gr = g.createRadialGradient(x * c + c / 2, y * c + c / 2 + 1, 1, x * c + c / 2, y * c + c / 2, c * 0.16);
      gr.addColorStop(0, '#0b0b0c'); gr.addColorStop(0.8, '#1a1a1c'); gr.addColorStop(1, '#bdb9b0');
      g.fillStyle = gr; g.beginPath(); g.arc(x * c + c / 2, y * c + c / 2, c * 0.16, 0, 7); g.fill();
    }
  }, [wm / 0.1, hm / 0.1]);
  t.colorSpace = THREE.SRGBColorSpace; return t;
}

function shutterTexture() {
  const t = canvasTex(256, (g, s) => {
    for (let i = 0; i < 8; i++) { const y = i * s / 8; const gr = g.createLinearGradient(0, y, 0, y + s / 8); gr.addColorStop(0, '#5d6268'); gr.addColorStop(0.75, '#474b50'); gr.addColorStop(1, '#22242a'); g.fillStyle = gr; g.fillRect(0, y, s, s / 8); }
  }, [1, 4]);
  t.colorSpace = THREE.SRGBColorSpace; return t;
}

function hexLights(group) {
  const R = 0.62, th = 0.035, y = ROOM.H - 0.35;
  const edges = new Map();
  const cols = 5, rows = 9;
  for (let r = 0; r < rows; r++) for (let c = 0; c < cols; c++) {
    const cx = (c - (cols - 1) / 2) * R * 1.5, cz = (r - (rows - 1) / 2) * R * Math.sqrt(3) + (c % 2 ? R * Math.sqrt(3) / 2 : 0);
    for (let k = 0; k < 6; k++) {
      const a0 = k * Math.PI / 3, a1 = a0 + Math.PI / 3;
      const x0 = cx + R * Math.cos(a0), z0 = cz + R * Math.sin(a0), x1 = cx + R * Math.cos(a1), z1 = cz + R * Math.sin(a1);
      const key = `${Math.round((x0 + x1) * 50)}_${Math.round((z0 + z1) * 50)}`;
      if (!edges.has(key)) edges.set(key, [x0, z0, x1, z1]);
    }
  }
  const im = new THREE.InstancedMesh(new THREE.BoxGeometry(1, th, th * 1.6), new THREE.MeshBasicMaterial({ color: new THREE.Color(7, 7.2, 7.6), toneMapped: false }), edges.size);
  const d = new THREE.Object3D(); let i = 0;
  for (const [x0, z0, x1, z1] of edges.values()) {
    d.position.set((x0 + x1) / 2, y, (z0 + z1) / 2); d.rotation.set(0, -Math.atan2(z1 - z0, x1 - x0), 0); d.scale.set(Math.hypot(x1 - x0, z1 - z0) * 0.96, 1, 1); d.updateMatrix(); im.setMatrixAt(i++, d.matrix);
  }
  group.add(im);
}

function buildWall(pick) {
  // local frame: board in the XY plane facing +Z, origin at the bottom centre of the board
  const g = new THREE.Group();
  const BW = 5.2, BH = 1.75;
  const board = new THREE.Mesh(new THREE.BoxGeometry(BW, BH, 0.02), M({ map: pegTexture(BW, BH), roughness: 0.75 })); board.position.set(0, BH / 2, 0); board.receiveShadow = true; g.add(board);
  const frameM = M({ color: 0x15171a, roughness: 0.5, metalness: 0.6 });
  for (const [w, h, x, y] of [[BW + 0.08, 0.04, 0, -0.02], [BW + 0.08, 0.04, 0, BH + 0.02], [0.04, BH + 0.08, -BW / 2 - 0.02, BH / 2], [0.04, BH + 0.08, BW / 2 + 0.02, BH / 2]]) {
    const f = new THREE.Mesh(new THREE.BoxGeometry(w, h, 0.05), frameM); f.position.set(x, y, 0.005); g.add(f);
  }
  const strip = new THREE.Mesh(new THREE.BoxGeometry(BW - 0.2, 0.03, 0.04), new THREE.MeshBasicMaterial({ color: new THREE.Color(5, 4.7, 4.2), toneMapped: false })); strip.position.set(0, BH + 0.1, 0.1); g.add(strip);
  const hood = new THREE.Mesh(new THREE.BoxGeometry(BW, 0.03, 0.16), frameM); hood.position.set(0, BH + 0.13, 0.08); g.add(hood);

  const wood = M({ color: 0x9c7446, roughness: 0.6 });
  const shelf = (x, y, w) => {
    const s = new THREE.Mesh(new RoundedBoxGeometry(w, 0.025, 0.17, 2, 0.006), wood); s.position.set(x, y, 0.095); s.castShadow = s.receiveShadow = true; g.add(s);
    for (const dx of [-w / 2 + 0.1, w / 2 - 0.1]) { const b = new THREE.Mesh(new THREE.BoxGeometry(0.012, 0.1, 0.14), frameM); b.position.set(x + dx, y - 0.055, 0.08); g.add(b); }
  };
  const tag = (obj, id, kind) => { obj.traverse((o) => { o.userData.pick = { id, kind }; }); pick.push(obj); };
  const place = (obj, x, y, z, id, kind, ry = 0) => { obj.position.set(x, y, z); obj.rotation.y = ry; g.add(obj); tag(obj, id, kind); return obj; };

  // top shelf: sprayers and tire shine. bottom shelf: concentrate jugs
  shelf(-1.25, 1.08, 2.5); shelf(-1.25, 0.5, 2.5); shelf(-1.25, 1.47, 2.5);
  let x = -2.35;
  for (const id of ['iron', 'tire', 'shine']) { for (let i = 0; i < 3; i++) { place(P.makeBottle(id), x, 1.093, 0.1, id, 'chem', (Math.random() - 0.5) * 0.5); x += 0.115; } x += 0.36; }
  x = -2.25;
  for (const id of ['pre', 'shampoo']) { for (let i = 0; i < 3; i++) { place(P.makeJug(id), x, 0.513, 0.1, id, 'chem', (Math.random() - 0.5) * 0.25); x += 0.19; } x += 0.25; }
  // folded towels on the bottom shelf
  for (let i = 0; i < 4; i++) { const t = new THREE.Mesh(new RoundedBoxGeometry(0.3, 0.035, 0.15, 3, 0.012), M({ color: [0x7d848c, 0xf07a1c, 0x7d848c, 0x3a78c9][i], roughness: 1 })); place(t, -0.28, 0.53 + i * 0.036, 0.1, 'towel', 'tool'); t.castShadow = true; }

  const hook = (hx, hy, len = 0.1) => { const h = new THREE.Mesh(new THREE.CylinderGeometry(0.005, 0.005, len, 8), M({ color: 0xcfd2d6, metalness: 1, roughness: 0.3 })); h.rotation.x = Math.PI / 2; h.position.set(hx, hy, len / 2); g.add(h); const e = new THREE.Mesh(new THREE.SphereGeometry(0.008, 8, 8), h.material); e.position.set(hx, hy + 0.004, len); g.add(e); };
  // tools on hooks (right half)
  const gun = P.makeGun({ hose: false }); gun.rotation.set(0, Math.PI / 2, 0); place(gun, 0.55, 1.45, 0.06, 'gun', 'tool', Math.PI / 2); hook(0.6, 1.415); hook(0.95, 1.435);
  const pa = P.makePAPot('shampoo'); place(pa, 1.35, 1.48, 0.07, 'shampoo', 'chem', Math.PI / 2); hook(1.35, 1.452);
  const pa2 = P.makePAPot('pre'); place(pa2, 1.55, 1.48, 0.07, 'pre', 'chem', Math.PI / 2); hook(1.55, 1.452);
  const blower = P.makeBlower(); place(blower, 1.9, 1.4, 0.1, 'blower', 'tool', Math.PI / 2); hook(1.92, 1.325, 0.14); hook(2.2, 1.325, 0.14);
  const mitt = P.makeMitt(0x9bd62a); mitt.rotation.set(Math.PI / 2, 0, 0); mitt.position.set(0.55, 0.92, 0.05); g.add(mitt); tag(mitt, 'mitt', 'tool'); hook(0.55, 1.07);
  const mitt2 = P.makeMitt(0x2a9bd6); mitt2.rotation.set(Math.PI / 2, 0, 0.1); mitt2.position.set(0.85, 0.92, 0.05); g.add(mitt2); tag(mitt2, 'mitt', 'tool'); hook(0.85, 1.07);
  const tb = P.makeTireBrush(); tb.rotation.set(Math.PI / 2, 0, 0); tb.position.set(1.2, 0.85, 0.02); g.add(tb); tag(tb, 'tbrush', 'tool'); hook(1.2, 1.06);
  const wb = P.makeWaxBrush(); wb.rotation.set(Math.PI / 2, 0, 0); wb.position.set(1.45, 0.88, 0.02); g.add(wb); tag(wb, 'wax', 'tool'); hook(1.45, 1.05);
  // a towel draped over a rail
  const rail = new THREE.Mesh(new THREE.CylinderGeometry(0.008, 0.008, 0.7, 8), M({ color: 0xcfd2d6, metalness: 1, roughness: 0.3 })); rail.rotation.z = Math.PI / 2; rail.position.set(2.05, 0.95, 0.09); g.add(rail);
  const tg = new THREE.PlaneGeometry(0.6, 0.62, 12, 8); const tp = tg.attributes.position;
  for (let i = 0; i < tp.count; i++) tp.setZ(i, Math.sin(tp.getX(i) * 30) * 0.006);
  tg.computeVertexNormals();
  const hang = new THREE.Mesh(tg, M({ color: 0x7d848c, roughness: 1, side: THREE.DoubleSide })); hang.position.set(2.05, 0.64, 0.1); hang.castShadow = true; g.add(hang); tag(hang, 'towel', 'tool');
  dressPegboard(g, hook);
  return g;
}

export function buildRoom(scene) {
  const g = new THREE.Group(); scene.add(g);
  const { W, L, H } = ROOM;
  const ft = floorTextures();
  const floorMat = M({ map: ft.map, bumpMap: ft.bump, bumpScale: 1.2, roughnessMap: ft.rough, roughness: 0.75, metalness: 0.0, envMapIntensity: 0.9 });
  const floor = new THREE.Mesh(new THREE.PlaneGeometry(W, L), floorMat); floor.rotation.x = -Math.PI / 2; floor.receiveShadow = true; g.add(floor);

  const wallM = M({ color: 0x2a2d32, roughness: 0.85 });
  const panelM = M({ color: 0xbfc4c9, roughness: 0.4, metalness: 0.1 });
  const mk = (w, h, x, y, z, ry, mat) => { const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), mat); m.position.set(x, y, z); m.rotation.y = ry; m.receiveShadow = true; g.add(m); return m; };
  mk(L, H, -W / 2, H / 2, 0, Math.PI / 2, wallM); mk(L, H, W / 2, H / 2, 0, -Math.PI / 2, wallM);
  mk(W, H, 0, H / 2, -L / 2, 0, wallM);
  mk(W, H, 0, H / 2, L / 2, Math.PI, M({ map: shutterTexture(), roughness: 0.5, metalness: 0.5 }));
  // light grey splash panels along the lower walls
  mk(L, 0.8, -W / 2 + 0.01, 0.4, 0, Math.PI / 2, panelM); mk(L, 1.5, W / 2 - 0.01, 0.75, 0, -Math.PI / 2, panelM); mk(W, 1.5, 0, 0.75, -L / 2 + 0.01, 0, panelM);
  const ceil = new THREE.Mesh(new THREE.PlaneGeometry(W, L), M({ color: 0x0c0d0f, roughness: 1 })); ceil.rotation.x = Math.PI / 2; ceil.position.y = H; g.add(ceil);

  hexLights(g);
  // long linear lights on both side walls and the back wall: these draw the highlight lines along the car body
  const lightM = new THREE.MeshBasicMaterial({ color: new THREE.Color(6, 6.2, 6.6), toneMapped: false });
  for (const sx of [-1, 1]) for (const y of [2.75, 1.85]) {
    if (sx < 0 && y < 2) continue;
    const s = new THREE.Mesh(new THREE.BoxGeometry(0.04, 0.1, L - 1.5), lightM); s.position.set(sx * (W / 2 - 0.03), y, 0); g.add(s);
  }
  const sb = new THREE.Mesh(new THREE.BoxGeometry(W - 2, 0.12, 0.04), lightM); sb.position.set(0, 2.6, -L / 2 + 0.03); g.add(sb);

  // floor drain channel + bay markings
  const drain = new THREE.Mesh(new THREE.BoxGeometry(0.22, 0.012, L - 2), M({ color: 0x8d9298, metalness: 1, roughness: 0.35 })); drain.position.set(W / 2 - 1.0, 0.004, 0); g.add(drain);
  const lineM = M({ color: 0xf2c21a, roughness: 0.6 });
  for (const [w, l, x, z] of [[0.07, 6.6, -1.75, 0], [0.07, 6.6, 1.75, 0], [3.57, 0.07, 0, 3.3], [3.57, 0.07, 0, -3.3]]) { const m = new THREE.Mesh(new THREE.PlaneGeometry(w, l), lineM); m.rotation.x = -Math.PI / 2; m.position.set(x, 0.004, z); g.add(m); }

  // pressure washer unit + hose reel in the back corner
  const unit = new THREE.Group();
  const ub = new THREE.Mesh(new RoundedBoxGeometry(0.55, 0.5, 0.4, 3, 0.04), M({ color: 0xf2c21a, roughness: 0.45 })); ub.position.y = 0.33; ub.castShadow = true; unit.add(ub);
  const ut = new THREE.Mesh(new RoundedBoxGeometry(0.5, 0.12, 0.36, 3, 0.03), M({ color: 0x17181b, roughness: 0.5 })); ut.position.y = 0.63; unit.add(ut);
  for (const dx of [-0.2, 0.2]) { const wh = new THREE.Mesh(new THREE.CylinderGeometry(0.09, 0.09, 0.05, 20), M({ color: 0x111, roughness: 0.9 })); wh.rotation.x = Math.PI / 2; wh.position.set(dx, 0.09, 0.2); unit.add(wh); }
  {
    const dk = M({ color: 0x17181b, roughness: 0.5 }), st = M({ color: 0xc4c8cc, roughness: 0.3, metalness: 1 });
    const U = (m, x, y, z) => { m.position.set(x, y, z); m.castShadow = true; unit.add(m); return m; };
    for (let i = 0; i < 7; i++) U(new THREE.Mesh(new THREE.BoxGeometry(0.3, 0.012, 0.01), dk), -0.08, 0.2 + i * 0.03, 0.203);          // cooling louvres
    U(new THREE.Mesh(new THREE.CylinderGeometry(0.045, 0.045, 0.02, 24), M({ color: 0xf2f0ea, roughness: 0.3 })), 0.17, 0.44, 0.205).rotation.x = Math.PI / 2;   // gauge
    U(new THREE.Mesh(new THREE.TorusGeometry(0.047, 0.006, 8, 24), st), 0.17, 0.44, 0.214);
    U(new THREE.Mesh(new THREE.CylinderGeometry(0.03, 0.03, 0.03, 16), M({ color: 0xcf2a1f, roughness: 0.4 })), 0.17, 0.3, 0.21).rotation.x = Math.PI / 2;        // power knob
    U(new THREE.Mesh(new THREE.CylinderGeometry(0.018, 0.018, 0.06, 12), M({ color: 0xc9a24a, roughness: 0.3, metalness: 1 })), 0.2, 0.18, 0.22).rotation.x = Math.PI / 2;  // outlet
    for (const dx of [-0.24, 0.24]) U(new THREE.Mesh(new THREE.CylinderGeometry(0.014, 0.014, 0.75, 10), st), dx, 0.72, -0.17);
    U(new THREE.Mesh(new THREE.CylinderGeometry(0.016, 0.016, 0.5, 10), dk), 0, 1.09, -0.17).rotation.z = Math.PI / 2;
    for (const dx of [-0.2, 0.2]) { U(new THREE.Mesh(new THREE.CylinderGeometry(0.04, 0.04, 0.054, 16), st), dx, 0.09, 0.2).rotation.x = Math.PI / 2; U(new THREE.Mesh(new THREE.BoxGeometry(0.05, 0.08, 0.05), dk), dx, 0.04, -0.15); }
  }
  unit.position.set(W / 2 - 0.6, 0, -L / 2 + 0.7); unit.rotation.y = -0.5; g.add(unit);
  dressRoom(g, ROOM);

  const pick = [];
  const wall = buildWall(pick);
  wall.rotation.y = Math.PI / 2; wall.position.set(-W / 2 + 0.03, 0.9, 0); g.add(wall);

  // direct lights: env map does most of the work, these add shape and the ground shadow
  const key = new THREE.DirectionalLight(0xffffff, 1.6); key.position.set(1.5, 7, 2); key.castShadow = true;
  key.shadow.mapSize.set(2048, 2048); const sc = key.shadow.camera; sc.left = -4; sc.right = 4; sc.top = 5; sc.bottom = -5; sc.near = 1; sc.far = 12; key.shadow.bias = -0.0004; key.shadow.normalBias = 0.02; key.shadow.radius = 6;
  scene.add(key);
  const wallSpot = new THREE.SpotLight(0xfff1dc, 9, 7, 0.9, 0.6, 1.4); wallSpot.position.set(-W / 2 + 1.6, 3.2, 0); wallSpot.target.position.set(-W / 2, 1.6, 0); scene.add(wallSpot, wallSpot.target);
  scene.add(new THREE.HemisphereLight(0xdfe8ff, 0x30343a, 0.35));

  // soft contact shadow under the car
  const blob = canvasTex(256, (c, s) => { const gr = c.createRadialGradient(s / 2, s / 2, s * 0.1, s / 2, s / 2, s / 2); gr.addColorStop(0, 'rgba(0,0,0,0.85)'); gr.addColorStop(0.6, 'rgba(0,0,0,0.55)'); gr.addColorStop(1, 'rgba(0,0,0,0)'); c.fillStyle = gr; c.fillRect(0, 0, s, s); });
  blob.wrapS = blob.wrapT = THREE.ClampToEdgeWrapping;
  const shadow = new THREE.Mesh(new THREE.PlaneGeometry(2.7, 5.9), new THREE.MeshBasicMaterial({ map: blob, transparent: true, depthWrite: false })); shadow.rotation.x = -Math.PI / 2; shadow.position.y = 0.012; g.add(shadow);

  return { group: g, floorMat, pick };
}

export function bakeEnvironment(renderer, scene, hide) {
  const rt = new THREE.WebGLCubeRenderTarget(512, { type: THREE.HalfFloatType, generateMipmaps: true, minFilter: THREE.LinearMipmapLinearFilter });
  const cam = new THREE.CubeCamera(0.05, 30, rt); cam.position.set(0, 1.1, 0);
  const prev = hide.map((o) => o.visible); hide.forEach((o) => { o.visible = false; });
  const tm = renderer.toneMapping; renderer.toneMapping = THREE.NoToneMapping;
  cam.update(renderer, scene);
  renderer.toneMapping = tm;
  hide.forEach((o, i) => { o.visible = prev[i]; });
  const pmrem = new THREE.PMREMGenerator(renderer);
  const env = pmrem.fromCubemap(rt.texture).texture;
  pmrem.dispose();
  scene.environment = env;
  return env;
}
