// node app/scripts/wrapped/pack.mjs cut.f32 more.f32 [output.qoa]
// Both are stereo f32le at 44100 Hz and 95.4 BPM. Keep the approved 58.3 s
// (21 bars + ending) first. Then supply 50 ms of lead-in, four quiet bars
// and twelve more drum bars, starting on the chord of film bar 5, plus 50 ms
// of tail. The app borrows the quiet bars for both the breath and the ending.
// Use FFMPEG to point at ffmpeg if it isn't on PATH. Update LICENSE.txt on replacement.
import {spawnSync} from 'node:child_process';
import {writeFileSync} from 'node:fs';

const [, , cut, more, output = new URL('../../assets/wrapped/sounds/song.qoa', import.meta.url)] = process.argv;
const rate = 32000;
function resample(input, seconds) {
  if (!input) throw new Error('Supply cut.f32 and more.f32');
  const result = spawnSync(process.env.FFMPEG || 'ffmpeg', [
    '-v', 'error', '-f', 'f32le', '-ar', '44100', '-ac', '2', '-i', input,
    // The supplied float mix peaks above unity. Restore this headroom in Dart.
    '-af', 'volume=0.5', '-ar', String(rate), '-f', 's16le', '-'
  ], {maxBuffer: 16 << 20});
  if (result.error || result.status) throw result.error || new Error(result.stderr.toString());
  if (Math.abs(result.stdout.length / 4 - seconds * rate) > 1) {
    throw new Error(`${input} must last ${seconds} s`);
  }
  return result.stdout;
}

// Resample separately so the new material cannot change the old filter tail.
const audio = Buffer.concat([resample(cut, 58.3), resample(more, .1 + 16 * 240 / 95.4)]);
const pcm = new Int16Array(audio.buffer, audio.byteOffset, audio.length / 2);
const frames = pcm.length / 2;
const data = Buffer.alloc(8 + Math.ceil(frames / 5120) * 40 + Math.ceil(frames / 20) * 16);
if (data.length > 2600000) throw new Error('Cut is too long');
data.write('qoaf');
data.writeUInt32BE(frames, 4);
let offset = 8;

// A QOA slice stores twenty 3-bit residuals and a 4-bit scale.
const scales = Array.from({length: 16}, (_, s) => Math.round((s + 1) ** 2.75));
const predictors = [0, 1].map(() => [0, 0, 0, 0, 0, 0, -8192, 16384]);
function slice(start, n, ch) {
  let best = Infinity, codes, bestState;
  for (let scale = 0; scale < scales.length; scale++) {
    const state = predictors[ch].slice();
    const step = scales[scale];
    let cost = 0, hi = 0, lo = scale;
    for (let j = 0; j < 20; j++) {
      let code = 0;
      if (j < n) {
        const sample = pcm[2 * (start + j) + ch];
        let prediction = 0;
        for (let i = 0; i < 4; i++) prediction += state[i] * state[i+4];
        prediction >>= 13;
        const error = sample - prediction;
        const magnitude = Math.abs(error) / step;
        const bin = magnitude < 1.5 ? 0 : magnitude < 3.5 ? 1 : magnitude < 6 ? 2 : 3;
        code = bin * 2 + Number(error < 0);
        const residual = Math.round([.75, 2.5, 4.5, 7][bin] * step) * (error < 0 ? -1 : 1);
        const decoded = Math.max(-32768, Math.min(32767, prediction + residual));
        cost += (sample - decoded) ** 2;
        if (cost >= best) break;
        for (let i = 0; i < 4; i++) {
          state[i+4] += state[i] < 0 ? -(residual >> 4) : residual >> 4;
          if (Math.abs(state[i+4]) > 32767) cost += 1e10;
          state[i] = state[i+1];
        }
        state[3] = decoded;
      }
      hi = (hi << 3) | (lo >>> 29);
      lo = (lo << 3) | code;
    }
    if (cost < best) {
      best = cost;
      codes = [hi >>> 0, lo >>> 0];
      bestState = state;
    }
  }
  predictors[ch] = bestState;
  for (const word of codes) offset = data.writeUInt32BE(word, offset);
}

for (let frame = 0; frame < frames; frame += 5120) {
  const end = Math.min(frames, frame + 5120);
  offset = data.writeUInt32BE(2 * 2 ** 24 + rate, offset);
  offset = data.writeUInt16BE(end - frame, offset);
  offset = data.writeUInt16BE(40 + 16 * Math.ceil((end - frame) / 20), offset);
  for (const state of predictors) {
    for (const value of state) offset = data.writeInt16BE(value, offset);
  }
  for (let pos = frame; pos < end; pos += 20) {
    for (let ch = 0; ch < 2; ch++) slice(pos, Math.min(20, end - pos), ch);
  }
}
writeFileSync(output, data);
