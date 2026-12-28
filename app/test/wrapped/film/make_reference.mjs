// Run with Node and the path to the installed Small Marks 03 source directory.
// Instrument the original functions in memory before the exporter's keyframe pass.
import fs from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
import {gzipSync} from 'node:zlib';

const source = pathToFileURL(resolve(process.argv[2], 'marks.mjs'));
const file = name => new URL(name, import.meta.url);
const read = fs.readFileSync(source, 'utf8');
let code = read.replaceAll("from './lib/", "from '" + new URL('./lib/', source));
function insert(before, statement) {
  if (!code.includes(before)) throw Error('Missing reference hook ' + before);
  code = code.replace(before, statement + before);
}
insert('const nodes={},', 'const quiet = {}, extras = [];');
insert('const X=crossings(t=>cam.see(foot0', 'quiet[d.i]=t=>[...foot0(t),s(t)];');
insert('const dg=f.group(op', 'globalThis.opening=t=>Q.flatMap(q=>{let v=see(q,t);return [...v.p,v.x,v.y]});');
insert('n.tr={o:[[0,0],[r3(B0', 'extras.push(t=>t>=B0&&t<out?[...week(t).at(where(i,t)),spin(t),...sq(t)]:[]);');
insert("const n=f.group(before,{i:'d'+d.i", 'extras.push(t=>t>=c0&&t<end?[...early(d,t,ts)[1],early(d,t,ts)[0]]:[]);');
insert('const drop=f.group(loansG', 'extras.push(t=>t<tl-.24?[]:[...mid(t),spin(t),size(t)*tight(t),...(t>=T0-WAIT?[...where(t),...shape(t)]:[])]);');
insert('const W=[[tp-.02', 'extras.push(t=>t<tp?[]:[...c,size(t),turn(t),...adey(RF,d.i).flatMap(e=>{let u=Math.abs(e.rot>180?e.rot-360:e.rot)/180;return[fan(t,u),long(t,u)]})]);');
const first = code.indexOf('t=>{if(t<S1){const p=pos(t)');
const last = code.indexOf(');hear(T.gulp', first);
if (first < 0 || last < 0) throw Error('Missing opening drop');
const ball = code.slice(first, last)
  .replace(/return\{d:warp\(xform\(bead.*?fill:P.page\}/, 'return [...c,g,l*r,r/Math.sqrt(l)]')
  .replace(/return\{d:warp\(bead.*?fill:P.page\}/, 'return [x,y,0,sx*r,sy*r]');
insert("flip(f,op,'sd'", 'globalThis.ball=t=>t<S0?[]:(' + ball + ')(t);');
code = code.replace('return{f,P,T', 'return{quiet,extras,slide,f,P,T');
const {build} = await import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'));
const {f,days,nodes,quiet,cam,pg,extras,slide} = build();
const words = f.nodes.find(n => n.i === 'type').c
    .filter(n => n.i.startsWith('h-') && n.stag)
    .map(n => [n.s, n.stag.map(s => s.t)]);
fs.writeFileSync(file('headlines.json'), JSON.stringify(words));

const bytes = [];
let previous = [];
function push(value) {
  let n = value < 0 ? -value * 2 - 1 : value * 2;
  while (n >= 128) {
    bytes.push(n % 128 + 128);
    n = Math.floor(n / 128);
  }
  bytes.push(n);
}
for (let frame = 0; frame <= 233; frame++) {
  const t = frame / 4;
  const row = [...cam.state(t)];
  for (const g of Object.values(pg)) {
    row.push(...g.mid(t), g.size(t));
    if (t >= g.t0 && t < g.t1) row.push(...g.edge(t).flat());
  }
  if (t < 4.41) {
    row.push(...globalThis.opening(t), ...globalThis.ball(t));
  } else {
    for (let m = 0; m < 12; m++) row.push(slide(m,t));
    for (const d of days) {
      if (d.quiet) {
        row.push(...quiet[d.i](t));
      } else {
        const p = nodes[d.i].pose(t);
        row.push(...p.b,p.q,p.x,p.y);
      }
    }
  }
  for (const extra of extras) row.push(...extra(t));
  const values = row.map(x => Math.round(x * 1000));
  if (!values.every(Number.isFinite)) throw Error('Invalid coordinate at ' + t);
  push(values.length);
  values.forEach((x, i) => push(x - (previous[i] || 0)));
  previous = values;
}
fs.writeFileSync(file('poses.gz'), gzipSync(Buffer.from(bytes), {level: 9}));