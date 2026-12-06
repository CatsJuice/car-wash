import * as THREE from 'three';
import { Showcase } from './showcase.js';
import { makeTowelCloth } from './cloth.js';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { EffectComposer } from 'three/addons/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/addons/postprocessing/RenderPass.js';
import { UnrealBloomPass } from 'three/addons/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/addons/postprocessing/OutputPass.js';
import { ShaderPass } from 'three/addons/postprocessing/ShaderPass.js';
import { loadCar } from './car.js';
import { resolveCurrent, mountGarage, setMeta, choose } from './garage.js';
import { WashState, MODE, DRIP } from './wash.js';
import { washUniforms } from './washShader.js';
import { buildRoom, bakeEnvironment, ROOM } from './room.js';
import { FloorFluid } from './floor.js';
import { Particles } from './particles.js';
import { Beads } from './beads.js';
import { FoamDrips } from './drips.js';
import { Sound } from './audio.js';
import * as P from './models.js';
import { AutoWash, TIERS, planSeconds } from './autowash.js';

const $ = (s) => document.querySelector(s);
const canvas = $('#view');
const renderer = new THREE.WebGLRenderer({ canvas, antialias: false, powerPreference: 'high-performance' });
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 1.5));
renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
renderer.toneMapping = THREE.ACESFilmicToneMapping; renderer.toneMappingExposure = 0.95;

const scene = new THREE.Scene(); scene.background = new THREE.Color(0x08090a);
const camera = new THREE.PerspectiveCamera(42, 1, 0.05, 60);
camera.position.set(3.5, 1.55, -4.5); scene.add(camera);

// ---------- items ----------
const ITEMS = [
  { id: 'iron', kind: 'chem', label: '除锈剂', ico: '🧪' },
  { id: 'tire', kind: 'chem', label: '轮胎清洁剂', ico: '🫧' },
  { id: 'pre', kind: 'chem', label: '预洗液', ico: '💧' },
  { id: 'shampoo', kind: 'chem', label: '正洗液', ico: '🧴' },
  { id: 'shine', kind: 'chem', label: '轮胎上光剂', ico: '✨' },
  { id: 'gun', kind: 'tool', label: '水枪', ico: '🔫' },
  { id: 'mitt', kind: 'tool', label: '洗车手套', ico: '🧤' },
  { id: 'tbrush', kind: 'tool', label: '轮胎刷', ico: '🪥' },
  { id: 'blower', kind: 'tool', label: '大风枪', ico: '💨' },
  { id: 'towel', kind: 'tool', label: '大毛巾', ico: '🧻' },
  { id: 'wax', kind: 'tool', label: '上蜡刷', ico: '🖌️' },
];
ITEMS.forEach((it, i) => { it.key = i < 9 ? String(i + 1) : i === 9 ? '0' : '-'; });

// what the player is holding after picking an item.
// spray tools: standoff = nozzle-to-surface distance, reach = grip-to-nozzle length of the model
const LOADOUTS = {
  iron: { model: 'bIron', type: 'spray', pump: true, mode: MODE.IRON, radius: 0.15, dose: 0.62, fx: 'mist', tint: [0.96, 0.93, 0.88], standoff: 0.26, reach: 0.09, side: 0.14, drop: 0.07, active: ['iron'], title: '喷壶 · 除锈剂', tip: '贴近<b>轮毂</b>一下一下喷。药剂要十几秒才和铁粉反应，慢慢渗出<b>深红色锈水</b>往下流，然后用水枪冲净。' },
  tire: { model: 'bTire', type: 'spray', pump: true, mode: MODE.TIRECLEAN, radius: 0.14, dose: 0.55, fx: 'foamspray', tint: [1, 1, 1], standoff: 0.26, reach: 0.09, side: 0.14, drop: 0.07, active: ['tire'], title: '喷壶 · 轮胎清洁剂', tip: '对着<b>胎壁</b>一下一下喷出泡沫，然后换<b>轮胎刷</b>来回刷。' },
  pre: { model: 'gun', foam: 'pre', type: 'spray', mode: MODE.PRE, radius: 0.16, rate: 2.0, fx: 'foam', sound: 'foam', standoff: 0.85, reach: 0.57, side: 0.42, drop: 0.24, active: ['pre', 'gun'], title: '水枪 + PA 壶 · 预洗液', tip: '全车覆盖一层预洗泡沫，等它裹着泥沙往下流，再<b>用清水冲掉</b>。' },
  shampoo: { model: 'gun', foam: 'shampoo', type: 'spray', mode: MODE.SHAMPOO, radius: 0.16, rate: 2.0, fx: 'foam', sound: 'foam', standoff: 0.85, reach: 0.57, side: 0.42, drop: 0.24, active: ['shampoo', 'gun'], title: '水枪 + PA 壶 · 正洗液', tip: '打满厚泡沫，趁它还没流光，用<b>洗车手套</b>从上到下来回搓。' },
  gun: { model: 'gun', type: 'spray', mode: MODE.WATER, radius: 0.078, rate: 2.6, fx: 'water', sound: 'water', standoff: 0.65, reach: 0.5, side: 0.42, drop: 0.24, active: ['gun'], title: '高压水枪 · 清水', tip: '扇形高压水刀：从上往下冲，泡沫、泥沙和药剂会被水带着流到地上。' },
  mitt: { model: 'mitt', type: 'contact', mode: MODE.MITT, radius: 0.17, rate: 2.4, sound: 'scrub', active: ['mitt'], title: '洗车手套', tip: '在<b>有泡沫</b>的漆面上<b>来回搓</b>，手套会把泡沫连同污垢一起带走；没预洗就擦会带着泥沙划伤车漆。' },
  tbrush: { model: 'tbrush', type: 'contact', mode: MODE.TBRUSH, radius: 0.1, rate: 2.6, sound: 'brush', active: ['tbrush'], title: '轮胎刷', tip: '来回刷有泡沫的<b>轮胎</b>，泡沫<b>变黄</b>说明脏污被带出来了，然后冲净。' },
  blower: { model: 'blower', type: 'spray', mode: MODE.BLOW, radius: 0.26, rate: 1.5, fx: 'air', sound: 'air', standoff: 0.4, reach: 0.44, side: 0.26, drop: 0.16, active: ['blower'], title: '大风枪', tip: '水珠会被风<b>推着在漆面上跑</b>：顺着一个方向把它们赶到车身边缘或缝隙才算吹掉。' },
  towel: { model: 'towel', type: 'contact', mode: MODE.TOWEL, radius: 0.3, rate: 2.0, sound: 'wipe', active: ['towel'], title: '大毛巾', tip: '平铺拖动收水，一遍带走残留水珠。' },
  wax: { model: 'wax', type: 'contact', mode: MODE.DRESS, radius: 0.1, rate: 2.4, sound: 'wipe', active: ['wax', 'shine'], title: '上蜡刷 · 轮胎上光剂', tip: '在<b>洗净吹干</b>的轮胎胎壁上均匀涂抹，黑亮如新。' },
};
LOADOUTS.shine = LOADOUTS.wax;

const STEPS = [
  { key: 'rim', name: '轮毂除锈', desc: '点喷除锈剂 → 等渗出锈水 → 冲净', use: ['iron', 'gun'] },
  { key: 'tire', name: '轮胎清洁', desc: '轮胎清洁剂 → 轮胎刷 → 冲净', use: ['tire', 'tbrush', 'gun'] },
  { key: 'pre', name: '预洗', desc: 'PA 壶喷预洗液 → 清水冲掉泥沙', use: ['pre', 'gun'] },
  { key: 'main', name: '正洗', desc: '正洗泡沫 → 手套搓洗 → 冲净', use: ['shampoo', 'mitt', 'gun'] },
  { key: 'dry', name: '收水', desc: '大风枪赶水 + 大毛巾擦干', use: ['blower', 'towel'] },
  { key: 'shine', name: '轮胎上光', desc: '上蜡刷蘸上光剂涂抹胎壁', use: ['shine', 'wax'] },
];

// ---------- foam colours ----------
// tint: what white lather turns into (0..255 rgb, multiplied in by the paint shader); liquid: what is in the PA pot
const FOAM_COLORS = [
  { id: 'white', name: '白色', tint: [255, 255, 255], swatch: '#f1f1ee' },
  { id: 'pink', name: '粉红', tint: [255, 150, 192], swatch: '#ff8fbf', liquid: 0xff5fa2 },
  { id: 'green', name: '绿色', tint: [150, 236, 150], swatch: '#8fe88f', liquid: 0x3fcf5f },
  { id: 'yellow', name: '黄色', tint: [255, 230, 118], swatch: '#ffe27a', liquid: 0xf2cc1f },
  { id: 'purple', name: '紫色', tint: [192, 150, 255], swatch: '#bf98ff', liquid: 0x8f5cff },
];
const foamColor = Object.assign({ pre: 'white', shampoo: 'white' }, JSON.parse(localStorage.getItem('foamColor') || '{}'));
const foamOf = (key) => FOAM_COLORS.find((c) => c.id === foamColor[key]) || FOAM_COLORS[0];
function setFoamColor(key, id) {
  foamColor[key] = id; localStorage.setItem('foamColor', JSON.stringify(foamColor));
  if (wash) wash.foamTint[key] = foamOf(key).tint;
  // whoever is holding that lance gets the new colour in the pot
  for (const h of hands) if (h.current?.foam === key) h.models.gun?.userData.setFoam(key, foamOf(key).liquid);
  document.querySelectorAll(`.foam-menu[data-key=${key}] button`).forEach((b) => b.classList.toggle('on', b.dataset.id === id));
  const dot = itemEls[key]?.querySelector('.dot'); if (dot) dot.style.background = foamOf(key).swatch;
}

// ---------- UI ----------
const itemEls = {};
for (const it of ITEMS) {
  const b = document.createElement('button'); b.className = 'item';
  b.innerHTML = `<kbd>${it.key}</kbd><span class="ico">${it.ico}</span><span class="lbl">${it.label}</span>`;
  b.onclick = () => { if (!auto?.active) select(it.id); };
  let el = b;
  if (it.id === 'pre' || it.id === 'shampoo') {
    // hover: a menu above to pick the foam colour
    el = document.createElement('div'); el.className = 'item-wrap';
    const menu = document.createElement('div'); menu.className = 'foam-menu panel'; menu.dataset.key = it.id;
    menu.innerHTML = `<h5>${it.label}泡沫颜色</h5><div class="sw"></div>`;
    for (const c of FOAM_COLORS) {
      const o = document.createElement('button'); o.dataset.id = c.id; o.title = c.name;
      o.innerHTML = `<i style="background:${c.swatch}"></i><span>${c.name}</span>`;
      o.onclick = (e) => { e.stopPropagation(); setFoamColor(it.id, c.id); o.blur(); };
      menu.querySelector('.sw').appendChild(o);
    }
    b.insertAdjacentHTML('beforeend', '<i class="dot"></i>');
    el.append(menu, b);
  }
  $(it.kind === 'chem' ? '#chem-row' : '#tool-row').appendChild(el); itemEls[it.id] = b;
}
const stepEls = STEPS.map((s) => {
  const li = document.createElement('li');
  li.innerHTML = `<div class="top"><span class="name">${s.name}</span><span class="pct">0%</span></div><div class="desc">${s.desc}</div><div class="bar"><i></i></div>`;
  $('#step-list').appendChild(li); return li;
});
let toastTimer = 0;
function toast(msg) { const t = $('#toast'); t.textContent = msg; t.classList.add('show'); clearTimeout(toastTimer); toastTimer = setTimeout(() => t.classList.remove('show'), 2200); }

// ---------- quick views ----------
// The car faces -Z, its right-hand side is +X. Positions are filled in from the car's wheels and bounds once
// it is loaded (layoutViews), so any car gets sensible shots.
const VIEWS = [
  { id: 'overview', label: '全车', key: 'Z', pos: [3.5, 1.55, -4.5], target: [0, 0.75, 0] },
  null,
  { id: 'wfl', label: '左前轮', key: 'X' }, { id: 'wfr', label: '右前轮', key: 'C' },
  { id: 'wrl', label: '左后轮', key: 'V' }, { id: 'wrr', label: '右后轮', key: 'B' },
  null,
  { id: 'hood', label: '机盖', key: 'N' }, { id: 'roof', label: '车顶', key: 'M' },
  { id: 'left', label: '左侧', key: ',' }, { id: 'right', label: '右侧', key: '.' },
  { id: 'front', label: '车头', key: ';' }, { id: 'back', label: '车尾', key: '/' },
];
function layoutViews({ bounds: b, wheels }) {
  const V = Object.fromEntries(VIEWS.filter(Boolean).map((v) => [v.id, v]));
  const H = b.max.y, zf = b.min.z, zb = b.max.z;
  // the wheel nearest each corner (or the usual spot if the car has none there)
  const corner = (sx, sz) => {
    let best = null, bd = Infinity;
    for (const w of wheels) { const d = (Math.sign(w.center.x) === sx ? 0 : 9) + (Math.sign(w.center.z) === sz ? 0 : 9) + Math.abs(w.center.z); if (d < bd) { bd = d; best = w; } }
    const c = best ? best.center.clone() : new THREE.Vector3(sx * (b.max.x - 0.16), 0.36, sz > 0 ? zb - 1.05 : zf + 0.95);
    if (best && Math.sign(c.x) !== sx) c.x = -c.x;
    if (best && Math.sign(c.z) !== sz) c.z = sz > 0 ? zb - (c.z - zf) : zf + (zb - c.z);
    return c;
  };
  for (const [id, sx, sz] of [['wfl', -1, -1], ['wfr', 1, -1], ['wrl', -1, 1], ['wrr', 1, 1]]) {
    const c = corner(sx, sz);
    V[id].target = [c.x, c.y, c.z];
    V[id].pos = [c.x + sx * 1.21, c.y + 0.08, c.z + sz * 0.69];
  }
  V.overview.target = [0, H * 0.48, 0];
  V.hood.target = [0, H * 0.55, zf + 1.14]; V.hood.pos = [0.6, H * 0.55 + 1.2, zf + 1.14 - 2.05];
  V.roof.target = [0, H * 0.8, 0.2]; V.roof.pos = [2.4, Math.min(ROOM.H - 0.7, H * 0.8 + 1.5), -0.4];
  V.left.target = V.right.target = [0, H * 0.45, 0]; V.left.pos = [-4.1, H * 0.74, 0.1]; V.right.pos = [4.1, H * 0.74, 0.1];
  V.front.target = [0, H * 0.42, zf + 1.5]; V.front.pos = [0.35, H * 0.74, zf - 2.7];
  V.back.target = [0, H * 0.48, zb - 1.5]; V.back.pos = [0.35, H * 0.8, zb + 2.8];
}
const viewEls = {};
for (const v of VIEWS) {
  if (!v) { const i = document.createElement('i'); i.className = 'sep'; $('#views').appendChild(i); continue; }
  const b = document.createElement('button'); b.innerHTML = `<kbd>${v.key}</kbd>${v.label}`; b.title = `${v.label}（${v.key}）`;
  b.onclick = () => { flyTo(v); b.blur(); }; $('#views').appendChild(b); viewEls[v.id] = b;
}
{
  $('#views').appendChild(Object.assign(document.createElement('i'), { className: 'sep' }));
  const b = document.createElement('button'); b.className = 'cine-btn'; b.innerHTML = '<kbd>P</kbd>欣赏模式'; b.title = '欣赏模式（P）：自动运镜，Esc 退出';
  b.onclick = () => { enterShowcase(); b.blur(); }; $('#views').appendChild(b);
  // auto wash, with a flyout of speeds on hover (it opens towards the screen, the panel sits on the right edge)
  const wrap = document.createElement('div'); wrap.className = 'auto-entry';
  const a = document.createElement('button'); a.className = 'cine-btn'; a.title = '自动洗车（O），Esc 停止；悬停选择速度';
  a.onclick = () => { startAuto(); a.blur(); };
  const menu = document.createElement('div'); menu.className = 'auto-menu panel';
  menu.innerHTML = '<h5>洗车速度</h5>';
  TIERS.forEach((T, i) => {
    const o = document.createElement('button'); o.dataset.tier = i;
    o.innerHTML = `<span class="nm">${T.name}</span><span class="tm">约 ${fmtTime(planSeconds(i))}</span><span class="ds">${T.desc}</span>`;
    o.onclick = () => { setTier(i); startAuto(); o.blur(); };
    menu.appendChild(o);
  });
  wrap.append(a, menu); $('#views').appendChild(wrap);
}
function fmtTime(sec) { sec = Math.round(sec); return sec < 120 ? `${sec} 秒` : `${Math.floor(sec / 60)} 分${sec % 60 ? ` ${sec % 60} 秒` : '钟'}`; }
let autoTier = Math.min(TIERS.length - 1, Math.max(0, +(localStorage.getItem('autoTier') ?? 0) || 0));
function setTier(i) {
  autoTier = i; localStorage.setItem('autoTier', String(i));
  document.querySelector('.auto-entry > button').innerHTML = `<kbd>O</kbd>自动洗车<em>${TIERS[i].name}</em>`;
  document.querySelectorAll('.auto-menu button').forEach((b) => b.classList.toggle('on', +b.dataset.tier === i));
}
setTier(autoTier);
const fly = { t: 1, dur: 0.85, fromT: new THREE.Vector3(), toT: new THREE.Vector3(), fromS: new THREE.Spherical(), toS: new THREE.Spherical(), id: null };
function flyTo(v) {
  if (!v.pos) return;
  const toT = fly.toT.set(...v.target), toP = new THREE.Vector3(...v.pos);
  fly.fromT.copy(controls.target);
  fly.fromS.setFromVector3(camera.position.clone().sub(controls.target));
  fly.toS.setFromVector3(toP.sub(toT));
  // take the short way round the car
  let d = fly.toS.theta - fly.fromS.theta; d = Math.atan2(Math.sin(d), Math.cos(d)); fly.toS.theta = fly.fromS.theta + d;
  fly.t = 0; fly.id = v.id;
  for (const [k, el] of Object.entries(viewEls)) el.classList.toggle('on', k === v.id);
}
function stopFly() { if (fly.t < 1) fly.t = 1; if (fly.id) { viewEls[fly.id]?.classList.remove('on'); fly.id = null; } }
const _sph = new THREE.Spherical();
function stepFly(dt) {
  if (fly.t >= 1) return;
  fly.t = Math.min(1, fly.t + dt / fly.dur);
  const e = fly.t < 0.5 ? 4 * fly.t ** 3 : 1 - (-2 * fly.t + 2) ** 3 / 2;
  controls.target.lerpVectors(fly.fromT, fly.toT, e);
  _sph.radius = THREE.MathUtils.lerp(fly.fromS.radius, fly.toS.radius, e);
  _sph.phi = THREE.MathUtils.lerp(fly.fromS.phi, fly.toS.phi, e);
  _sph.theta = THREE.MathUtils.lerp(fly.fromS.theta, fly.toS.theta, e);
  // never swing through the car: pull back and rise while it is under way, more the further it travels
  const arc = Math.sin(Math.PI * e), travel = Math.abs(fly.toS.theta - fly.fromS.theta) + fly.fromT.distanceTo(fly.toT) * 0.8;
  _sph.radius += arc * Math.min(3.2, travel * 1.2);
  _sph.phi = Math.max(0.3, _sph.phi - arc * Math.min(0.45, travel * 0.15));
  camera.position.setFromSpherical(_sph).add(controls.target);
}

// ---------- world ----------
const room = buildRoom(scene);
const floor = new FloorFluid(); floor.patch(room.floorMat);
const particles = new Particles(scene);
const drips = new FoamDrips(scene);
const sound = new Sound();
const controls = new OrbitControls(camera, canvas);
let car = null, wash = null, current = null, beads = null;
const state = { using: false, startTime: 0, elapsed: 0, finished: false, admire: false, down: null, pump: 0, pumpCool: 0, dripBudget: 0 };
const ndc = new THREE.Vector2(0, 0);
const raycaster = new THREE.Raycaster(); raycaster.firstHitOnly = true;
// the towel feels for the paint under each part of it
const clothRay = new THREE.Raycaster(); clothRay.firstHitOnly = true;
const castCloth = (o, d, far) => { clothRay.set(o, d); clothRay.far = far; return car ? clothRay.intersectObject(car.collider, false)[0] || null : null; };
const keys = new Set();

// Held tools live in the world: spray tools hover close to what they are aimed at, contact tools sit on the surface.
// A "hand" is one person holding one tool: the player's, plus the crew that turns up for the auto wash.
const rig = new THREE.Group(); scene.add(rig);
const contact = new THREE.Group(); scene.add(contact);
const sheets = new THREE.Group(); scene.add(sheets);
const MAKERS = {
  gun: () => P.makeGun(), bIron: () => P.makeBottle('iron'), bTire: () => P.makeBottle('tire'), blower: () => P.makeBlower(),
  mitt: () => P.makeMitt(), towel: () => makeTowelCloth(), tbrush: () => P.makeTireBrush(), wax: () => P.makeWaxBrush(),
};
const SPRAYERS = ['gun', 'bIron', 'bTire', 'blower'];
const JET_RAYS = 9;
function makeHand() {
  const V3 = () => new THREE.Vector3();
  const h = {
    rig: new THREE.Group(), contact: new THREE.Group(), models: {}, current: null,
    eye: V3(), aim: V3().set(0, 0.8, 0), aimN: V3().set(0, 1, 0), nozzle: V3(), jetDir: V3(), fanU: V3(), fanW: V3(), right: V3(), up: V3(), pose: V3(), blowDir: V3(),
    stroke: { has: false, p: V3(), dir: V3(), speed: 0 }, poseInit: false, pump: 0, pumpCool: 0, pumpFresh: false,
    sheet: makeJetSheet(), hits: Array.from({ length: JET_RAYS }, () => ({ p: V3(), n: V3(), on: 0 })),   // on: 0 nothing, 1 car, 2 floor
    sheetOn: 0, air: { on: false, aim: V3(), dir: V3(), radius: 0.5 }, sound: null, level: 0,
  };
  rig.add(h.rig); contact.add(h.contact); sheets.add(h.sheet);
  return h;
}
function modelOf(h, k) {
  if (h.models[k]) return h.models[k];
  let m = MAKERS[k]();
  // bottles are modelled upright; pivot them so the nozzle axis is +Z like the other spray tools
  if (k === 'bIron' || k === 'bTire') { const w = new THREE.Group(); m.position.y = -0.25; w.add(m); w.userData.nozzle = m.userData.nozzle; m = w; }
  m.visible = false; m.traverse((o) => { o.castShadow = false; });
  (SPRAYERS.includes(k) ? h.rig : h.contact).add(m);
  return (h.models[k] = m);
}
function setTool(h, id) {
  const L = h.current = LOADOUTS[id];
  for (const m of Object.values(h.models)) m.visible = false;
  const m = modelOf(h, L.model); m.visible = true;
  if (L.model === 'gun') m.userData.setFoam(L.foam || null, L.foam ? foamOf(L.foam).liquid : undefined);
  h.stroke.has = false; h.poseInit = false;
}
const me = makeHand();
const crew = Array.from({ length: 4 }, makeHand);   // helpers for the auto wash
const hands = [me, ...crew];
crew.forEach((h) => showHand(h, false));
function showHand(h, on) { h.rig.visible = h.contact.visible = on; if (!on) h.sheet.visible = false; }

function select(id) {
  if (!LOADOUTS[id] || auto?.active) return;
  current = LOADOUTS[id];
  setTool(me, id);
  for (const it of ITEMS) itemEls[it.id].classList.toggle('active', current.active.includes(it.id));
  $('#hint').innerHTML = `<b>${current.title}</b>　${current.tip}`;
}

// ---------- input ----------
function setNdc(e) { const r = canvas.getBoundingClientRect(); ndc.set(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1); }
function castCar() { raycaster.far = Infinity; raycaster.setFromCamera(ndc, camera); return car ? raycaster.intersectObject(car.collider, false)[0] : null; }
function castPick() { raycaster.far = Infinity; raycaster.setFromCamera(ndc, camera); const h = raycaster.intersectObjects(room.pick, true)[0]; return h && h.object.userData.pick ? h : null; }

canvas.addEventListener('pointerdown', (e) => {
  modTap = null;
  if (showcase.active) return;
  setNdc(e); sound.ensure();
  if (e.button !== 0 || !castCar()) stopFly();
  if (e.button !== 0 || !car) return;
  if (castCar() && !auto?.active) {
    state.using = true; controls.enabled = false; canvas.setPointerCapture(e.pointerId);
    if (!state.startTime) state.startTime = performance.now();
    // pump sprayers fire once per click
    if (current.pump && me.pumpCool <= 0 && (!state.finished || state.admire)) { me.pump = 0.13; me.pumpCool = 0.26; me.pumpFresh = true; sound.voice(me)?.pulse('mist'); }
  } else state.down = { x: e.clientX, y: e.clientY };
});
canvas.addEventListener('pointermove', setNdc);
window.addEventListener('pointerup', (e) => {
  if (state.using) { state.using = false; controls.enabled = true; }
  if (state.down && Math.hypot(e.clientX - state.down.x, e.clientY - state.down.y) < 5) { const h = castPick(); if (h) select(h.object.userData.pick.id); }
  state.down = null;
});
canvas.addEventListener('contextmenu', (e) => e.preventDefault());
canvas.addEventListener('wheel', () => { if (!showcase.active) stopFly(); }, { passive: true });
window.addEventListener('keydown', (e) => {
  // a lone Ctrl or Alt tap toggles the HUD; any other key in between makes it a shortcut instead
  if (e.key === 'Control' || e.key === 'Alt') { if (!e.repeat) modTap = e.key; if (e.key === 'Alt') e.preventDefault(); return; }
  modTap = null;
  if (!$('#garage')?.classList.contains('hidden') || e.target.closest?.('input, textarea')) return;
  if (showcase.active) {
    if (e.key === 'Escape' || e.key.toLowerCase() === 'p') exitShowcase();
    else if (e.key.toLowerCase() === 'o' && !e.ctrlKey && !e.metaKey && !e.altKey) auto?.active ? stopAuto() : startAuto();
    return;
  }
  if (auto?.active && (e.key === 'Escape' || e.key.toLowerCase() === 'o')) { stopAuto(true); return; }
  if (e.key.toLowerCase() === 'o' && !e.ctrlKey && !e.metaKey && !e.altKey) { startAuto(); return; }
  if (e.key.toLowerCase() === 'p' && !e.ctrlKey && !e.metaKey && !e.altKey) { enterShowcase(); return; }
  const it = ITEMS.find((i) => i.key === e.key); if (it) select(it.id);
  const v = VIEWS.find((x) => x && x.key.toLowerCase() === e.key.toLowerCase()); if (v) flyTo(v);
  if ('wasd'.includes(e.key.toLowerCase())) stopFly();
  keys.add(e.key.toLowerCase());
});
window.addEventListener('keyup', (e) => {
  keys.delete(e.key.toLowerCase());
  if (e.key === modTap) { modTap = null; e.preventDefault(); if (!showcase.active) toggleHud(); }
});
window.addEventListener('blur', () => { keys.clear(); modTap = null; });
let modTap = null;
function toggleHud() {
  const off = document.body.classList.toggle('hud-off');
  toast(off ? '界面已隐藏 · 再按 Ctrl / Alt 显示' : '界面已显示');
}

// ---------- auto wash ----------
// a crew of helpers works the car together: four on the wheels at once, two down the sides. The camera stays yours.
let auto = null;
function startAuto() {
  if (!auto || auto.active || !$('#loading').classList.contains('gone')) return;
  if (state.finished) restart();
  state.using = false; state.auto = true;
  if (!state.startTime) state.startTime = performance.now();
  sound.ensure();
  showHand(me, false); crew.forEach((h) => showHand(h, true));
  auto.start(autoTier);
  document.body.classList.add('auto');
  updateAutoBar();
}
function stopAuto(byUser) {
  if (!auto?.active) { document.body.classList.remove('auto'); return; }
  auto.stop(); sound.hush();
  document.body.classList.remove('auto');
  crew.forEach((h) => showHand(h, false)); showHand(me, !showcase.active);
  if (byUser) toast('已停止自动洗车，可以接着手动洗');
}
function updateAutoBar() {
  if (!auto?.active) return;
  $('#auto-label').textContent = `${TIERS[auto.tier].name} · ${auto.label}`;
  $('#auto-bar i').style.width = Math.min(100, auto.elapsed / auto.total * 100) + '%';
  const left = Math.max(0, Math.ceil(auto.total - auto.elapsed));
  $('#auto-time').textContent = left >= 60 ? `${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}` : left + 's';
}
$('#auto-stop').onclick = (e) => { stopAuto(true); e.currentTarget.blur(); };

// ---------- showcase mode ----------
const showcase = new Showcase({ camera, room: ROOM, getCar: () => car });
const cine = { saved: null, idle: 0 };
// showcase only hides the HUD and flies the camera; an auto wash keeps going underneath it
function enterShowcase() {
  if (showcase.active || !car || !$('#loading').classList.contains('gone')) return;
  stopFly(); keys.clear();
  cine.saved = { pos: camera.position.toArray(), target: controls.target.toArray() };
  if (!showcase.start($('#cine-fade'))) return;
  state.using = false; controls.enabled = false;
  if (!auto?.active) sound.hush();
  showHand(me, false);
  document.body.classList.add('cinema'); cineWake();
}
function exitShowcase() {
  if (!showcase.active) return;
  showcase.stop();
  document.body.classList.remove('cinema', 'cine-idle');
  showHand(me, !auto?.active); controls.enabled = true;
  camera.up.set(0, 1, 0); camera.fov = 42; camera.updateProjectionMatrix();
  controls.target.copy(showcase.target); controls.update();
  if (cine.saved) flyTo(cine.saved);
}
function cineWake() { cine.idle = 0; document.body.classList.remove('cine-idle'); }
window.addEventListener('pointermove', () => { if (showcase.active) cineWake(); });
$('#cine-exit').onclick = (e) => { exitShowcase(); e.currentTarget.blur(); };
const stepsEl = $('#steps');
if (localStorage.getItem('stepsFolded') === '1') stepsEl.classList.add('folded');
$('#btn-fold').onclick = () => localStorage.setItem('stepsFolded', stepsEl.classList.toggle('folded') ? '1' : '0');
$('#btn-reset').onclick = restart;
$('#btn-again').onclick = restart;
$('#btn-admire').onclick = () => { $('#result').classList.add('hidden'); state.admire = true; };
const garage = mountGarage({ toast });
$('#btn-garage').onclick = (e) => { garage.open(); e.currentTarget.blur(); };
$('#btn-sound').onclick = (e) => { sound.muted = !sound.muted; e.target.textContent = '声音：' + (sound.muted ? '关' : '开'); };
function restart() { stopAuto(); wash.reset(); floor.reset(); beads.clear(); landing.length = 0; drips.clear(); Object.assign(state, { startTime: 0, elapsed: 0, finished: false, admire: false, auto: false }); $('#result').classList.add('hidden'); select('iron'); }

controls.target.set(0, 0.75, 0); controls.enableDamping = true; controls.dampingFactor = 0.08;
controls.minDistance = 0.8; controls.maxDistance = 7.5; controls.maxPolarAngle = 1.53; controls.zoomSpeed = 0.8; controls.rotateSpeed = 0.6;
controls.screenSpacePanning = true; controls.panSpeed = 1.1;
controls.mouseButtons = { LEFT: THREE.MOUSE.ROTATE, MIDDLE: THREE.MOUSE.DOLLY, RIGHT: THREE.MOUSE.PAN };

// ---------- post ----------
const composer = new EffectComposer(renderer, new THREE.WebGLRenderTarget(1, 1, { type: THREE.HalfFloatType, samples: 4 }));
composer.addPass(new RenderPass(scene, camera));
// Scrub the HDR frame before bloom: a NaN, or a specular glint that overflows half float to Inf, gets spread by
// the bloom's downsample chain into large black rectangles (seen on NVIDIA cards). Zero those pixels, cap the rest.
composer.addPass(new ShaderPass({
  uniforms: { tDiffuse: { value: null } },
  vertexShader: 'varying vec2 vUv; void main(){ vUv = uv; gl_Position = projectionMatrix*modelViewMatrix*vec4(position,1.); }',
  fragmentShader: `uniform sampler2D tDiffuse; varying vec2 vUv;
    void main(){ vec4 c = texture2D(tDiffuse, vUv);
      bvec4 bad = bvec4(isnan(c.r)||isinf(c.r), isnan(c.g)||isinf(c.g), isnan(c.b)||isinf(c.b), isnan(c.a)||isinf(c.a));
      if(any(bad)) c = vec4(0.,0.,0.,1.);
      gl_FragColor = clamp(c, 0., 64.); }`,
}));
composer.addPass(new UnrealBloomPass(new THREE.Vector2(1, 1), 0.28, 0.7, 1.0));
composer.addPass(new OutputPass());
function resize() {
  const w = window.innerWidth, h = window.innerHeight;
  renderer.setSize(w, h, false); composer.setSize(w, h); composer.setPixelRatio(renderer.getPixelRatio());
  camera.aspect = w / h; camera.updateProjectionMatrix();
}
window.addEventListener('resize', resize); resize();

// ---------- helpers ----------
const V = () => new THREE.Vector3();
const tmp = { a: V(), b: V(), c: V(), d: V(), e: V(), m: new THREE.Matrix4(), q: new THREE.Quaternion() };
// the hand being worked right now: these name its own vectors (see bind)
let H, aim, aimN, nozzle, jetDir, fanU, fanW, camRight, camUp, pose, blowDir, stroke;
function bind(h) { H = h; ({ aim, aimN, nozzle, jetDir, fanU, fanW, right: camRight, up: camUp, pose, blowDir, stroke } = h); }
const rnd = (s) => (Math.random() - 0.5) * 2 * s;
const WATER = { r: 0.86, g: 0.93, b: 1 };
let jetOn = 0;   // set by the pressure washer each frame it is hitting the car

// what falls off the car lands a moment later, where the drop actually hits the ground
const landing = [];
// a drip of lather reaching the floor: it joins the puddle with a small crown
function foamLand(x, z, mass, speed, grime) {
  floor.deposit(x, z, 1, Math.min(255, mass * 0.9), 4);
  if (speed < 1.2) return;
  const g = 1 - grime * 0.45, n = 3 + ((Math.random() * 4) | 0);
  for (let k = 0; k < n; k++) {
    tmp.e.set(x, 0.014, z); tmp.d.set(rnd(0.55), 0.35 + Math.random() * 0.75, rnd(0.55));
    particles.emit(tmp.e, tmp.d, { r: 0.93 * g, g: 0.915 * g, b: 0.89 * g, a: 0.9, size: 0.0015 + Math.random() * 0.002, soft: 0.15, stretch: 0.012, life: 0.3, gravity: 9.8 });
  }
}
function land(p, ch, amount, rad, extra = 0) { landing.push({ x: p.x, z: p.z, ch, amount, rad, t: Math.sqrt(Math.max(0, p.y) / 4.9) + extra }); }
function updateLanding(dt) {
  for (let k = landing.length - 1; k >= 0; k--) {
    const d = landing[k]; d.t -= dt; if (d.t > 0) continue;
    floor.deposit(d.x, d.z, d.ch, d.amount, d.rad);
    if (d.ch !== 1 && Math.random() < 0.35) {   // a little crown where the drop bursts
      tmp.e.set(d.x, 0.012, d.z); tmp.d.set(rnd(0.5), 0.5 + Math.random() * 0.7, rnd(0.5));
      const c = d.ch === 0 ? { r: 0.2, g: 0.02, b: 0.02 } : WATER;
      particles.emit(tmp.e, tmp.d, { ...c, a: 0.6, size: 0.002 + Math.random() * 0.0015, stretch: 0.006, life: 0.22 });
    }
    landing[k] = landing[landing.length - 1]; landing.pop();
  }
}

// Where a drip leaving the fluid shell at p really hangs from: the underside of the bodywork just above it.
// Null if that spot is tucked away under the car rather than on its outline.
const UP = new THREE.Vector3(0, 1, 0), DOWN = new THREE.Vector3(0, -1, 0);
function dripAnchor(p) {
  raycaster.set(tmp.c.set(p.x, p.y - 0.06, p.z), UP); raycaster.far = 0.3;
  const h = raycaster.intersectObject(car.collider, false)[0];
  // only the sills and the bottoms of the bumpers: higher up, lather runs on down the panel instead of hanging free
  if (!h || h.point.y < 0.05 || h.point.y > Math.max(0.26, car.bounds.max.y * 0.23)) { raycaster.far = Infinity; return null; }
  const y = h.point.y; let edge = false;
  raycaster.far = 4;
  for (let k = 0; k < 8 && !edge; k++) {
    const a = k * Math.PI / 4;
    raycaster.set(tmp.c.set(p.x + Math.cos(a) * 0.2, 3.5, p.z + Math.sin(a) * 0.2), DOWN);
    if (!raycaster.intersectObject(car.collider, false)[0]) edge = true;
  }
  raycaster.far = Infinity;
  return edge ? y : null;
}

function onDrip(i, type, m, red) {
  const p = wash.center(i, tmp.e);
  p.x += rnd(0.012); p.z += rnd(0.012);
  const v = tmp.d.set(rnd(0.08), -0.2, rnd(0.08));
  if (type === DRIP.WATER) {
    if (red < 0) return;   // blown off the edge of a panel by the air gun: atomised, nothing to see
    land(p, 2, m * 1.3, 1);
    if (state.dripBudget > 0 && Math.random() < Math.min(0.5, m * 0.03)) { state.dripBudget--; particles.emit(p, v, { ...WATER, a: 0.5, size: 0.0025 + Math.random() * 0.002, stretch: 0.01, life: 0.9 }); }
  } else if (type === DRIP.FOAM) {
    // lather does not rain off the car: it gathers on the lower edge and lets go as slow, stringy drips
    // only what hangs off the car's outer edges is seen; the rest just ends up on the floor
    if (!drips.feed(p, m, red / 255, dripAnchor)) land(p, 1, m * 0.9, 3);
  } else {
    const k = red / 255;
    land(p, 0, m * 3.4 * (0.15 + k), 1); land(p, 2, m, 1);
    // every drop of runoff is seen falling: clear while unreacted, dark red once it has turned
    if (state.dripBudget > 0) {
      state.dripBudget--;
      particles.emit(p, v, { r: 0.5 - 0.36 * k, g: 0.45 - 0.44 * k, b: 0.42 - 0.41 * k, a: 0.25 + 0.65 * k, size: 0.003 + Math.random() * 0.002, stretch: 0.011, life: 0.9 });
    }
  }
}

function wetAt(p) {
  const x = Math.floor((p.x - wash.min.x) / wash.vx), y = Math.floor((p.y - wash.min.y) / wash.vy), z = Math.floor((p.z - wash.min.z) / wash.vz);
  if (x < 0 || y < 0 || z < 0 || x >= wash.nx || y >= wash.ny || z >= wash.nz) return 0;
  return wash.data[wash.idx(x, y, z) * 4 + 2] / 255;
}

// cast from the nozzle; returns the car hit, or null after noting a floor hit in tmp.e (y = 0) / tmp.e.y = -1 for nothing
function castNozzle(dir, far) {
  raycaster.set(nozzle, dir); raycaster.far = far;
  const h = raycaster.intersectObject(car.collider, false)[0];
  raycaster.far = Infinity;
  if (h) return h;
  if (dir.y < -0.02) { const t = -nozzle.y / dir.y; if (t < far) { tmp.e.copy(nozzle).addScaledVector(dir, t); tmp.e.y = 0; return null; } }
  tmp.e.y = -1; return null;
}

// ---------- sprays ----------
// The pressure washer's fan as one continuous sheet: glassy where it leaves the nozzle, tearing into white
// streaks as it opens out. It ends exactly where each part of the blade lands.
function makeJetSheet() {
  const g = new THREE.PlaneGeometry(1, 1, JET_RAYS - 1, 14);
  const mat = new THREE.ShaderMaterial({
    transparent: true, depthWrite: false, side: THREE.DoubleSide,
    uniforms: { uNozzle: { value: new THREE.Vector3() }, uDir: { value: new THREE.Vector3() }, uFanU: { value: new THREE.Vector3() }, uHalf: { value: 0.2 },
      uLen: { value: new Float32Array(JET_RAYS) }, uTime: { value: 0 }, uOn: { value: 0 } },
    vertexShader: `uniform vec3 uNozzle, uDir, uFanU; uniform float uHalf; uniform float uLen[${JET_RAYS}];
      varying vec2 vUV;
      void main(){
        float v = position.x*2., u = position.y+0.5;
        int k = int(clamp(floor((position.x+0.5)*${(JET_RAYS - 1).toFixed(1)}+0.5), 0., ${(JET_RAYS - 1).toFixed(1)}));
        float th = v*uHalf;
        vec3 p = uNozzle + (uDir*cos(th) + uFanU*sin(th))*uLen[k]*u;
        vUV = vec2(v, u);
        gl_Position = projectionMatrix*viewMatrix*vec4(p, 1.);
      }`,
    fragmentShader: `uniform float uTime, uOn; varying vec2 vUV;
      float h(vec2 p){ vec3 q=fract(vec3(p.xyx)*.1031); q+=dot(q,q.yzx+33.33); return fract((q.x+q.y)*q.z); }
      float n(vec2 p){ vec2 i=floor(p), f=fract(p); f=f*f*(3.-2.*f); return mix(mix(h(i),h(i+vec2(1,0)),f.x), mix(h(i+vec2(0,1)),h(i+vec2(1,1)),f.x), f.y); }
      void main(){
        float v = vUV.x, u = vUV.y;
        float s1 = n(vec2(v*22., u*4. - uTime*26.)), s2 = n(vec2(v*64.+3., u*9. - uTime*38.));
        float streak = s1*0.55 + s2*0.45;
        float edge = 1.-smoothstep(0.55, 1., abs(v));
        // a clear sheet at first, shredding into separate ligaments towards the end
        float torn = mix(1., smoothstep(0.38, 0.74, streak), smoothstep(0.05, 0.6, u));
        float a = uOn * edge * torn * mix(0.36, 0.2, u) * smoothstep(0., 0.04, u);
        vec3 c = mix(vec3(0.78,0.88,0.97), vec3(1.), smoothstep(0.35,0.8,streak)*0.8 + 0.2*u);
        gl_FragColor = vec4(c, a);
      }`,
  });
  const m = new THREE.Mesh(g, mat); m.frustumCulled = false; m.renderOrder = 9; m.visible = false;
  return m;
}

function fireWater(L, dt, dist) {
  const HALF = 0.2, v = tmp.b, p = tmp.c, U = H.sheet.material.uniforms, jetHits = H.hits;
  // the wash footprint is the fan itself: a narrow blade of water. Every part of it is traced to where it lands.
  let first = -1, last = -1;
  for (let k = 0; k < JET_RAYS; k++) {
    const th = (k / (JET_RAYS - 1) - 0.5) * 2 * HALF, J = jetHits[k];
    v.copy(jetDir).multiplyScalar(Math.cos(th)).addScaledVector(fanU, Math.sin(th));
    const h = castNozzle(v, 2.6);
    if (h) {
      J.on = 1; J.p.copy(h.point); J.n.copy(h.face.normal); if (J.n.dot(v) > 0) J.n.negate();
      wash.apply(h.point, L.radius, L.mode, L.rate * dt * 0.6);
      if (first < 0) first = k; last = k;
    } else if (tmp.e.y === 0) { J.on = 2; J.p.copy(tmp.e); J.n.set(0, 1, 0); floor.deposit(tmp.e.x, tmp.e.z, 2, 35, 3); }
    else J.on = 0;
    U.uLen.value[k] = J.on ? J.p.distanceTo(nozzle) : 2.6;
  }
  U.uNozzle.value.copy(nozzle); U.uDir.value.copy(jetDir); U.uFanU.value.copy(fanU); U.uHalf.value = HALF;
  H.sheetOn = 1;
  // where the fan lands on the car, for the froth the paint shader draws there
  if (first >= 0 && !jetOn) { washUniforms.uJetA.value.copy(jetHits[first].p); washUniforms.uJetB.value.copy(jetHits[last].p); jetOn = 1; }
  // needles of water riding in the sheet, so it still reads when seen edge-on
  for (let i = 0; i < 40; i++) {
    const th = rnd(HALF), sp = 26 + Math.random() * 7, k = Math.round((th / HALF * 0.5 + 0.5) * (JET_RAYS - 1));
    v.copy(jetDir).multiplyScalar(Math.cos(th)).addScaledVector(fanU, Math.sin(th)).addScaledVector(fanW, rnd(0.012)).multiplyScalar(sp);
    p.copy(nozzle).addScaledVector(v, (Math.random() - 1) * dt);
    particles.emit(p, v, { r: 0.94, g: 0.97, b: 1, a: 0.3, size: 0.002 + Math.random() * 0.004, soft: 0.5, stretch: 0.005, life: dt + U.uLen.value[k] / sp * (0.55 + Math.random() * 0.45), gravity: 1 });
  }
  // a little mist shed along the way
  for (let i = 0; i < 4; i++) {
    const t = 0.3 + 0.7 * Math.random();
    p.copy(nozzle).addScaledVector(jetDir, dist * t).addScaledVector(fanU, rnd(HALF * dist * t));
    v.copy(jetDir).multiplyScalar(3).add(tmp.d.set(rnd(0.6), rnd(0.6), rnd(0.6)));
    particles.emit(p, v, { r: 0.92, g: 0.95, b: 1, a: 0.03, size: 0.02 + t * 0.03, grow: 0.2, soft: 1, life: 0.4 + Math.random() * 0.3, gravity: 0.3, drag: 1.2 });
  }
  // what happens where it lands, at each point along the blade
  const tw = tmp.a;
  for (let k = 0; k < JET_RAYS; k++) {
    const J = jetHits[k]; if (!J.on) continue;
    const N = J.n;
    // the way the water escapes: across the blade, along the surface
    tw.copy(fanW).addScaledVector(N, -fanW.dot(N)); if (tw.lengthSq() < 1e-4) tw.copy(fanU); tw.normalize();
    // a hard white line of shattered water hugging the panel
    for (let i = 0; i < 2; i++) {
      p.copy(J.p).addScaledVector(fanU, rnd(0.015)).addScaledVector(N, 0.006);
      v.copy(N).multiplyScalar(0.3 + Math.random() * 0.9).addScaledVector(tw, rnd(1.6));
      particles.emit(p, v, { r: 0.97, g: 0.985, b: 1, a: 0.13 + Math.random() * 0.09, size: 0.01 + Math.random() * 0.012, grow: 0.3, soft: 0.9, life: 0.07 + Math.random() * 0.09, gravity: 0, drag: 6 });
    }
    // two thin sheets skating away over the surface, breaking into drops that arc and fall
    for (let i = 0; i < 3; i++) {
      const side = Math.random() < 0.5 ? -1 : 1, sp = 1.2 + Math.random() * 3.2;
      p.copy(J.p).addScaledVector(N, 0.004);
      v.copy(tw).multiplyScalar(side * sp).addScaledVector(fanU, rnd(1.2)).addScaledVector(N, 0.1 + Math.random() * Math.random() * 1.6);
      particles.emit(p, v, { ...WATER, a: 0.25 + Math.random() * 0.25, size: 0.0008 + Math.random() * 0.0014, stretch: 0.004, life: 0.08 + Math.random() * 0.2, gravity: 9.8, drag: 1.5 });
    }
    // heavier drops thrown clear, back towards the gun
    if (Math.random() < 0.22) {
      p.copy(J.p).addScaledVector(N, 0.01);
      v.copy(N).multiplyScalar(1 + Math.random() * 2.5).addScaledVector(tw, rnd(2.5)).addScaledVector(fanU, rnd(1.5));
      particles.emit(p, v, { ...WATER, a: 0.45, size: 0.0012 + Math.random() * 0.002, stretch: 0.003, life: 0.3 + Math.random() * 0.4, gravity: 9.8, drag: 0.4 });
    }
    // the fine rebound mist that rolls off and hangs for a moment
    if (Math.random() < 0.3) {
      p.copy(J.p).addScaledVector(N, 0.03);
      v.copy(N).multiplyScalar(0.4 + Math.random() * 1.2).add(tmp.d.set(rnd(1.0), rnd(0.7) + 0.3, rnd(1.0)));
      particles.emit(p, v, { r: 0.93, g: 0.96, b: 1, a: 0.016 + Math.random() * 0.016, size: 0.04 + Math.random() * 0.05, grow: 0.22, soft: 1, life: 0.6 + Math.random() * 0.7, gravity: -0.1, drag: 2.6 });
    }
  }
}

function fireFoam(L, dt, dist, hasSurface) {
  const HALF = 0.19, v = tmp.b, p = tmp.c, crowd = H === me ? 1 : 0.5;   // two lances at once: each throws a bit less
  const [tr, tg, tb] = foamOf(L.foam).tint.map((x) => x / 255);
  for (let k = 0; k < 4; k++) {
    v.copy(jetDir).addScaledVector(fanU, k ? rnd(HALF) : 0).addScaledVector(fanW, k ? rnd(HALF) : 0).normalize();
    const h = castNozzle(v, 3);
    if (h) wash.apply(h.point, L.radius, L.mode, L.rate * dt * (k ? 0.7 : 1));
    else if (tmp.e.y === 0) floor.deposit(tmp.e.x, tmp.e.z, 1, 7, 4);
  }
  // the lance throws a fan of fine wet lather: lots of small flecks inside a soft white haze
  for (let i = 0; i < 90 * crowd; i++) {
    const sp = 9 + Math.random() * 4;
    v.copy(jetDir).addScaledVector(fanU, rnd(HALF)).addScaledVector(fanW, rnd(HALF)).normalize().multiplyScalar(sp);
    p.copy(nozzle).addScaledVector(v, Math.random() * dt);
    particles.emit(p, v, { r: 0.97 * tr, g: 0.96 * tg, b: 0.94 * tb, a: 0.55, size: 0.0025 + Math.random() * 0.005, soft: 0.4, stretch: 0.004, life: dist / sp * 1.05, gravity: 4, grow: 0.02 });
  }
  for (let i = 0; i < 16 * crowd; i++) {
    const sp = 8 + Math.random() * 3, t = Math.random();
    v.copy(jetDir).addScaledVector(fanU, rnd(HALF)).addScaledVector(fanW, rnd(HALF)).normalize().multiplyScalar(sp);
    p.copy(nozzle).addScaledVector(v, t * dist / sp);
    particles.emit(p, v, { r: 0.97, g: 0.97, b: 0.96, a: 0.07 + 0.05 * t, size: 0.015 + t * 0.05, soft: 1, grow: 0.3, life: dt * 1.5 + (1 - t) * dist / sp * 0.6, gravity: 2 });
  }
  // what does not stick drifts off as haze
  for (let i = 0; i < 5; i++) {
    v.copy(jetDir).multiplyScalar(2.5).add(tmp.d.set(rnd(0.8), rnd(0.8) + 0.2, rnd(0.8)));
    p.copy(nozzle).addScaledVector(jetDir, dist * (0.3 + 0.7 * Math.random()));
    particles.emit(p, v, { r: 1, g: 1, b: 1, a: 0.03, size: 0.06, grow: 0.3, soft: 1, life: 0.9 + Math.random() * 0.8, gravity: 0.2, drag: 1.5 });
  }
  if (hasSurface) for (let i = 0; i < 5; i++) {
    p.copy(aim).addScaledVector(fanU, rnd(HALF * dist)).addScaledVector(fanW, rnd(HALF * dist));
    v.copy(aimN).multiplyScalar(0.3 + Math.random() * 0.7).add(tmp.d.set(rnd(0.8), rnd(0.6), rnd(0.8)));
    particles.emit(p, v, { r: tr, g: tg, b: tb, a: 0.4, size: 0.02 + Math.random() * 0.03, soft: 0.6, life: 0.3 + Math.random() * 0.3, gravity: 3, drag: 2 });
  }
}

// one squeeze of a trigger sprayer: a quick cone of fine droplets that stalls into a small cloud
function firePump(L, frac) {
  const v = tmp.b, foamy = L.fx === 'foamspray', n = Math.round(260 * frac);
  for (let i = 0; i < n; i++) {
    const sp = 4.5 + Math.random() * 5.5, c = foamy ? 0.2 : 0.3;
    v.copy(jetDir).addScaledVector(fanU, rnd(c) * Math.random()).addScaledVector(fanW, rnd(c) * Math.random()).normalize().multiplyScalar(sp);
    if (foamy) particles.emit(nozzle, v, { r: 1, g: 1, b: 1, a: 0.75, size: 0.004 + Math.random() * 0.008, soft: 0.3, stretch: 0.002, life: 0.2 + Math.random() * 0.25, gravity: 3, drag: 4 });
    else particles.emit(nozzle, v, { r: L.tint[0], g: L.tint[1], b: L.tint[2], a: 0.55, size: 0.003 + Math.random() * 0.004, stretch: 0.004, life: 0.18 + Math.random() * 0.3, gravity: 2.6, drag: 5.5 });
  }
  for (let i = 0; i < Math.round(22 * frac); i++) {
    v.copy(jetDir).addScaledVector(fanU, rnd(0.25)).addScaledVector(fanW, rnd(0.25)).multiplyScalar(1.6 + Math.random() * 2);
    tmp.c.copy(nozzle).addScaledVector(jetDir, Math.random() * 0.12);
    particles.emit(tmp.c, v, { r: L.tint[0], g: L.tint[1], b: L.tint[2], a: foamy ? 0.07 : 0.05, size: 0.022 + Math.random() * 0.02, grow: 0.22, soft: 1, life: 0.5 + Math.random() * 0.6, gravity: 0.5, drag: 3.2 });
  }
}

function fireAir(L, dt, dist, hit) {
  const v = tmp.b;
  for (let i = 0; i < 5; i++) { v.copy(jetDir).multiplyScalar(24).add(tmp.d.set(rnd(1.5), rnd(1.5), rnd(1.5))); particles.emit(nozzle, v, { r: 1, g: 1, b: 1, a: 0.04, size: 0.03, stretch: 0.004, soft: 1, life: dist / 24, gravity: 0, grow: 0.3 }); }
  if (!hit) return;
  // air lands and runs along the panel
  blowDir.copy(jetDir).addScaledVector(aimN, -jetDir.dot(aimN));
  const along = blowDir.length(); if (along > 1e-3) blowDir.multiplyScalar(1 / along); else blowDir.set(0, 0, 0);
  H.air.on = true; H.air.aim.copy(hit.point); H.air.dir.copy(blowDir).multiplyScalar(Math.min(1, along * 1.6));
  // water under the air breaks loose as beads before the film itself is stripped
  for (let k = 0; k < 26; k++) {
    const r = L.radius * Math.sqrt(Math.random()), th = Math.random() * 6.283;
    v.copy(aim).addScaledVector(fanU, Math.cos(th) * r).addScaledVector(fanW, Math.sin(th) * r).sub(nozzle).normalize();
    const h = castNozzle(v, 1.5); if (!h) continue;
    const wv = wetAt(h.point); if (wv < 0.1 || Math.random() > wv * 1.6) continue;
    tmp.d.copy(h.face.normal); if (tmp.d.dot(v) > 0) tmp.d.negate();
    beads.spawn(h.point, tmp.d, 0.0028 + Math.random() * 0.0034);
  }
  wash.apply(hit.point, L.radius, L.mode, L.rate * dt);
}

// ---------- tool use ----------
// One hand using its tool for a frame. `hit` is the spot on the car it is aimed at (null: nothing). The player's
// hand is held from the camera; a crew member's from where they stand (h.eye).
function useTool(h, dt, t, hit, using, player) {
  const L = h.current; if (!L) return;
  bind(h);
  const ray = raycaster.ray;
  let hasSurface = !!hit;
  if (hit) { aim.copy(hit.point); aimN.copy(hit.face.normal); if (player && aimN.dot(ray.direction) > 0) aimN.negate(); }
  else {
    let d = 2.2; aimN.set(0, 1, 0);
    if (ray.direction.y < -0.02) { const fd = -ray.origin.y / ray.direction.y; if (fd < 9) { d = fd; hasSurface = true; } }
    aim.copy(ray.origin).addScaledVector(ray.direction, d);
  }
  if (player) { h.eye.copy(camera.position); camRight.set(1, 0, 0).applyQuaternion(camera.quaternion); camUp.set(0, 1, 0).applyQuaternion(camera.quaternion); }
  else {
    // looking at the work from where they stand
    tmp.a.copy(aim).sub(h.eye).normalize();
    camRight.crossVectors(tmp.a, UP); if (camRight.lengthSq() < 1e-4) camRight.set(1, 0, 0); camRight.normalize();
    camUp.crossVectors(camRight, tmp.a).normalize();
  }
  h.pumpCool -= dt;
  h.sound = null;

  if (L.type === 'spray') {
    const m = modelOf(h, L.model);
    // hover the tool just off the surface, on the holder's side of it
    const toCam = tmp.a.copy(h.eye).sub(aim); const d = toCam.length(); toCam.multiplyScalar(1 / d);
    const s = Math.min(L.standoff, Math.max(0.1, d - L.reach - (player ? 0.45 : 0.25)));
    const kick = h.pump > 0 ? 0.018 : using && !L.pump ? Math.sin(t * 70) * 0.003 : 0;
    pose.copy(aim).addScaledVector(toCam, s + L.reach + kick).addScaledVector(camRight, L.side).addScaledVector(camUp, -L.drop);
    if (!h.poseInit) { m.position.copy(pose); h.poseInit = true; } else m.position.lerp(pose, 1 - Math.exp(-dt * 22));
    m.up.copy(camUp); m.lookAt(aim); m.updateWorldMatrix(true, true);
    m.userData.nozzle.getWorldPosition(nozzle);
    jetDir.copy(aim).sub(nozzle); const dist = jetDir.length(); jetDir.multiplyScalar(1 / dist);
    fanU.copy(camUp).addScaledVector(jetDir, -camUp.dot(jetDir)); if (fanU.lengthSq() < 1e-4) fanU.copy(camRight); fanU.normalize();
    fanW.crossVectors(jetDir, fanU);

    if (L.pump) {
      if (h.pump > 0) {
        const f = Math.min(dt, h.pump) / 0.13; h.pump -= dt;
        firePump(L, f);
        if (h.pumpFresh && hit) { wash.apply(hit.point, L.radius, L.mode, L.dose); h.pumpFresh = false; }
      }
    } else if (using) {
      if (L.fx === 'water') fireWater(L, dt, dist);
      else if (L.fx === 'foam') fireFoam(L, dt, dist, hasSurface);
      else fireAir(L, dt, dist, hit);
      h.sound = L.sound; h.level = 1;
    }
  } else {
    const m = modelOf(h, L.model);
    if (hit) {
      // seat the tool on the surface: +Y along the normal, handle towards the holder
      const y = aimN, z = tmp.b.copy(camUp);
      z.addScaledVector(y, -z.dot(y)); if (z.lengthSq() < 1e-4) z.copy(camRight); z.normalize();
      const x = tmp.c.crossVectors(y, z);
      tmp.m.makeBasis(x, y, z); m.quaternion.setFromRotationMatrix(tmp.m);
      m.position.copy(hit.point).addScaledVector(y, 0.004);
      m.userData.cloth?.update(dt, hit.point, x, y, z, true, castCloth);
      // rubbing only works when the hand actually moves
      if (stroke.has) { stroke.dir.copy(hit.point).sub(stroke.p); const l = stroke.dir.length(); stroke.speed = l / Math.max(dt, 1e-3); if (l > 1e-4) stroke.dir.multiplyScalar(1 / l); }
      else stroke.speed = 0;
      stroke.p.copy(hit.point); stroke.has = true;
      if (using) {
        const k = THREE.MathUtils.clamp(stroke.speed / 0.45, 0.12, 1.6);
        wash.apply(hit.point, L.radius, L.mode, L.rate * dt * k, stroke.speed > 0.03 ? stroke.dir : null);
        h.sound = L.sound; h.level = Math.min(1.3, 0.25 + k);
        if ((L.mode === MODE.MITT || L.mode === MODE.TBRUSH) && stroke.speed > 0.15 && Math.random() < 0.6) {
          const v = tmp.d.copy(stroke.dir).multiplyScalar(0.6).add(tmp.e.set(rnd(0.5), 0.2 + Math.random() * 0.5, rnd(0.5)));
          particles.emit(hit.point, v, { r: 1, g: 1, b: 1, a: 0.6, size: 0.008 + Math.random() * 0.012, soft: 0.3, life: 0.45, gravity: 5 });
        }
      }
    } else {
      stroke.has = false;
      m.position.copy(ray.origin).addScaledVector(ray.direction, 1.1);
      m.quaternion.copy(camera.quaternion).multiply(tmp.q.setFromAxisAngle(tmp.a.set(1, 0, 0), 1.1));
      // lifted off the paint, the towel just hangs from the hand
      if (m.userData.cloth) m.userData.cloth.update(dt, m.position, camRight, camUp, tmp.d.set(0, 0, 1).applyQuaternion(camera.quaternion), false, castCloth);
    }
  }
}

function updatePlayer(dt, t) {
  if (!current || !car) return;
  useTool(me, dt, t, castCar(), state.using && (!state.finished || state.admire), true);
  // feedback for the two classic mistakes
  const F = wash.flags;
  if (F.mittNoFoam > 60) { toast('这里没有泡沫 —— 先用 PA 壶打正洗泡沫，干擦会划伤车漆'); F.mittNoFoam = 0; }
  if (F.dressBlocked > 40) { toast('轮胎还脏或有泡沫 —— 先清洁并冲净再上光'); F.dressBlocked = 0; }
  F.mittNoFoam *= 0.98; F.dressBlocked *= 0.98;
}

// ---------- progress ----------
let uiClock = 0;
function updateUI(dt) {
  uiClock += dt; if (uiClock < 0.25) return; uiClock = 0;
  updateAutoBar();
  const p = wash.progress();
  let cur = -1;
  STEPS.forEach((s, i) => {
    const v = p[s.key], done = v >= 0.9;
    stepEls[i].querySelector('.pct').textContent = Math.round(Math.min(1, v / 0.9) * 100) + '%';
    stepEls[i].querySelector('.bar i').style.width = Math.min(100, (v / 0.9) * 100) + '%';
    stepEls[i].classList.toggle('done', done);
    if (!done && cur < 0) cur = i;
  });
  stepEls.forEach((el, i) => el.classList.toggle('current', i === cur));
  $('#cur-step').textContent = cur < 0 ? '全部完成 ✓' : `${cur + 1}/${STEPS.length} ${STEPS[cur].name} ${stepEls[cur].querySelector('.pct').textContent}`;
  for (const it of ITEMS) itemEls[it.id].classList.toggle('suggest', cur >= 0 && STEPS[cur].use.includes(it.id));
  if (state.startTime && !state.finished) state.elapsed = (performance.now() - state.startTime) / 1000;
  const s = Math.floor(state.elapsed); $('#timer').textContent = String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
  if (cur < 0 && !state.finished) {
    state.finished = true; state.using = false; controls.enabled = true;
    const scratch = Math.min(99, Math.round(wash.scratch * 0.05));
    const score = Math.max(60, Math.round(100 - scratch * 0.5 - Math.max(0, state.elapsed - 300) / 12));
    $('#result-text').textContent = state.auto ? '自动洗车完成：几位师傅分工协作，两分钟内交车。' : scratch > 12 ? '洗干净了，不过带着泥沙擦车留下了一些太阳纹。' : '漆面通透，胎壁黑亮，可以交车了。';
    $('#result-grid').innerHTML = `<div><b>${score}</b><span>评分</span></div><div><b>${$('#timer').textContent}</b><span>用时</span></div><div><b>${scratch}%</b><span>划痕风险</span></div>`;
    setTimeout(() => $('#result').classList.remove('hidden'), 900);
  }
}

// ---------- loop ----------
const clock = new THREE.Clock();
const clampV = THREE.MathUtils.clamp;
function moveCamera(dt) {
  if (showcase.active) {
    showcase.update(dt); camera.updateMatrixWorld();
    if ((cine.idle += dt) > 2.5) document.body.classList.add('cine-idle');
    return;
  }
  stepFly(dt);
  const f = (keys.has('w') ? 1 : 0) - (keys.has('s') ? 1 : 0), r = (keys.has('d') ? 1 : 0) - (keys.has('a') ? 1 : 0);
  if (f || r) {
    const fw = tmp.a.set(0, 0, -1).applyQuaternion(camera.quaternion); fw.y = 0; fw.normalize();
    const rt = tmp.b.set(1, 0, 0).applyQuaternion(camera.quaternion); rt.y = 0; rt.normalize();
    const mv = fw.multiplyScalar(f).addScaledVector(rt, r).normalize().multiplyScalar(2.4 * dt);
    camera.position.add(mv); controls.target.add(mv);
  }
  controls.update();
  const tg = controls.target; tg.x = clampV(tg.x, -2.8, 2.8); tg.y = clampV(tg.y, 0.05, 2.1); tg.z = clampV(tg.z, -4, 4);
  const cp = camera.position; cp.x = clampV(cp.x, -ROOM.W / 2 + 0.35, ROOM.W / 2 - 0.35); cp.z = clampV(cp.z, -ROOM.L / 2 + 0.35, ROOM.L / 2 - 0.35); cp.y = clampV(cp.y, 0.12, ROOM.H - 0.6);
  camera.updateMatrixWorld();
}
function frame() {
  requestAnimationFrame(frame);
  const dt = Math.min(clock.getDelta(), 0.05), t = clock.elapsedTime;
  moveCamera(dt);
  sound.listen(camera);
  washUniforms.uTime.value = t; floor.uniforms.uTime.value = t;
  if (wash) {
    state.dripBudget = 14;
    jetOn = 0;
    for (const h of hands) { h.sheetOn = 0; h.air.on = false; h.sound = null; }
    if (auto?.active) { auto.update(dt, (h, hit, using) => useTool(h, dt, t, hit, using, false)); if (state.finished || !auto.active) stopAuto(); }
    else if (!showcase.active) updatePlayer(dt, t);
    if (auto?.active || !showcase.active) {
      // each hand is heard on its own: the player's at the ears, a helper's from where their tool is working
      for (const h of hands) {
        const v = sound.voice(h, h !== me); if (!v) break;
        if (h !== me) v.at(h.aim);
        v.set(h.sound, h.level);
      }
    }
    for (const h of hands) { const U = h.sheet.material.uniforms; U.uTime.value = t; U.uOn.value += (h.sheetOn - U.uOn.value) * (1 - Math.exp(-dt * 25)); h.sheet.visible = U.uOn.value > 0.01 && h.rig.visible; }
    washUniforms.uJet.value += (jetOn - washUniforms.uJet.value) * (1 - Math.exp(-dt * (jetOn ? 30 : 9)));
    { const airs = hands.filter((h) => h.air.on).map((h) => h.air); beads.update(dt, airs.length ? airs : null); }
    wash.update(dt); wash.upload();
    updateUI(dt);
  }
  updateLanding(dt);
  drips.update(dt, foamLand);
  floor.update(dt);
  particles.update(dt);
  composer.render();
  if (snapThumb) { const f = snapThumb; snapThumb = null; f(thumbOf(renderer.domElement)); }
}
let snapThumb = null;
function thumbOf(src) {
  const c = document.createElement('canvas'), w = 320, h = 180; c.width = w; c.height = h;
  const r = Math.max(w / src.width, h / src.height), sw = w / r, sh = h / r;
  c.getContext('2d').drawImage(src, (src.width - sw) / 2, (src.height - sh) / 2, sw, sh, 0, 0, w, h);
  return c.toDataURL('image/jpeg', 0.72);
}

async function boot() {
  const bar = $('#load-bar'), text = $('#load-text');
  frame();
  const entry = await resolveCurrent();
  text.textContent = `载入车辆：${entry.name}…`;
  $('#load-note').textContent = entry.credit; $('#credit').textContent = entry.credit;
  car = await loadCar(entry.source, { flip: !!entry.meta.flip, onProgress: (p) => { bar.style.width = Math.round(p * 70) + '%'; } });
  layoutViews(car);
  text.textContent = '布置工位、扫描车身…'; bar.style.width = '80%';
  await new Promise((r) => setTimeout(r, 30));
  scene.add(car.car, car.collider);
  wash = new WashState(car, onDrip);
  for (const k of ['pre', 'shampoo']) setFoamColor(k, foamColor[k]);
  bar.style.width = '92%';
  bakeEnvironment(renderer, scene, [car.car, rig, contact, particles.mesh, drips.mesh, sheets]);
  beads = new Beads(scene, car.collider, {
    // off the edge of a panel: flung away as spray and gone; into a gap: it just drains
    onLeave(p, v, n, gap) {
      if (gap) return;
      tmp.c.copy(v).addScaledVector(n, 0.2 + Math.random() * 0.3);
      particles.emit(p, tmp.c, { r: 0.75, g: 0.82, b: 0.86, a: 0.35, size: 0.0016 + Math.random() * 0.0012, stretch: 0.009, life: 0.8 });
    },
    onSettle(p, size) { wash.wet(p, 40 + size * 9000); },
  });
  select('iron');
  auto = new AutoWash({
    wash, car, crew, setTool,
    pump: (h) => { h.pump = 0.13; h.pumpFresh = true; const v = sound.voice(h, true); if (v) { v.at(h.aim); v.pulse('mist'); } },
  });
  // Build every helper's tools now and compile their shaders while the loading screen is up, so the first time
  // the crew picks up the foam lance mid-wash does not stall a frame.
  {
    const shown = [];
    for (const h of crew) {
      for (const k of Object.keys(MAKERS)) modelOf(h, k);
      for (const g of [h.rig, h.contact, h.sheet]) g.traverse((o) => { if (!o.visible) { o.visible = true; shown.push(o); } });
    }
    renderer.compile(scene, camera);
    for (const o of shown) o.visible = false;
  }
  bar.style.width = '100%';
  $('#loading').classList.add('gone');
  // a small snapshot for the garage card, taken right after a real frame has been drawn
  if (!entry.meta.thumb) setTimeout(() => { snapThumb = (url) => setMeta(entry.id, { thumb: url }).catch(() => {}); }, 1200);
  window.__game = { auto, sound, showcase, THREE, drips, car,wash, floor, beads, particles, select, state, camera, controls, scene, renderer, LOADOUTS, MODE };
}
boot().catch((e) => {
  console.error(e);
  $('#load-text').textContent = '加载失败：' + e.message;
  const b = document.createElement('button'); b.className = 'primary'; b.textContent = '换回默认车辆';
  b.onclick = () => { choose('concept'); location.reload(); };
  $('#load-note').replaceChildren(b);
});
