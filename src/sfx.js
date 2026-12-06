// Candidate sounds for the sound lab (sound-lab.html). Everything is synthesised with Web Audio, nothing is loaded.
// Each variant: { id, name, desc, kind: 'shot' | 'loop', make(ctx, out) }.
//   shot: make() plays one burst.
//   loop: make() starts it and returns { level(v), stop() }; v ~ 0.2..1.3 is how hard the tool is being used.

const rnd = (a, b) => a + Math.random() * (b - a);
const bufCache = new WeakMap();

// two seconds of white noise, shared
function noiseBuf(ctx) {
  let c = bufCache.get(ctx); if (!c) bufCache.set(ctx, (c = {}));
  if (c.white) return c.white;
  const len = ctx.sampleRate * 2, b = ctx.createBuffer(1, len, ctx.sampleRate), d = b.getChannelData(0);
  for (let i = 0; i < len; i++) d[i] = Math.random() * 2 - 1;
  return (c.white = b);
}
// sparse clicks: each a few samples of decaying noise. `rate` clicks a second - what bristles snapping off rubber sound like
function crackleBuf(ctx, rate, decay = 0.0006) {
  let c = bufCache.get(ctx); if (!c) bufCache.set(ctx, (c = {}));
  const key = 'crk' + rate + ':' + decay; if (c[key]) return c[key];
  const sr = ctx.sampleRate, len = sr * 2, b = ctx.createBuffer(1, len, sr), d = b.getChannelData(0);
  const n = rate * 2, tail = Math.max(4, Math.round(decay * sr));
  for (let k = 0; k < n; k++) {
    const at = (Math.random() * len) | 0, amp = Math.pow(Math.random(), 1.8) * (Math.random() < 0.5 ? -1 : 1);
    for (let i = 0; i < tail && at + i < len; i++) d[at + i] += amp * Math.exp(-i / (tail / 4)) * (Math.random() * 2 - 1);
  }
  return (c[key] = b);
}
function noise(ctx, buf = noiseBuf(ctx), loop = true) {
  const s = ctx.createBufferSource(); s.buffer = buf; s.loop = loop;
  s.start(ctx.currentTime, Math.random() * buf.duration * 0.9);
  return s;
}
function filt(ctx, type, freq, q = 0.7, gain = 0) {
  const f = ctx.createBiquadFilter(); f.type = type; f.frequency.value = freq; f.Q.value = q; f.gain.value = gain; return f;
}
function gainNode(ctx, v = 0) { const g = ctx.createGain(); g.gain.value = v; return g; }
function chain(...nodes) { for (let i = 0; i < nodes.length - 1; i++) nodes[i].connect(nodes[i + 1]); return nodes[nodes.length - 1]; }
// a JS ticker for slow, irregular modulation (random walks, gating). Returns stop().
function ticker(ms, fn) { const id = setInterval(fn, ms); return () => clearInterval(id); }
function stopAll(ctx, srcs, out, extra = []) {
  const t = ctx.currentTime;
  out.gain.cancelScheduledValues(t); out.gain.setTargetAtTime(0, t, 0.04);
  setTimeout(() => { for (const s of srcs) try { s.stop(); } catch {} ; for (const f of extra) f(); out.disconnect(); }, 300);
}

// one short burst of filtered noise: attack a, total length dur, peak gain g
function burst(ctx, out, nodes, { a = 0.004, dur = 0.18, g = 0.5, at = 0 } = {}) {
  const t = ctx.currentTime + at, s = noise(ctx, noiseBuf(ctx), false), env = gainNode(ctx, 0);
  chain(s, ...nodes, env, out);
  env.gain.setValueAtTime(0.0001, t); env.gain.linearRampToValueAtTime(g, t + a); env.gain.exponentialRampToValueAtTime(0.0001, t + dur);
  s.stop(t + dur + 0.05);
  return { env, t };
}

// ---------------------------------------------------------------- spray bottle (one squeeze)
const mist = [
  {
    id: 'mist-now', name: '当前版本', kind: 'shot',
    desc: '高通 3.8k 的白噪声短促一下，作为对比基准。',
    make(ctx, out) { burst(ctx, out, [filt(ctx, 'highpass', 3800, 0.7)], { a: 0.02, dur: 0.16, g: 0.22 }); },
  },
  {
    id: 'mist-crisp', name: 'A · 清脆嗤声', kind: 'shot',
    desc: '起音 4ms，8.5k 处提亮，滤波从 9.5k 往 7k 下滑，尾巴更短更干净。',
    make(ctx, out) {
      const pk = filt(ctx, 'peaking', 9500, 1, 7);
      const { t } = burst(ctx, out, [filt(ctx, 'highpass', 4500, 0.8), pk], { a: 0.004, dur: 0.17, g: 0.22 });
      pk.frequency.setValueAtTime(9500, t); pk.frequency.exponentialRampToValueAtTime(7000, t + 0.17);
    },
  },
  {
    id: 'mist-trigger', name: 'B · 扳机咔哒 + 喷雾', kind: 'shot',
    desc: '先是扳机的两下塑料咔哒，紧接着亮的嗤声，结尾有一点断续（药液将尽）。',
    make(ctx, out) {
      burst(ctx, out, [filt(ctx, 'bandpass', 2300, 6)], { a: 0.0005, dur: 0.012, g: 0.4 });
      burst(ctx, out, [filt(ctx, 'bandpass', 3100, 6)], { a: 0.0005, dur: 0.01, g: 0.28, at: 0.013 });
      const { env, t } = burst(ctx, out, [filt(ctx, 'highpass', 4200, 0.8), filt(ctx, 'peaking', 7800, 1.2, 6)], { a: 0.005, dur: 0.2, g: 0.15, at: 0.016 });
      for (let k = 0; k < 4; k++) env.gain.setValueAtTime(rnd(0.03, 0.12), t + 0.12 + k * 0.016);   // sputter at the end
      env.gain.exponentialRampToValueAtTime(0.0001, t + 0.2);
    },
  },
  {
    id: 'mist-grain', name: 'C · 细雾颗粒', kind: 'shot',
    desc: '上百个 2–4ms 的高频小颗粒，密度先高后疏，像细雾打在空气里沙沙的，很脆。',
    make(ctx, out) {
      const hp = filt(ctx, 'highpass', 5000, 0.7), bus = gainNode(ctx, 1); chain(hp, bus, out);
      const t0 = ctx.currentTime, buf = noiseBuf(ctx);
      for (let k = 0; k < 140; k++) {
        const at = t0 + 0.2 * Math.pow(Math.random(), 1.7), len = rnd(0.002, 0.004);
        const s = ctx.createBufferSource(); s.buffer = buf; const g = gainNode(ctx, 0);
        chain(s, g, hp);
        g.gain.setValueAtTime(rnd(0.15, 0.55), at); g.gain.exponentialRampToValueAtTime(0.0001, at + len);
        s.start(at, Math.random() * 1.8); s.stop(at + len + 0.01);
      }
      burst(ctx, out, [filt(ctx, 'highpass', 6000, 0.7)], { a: 0.003, dur: 0.15, g: 0.12 });
    },
  },
  {
    id: 'mist-puff', name: 'D · 噗 + 嗤', kind: 'shot',
    desc: '底下一点很短的“噗”（泵把药液推出去的冲力），上面叠 6k 的亮嗤声，干脆有力。',
    make(ctx, out) {
      burst(ctx, out, [filt(ctx, 'lowpass', 420, 0.9)], { a: 0.002, dur: 0.05, g: 0.5 });
      burst(ctx, out, [filt(ctx, 'bandpass', 6200, 0.8), filt(ctx, 'highshelf', 8000, 0.7, 6)], { a: 0.004, dur: 0.16, g: 0.45 });
    },
  },
];

// ---------------------------------------------------------------- tyre brush (stiff bristles on rubber)
// back-and-forth strokes: loudness follows |sin|, faster and harder with level
function strokes(ctx, gainParam, getLevel, base = 2.4) {
  let ph = 0, last = performance.now();
  return ticker(20, () => {
    const now = performance.now(), dt = (now - last) / 1000; last = now;
    const L = getLevel(); ph += dt * base * (0.6 + 0.6 * L) * Math.PI;
    const s = Math.abs(Math.sin(ph)), v = (0.15 + 0.85 * Math.pow(s, 0.7)) * L;
    gainParam.setTargetAtTime(v, ctx.currentTime, 0.015);
  });
}
const brush = [
  {
    id: 'brush-now', name: '当前版本', kind: 'loop',
    desc: '1.9k 带通白噪声，平稳不变，作为对比基准。',
    make(ctx, out) {
      const o = gainNode(ctx, 0); const s = noise(ctx); chain(s, filt(ctx, 'bandpass', 1900, 2.5), o, out);
      let L = 1; o.gain.setTargetAtTime(0.09 * 3, ctx.currentTime, 0.04);
      return { level(v) { L = v; o.gain.setTargetAtTime(0.27 * v, ctx.currentTime, 0.04); }, stop() { stopAll(ctx, [s], o); } };
    },
  },
  {
    id: 'brush-crackle', name: 'A · 硬毛刷刮擦', kind: 'loop',
    desc: '密集的细小“咔咔”声（每秒约 1800 下，一根根硬毛弹过胶面），高通 2.5k、4.5k 共振，跟着来回刷的节奏起伏。',
    make(ctx, out) {
      let L = 1; const o = gainNode(ctx, 0), st = gainNode(ctx, 0); chain(st, o, out); o.gain.value = 0.55;
      const c = noise(ctx, crackleBuf(ctx, 1800)); chain(c, filt(ctx, 'highpass', 2500, 0.7), filt(ctx, 'bandpass', 4500, 1.5), st);
      const s = noise(ctx); const sg = gainNode(ctx, 0.25); chain(s, filt(ctx, 'bandpass', 3800, 3), sg, st);
      const stopT = strokes(ctx, st.gain, () => L);
      return { level(v) { L = v; }, stop() { stopAll(ctx, [c, s], o, [stopT]); } };
    },
  },
  {
    id: 'brush-sharp', name: 'B · 尖锐双共振', kind: 'loop',
    desc: '噪声过两个窄带共振（3.2k 和 6.8k），再用粗糙的颗粒调制，听起来“刺啦刺啦”，更尖。',
    make(ctx, out) {
      let L = 1; const o = gainNode(ctx, 0.28), st = gainNode(ctx, 0); chain(st, o, out);
      const rough = gainNode(ctx, 0); const s = noise(ctx);
      s.connect(filt(ctx, 'bandpass', 3200, 6)).connect(rough);
      s.connect(filt(ctx, 'bandpass', 6800, 8)).connect(rough);
      rough.connect(st);
      // roughness: the bristles catch and let go tens of times a second
      const c = noise(ctx, crackleBuf(ctx, 60, 0.008)); const cg = gainNode(ctx, 6); chain(c, filt(ctx, 'lowpass', 120, 0.7), cg, rough.gain);
      const base = ctx.createConstantSource(); base.offset.value = 0.9; base.connect(rough.gain); base.start();
      const stopT = strokes(ctx, st.gain, () => L, 2.8);
      return { level(v) { L = v; }, stop() { stopAll(ctx, [s, c, base], o, [stopT]); } };
    },
  },
  {
    id: 'brush-squeak', name: 'C · 刮擦 + 橡胶吱声', kind: 'loop',
    desc: '在 A 的基础上，每次换向时偶尔带一声短促的橡胶“吱”（1.1–1.6k 抖动的音调），更像刷在胎壁上。',
    make(ctx, out) {
      const A = brush[1].make(ctx, out); let L = 1;
      const o = gainNode(ctx, 0); const osc = ctx.createOscillator(); osc.type = 'triangle'; osc.frequency.value = 1300;
      chain(osc, filt(ctx, 'bandpass', 1500, 4), o, out); osc.start();
      let ph = 0, last = performance.now(), prev = 0;
      const stopT = ticker(20, () => {
        const now = performance.now(), dt = (now - last) / 1000; last = now; ph += dt * 2.4 * (0.6 + 0.6 * L) * Math.PI;
        const s = Math.sin(ph), t = ctx.currentTime;
        osc.frequency.setTargetAtTime(rnd(1100, 1600), t, 0.02);
        if (Math.sign(s) !== Math.sign(prev) && Math.random() < 0.45) {   // turning round: the rubber squeaks
          o.gain.cancelScheduledValues(t); o.gain.setTargetAtTime(0.05 * L, t, 0.01); o.gain.setTargetAtTime(0, t + rnd(0.05, 0.12), 0.03);
        }
        prev = s;
      });
      return { level(v) { L = v; A.level(v); }, stop() { A.stop(); stopAll(ctx, [osc], o, [stopT]); } };
    },
  },
  {
    id: 'brush-wet', name: 'D · 湿刷（带泡沫）', kind: 'loop',
    desc: '咔咔声稀一些（每秒 900 下），底下有 1.8k 以下的“沙沙”水声和泡沫小破裂声，适合轮胎上有清洁剂泡沫时。',
    make(ctx, out) {
      let L = 1; const o = gainNode(ctx, 0.6), st = gainNode(ctx, 0); chain(st, o, out);
      const c = noise(ctx, crackleBuf(ctx, 900)); chain(c, filt(ctx, 'highpass', 2200, 0.7), filt(ctx, 'bandpass', 3400, 1.2), st);
      const s = noise(ctx); const sg = gainNode(ctx, 0.35); chain(s, filt(ctx, 'lowpass', 1800, 0.7), sg, st);
      const pop = noise(ctx, crackleBuf(ctx, 120, 0.003)); const pg = gainNode(ctx, 0.5); chain(pop, filt(ctx, 'bandpass', 2500, 2), pg, st);
      const stopT = strokes(ctx, st.gain, () => L, 2.2);
      return { level(v) { L = v; }, stop() { stopAll(ctx, [c, s, pop], o, [stopT]); } };
    },
  },
];

// ---------------------------------------------------------------- PA foam lance (held trigger)
// a random walk ticking every `ms`, between lo and hi, applied to a param
function wander(ctx, param, lo, hi, ms = 40, tc = 0.03, jump = 0.35) {
  let v = (lo + hi) / 2;
  return ticker(ms, () => { v += (Math.random() - 0.5) * (hi - lo) * jump; v = Math.min(hi, Math.max(lo, v)); param.setTargetAtTime(v, ctx.currentTime, tc); });
}
// bubbles: a sine whose pitch jumps up as it pops, a few tens of ms long
function bubbles(ctx, dest, rate, lo = 400, hi = 1400, g = 0.08) {
  return ticker(20, () => {
    const n = Math.random() < rate * 0.02 ? 1 + (Math.random() < 0.3 ? 1 : 0) : 0;
    for (let k = 0; k < n; k++) {
      const t = ctx.currentTime + Math.random() * 0.02, f = rnd(lo, hi), len = rnd(0.015, 0.04);
      const o = ctx.createOscillator(), e = gainNode(ctx, 0); o.frequency.setValueAtTime(f, t); o.frequency.exponentialRampToValueAtTime(f * rnd(1.4, 2.2), t + len);
      chain(o, e, dest); e.gain.setValueAtTime(0.0001, t); e.gain.linearRampToValueAtTime(g * rnd(0.4, 1), t + 0.003); e.gain.exponentialRampToValueAtTime(0.0001, t + len);
      o.start(t); o.stop(t + len + 0.01);
    }
  });
}
const foam = [
  {
    id: 'foam-now', name: '当前版本', kind: 'loop',
    desc: '1.5k 带通白噪声，平稳，偏闷，作为对比基准。',
    make(ctx, out) {
      const o = gainNode(ctx, 0); const s = noise(ctx); chain(s, filt(ctx, 'bandpass', 1500, 0.8), o, out);
      o.gain.setTargetAtTime(0.2 * 1.5, ctx.currentTime, 0.04);
      return { level(v) { o.gain.setTargetAtTime(0.3 * v, ctx.currentTime, 0.04); }, stop() { stopAll(ctx, [s], o); } };
    },
  },
  {
    id: 'foam-hiss', name: 'A · 明亮嘶声 + 喷溅', kind: 'loop',
    desc: '高通 1.8k、5k 提亮，不闷；音量在 60–100% 间随机起伏，时不时一下“噗哧”的喷溅。',
    make(ctx, out) {
      let L = 1; const o = gainNode(ctx, 0.1), m = gainNode(ctx, 0.8); chain(m, o, out);
      const s = noise(ctx); chain(s, filt(ctx, 'highpass', 1800, 0.7), filt(ctx, 'peaking', 5000, 0.9, 5), m);
      const w = wander(ctx, m.gain, 0.6, 1.0, 45);
      const spits = ticker(60, () => {
        if (Math.random() < 0.12) { const t = ctx.currentTime; m.gain.setValueAtTime(1.35, t); m.gain.setTargetAtTime(0.8, t + 0.03, 0.03); }
      });
      return { level(v) { L = v; o.gain.setTargetAtTime(0.1 * v, ctx.currentTime, 0.05); }, stop() { stopAll(ctx, [s], o, [w, spits]); } };
    },
  },
  {
    id: 'foam-bubble', name: 'B · 嘶声 + 气泡咕噜', kind: 'loop',
    desc: '亮的嘶声底，叠加每秒二三十个随机小气泡破裂（音调上挑的短音），有泡沫在出来的感觉。',
    make(ctx, out) {
      let L = 1; const o = gainNode(ctx, 0.3), m = gainNode(ctx, 0.75); chain(m, o, out);
      const s = noise(ctx); chain(s, filt(ctx, 'bandpass', 3200, 0.6), filt(ctx, 'highshelf', 6000, 0.7, 4), m);
      const w = wander(ctx, m.gain, 0.6, 0.9, 50);
      const b = bubbles(ctx, o, 28);
      return { level(v) { L = v; o.gain.setTargetAtTime(0.3 * v, ctx.currentTime, 0.05); }, stop() { stopAll(ctx, [s], o, [w, b]); } };
    },
  },
  {
    id: 'foam-pulse', name: 'C · 压力脉动', kind: 'loop',
    desc: '高压泵每秒七八下的压力脉动（约 30% 起伏，频率也在抖），滤波亮度在 2.5–5.5k 之间漂移，像压力不稳。',
    make(ctx, out) {
      let L = 1; const o = gainNode(ctx, 0.3), m = gainNode(ctx, 0.7); chain(m, o, out);
      const bp = filt(ctx, 'bandpass', 4000, 0.7); const s = noise(ctx); chain(s, filt(ctx, 'highpass', 1200, 0.7), bp, m);
      const lfo = ctx.createOscillator(); lfo.frequency.value = 7.5; const depth = gainNode(ctx, 0.22); chain(lfo, depth, m.gain); lfo.start();
      const w1 = wander(ctx, bp.frequency, 2500, 5500, 80, 0.08);
      const w2 = wander(ctx, lfo.frequency, 6, 9.5, 200, 0.1);
      return { level(v) { L = v; o.gain.setTargetAtTime(0.3 * v, ctx.currentTime, 0.05); }, stop() { stopAll(ctx, [s, lfo], o, [w1, w2]); } };
    },
  },
  {
    id: 'foam-mix', name: 'D · 综合（脉动 + 气泡 + 喷溅）', kind: 'loop',
    desc: 'C 的压力脉动和亮度漂移，加 B 的气泡、A 的偶发喷溅，最“不稳”。',
    make(ctx, out) {
      let L = 1; const o = gainNode(ctx, 0.3), m = gainNode(ctx, 0.7); chain(m, o, out);
      const bp = filt(ctx, 'bandpass', 4000, 0.65); const s = noise(ctx); chain(s, filt(ctx, 'highpass', 1400, 0.7), bp, filt(ctx, 'highshelf', 7000, 0.7, 3), m);
      const lfo = ctx.createOscillator(); lfo.frequency.value = 7.5; const depth = gainNode(ctx, 0.18); chain(lfo, depth, m.gain); lfo.start();
      const w1 = wander(ctx, bp.frequency, 2800, 5500, 80, 0.08), w2 = wander(ctx, lfo.frequency, 6, 9.5, 200, 0.1);
      const b = bubbles(ctx, o, 20, 450, 1500, 0.06);
      const spits = ticker(60, () => { if (Math.random() < 0.08) { const t = ctx.currentTime; m.gain.setValueAtTime(1.2, t); m.gain.setTargetAtTime(0.7, t + 0.03, 0.03); } });
      return { level(v) { L = v; o.gain.setTargetAtTime(0.3 * v, ctx.currentTime, 0.05); }, stop() { stopAll(ctx, [s, lfo], o, [w1, w2, b, spits]); } };
    },
  },
];

export const GROUPS = [
  { key: 'mist', title: '喷壶喷雾（除锈剂 / 轮胎清洁剂）', hint: '一次一下。可以打开「连点」模拟快速按扳机。', items: mist },
  { key: 'brush', title: '轮胎刷', hint: '按住播放，滑块是刷的力度/速度。', items: brush },
  { key: 'foam', title: 'PA 壶喷泡沫', hint: '按住扳机持续喷，滑块是压力。', items: foam },
];

export const byId = (id) => GROUPS.flatMap((g) => g.items).find((v) => v.id === id);
