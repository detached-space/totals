// node --expose-gc compare.mjs <installed Small Marks 03 source> <WRAPPED_SHOTS folder>
// Same RGB threshold and 20 by 20 blocks as the original same.mjs.
import {createRequire} from 'node:module';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';

const source = pathToFileURL(resolve(process.argv[2], 'marks.mjs'));
const {createCanvas, loadImage} = createRequire(source)('@napi-rs/canvas');
const {build} = await import(source.href);
const {frame} = await import(new URL('./lib/film.mjs', source));
const {f} = build();
const width = 540, height = 960, block = 20;
const canvas = createCanvas(width, height);
const ctx = canvas.getContext('2d');

function measure(a, b) {
  const cols = width / block;
  const counts = new Uint16Array(cols * height / block);
  let n = 0, worst = 0, at = 0;
  for (let k = 0; k < width * height; k++) {
    const i = k * 4;
    const delta = Math.abs(a[i] - b[i]) + Math.abs(a[i+1] - b[i+1]) + Math.abs(a[i+2] - b[i+2]);
    if (delta <= 200) continue;
    const j = Math.floor(k / (width * block)) * cols + Math.floor(k % width / block);
    n++;
    if (++counts[j] > worst) {
      worst = counts[j];
      at = j;
    }
  }
  const x = (at % cols + .5) * block, y = (Math.floor(at / cols) + .5) * block;
  return [n, worst, x, y];
}

for (let i = 0; i < 117; i++) {
  const image = await loadImage(resolve(process.argv[3], 'sample-' + i + '.png'));
  ctx.drawImage(image, 0, 0);
  const original = frame(f, i / 2, width);
  const row = measure(canvas.data(), original.data());
  process.stdout.write([i / 2, ...row].join(' ') + '\n');
  globalThis.gc?.();
}