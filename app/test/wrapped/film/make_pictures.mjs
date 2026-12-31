// Run with Node 22+ and the path to the installed Small Marks 03 source.
// The pictures at 21 and 22.5 seconds must then be drawn again with the app's own film, in
// which the months roll up on their way from the circle.
// Use the same camera correction as the pose guard. regressions.png holds three separate
// crops of the old Flutter render and must keep showing those defects.
import fs from 'node:fs';
import {calmCamera} from './calm_camera.mjs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {crc32, deflateSync} from 'node:zlib';

const source = pathToFileURL(resolve(process.argv[2], 'marks.mjs'));
const {build} = await import('data:text/javascript;base64,' + Buffer.from(calmCamera(source)).toString('base64'));
const {frame} = await import(new URL('./lib/film.mjs', source));

const times = [
  0, 1.5, 4, 7.5, 10.5, 13, 14, 16, 18.5, 21, 22.5, 25,
  28.5, 32, 34.5, 36, 39.5, 41, 43, 46, 49.5, 52, 55, 57.5
];
const width = 180 * 6, height = 320 * 4;
const data = Buffer.alloc((width + 1) * height);

// An indexed PNG keeps antialiasing between adjacent inks at one byte per pixel.
const palette = [
  'f6eedb', '1e2320', '1f6b4f', '2449b8', '4e70d6', 'c7305c',
  'dc6a8a', 'f8bf2f', 'a5bda4', '4fa088', 'f2ae00', '97690a'
].map(s => [...Buffer.from(s, 'hex')]);
for (const [i, j] of [
  [0,1], [0,2], [0,3], [0,5], [0,10], [0,8], [3,4], [5,6], [2,9], [2,7],
  [3,0], [5,0], [1,2], [1,5], [6,0], [0,11], [4,0], [9,7], [8,2]
]) {
  for (let q = 1; q <= 12; q++) {
    palette.push(palette[i].map((c, k) => Math.round(c + (palette[j][k] - c) * q / 13)));
  }
}
const cache = new Map();
function nearest(r, g, b) {
  const key = (r >> 4) * 65536 + (g >> 4) * 256 + (b >> 4);
  if (cache.has(key)) return cache.get(key);
  let best = Infinity, index = 0;
  for (const [i, [R, G, B]] of palette.entries()) {
    const distance = (r - 9 * R) ** 2 + (g - 9 * G) ** 2 + (b - 9 * B) ** 2;
    if (distance < best) {
      best = distance;
      index = i;
    }
  }
  cache.set(key, index);
  return index;
}
// A different camera also changes the exporter's global keyframe thinning.
// Render the untouched plates from the original pass, then replace only
// the three passages that the owner asked to steady.
function render(f, amended) {
  cache.clear();
  for (const [i, t] of times.entries()) {
    if (amended && !(t >= 12.5 && t < 20 || t >= 47.5)) continue;
    const rgba = frame(f, t, 540).data();
    for (let y = 0; y < 320; y++) {
      const offset = (Math.floor(i / 6) * 320 + y) * (width + 1) + 1 + i % 6 * 180;
      for (let x = 0; x < 180; x++) {
        let r = 0, g = 0, b = 0;
        for (let yy = 0; yy < 3; yy++) {
          for (let xx = 0; xx < 3; xx++) {
            const k = ((y * 3 + yy) * 540 + x * 3 + xx) * 4;
            r += rgba[k];
            g += rgba[k + 1];
            b += rgba[k + 2];
          }
        }
        data[offset + x] = nearest(r, g, b);
      }
    }
  }
}
render((await import(source)).build().f, false);
render(build().f, true);

function u32(n) {
  const b = Buffer.alloc(4);
  b.writeUInt32BE(n);
  return b;
}
function chunk(name, bytes) {
  const content = Buffer.concat([Buffer.from(name), bytes]);
  return Buffer.concat([u32(bytes.length), content, u32(crc32(content))]);
}
fs.writeFileSync(new URL('approved.png', import.meta.url), Buffer.concat([
  Buffer.from('89504e470d0a1a0a', 'hex'),
  chunk('IHDR', Buffer.concat([u32(width), u32(height), Buffer.from([8, 3, 0, 0, 0])])),
  chunk('PLTE', Buffer.from(palette.flat())),
  chunk('IDAT', deflateSync(data, {level: 9})),
  chunk('IEND', Buffer.alloc(0))
]));
