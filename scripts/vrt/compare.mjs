import { readFileSync, writeFileSync, copyFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { PNG } from 'pngjs';
export { PNG };

export const json = path => JSON.parse(readFileSync(path, 'utf8'));
export const save = (path, value) => writeFileSync(path, JSON.stringify(value, null, 2) + '\n');
export const root = resolve(import.meta.dirname, '../..');
export function run(cmd, args, options = {}) {
  const r = spawnSync(cmd, args, { cwd: root, encoding: 'utf8', timeout: 120000, maxBuffer: 32 << 20, ...options });
  if (r.error) throw r.error;
  if (r.status !== 0) throw Error(`${cmd} ${r.signal || r.status}: ${r.stderr.slice(-600)}`);
  return r.stdout;
}
export function image(path) {
  const p = PNG.sync.read(readFileSync(path));
  // X11 and Chromium are opaque. Composite transparent headless pixels over white.
  for (let i = 0; i < p.data.length; i += 4) {
    const alpha = p.data[i+3] / 255;
    for (let j = i; j < i+3; j++) p.data[j] = Math.round(p.data[j]*alpha + 255*(1-alpha));
    p.data[i+3] = 255;
  }
  return p;
}
export function measure(a, b) {
  if (a.width !== b.width || a.height !== b.height) throw Error('Dimension mismatch');
  let sum = 0, diffPixels = 0, exact = 0;
  for (let i = 0; i < a.data.length; i += 4) {
    let max = 0;
    for (let c = i; c < i+3; c++) {
      const delta = Math.abs(a.data[c]-b.data[c]);
      max = Math.max(max, delta);
      sum += delta;
    }
    if (max > 16) diffPixels++;
    if (max) exact++;
  }
  const pixels = a.width*a.height;
  return {diffPixels, diffRatio: diffPixels/pixels, mae: sum/(3*pixels), exact};
}
export function blank(p) {
  return !p.data.some((v,i) => v !== p.data[i%4]);
}
export function layout(reference, candidate) {
  const actual = new Map(candidate.map(el => [el.id,el]));
  const normalize = s => (s ?? '').replace(/\s+/g,' ').trim();
  const rows = reference.map(el => {
    const b = actual.get(el.id);
    const missing = !b || !(b.width > 0 && b.height > 0);
    const delta = missing ? null : Math.max(...['x','y','width','height'].map(k => Math.abs(el[k]-b[k])));
    if (!missing && !Number.isFinite(delta)) throw Error(`Invalid rectangle ${el.id}`);
    const text = normalize(el.text);
    const region = el.region || el.probe || (el.id==='vrt-target'?'target':'');
    const offsets = !region || missing ? null : Object.fromEntries(['x','y','width','height'].map(k=>[k,b[k]-el[k]]));
    return {id:el.id,region,offsets,required:!!el.required,delta,missing,missingText: !!text && !normalize(b?.text).includes(text),text:text.slice(0,80)};
  }).sort((a,b) => Number(b.missing)-Number(a.missing) || b.delta-a.delta);
  const required = rows.filter(r => r.required);
  if (!required.length) throw Error('No required elements');
  return {required:required.length, missing:required.filter(r => r.missing || r.missingText).length,
    maxDelta:Math.max(...required.map(r => r.delta ?? 0)),rows};
}
export function compare(out, baseline, candidate, {moon='moon',vlmkit=join(import.meta.dirname,'node_modules/.bin/vlmkit')} = {}) {
  const a = image(join(out,baseline+'.png')), b = image(join(out,candidate+'.png'));
  const metrics = measure(a,b);
  if (blank(a) || blank(b)) throw Error('Blank reference or candidate');
  const paths = [baseline,candidate].map((name,i) => {
    const file = join(out,name+'.rgba');
    writeFileSync(file,[a,b][i].data);
    writeFileSync(file+'.png',PNG.sync.write([a,b][i]));
    return file;
  });
  const vlm = JSON.parse(run(vlmkit,['diff','png',...paths.map(p => p+'.png'),'--output-dir',join(out,'vlmkit'),'--json']));
  if (!Number.isFinite(vlm.diffRatio)) throw Error('No vlmkit comparison');
  save(join(out,'vlmkit.json'),vlm);
  if (vlm.heatmapPath) copyFileSync(vlm.heatmapPath,join(out,'diff.png'));
  else if (vlm.diffPixels === 0) writeFileSync(join(out,'diff.png'),PNG.sync.write(new PNG({width:a.width,height:a.height})));
  else throw Error('Missing vlmkit heatmap');
  const moonbit = JSON.parse(run(moon,['run','scripts/vlmkit_diff.mbtx','--target','native','--','--a',paths[0],'--b',paths[1],'--width',String(a.width),'--height',String(a.height)]));
  if (moonbit.diffPixels !== metrics.exact || Math.abs(moonbit.mae - metrics.mae*0.75) > 1e-6) throw Error('MoonBit cross-check mismatch');
  return {metrics,moonbit,vlmkit:{diffRatio:vlm.diffRatio,diffPixels:vlm.diffPixels}};
}
