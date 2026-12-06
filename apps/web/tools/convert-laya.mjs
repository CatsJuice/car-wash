// Converts a LayaAir 3 prefab pack (.lh + .lm + .lmat) into a self-contained GLB: geometry, glTF PBR materials
// translated from the Laya shader parameters, and every texture embedded. Also writes materials.json with the
// raw Laya parameters (used by the hand-tuned local-pack path in src/car.js).
// usage: node tools/convert-laya.mjs <packDir> <prefix> <outDir> <prefab...>
//   env ENABLE=a,b  force inactive nodes on;  DISABLE=a,b  drop nodes
import fs from 'fs';
import path from 'path';

const [packDir, prefix, outDir, ...prefabs] = process.argv.slice(2);
const ENABLE = new Set((process.env.ENABLE || '').split(',')), DISABLE = new Set((process.env.DISABLE || '').split(','));
const fabDir = path.join(packDir, prefix + 'fab');

const half = (h) => {
  const s = (h & 0x8000) ? -1 : 1, e = (h >> 10) & 0x1f, f = h & 0x3ff;
  if (e === 0) return s * Math.pow(2, -14) * (f / 1024);
  if (e === 31) return f ? NaN : s * Infinity;
  return s * Math.pow(2, e - 15) * (1 + f / 1024);
};

function readLM(file) {
  const buf = fs.readFileSync(file);
  const dv = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  let pos = 0;
  const u8 = () => dv.getUint8(pos++);
  const u16 = () => { const v = dv.getUint16(pos, true); pos += 2; return v; };
  const u32 = () => { const v = dv.getUint32(pos, true); pos += 4; return v; };
  const f32 = () => { const v = dv.getFloat32(pos, true); pos += 4; return v; };
  const str = () => { const n = u16(); const s = buf.toString('utf8', pos, pos + n); pos += n; return s; };
  const version = str();
  const compressed = version.includes('COMPRESSION');
  const dataOffset = u32(); u32();
  const blockCount = u16();
  const blocks = [];
  for (let i = 0; i < blockCount; i++) blocks.push([u32(), u32()]);
  const strOffset = u32(), strCount = u16();
  const strings = [];
  { const keep = pos; pos = strOffset + dataOffset; for (let i = 0; i < strCount; i++) strings.push(str()); pos = keep; }
  const mesh = { subs: [] };
  for (const [start] of blocks) {
    pos = start;
    const name = strings[u16()];
    if (name === 'MESH') {
      u16();
      const vbCount = dv.getInt16(pos, true); pos += 2;
      if (vbCount !== 1) throw new Error('multi VB unsupported ' + file);
      const vbStart = dataOffset + u32();
      const vcount = u32();
      const flags = strings[u16()].split(',');
      const P = new Float32Array(vcount * 3), N = flags.includes('NORMAL') ? new Float32Array(vcount * 3) : null;
      const UV = flags.includes('UV') ? new Float32Array(vcount * 2) : null, UV1 = flags.includes('UV1') ? new Float32Array(vcount * 2) : null;
      const keep = pos; pos = vbStart;
      for (let j = 0; j < vcount; j++) {
        for (const fl of flags) {
          if (compressed) {
            switch (fl) {
              case 'POSITION': P[j * 3] = half(u16()); P[j * 3 + 1] = half(u16()); P[j * 3 + 2] = half(u16()); break;
              case 'NORMAL': N[j * 3] = u8() / 127.5 - 1; N[j * 3 + 1] = u8() / 127.5 - 1; N[j * 3 + 2] = u8() / 127.5 - 1; break;
              case 'COLOR': pos += 4; break;
              case 'UV': UV[j * 2] = half(u16()); UV[j * 2 + 1] = half(u16()); break;
              case 'UV1': UV1[j * 2] = half(u16()); UV1[j * 2 + 1] = half(u16()); break;
              case 'BLENDWEIGHT': case 'BLENDINDICES': case 'TANGENT': pos += 4; break;
              default: throw new Error('flag ' + fl);
            }
          } else {
            switch (fl) {
              case 'POSITION': P[j * 3] = f32(); P[j * 3 + 1] = f32(); P[j * 3 + 2] = f32(); break;
              case 'NORMAL': N[j * 3] = f32(); N[j * 3 + 1] = f32(); N[j * 3 + 2] = f32(); break;
              case 'COLOR': pos += 16; break;
              case 'UV': UV[j * 2] = f32(); UV[j * 2 + 1] = f32(); break;
              case 'UV1': UV1[j * 2] = f32(); UV1[j * 2 + 1] = f32(); break;
              case 'BLENDWEIGHT': pos += 16; break; case 'BLENDINDICES': pos += 4; break; case 'TANGENT': pos += 16; break;
              default: throw new Error('flag ' + fl);
            }
          }
        }
      }
      pos = keep;
      const ibStart = dataOffset + u32(), ibLen = u32();
      const big = vcount > 65535;
      const ib = big ? new Uint32Array(buf.buffer.slice(buf.byteOffset + ibStart, buf.byteOffset + ibStart + ibLen))
        : new Uint16Array(buf.buffer.slice(buf.byteOffset + ibStart, buf.byteOffset + ibStart + ibLen));
      Object.assign(mesh, { P, N, UV, UV1, ib, vcount });
    } else if (name === 'SUBMESH') {
      u16();
      const s = u32(), c = u32();
      mesh.subs.push([s, c]);
    }
  }
  return mesh;
}

// ---------- GLB builder ----------
const chunks = []; let byteLen = 0;
const gltf = { asset: { version: '2.0', generator: 'convert-laya' }, scene: 0, scenes: [{ nodes: [] }], nodes: [], meshes: [], materials: [], accessors: [], bufferViews: [], buffers: [] };
function addView(typed, target) {
  const b = Buffer.from(typed.buffer, typed.byteOffset, typed.byteLength);
  const pad = (4 - (byteLen % 4)) % 4;
  if (pad) { chunks.push(Buffer.alloc(pad)); byteLen += pad; }
  gltf.bufferViews.push({ buffer: 0, byteOffset: byteLen, byteLength: b.length, target });
  chunks.push(b); byteLen += b.length;
  return gltf.bufferViews.length - 1;
}
function addAcc(typed, type, comp, extra = {}) {
  const n = { SCALAR: 1, VEC2: 2, VEC3: 3 }[type];
  gltf.accessors.push({ bufferView: addView(typed, type === 'SCALAR' ? 34963 : 34962), componentType: comp, count: typed.length / n, type, ...extra });
  return gltf.accessors.length - 1;
}
// ---------- textures (embedded) ----------
const imgDir = path.join(packDir, prefix + 'img');
const texIndex = new Map();
function texture(file) {
  if (!file || file === 'WhiteTexture.png' || /\.(hdr|ktx|ktx2)$/i.test(file)) return undefined;
  if (texIndex.has(file)) return texIndex.get(file);
  let idx;
  let f = path.join(imgDir, file);
  if (!fs.existsSync(f)) {   // Laya sometimes stores variants as name@0.ext
    const ext = path.extname(file), base = path.basename(file, ext);
    const alt = fs.existsSync(imgDir) && fs.readdirSync(imgDir).find((n) => n.startsWith(base + '@') && n.endsWith(ext));
    if (alt) f = path.join(imgDir, alt);
  }
  const mimeType = /\.png$/i.test(file) ? 'image/png' : /\.jpe?g$/i.test(file) ? 'image/jpeg' : null;
  if (mimeType && fs.existsSync(f)) {
    const data = fs.readFileSync(f);
    gltf.images ||= []; gltf.textures ||= []; gltf.samplers ||= [{ magFilter: 9729, minFilter: 9987, wrapS: 10497, wrapT: 10497 }];
    gltf.images.push({ name: file, mimeType, bufferView: addView(new Uint8Array(data.buffer, data.byteOffset, data.byteLength)) });
    gltf.textures.push({ source: gltf.images.length - 1, sampler: 0 });
    idx = gltf.textures.length - 1;
  } else console.warn('missing texture', file);
  texIndex.set(file, idx);
  return idx;
}

// ---------- materials: Laya shader parameters -> glTF PBR ----------
const lin = (c) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
function pbrFrom(name, p, tex) {
  const m = { name, pbrMetallicRoughness: {} };
  const pbr = m.pbrMetallicRoughness;
  const tiling = (info, t) => {
    if (t && (t[0] !== 1 || t[1] !== 1 || t[2] || t[3])) { info.extensions = { KHR_texture_transform: { scale: [t[0], t[1]], offset: [t[2] || 0, t[3] || 0] } }; used.add('KHR_texture_transform'); }
    return info;
  };
  const color = (c, a = 1) => [lin(c[0]), lin(c[1]), lin(c[2]), a];
  if (p.type === 'carpaintURP') {
    // car paint: pigment colour under a clear coat; Laya's smoothness runs 0..~13
    const s = p.Smoothness ?? 6;
    pbr.baseColorFactor = color(p.Pigment_Color || [0.5, 0.5, 0.5]);
    pbr.metallicFactor = name.startsWith('car_paint') ? 0.28 : 0.15;
    pbr.roughnessFactor = clamp(0.75 - s * 0.045, 0.12, 0.7);
    m.extensions = { KHR_materials_clearcoat: { clearcoatFactor: 1, clearcoatRoughnessFactor: 0.04 } }; used.add('KHR_materials_clearcoat');
    const ao = texture(tex.Occlusion_Map);
    if (ao !== undefined) m.occlusionTexture = { index: ao, texCoord: p.AO_UV0_UV1 === false ? 0 : 1, strength: 0.85 };
  } else if (p.type === 'InsPBR') {
    pbr.baseColorFactor = color(p.u_AlbedoColor || [1, 1, 1]);
    pbr.metallicFactor = 0; pbr.roughnessFactor = 0.85;
    const t = texture(tex.u_AlbedoTexture); if (t !== undefined) pbr.baseColorTexture = tiling({ index: t }, p.u_TilingOffset);
  } else {
    const c = p.u_AlbedoColor || [0.6, 0.6, 0.6, 1];
    pbr.baseColorFactor = color(c, c[3] ?? 1);
    pbr.metallicFactor = clamp(p.u_Metallic ?? 0, 0, 1);
    pbr.roughnessFactor = clamp(1 - (p.u_Smoothness ?? 0.5), 0.06, 1);
    const t = texture(tex.u_AlbedoTexture); if (t !== undefined) pbr.baseColorTexture = tiling({ index: t }, p.u_TilingOffset);
    const n = texture(tex.u_NormalTexture); if (n !== undefined) m.normalTexture = tiling({ index: n, scale: p.u_NormalScale ?? 1 }, p.u_TilingOffset);
    const o = texture(tex.u_OcclusionTexture); if (o !== undefined) m.occlusionTexture = { index: o, strength: p.u_OcclusionStrength ?? 1 };
    if (p.u_ClearCoatFactor) { m.extensions = { KHR_materials_clearcoat: { clearcoatFactor: p.u_ClearCoatFactor, clearcoatRoughnessFactor: p.u_ClearCoatRoughness ?? 0 } }; used.add('KHR_materials_clearcoat'); }
    // see-through: Laya's transparent render mode / queue
    if (p.materialRenderMode === 5 || p.renderQueue >= 3000 || (c[3] ?? 1) < 0.999) m.alphaMode = 'BLEND';
    if (p.alphaTest) { m.alphaMode = 'MASK'; m.alphaCutoff = p.alphaTestValue ?? 0.5; }
  }
  if (m.alphaMode === 'BLEND' || /^glass/.test(name)) m.doubleSided = true;
  return m;
}
const used = new Set();
const matIndex = new Map(); const matInfo = {};
function material(uuid) {
  const name = uuid ? path.basename(uuid, '.lmat') : '__none';
  if (!matIndex.has(name)) {
    matIndex.set(name, gltf.materials.length);
    const f = path.join(packDir, prefix + 'mat', name + '.lmat');
    if (fs.existsSync(f)) {
      const p = JSON.parse(fs.readFileSync(f, 'utf8')).props;
      const tex = {}; for (const t of p.textures || []) tex[t.name] = path.basename(t.path);
      const rest = { ...p }; delete rest.textures; delete rest.defines;
      for (const k of Object.keys(rest)) if (k.startsWith('s_')) delete rest[k];
      matInfo[name] = { ...rest, tex };
      gltf.materials.push(pbrFrom(name, rest, tex));
    } else gltf.materials.push({ name });
  }
  return matIndex.get(name);
}
const meshCache = new Map();
function meshFor(lmPath, mats) {
  const key = lmPath + '|' + mats.join(',');
  if (meshCache.has(key)) return meshCache.get(key);
  const m = readLM(lmPath);
  let min = [Infinity, Infinity, Infinity], max = [-Infinity, -Infinity, -Infinity];
  for (let i = 0; i < m.P.length; i += 3) for (let k = 0; k < 3; k++) { min[k] = Math.min(min[k], m.P[i + k]); max[k] = Math.max(max[k], m.P[i + k]); }
  const attrs = { POSITION: addAcc(m.P, 'VEC3', 5126, { min, max }) };
  if (m.N) attrs.NORMAL = addAcc(m.N, 'VEC3', 5126);
  if (m.UV) attrs.TEXCOORD_0 = addAcc(m.UV, 'VEC2', 5126);
  if (m.UV1) attrs.TEXCOORD_1 = addAcc(m.UV1, 'VEC2', 5126);
  const subs = m.subs.length ? m.subs : [[0, m.ib.length]];
  // Laya's front faces wind the other way round from glTF's
  for (let i = 0; i + 2 < m.ib.length; i += 3) { const t = m.ib[i + 1]; m.ib[i + 1] = m.ib[i + 2]; m.ib[i + 2] = t; }
  const prims = subs.map(([s, c], i) => ({
    attributes: attrs, mode: 4,
    indices: addAcc(m.ib.slice(s, s + c), 'SCALAR', m.ib instanceof Uint32Array ? 5125 : 5123),
    material: mats[Math.min(i, mats.length - 1)],
  }));
  gltf.meshes.push({ primitives: prims });
  meshCache.set(key, gltf.meshes.length - 1);
  return gltf.meshes.length - 1;
}
let skipped = 0, meshNodes = 0;
function node(n, baseDir) {
  if (DISABLE.has(n.name) || (n.active === false && !ENABLE.has(n.name))) { skipped++; return -1; }
  const g = { name: n.name };
  const t = n.transform || {};
  if (t.localPosition) g.translation = [t.localPosition.x || 0, t.localPosition.y || 0, t.localPosition.z || 0];
  if (t.localRotation) { const q = t.localRotation; g.rotation = [q.x || 0, q.y || 0, q.z || 0, q.w ?? 1]; const l = Math.hypot(...g.rotation) || 1; g.rotation = g.rotation.map(v => v / l); }
  if (t.localScale) g.scale = [t.localScale.x ?? 1, t.localScale.y ?? 1, t.localScale.z ?? 1];
  const mf = (n._$comp || []).find(c => c._$type === 'MeshFilter');
  const mr = (n._$comp || []).find(c => c._$type === 'MeshRenderer');
  if (mf && mf.sharedMesh && mr && mr.enabled !== false) {
    const lm = path.join(baseDir, mf.sharedMesh._$uuid);
    const mats = (mr.sharedMaterials || []).map(m => material(m && m._$uuid));
    if (!mats.length) mats.push(material(null));
    g.mesh = meshFor(lm, mats); meshNodes++;
  }
  const idx = gltf.nodes.length; gltf.nodes.push(g);
  const kids = (n._$child || []).map(c => node(c, baseDir)).filter(i => i >= 0);
  if (kids.length) g.children = kids;
  return idx;
}
for (const p of prefabs) {
  const j = JSON.parse(fs.readFileSync(path.join(fabDir, p + '.lh'), 'utf8'));
  gltf.scenes[0].nodes.push(node(j, fabDir));
}
if (used.size) gltf.extensionsUsed = [...used];
const bin = Buffer.concat(chunks); const binPad = (4 - (bin.length % 4)) % 4;
gltf.buffers.push({ byteLength: bin.length + binPad });
let json = Buffer.from(JSON.stringify(gltf)); const jp = (4 - (json.length % 4)) % 4; json = Buffer.concat([json, Buffer.alloc(jp, 0x20)]);
const total = 12 + 8 + json.length + 8 + bin.length + binPad;
const head = Buffer.alloc(12); head.writeUInt32LE(0x46546c67, 0); head.writeUInt32LE(2, 4); head.writeUInt32LE(total, 8);
const jh = Buffer.alloc(8); jh.writeUInt32LE(json.length, 0); jh.writeUInt32LE(0x4e4f534a, 4);
const bh = Buffer.alloc(8); bh.writeUInt32LE(bin.length + binPad, 0); bh.writeUInt32LE(0x004e4942, 4);
fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, 'car.glb'), Buffer.concat([head, jh, json, bh, bin, Buffer.alloc(binPad)]));
fs.writeFileSync(path.join(outDir, 'materials.json'), JSON.stringify(matInfo, null, 1));
console.log({ nodes: gltf.nodes.length, meshNodes, skipped, meshes: gltf.meshes.length, materials: gltf.materials.length, textures: (gltf.textures || []).length, bytes: total });
