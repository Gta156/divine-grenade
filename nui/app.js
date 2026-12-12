'use strict';

const context = new AudioContext({ latencyHint: 'interactive' });
const files = ['bounce_metal', 'hallelujah_chord', 'gyro_hum', 'metal_clank', 'orbital_detonation'];
const samples = Object.create(null);
const overlay = document.getElementById('impact');
let session = null;
let flash = 0;
let loading;

function prepare() {
  if (loading) return loading;
  loading = Promise.all(files.map(async (name) => {
    const response = await fetch(`audio/${name}.wav`);
    if (!response.ok) throw new Error(`${name}: HTTP ${response.status}`);
    samples[name] = await context.decodeAudioData(await response.arrayBuffer());
  })).catch((error) => {
    loading = null;
    console.error('[divine_gyro_grenade] Unable to decode NUI audio', error);
  });
  return loading;
}

function drawRays() {
  const rays = document.getElementById('rays');
  let seed = 912;
  function next() {
    seed = seed * 16807 % 2147483647;
    return seed / 2147483647;
  }
  for (let i = 0; i < 173; i++) {
    const stroke = document.createElementNS('http://www.w3.org/2000/svg', 'polygon');
    const half = 2 + 44 * next() ** 2;
    const r = 78 + 514 * next() ** 1.6;
    stroke.setAttribute('points', `${r},0 1690,${-half} 1690,${half}`);
    stroke.setAttribute('transform', `rotate(${360 * (i + next() * .7) / 173})`);
    rays.appendChild(stroke);
  }
}

function impact(frames) {
  cancelAnimationFrame(flash);
  let i = 0;
  function show() {
    if (i >= frames) {
      overlay.hidden = true;
      return;
    }
    overlay.dataset.frame = String(i++);
    overlay.hidden = false;
    flash = requestAnimationFrame(show);
  }
  flash = requestAnimationFrame(show);
}

function stop() {
  cancelAnimationFrame(flash);
  overlay.hidden = true;
  const s = session;
  if (!s) return;
  session = null;
  for (const src of s.playing) {
    src.stop();
    src.disconnect();
  }
  s.playing.clear();
  s.position.disconnect();
  s.gate.disconnect();
  s.master.disconnect();
}

function distance(s, meters) {
  const x = Math.max(0, Math.min(1, (meters - s.near) / (s.far - s.near)));
  const gain = (1 - x) ** 2 / (1 + 2.5 * x);
  s.position.gain.setTargetAtTime(gain, context.currentTime, .027);
}

function schedule(s, data) {
  const q = data.cue;
  const now = context.currentTime;
  const age = data.age + performance.now() - s.received;
  const at = (ms) => now + (ms - age) / 1000;

  // Sample-clock automation keeps the mute independent of compositing frame times.
  const gate = s.gate.gain;
  gate.cancelScheduledValues(now);
  gate.setValueAtTime(age >= q.quiet && age < q.beam ? 0 : 1, now);
  if (age < q.quiet) gate.setValueAtTime(0, at(q.quiet));
  if (age < q.beam) gate.setValueAtTime(1, at(q.beam));

  function cue(name, ms, level, pitch, loop = false) {
    const buffer = samples[name];
    if (!buffer) return;
    const start = Math.max(at(ms), now);
    const late = Math.max(0, (age - ms) / 1000);
    if (loop ? age >= q.quiet : late * pitch >= buffer.duration) return;
    const src = context.createBufferSource();
    const volume = context.createGain();
    src.buffer = buffer;
    src.loop = loop;
    volume.gain.setValueAtTime(level, start);
    let offset = late * pitch;
    if (loop) {
      const span = (q.lock - ms) / 1000;
      const f = Math.min(late / span, 1);
      const end = data.pitchEnd;
      const current = pitch + (end - pitch) * f;
      offset = ((pitch + current) * .5 * span * f + Math.max(0, late - span) * end) % buffer.duration;
      src.playbackRate.setValueAtTime(current, start);
      if (age < q.lock) src.playbackRate.linearRampToValueAtTime(end, at(q.lock));
    } else {
      src.playbackRate.setValueAtTime(pitch, start);
    }
    src.connect(volume).connect(s.position);
    s.playing.add(src);
    src.onended = () => {
      src.disconnect();
      volume.disconnect();
      s.playing.delete(src);
    };
    src.start(start, offset);
    if (loop) src.stop(at(q.quiet));
  }

  cue('bounce_metal', q.first, .74, 1);
  cue('bounce_metal', q.second, .53, 1.13);
  cue('hallelujah_chord', q.rise, .86, 1);
  cue('gyro_hum', q.open, .69, data.pitchStart, true);
  cue('metal_clank', q.lock, .93, 1);
  cue('orbital_detonation', q.beam, .98, 1);
}

async function begin(data) {
  stop();
  const s = {
    id: data.id, received: performance.now(), near: data.near, far: data.far,
    position: context.createGain(), gate: context.createGain(), master: context.createGain(),
    playing: new Set()
  };
  session = s;
  s.position.gain.value = 0;
  s.position.connect(s.gate).connect(s.master).connect(context.destination);
  distance(s, data.distance);
  await Promise.all([prepare(), context.resume()]);
  if (session === s) schedule(s, data);
}

window.addEventListener('message', (event) => {
  const data = event.data;
  if (!data || typeof data.id !== 'string') return;
  if (data.type === 'begin' && data.cue) {
    begin(data).catch((error) => console.error('[divine_gyro_grenade] Audio error', error));
    return;
  }
  if (!session || session.id !== data.id) return;
  switch (data.type) {
    case 'stop': stop(); break;
    case 'distance': distance(session, data.distance); break;
    case 'mute': session.master.gain.setValueAtTime(data.muted ? 0 : 1, context.currentTime); break;
    case 'impact': impact(Math.max(2, Math.min(3, data.frames || 3))); break;
  }
});

window.addEventListener('pagehide', () => {
  stop();
  context.close();
});
drawRays();
prepare();