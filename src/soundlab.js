// Sound lab page: audition the candidate sounds in sfx.js side by side and pick one per group.
import { GROUPS } from './sfx.js';

const $ = (s) => document.querySelector(s);
let ctx = null, master = null;
function audio() {
  if (!ctx) {
    ctx = new (window.AudioContext || window.webkitAudioContext)();
    master = ctx.createGain(); master.gain.value = +$('#vol').value;
    const comp = ctx.createDynamicsCompressor(); comp.threshold.value = -10; comp.ratio.value = 4;
    master.connect(comp).connect(ctx.destination);
  }
  if (ctx.state === 'suspended') ctx.resume();
  return ctx;
}
$('#vol').oninput = (e) => { if (master) master.gain.value = +e.target.value; };

const picks = JSON.parse(localStorage.getItem('soundPicks') || '{}');
const playing = new Map();   // variant id -> { voice, btn } for loops; or { timer, btn } for rapid shots
function stopOne(id) {
  const p = playing.get(id); if (!p) return;
  p.voice?.stop(); clearInterval(p.timer); p.btn.classList.remove('on'); p.btn.textContent = p.label;
  playing.delete(id);
}
function stopAll() { for (const id of [...playing.keys()]) stopOne(id); }
$('#stop').onclick = stopAll;

function summary() {
  const parts = GROUPS.map((g) => { const v = g.items.find((i) => i.id === picks[g.key]); return `${g.title.split('（')[0]}: ${v ? v.name : '未选'}`; });
  $('#summary').textContent = parts.join('；');
  return parts.join('\n');
}
$('#copy').onclick = async () => {
  const text = '声音选择：\n' + summary();
  try { await navigator.clipboard.writeText(text); $('#copy').textContent = '已复制'; } catch { prompt('复制这段：', text); }
  setTimeout(() => ($('#copy').textContent = '复制选择'), 1500);
};

for (const g of GROUPS) {
  const sec = document.createElement('section');
  sec.innerHTML = `<h2>${g.title}</h2><p class="hint">${g.hint}</p><div class="grid"></div>`;
  const grid = sec.querySelector('.grid');
  for (const v of g.items) {
    const card = document.createElement('div'); card.className = 'card' + (picks[g.key] === v.id ? ' picked' : '');
    card.innerHTML = `<div class="top"><b>${v.name}</b><label class="pick"><input type="radio" name="${g.key}" ${picks[g.key] === v.id ? 'checked' : ''}/>就用这个</label></div>
      <p>${v.desc}</p><div class="row"></div>`;
    const row = card.querySelector('.row');
    const btn = document.createElement('button'); row.appendChild(btn);
    if (v.kind === 'shot') {
      btn.textContent = '▶ 喷一下';
      btn.onclick = () => {
        audio();
        if ($('#rapid').checked) {
          if (playing.has(v.id)) return stopOne(v.id);
          v.make(ctx, master);
          const timer = setInterval(() => v.make(ctx, master), 280);
          btn.classList.add('on'); btn.textContent = '■ 停止连点';
          playing.set(v.id, { timer, btn, label: '▶ 喷一下' });
        } else v.make(ctx, master);
      };
    } else {
      const label = g.key === 'foam' ? '▶ 按住扳机' : '▶ 开始刷';
      btn.textContent = label;
      const lvl = document.createElement('input'); lvl.type = 'range'; lvl.min = 0.2; lvl.max = 1.3; lvl.step = 0.01; lvl.value = 1;
      const lab = document.createElement('label'); lab.className = 'pick'; lab.append(g.key === 'foam' ? '压力' : '力度', lvl); row.appendChild(lab);
      lvl.oninput = () => playing.get(v.id)?.voice?.level(+lvl.value);
      btn.onclick = () => {
        audio();
        if (playing.has(v.id)) return stopOne(v.id);
        // one loop per group at a time, so they can be compared cleanly
        for (const o of g.items) if (o !== v) stopOne(o.id);
        const voice = v.make(ctx, master); voice.level(+lvl.value);
        btn.classList.add('on'); btn.textContent = '■ 停止';
        playing.set(v.id, { voice, btn, label });
      };
    }
    card.querySelector('input[type=radio]').onchange = () => {
      picks[g.key] = v.id; localStorage.setItem('soundPicks', JSON.stringify(picks));
      grid.querySelectorAll('.card').forEach((c) => c.classList.remove('picked')); card.classList.add('picked'); summary();
    };
    grid.appendChild(card);
  }
  $('#groups').appendChild(sec);
}
summary();
