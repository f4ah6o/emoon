#!/usr/bin/env node
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { isDeepStrictEqual, parseArgs } from 'node:util';
import { PNG, json, root, save } from './compare.mjs';

const sides = ['reference', 'candidate'];

function snapshot(dir, mode, side, ids) {
  // Compare decoded RGBA, not compressed bytes or white-composited RGB.
  const {width, height, data} = PNG.sync.read(readFileSync(join(dir, `${side}.png`)));
  const pixels = `${width}x${height}:${createHash('sha256').update(data).digest('hex')}`;
  const source = mode === 'web' && side === 'reference' ? 'required' : side;
  const boxes = json(join(dir, `layout-${source}.json`));
  const layout = ids.map(id => {
    const matches = boxes.filter(box => box.id === id);
    if (matches.length !== 1) throw Error(`${side}: expected one rectangle for ${id}`);
    const {x, y, width, height} = matches[0];
    if (![x, y, width, height].every(Number.isFinite) || width <= 0 || height <= 0) {
      throw Error(`${side}: invalid rectangle for ${id}`);
    }
    return {id, x, y, width, height};
  });
  return {pixels, layout};
}

function checkCase(out, mode, caseId) {
  const failures = [];
  const runs = [];
  let error = false;
  for (const n of [1, 2, 3]) {
    const dir = join(out, String(n), caseId);
    try {
      const report = json(join(dir, 'report.json'));
      if (report.caseId !== caseId || report.mode !== mode || report.status === 'error') {
        throw Error('invalid or failed measurement');
      }
      const targetMet = report.status === 'pass' && report.targetMet === true;
      if (!targetMet) failures.push(`run ${n}: strict target not met`);
      const ids = report.layout.rows.filter(row => row.required).map(row => row.id).sort();
      if (!ids.length || ids.length !== report.layout.required || new Set(ids).size !== ids.length) {
        throw Error('invalid required layout');
      }
      const run = {n, targetMet};
      for (const side of sides) {
        run[side] = snapshot(dir, mode, side, ids);
        if (n === 1 || runs[0]?.n !== 1) continue;
        for (const key of ['pixels', 'layout']) {
          if (!isDeepStrictEqual(run[side][key], runs[0][side][key])) {
            failures.push(`run ${n}: ${side} ${key} changed since run 1`);
          }
        }
      }
      runs.push(run);
    } catch (e) {
      error = true;
      failures.push(`run ${n}: ${e.message}`);
    }
  }
  return {caseId, status: error ? 'error' : failures.length ? 'unmet' : 'pass', failures, runs};
}

export function repeat(args, execute = spawnSync) {
  const options = Object.fromEntries(['mode', 'case', 'dsh-root', 'emoon-bin', 'out'].map(k => [k, {type:'string'}]));
  const {values: v} = parseArgs({args, options});
  const {mode} = v;
  const ids = mode === 'web' ? Array.from({length:9}, (_, i) => `W0${i+1}`)
    : mode === 'desktop' ? ['D01', 'D02', 'D03', 'D04'] : [];
  if (!ids.length || !(v.case === 'all' || ids.includes(v.case)) || !v['dsh-root'] || !v['emoon-bin'] || !v.out) {
    throw Error('Usage: node scripts/vrt/repeat.mjs --mode web|desktop --case W01|D04|all --dsh-root DIR --emoon-bin FILE --out NEW_DIR');
  }
  const out = resolve(v.out);
  mkdirSync(out, {mode:0o700});
  const statuses = [1, 2, 3].map(n => {
    const result = execute(process.execPath, [join(root, 'scripts/dsh_vrt.mjs'),
      '--mode', mode, '--case', v.case, '--dsh-root', resolve(v['dsh-root']),
      '--emoon-bin', resolve(v['emoon-bin']), '--out', join(out, String(n))], {cwd:root, stdio:'inherit'});
    if (result.error) throw result.error;
    return result.status ?? 2;
  });
  const cases = (v.case === 'all' ? ids : [v.case]).map(id => checkCase(out, mode, id));
  const exitCode = statuses.some(s => s !== 0 && s !== 1) || cases.some(c => c.status === 'error') ? 2
    : statuses.includes(1) || cases.some(c => c.status !== 'pass') ? 1 : 0;
  const summary = {mode, statuses, cases, exitCode};
  save(join(out, 'repeat.json'), summary);
  return summary;
}

if (import.meta.main) {
  process.umask(0o077);
  try {
    const {cases, exitCode} = repeat(process.argv.slice(2));
    for (const c of cases) console.log(c.caseId, c.status, c.failures.join('; '));
    process.exitCode = exitCode;
  } catch (e) {
    console.error(e.message);
    process.exitCode = 2;
  }
}
