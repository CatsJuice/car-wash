// The garage: which car is in the bay. Built-in cars ship with the site; uploaded ones live only in this
// browser (IndexedDB) and never leave the machine. The Zeekr pack shows up only when it exists locally.
const BASE = import.meta.env.BASE_URL;

export const BUILTIN = [
  {
    id: 'concept', name: 'Car Concept', builtin: true,
    source: { type: 'url', url: BASE + 'cars/carconcept.glb', hide: ['License Plate', 'InteriorSteeringEmblem'], plain: ['Tireside'] },
    credit: '车辆模型：“Car Concept” · Eric Chadwick / Darmstadt Graphics Group（基于 Unity Fan 的 CC0 模型）· CC BY 4.0',
  },
];
const ZEEKR = {
  id: 'zeekr', name: '极氪 001（本地）', builtin: true, local: true,
  source: { type: 'zeekr' },
  credit: '车辆模型版权归极氪（ZEEKR）所有 · 仅在本机用于学习，不随项目分发',
};
const UPLOAD_CREDIT = '自定义车辆 · 模型只保存在你的浏览器里，请确认你有权使用它';

// ---------------------------------------------------------------- IndexedDB
let dbp = null;
function db() {
  if (!dbp) dbp = new Promise((res, rej) => {
    const r = indexedDB.open('car-wash-garage', 1);
    r.onupgradeneeded = () => {
      const d = r.result;
      d.createObjectStore('cars', { keyPath: 'id' });   // { id, name, size, created, file: Blob }
      d.createObjectStore('meta', { keyPath: 'id' });   // { id, flip, thumb } for every car, built-in or not
    };
    r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error);
  });
  return dbp;
}
async function tx(store, mode, fn) {
  const d = await db();
  return new Promise((res, rej) => {
    const t = d.transaction(store, mode), s = t.objectStore(store);
    const r = fn(s);
    t.oncomplete = () => res(r && 'result' in r ? r.result : undefined); t.onerror = () => rej(t.error); t.onabort = () => rej(t.error);
  });
}
const getAll = (store) => tx(store, 'readonly', (s) => s.getAll());
const get = (store, id) => tx(store, 'readonly', (s) => s.get(id));
const put = (store, v) => tx(store, 'readwrite', (s) => s.put(v));
const del = (store, id) => tx(store, 'readwrite', (s) => s.delete(id));

export async function getMeta(id) { return (await get('meta', id)) || { id }; }
export async function setMeta(id, patch) { await put('meta', { ...(await getMeta(id)), ...patch, id }); }

// the local Zeekr pack: present only in a checkout that has public/car/ (it is git-ignored)
let zeekrAvail = null;
function hasZeekr() {
  if (zeekrAvail === null) zeekrAvail = fetch(BASE + 'car/materials.json', { method: 'GET' })
    .then((r) => r.ok && !(r.headers.get('content-type') || '').includes('html')).catch(() => false);
  return zeekrAvail;
}

export async function listCars() {
  const [ups, metas, z] = await Promise.all([getAll('cars'), getAll('meta'), hasZeekr()]);
  const meta = Object.fromEntries(metas.map((m) => [m.id, m]));
  const list = [...BUILTIN, ...(z ? [ZEEKR] : [])].map((c) => ({ ...c, meta: meta[c.id] || {} }));
  ups.sort((a, b) => a.created - b.created);
  for (const u of ups) list.push({ id: u.id, name: u.name, size: u.size, created: u.created, credit: UPLOAD_CREDIT, meta: meta[u.id] || {} });
  return list;
}

export function currentId() { return localStorage.getItem('carId') || 'concept'; }
export function choose(id) { localStorage.setItem('carId', id); }

// what boot() needs to load the car that is in the bay
export async function resolveCurrent() {
  const id = currentId();
  const meta = await getMeta(id);
  const b = BUILTIN.find((c) => c.id === id);
  if (b) return { ...b, meta };
  if (id === 'zeekr') return { ...ZEEKR, meta };
  const rec = await get('cars', id);
  if (!rec) { choose('concept'); return { ...BUILTIN[0], meta: await getMeta('concept') }; }
  return { id, name: rec.name, credit: UPLOAD_CREDIT, meta, source: { type: 'buffer', buffer: await rec.file.arrayBuffer() } };
}

export async function addCar(file) {
  const id = 'u' + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
  const name = file.name.replace(/\.(glb|gltf)$/i, '') || '自定义车辆';
  await put('cars', { id, name, size: file.size, created: Date.now(), file });
  return id;
}
export async function renameCar(id, name) {
  const rec = await get('cars', id); if (!rec) return;
  rec.name = name; await put('cars', rec);
}
export async function removeCar(id) {
  await del('cars', id); await del('meta', id);
  if (currentId() === id) choose('concept');
}

// ---------------------------------------------------------------- UI
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const mb = (n) => (n / 1048576).toFixed(1) + ' MB';

export function mountGarage({ toast }) {
  const el = document.createElement('div');
  el.id = 'garage'; el.className = 'hidden';
  el.innerHTML = `
    <div class="panel garage-card" role="dialog" aria-label="车库">
      <header><b>车库</b><span class="sub">选一台车开进工位</span><button class="x" aria-label="关闭">✕</button></header>
      <div class="garage-list"></div>
      <footer>
        <label class="upload"><input type="file" accept=".glb,.gltf,model/gltf-binary,model/gltf+json" hidden>＋ 上传车辆（.glb / 单文件 .gltf）</label>
        <p class="tip">上传的模型只保存在本机浏览器（IndexedDB），不会上传到任何服务器。会自动摆正、缩放到真实尺寸并识别车身 / 玻璃 / 轮毂 / 轮胎；车头方向不对时点“掉头”。</p>
      </footer>
    </div>`;
  document.body.appendChild(el);
  const list = el.querySelector('.garage-list');
  const close = () => el.classList.add('hidden');
  el.querySelector('.x').onclick = close;
  el.addEventListener('pointerdown', (e) => { if (e.target === el) close(); });
  addEventListener('keydown', (e) => { if (e.key === 'Escape') close(); });

  const drive = (id) => { choose(id); location.reload(); };

  async function render() {
    const cars = await listCars(), cur = currentId();
    list.innerHTML = cars.map((c) => `
      <div class="car${c.id === cur ? ' on' : ''}" data-id="${esc(c.id)}">
        <div class="thumb">${c.meta.thumb ? `<img src="${c.meta.thumb}" alt="">` : '<span>🚗</span>'}</div>
        <div class="info">
          <b>${esc(c.name)}</b>
          <span>${c.builtin ? (c.local ? '本地 · 不分发' : '内置') : '上传 · ' + mb(c.size)}${c.meta.flip ? ' · 已掉头' : ''}</span>
          <small>${esc(c.credit)}</small>
        </div>
        <div class="acts">
          ${c.id === cur ? '<em>工位中</em>' : '<button data-act="drive" class="primary">开进工位</button>'}
          <button data-act="flip" title="车头方向反了时使用">掉头</button>
          ${c.builtin ? '' : '<button data-act="rename">改名</button><button data-act="del" class="danger">删除</button>'}
        </div>
      </div>`).join('');
  }

  list.addEventListener('click', async (e) => {
    const b = e.target.closest('button'); if (!b) return;
    const id = b.closest('.car').dataset.id, act = b.dataset.act;
    if (act === 'drive') drive(id);
    else if (act === 'flip') {
      const m = await getMeta(id); await setMeta(id, { flip: !m.flip });
      if (id === currentId()) location.reload(); else render();
    } else if (act === 'rename') {
      const name = prompt('车辆名称', b.closest('.car').querySelector('b').textContent);
      if (name && name.trim()) { await renameCar(id, name.trim().slice(0, 40)); render(); }
    } else if (act === 'del') {
      if (!confirm('从车库删除这台车？模型文件会从本机浏览器中移除。')) return;
      const wasCur = id === currentId();
      await removeCar(id);
      if (wasCur) location.reload(); else render();
    }
  });

  el.querySelector('input[type=file]').addEventListener('change', async (e) => {
    const f = e.target.files[0]; e.target.value = '';
    if (!f) return;
    if (!/\.(glb|gltf)$/i.test(f.name)) { toast('只支持 .glb 或单文件 .gltf'); return; }
    if (f.size > 300 * 1048576) { toast('文件太大（超过 300 MB）'); return; }
    try {
      const id = await addCar(f);
      toast('已入库，正在开进工位…');
      setTimeout(() => drive(id), 300);
    } catch (err) { console.error(err); toast('保存失败：' + err.message); }
  });

  return { open() { render(); el.classList.remove('hidden'); }, close };
}
