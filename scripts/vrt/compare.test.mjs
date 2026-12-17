import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PNG } from 'pngjs';
import { compare, layout, measure } from './compare.mjs';

function pair() {
  const out = mkdtempSync(join(tmpdir(), 'emoon-diff-'));
  const p = new PNG({width:64,height:64});
  p.data.fill(255);
  const save = name => writeFileSync(join(out,name+'.png'),PNG.sync.write(p));
  save('blank');
  p.data[0] = 0;
  save('a');
  for (let i=0; i<16; i++) p.data[4*(64+i)] = 0;
  save('b');
  return out;
}

test('RGB threshold is strict and dimensions must agree', () => {
  const a = {data:[0,0,0,255],width:1,height:1};
  assert.equal(measure(a,{...a,data:[16,0,0,255]}).diffPixels,0);
  assert.equal(measure(a,{...a,data:[17,0,0,255]}).diffPixels,1);
  assert.throws(()=>measure(a,{...a,width:2}),/Dimension/);
});
test('visible regions report signed deltas and candidate-only disappearance', () => {
  const box={id:'@main',region:'main',x:280,y:0,width:1000,height:820,required:true};
  const side={...box,id:'@sidebar',region:'sidebar',x:0,width:280};
  const result=layout([box,side],[{...box,x:278,width:1002}]);
  assert.equal(result.missing,1);
  assert.equal(result.rows[0].region,'sidebar');
  assert.deepEqual(result.rows[1].offsets,{x:-2,y:0,width:2,height:0});
  assert.equal(layout([box],[box,side]).missing,0);
});
test('blank, missing frame and missing CLI never pass', () => {
  const out = pair();
  assert.throws(()=>compare(out,'blank','a'),/Blank/);
  assert.throws(()=>compare(out,'a','missing'),/ENOENT/);
  assert.throws(()=>compare(out,'a','b',{vlmkit:join(out,'missing')}),/ENOENT/);
});
test('real vlmkit and MoonBit agree on known and identical images', () => {
  const out = pair();
  for (const [name,n] of [['b',16],['a',0]]) {
    const {metrics,moonbit,vlmkit} = compare(out,'a',name);
    for (const m of [metrics,moonbit,vlmkit]) assert.equal(m.diffPixels,n);
    assert.equal(metrics.mae,n*255/(4096*3));
  }
});
test('required missing text and off-position elements fail independently', () => {
  const a = {id:'a',x:1,y:1,width:50,height:20,required:true,text:'label'};
  assert.equal(layout([a],[]).missing,1);
  assert.equal(layout([a],[{...a,text:''}]).missing,1);
  assert.equal(layout([a],[{...a,y:16}]).maxDelta,15);
});
