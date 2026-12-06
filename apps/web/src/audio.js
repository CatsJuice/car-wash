// Tiny procedural sound bed: filtered noise for water, foam, spray, air and scrubbing.
const PRESETS = {
  water: { type: 'bandpass', freq: 2600, q: 0.6, gain: 0.22 },
  foam: { type: 'bandpass', freq: 1500, q: 0.8, gain: 0.2 },
  mist: { type: 'highpass', freq: 3800, q: 0.7, gain: 0.07 },
  air: { type: 'bandpass', freq: 700, q: 0.5, gain: 0.3 },
  scrub: { type: 'bandpass', freq: 1900, q: 2.5, gain: 0.09 },
  wipe: { type: 'lowpass', freq: 600, q: 0.7, gain: 0.08 },
};

export class Sound {
  constructor() { this.ctx = null; this.cur = null; this.muted = false; }
  ensure() {
    if (this.ctx) return;
    const C = window.AudioContext || window.webkitAudioContext; if (!C) return;
    this.ctx = new C();
    const len = this.ctx.sampleRate * 2, buf = this.ctx.createBuffer(1, len, this.ctx.sampleRate), d = buf.getChannelData(0);
    for (let i = 0; i < len; i++) d[i] = Math.random() * 2 - 1;
    this.src = this.ctx.createBufferSource(); this.src.buffer = buf; this.src.loop = true;
    this.filter = this.ctx.createBiquadFilter(); this.gain = this.ctx.createGain(); this.gain.gain.value = 0;
    this.src.connect(this.filter).connect(this.gain).connect(this.ctx.destination); this.src.start();
  }
  // one short burst, for pump sprayers
  pulse(name, dur = 0.16) {
    if (!this.ctx || this.muted) return;
    const t = this.ctx.currentTime, p = PRESETS[name];
    this.filter.type = p.type; this.filter.frequency.setValueAtTime(p.freq, t); this.filter.Q.value = p.q; this.cur = name;
    this.gain.gain.cancelScheduledValues(t);
    this.gain.gain.setValueAtTime(0.0001, t); this.gain.gain.linearRampToValueAtTime(p.gain * 3.2, t + 0.02); this.gain.gain.exponentialRampToValueAtTime(0.0001, t + dur);
    this.pulseUntil = t + dur;
  }
  set(name, level = 1) {
    if (this.ctx && this.pulseUntil > this.ctx.currentTime) return;
    if (!this.ctx) return;
    const t = this.ctx.currentTime, p = name && !this.muted ? PRESETS[name] : null;
    if (p) {
      if (this.cur !== name) { this.filter.type = p.type; this.filter.frequency.setTargetAtTime(p.freq, t, 0.02); this.filter.Q.value = p.q; }
      this.gain.gain.setTargetAtTime(p.gain * level, t, 0.04);
    } else this.gain.gain.setTargetAtTime(0, t, 0.06);
    this.cur = name;
  }
}
