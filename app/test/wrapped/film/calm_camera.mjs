// The sole amendment to Small Marks 03. Patch in memory so the original
// source and the approved movie stay untouched. Both guards use this cut.
import fs from 'node:fs';
export function calmCamera(source) {
  let code = fs.readFileSync(source, 'utf8');
  function change(what, replacement) {
    const next = code.replace(what, replacement);
    if (next === code) throw Error('Missing camera hook ' + what);
    code = next;
  }
  change(/const zR=.*?\n/, `const zR=t=>Math.exp(Math.log(4.9)*Math.pow(clamp((T.full-t)/(T.full-bt(19.8)+.07)),2.25));\n`);
  change('t1:T.drop+.64,to:t=>[zR(t),C.cx,C.cy,C.cx,C.cy],e:[.1,.62,.25,1]', 
    't1:T.drop+.35,to:t=>[zR(t),C.cx,C.cy,C.cx,C.cy],e:[.07,.8,.2,1]');
  change(/ const rollRun=[\s\S]*?(?= const punch=)/, '');
  change(/,rolls:\[\[T.drop-.*?\](?=\}\);const zoom)/, '');
  change('hit(bt(22)-.02,.022,.36,76,250);', '');
  change('hit(T.drop-.01,.03,.4,262,352);', 'hit(T.drop-.01,.015,.4,262,352);');
  change('hit(T.full-.02,.028);', '');
  return code.replaceAll("from './lib/", "from '" + new URL('./lib/', source));
}
