// Tiny procedural sound bed. Water, air and wiping are filtered noise; the spray bottle, tyre brush and foam lance
// use the sounds picked in the sound lab (sfx.js).
// Every hand has its own voice. The player's plays straight to the ears; a crew member's is placed in the room where
// their tool is working, and the listener is the camera, so direction and loudness follow the view.
import { byId } from './sfx.js';

const PRESETS = {
  water: { type: 'bandpass', freq: 2600, q: 0.6, gain: 0.22 },
  air: { type: 'bandpass', freq: 700, q: 0.5, gain: 0.3 },
  scrub: { type: 'bandpass', freq: 1900, q: 2.5, gain: 0.09 },
  wipe: { type: 'lowpass', freq: 600, q: 0.7, gain: 0.08 },
};
// sound name -> lab sound, and how loud it sits next to the others
const LOOPS = { foam: { id: 'foam-bubble', gain: 0.7 }, brush: { id: 'brush-sharp', gain: 1.3 } };
const SHOTS = { mist: { id: 'mist-trigger', gain: 0.8 } };

class Voice {
  constructor(snd, spatial) {
    const ctx = snd.ctx;
    this.ctx = ctx; this.cur = null; this.loop = null;
    // everything this voice makes goes through `out`, then to the ears (placed in the room if spatial)
    this.out = ctx.createGain(); this.out.gain.value = spatial ? 2.4 : 1;   // spatial: makes up for the distance to the camera
    if (spatial) {
      // near the car a voice is at full level; it falls off as the camera moves away
      const p = this.panner = new PannerNode(ctx, { panningModel: 'HRTF', distanceModel: 'inverse', refDistance: 1.4, rolloffFactor: 1.3, maxDistance: 30 });
      this.out.connect(p).connect(snd.master);
    } else this.out.connect(snd.master);
    this.src = ctx.createBufferSource(); this.src.buffer = snd.noise; this.src.loop = true;
    this.filter = ctx.createBiquadFilter(); this.gain = ctx.createGain(); this.gain.gain.value = 0;
    this.src.connect(this.filter).connect(this.gain).connect(this.out);
    this.src.start(0, Math.random() * 1.9);
  }
  at(p) {
    const P = this.panner; if (!P) return;
    const t = this.ctx.currentTime;
    if (P.positionX) { P.positionX.setTargetAtTime(p.x, t, 0.03); P.positionY.setTargetAtTime(p.y, t, 0.03); P.positionZ.setTargetAtTime(p.z, t, 0.03); }
    else P.setPosition(p.x, p.y, p.z);
  }
  // one squeeze of a pump sprayer
  pulse(name) {
    const S = SHOTS[name]; if (!S) return;
    const g = this.ctx.createGain(); g.gain.value = S.gain; g.connect(this.out);
    byId(S.id).make(this.ctx, g);
    setTimeout(() => g.disconnect(), 600);
  }
  set(name, level = 1) {
    const t = this.ctx.currentTime;
    if (name !== this.cur) {
      // switching sound: let the old loop go, start the new one
      if (this.loop) { this.loop.voice.stop(); this.loop = null; }
      const L = name && LOOPS[name];
      if (L) {
        const g = this.ctx.createGain(); g.gain.value = L.gain; g.connect(this.out);
        this.loop = { voice: byId(L.id).make(this.ctx, g), g };
      }
      const p = name && PRESETS[name];
      if (p) { this.filter.type = p.type; this.filter.frequency.setTargetAtTime(p.freq, t, 0.02); this.filter.Q.value = p.q; }
      this.cur = name;
    }
    const p = name && PRESETS[name];
    this.gain.gain.setTargetAtTime(p ? p.gain * level : 0, t, p ? 0.04 : 0.06);
    if (this.loop) this.loop.voice.level(level);
  }
}

export class Sound {
  constructor() { this.ctx = null; this._muted = false; this.voices = new Map(); }
  ensure() {
    if (this.ctx) { if (this.ctx.state === 'suspended') this.ctx.resume(); return; }
    const C = window.AudioContext || window.webkitAudioContext; if (!C) return;
    this.ctx = new C();
    const len = this.ctx.sampleRate * 2, buf = this.noise = this.ctx.createBuffer(1, len, this.ctx.sampleRate), d = buf.getChannelData(0);
    for (let i = 0; i < len; i++) d[i] = Math.random() * 2 - 1;
    this.master = this.ctx.createGain(); this.master.gain.value = this._muted ? 0 : 1;
    this.master.connect(this.ctx.destination);
  }
  get muted() { return this._muted; }
  set muted(v) { this._muted = v; if (this.master) this.master.gain.setTargetAtTime(v ? 0 : 1, this.ctx.currentTime, 0.03); }
  // the voice that belongs to `key` (a hand); spatial voices are placed with voice.at()
  voice(key, spatial = false) {
    if (!this.ctx) return null;
    let v = this.voices.get(key);
    if (!v) this.voices.set(key, (v = new Voice(this, spatial)));
    return v;
  }
  // the ears are the camera
  listen(camera) {
    if (!this.ctx) return;
    const L = this.ctx.listener, e = camera.matrixWorld.elements, t = this.ctx.currentTime;
    const p = [e[12], e[13], e[14]], f = [-e[8], -e[9], -e[10]], u = [e[4], e[5], e[6]];
    if (L.positionX) {
      L.positionX.setTargetAtTime(p[0], t, 0.02); L.positionY.setTargetAtTime(p[1], t, 0.02); L.positionZ.setTargetAtTime(p[2], t, 0.02);
      L.forwardX.setTargetAtTime(f[0], t, 0.02); L.forwardY.setTargetAtTime(f[1], t, 0.02); L.forwardZ.setTargetAtTime(f[2], t, 0.02);
      L.upX.setTargetAtTime(u[0], t, 0.02); L.upY.setTargetAtTime(u[1], t, 0.02); L.upZ.setTargetAtTime(u[2], t, 0.02);
    } else { L.setPosition(...p); L.setOrientation(...f, ...u); }
  }
  // silence every voice (showcase, stopping the auto wash)
  hush() { for (const v of this.voices.values()) v.set(null); }
}
