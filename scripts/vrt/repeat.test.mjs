import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { PNG, json, save } from './compare.mjs';
import { repeat } from './repeat.mjs';

function fixture(t, mutate, mode = 'desktop', selection = 'D04') {
  const base = mkdtempSync(join(tmpdir(), 'emoon-repeat-'));
  t.after(() => rmSync(base, {recursive:true, force:true}));
  const out = join(base, 'out');
  const args = ['--mode', mode, '--case', selection, '--out', out, '--dsh-root', base, '--emoon-bin', 'test'];
  let n = 0;
  const result = repeat(args, (node, argv) => {
    n++;
    assert.equal(node, process.execPath);
    assert.ok(argv[0].endsWith('scripts/dsh_vrt.mjs'));
    assert.equal(argv[argv.indexOf('--case')+1], selection);
    const run = argv[argv.indexOf('--out')+1];
    assert.equal(run, join(out, String(n)));
    const ids = selection === 'all' ? Array.from({length:9}, (_, i) => `W0${i+1}`) : [selection];
    for (const caseId of ids) {
      const dir = join(run, caseId);
      mkdirSync(dir, {recursive:true});
      const box = {id:'target', x:0, y:0, width:1, height:1, required:true};
      const report = {caseId, mode, status:'pass', targetMet:true, layout:{required:1, rows:[box]}};
      const boxes = {reference:[{...box}], candidate:[{...box, x:1}, {...box, id:'extra', x:n}]};
      const data = {reference:Buffer.from([0,0,0,255,255,255,255,255]), candidate:Buffer.from([1,0,0,255,255,255,255,255])};
      mutate?.({n, report, boxes, data});
      save(join(dir, 'report.json'), report);
      for (const side of ['reference', 'candidate']) {
        const name = mode === 'web' && side === 'reference' ? 'required' : side;
        save(join(dir, `layout-${name}.json`), boxes[side]);
        const png = PNG.sync.write({width:2, height:1, data:data[side]}, {deflateLevel:n});
        writeFileSync(join(dir, `${side}.png`), png);
      }
    }
    return {status:0};
  });
  assert.equal(n, 3);
  assert.deepEqual(json(join(out, 'repeat.json')), result);
  return result;
}

test('web all compares each side to itself, ignores optional boxes and compression', t => {
  const result = fixture(t, null, 'web', 'all');
  assert.equal(result.exitCode, 0);
  assert.equal(result.cases.length, 9);
  for (const c of result.cases) assert.equal(c.runs.length, 3);
});

test('D04 rejects an initial pass missing the strict target on any run', t => {
  for (const run of [1,2,3]) {
    const result = fixture(t, ({n, report}) => { if (n === run) report.targetMet = false; });
    assert.equal(result.exitCode, 1);
    assert.deepEqual(result.cases[0].failures, [`run ${run}: strict target not met`]);
  }
});

test('detects a one-channel step and subpixel drift independently on both sides', t => {
  const result = fixture(t, ({n, data, boxes}) => {
    if (n === 2) { data.candidate[3]--; boxes.reference[0].x += 0.125; }
    if (n === 3) { data.reference[0]++; boxes.candidate[0].y += 0.25; }
  });
  assert.equal(result.exitCode, 1);
  assert.deepEqual(result.cases[0].failures, [
    'run 2: reference layout changed since run 1', 'run 2: candidate pixels changed since run 1',
    'run 3: reference pixels changed since run 1', 'run 3: candidate layout changed since run 1',
  ]);
});

test('missing required geometry fails closed even with targetMet', t => {
  const result = fixture(t, ({boxes}) => { boxes.candidate.shift(); });
  assert.equal(result.exitCode, 2);
  assert.match(result.cases[0].failures[0], /candidate: expected one rectangle/);
});
