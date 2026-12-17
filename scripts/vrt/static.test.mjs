import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { run, json } from './compare.mjs';
import { checkTheme } from './theme.mjs';

test('CSS SVG alpha masks tint a solid background and preserve transparent pixels',()=>{
  const out=mkdtempSync(join(tmpdir(),'emoon-mask-'));
  const path=name=>join(out,name);
  const svg='<svg viewBox="0 0 10 10"><rect width="5" height="10" fill="black"/></svg>';
  writeFileSync(path('half.svg'),svg);
  writeFileSync(path('page.html'),`<link rel="stylesheet" href="icons.css"><body><div class="mask" data-vrt-id="a"></div><div id="second" style="-webkit-mask:url(half.svg) no-repeat"></div><div class="bad"></div><div id="__emoon_mask_0"></div></body>`);
  writeFileSync(path('icons.css'),`body{margin:0;background:white;color:red}div{width:20px;height:20px;background:currentColor}
    .mask{mask:url("data:image/svg+xml,${encodeURIComponent(svg)}") center / 100% 100% no-repeat}
    #second{background:blue;opacity:0.5}.bad{mask-image:url(missing.svg)}`);
  const bin=resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  for(const diag of [[],['--dump-layout',path('layout.json')]]){
    run(bin,['--html-file',path('page.html'),'--width','100','--height','100','--dump-rgba',path('frame.rgba'),...diag]);
    const data=readFileSync(path('frame.rgba'));
    const pixel=(x,y)=>data.readUInt32BE((100*y+x)*4);
    assert.equal(pixel(4,10),0xff0000ff);
    assert.equal(pixel(16,10),0xffffffff);
    assert.ok([0x7f7fffff,0x8080ffff].includes(pixel(4,30)));
    assert.equal(pixel(16,30),0xffffffff);
    assert.equal(pixel(4,50),0xffffffff);
    assert.equal(pixel(16,70),0xff0000ff);
  }
});

test('local SVG stays within page root and rejects oversized, active and linked files',()=>{
  const out=mkdtempSync(join(tmpdir(),'emoon-local-'));
  const path=name=>join(out,'page',name);
  mkdirSync(path('assets'),{recursive:true});
  const svg='<svg viewBox="0 0 10 10"><rect width="10" height="10" fill="red"/></svg>';
  writeFileSync(path('assets/ok.svg'),svg);
  writeFileSync(path('../outside.svg'),svg);
  writeFileSync(path('large.svg'),svg+' '.repeat(32769));
  writeFileSync(path('active.svg'),svg.replace('<svg','<svg onload="alert(1)"'));
  symlinkSync(path('../outside.svg'),path('link.svg'));
  symlinkSync(out,path('dir'));
  const sources=['assets/ok.svg?v=2','../outside.svg','link.svg','dir/outside.svg','large.svg','active.svg','missing.svg'];
  writeFileSync(path('page.html'),`<body style="margin:0;background:white;height:160px">${sources.map(src=>`<img style="display:block;width:20px;height:20px" src="${src}">`).join('')}</body>`);
  const bin=resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  for(const diag of [[],['--dump-layout',path('layout.json')]]){
    run(bin,['--html-file',path('page.html'),'--width','100','--height','160','--dump-rgba',path('frame.rgba'),...diag]);
    const data=readFileSync(path('frame.rgba'));
    sources.forEach((src,i)=>assert.equal(data.readUInt32BE((100*(20*i+10)+10)*4),i===0?0xff0000ff:0xffffffff,src));
  }
});

test('transparent inline borders reserve space without painting and calc padding keeps both axes',()=>{
  const out=mkdtempSync(join(tmpdir(),'emoon-border-'));
  const path=name=>join(out,name);
  writeFileSync(path('page.html'),`<link rel="stylesheet" href="test.css"><body><div><b></b></div></body>`);
  writeFileSync(path('test.css'),`body{margin:0;background:white;--edge:3px}
    div{display:flex;box-sizing:border-box;width:80px;height:40px;border-top:3px solid red;border-bottom:3px solid blue;
        border-inline:var(--edge) solid transparent;padding:5px calc(12px - var(--edge))}
    b{width:10px;height:10px;background:lime}`);
  const bin=resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  run(bin,['--html-file',path('page.html'),'--width','100','--height','100','--dump-rgba',path('frame.rgba')]);
  const data=readFileSync(path('frame.rgba'));
  const pixel=(x,y)=>data.readUInt32BE((100*y+x)*4);
  assert.equal(pixel(40,1),0xff0000ff);
  assert.equal(pixel(40,38),0x0000ffff);
  assert.equal(pixel(1,20),0xffffffff);
  assert.equal(pixel(78,20),0xffffffff);
  assert.equal(pixel(11,8),0xffffffff);
  assert.equal(pixel(12,7),0xffffffff);
  assert.equal(pixel(12,8),0x00ff00ff);
});

test('SVG symbol uses currentColor; inline shapes respect clipping and external uses stay blank',()=>{
  const out=mkdtempSync(join(tmpdir(),'emoon-icons-'));
  const path=name=>join(out,name);
  writeFileSync(path('page.html'),`<body style="margin:0;background:white;height:100px">
    <svg width="0" height="0"><symbol id="square" viewBox="0 0 16 16"><path fill="currentColor" d="M2 2H14V14H2Z"/></symbol></svg>
    <svg style="color:red;display:block" width="32" height="32"><use href="#square"></use></svg>
    <div style="overflow:hidden;width:16px;height:32px"><svg style="display:block" width="32" height="32" viewBox="0 0 16 16"><rect x="2" y="2" width="12" height="12" fill="#0000ff"/></svg></div>
    <svg style="display:block" width="32" height="32"><use href="https://example.invalid/file.svg#square"></use></svg></body>`);
  const bin=resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  run(bin,['--html-file',path('page.html'),'--width','100','--height','100','--dump-rgba',path('frame.rgba')]);
  const data=readFileSync(path('frame.rgba'));
  const pixel=(x,y)=>data.readUInt32BE((100*y+x)*4);
  assert.equal(pixel(22,16),0xff0000ff);
  assert.equal(pixel(1,16),0xffffffff);
  assert.equal(pixel(10,48),0x0000ffff);
  assert.equal(pixel(22,48),0xffffffff);
  assert.equal(pixel(16,80),0xffffffff);
});

test('base64 SVG paints antialiased gradients and skips unsafe or invalid images',()=>{
  const out=mkdtempSync(join(tmpdir(),'emoon-data-svg-'));
  const path=name=>join(out,name);
  const square='<rect width="32" height="32" fill="#ff0000"/>';
  const shapes=[
    `<path d="M0 0H32L0 32Z" fill="url(#g)"/><path d="M16 28H30" fill="none" stroke="url(#g)" stroke-width="2"/><defs><linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="32" y2="0"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs>`,
    '<script/>','<g onmouseover="x()"/>','<image href="https://example.invalid/"/>',
    '<path d="M0 0Z1"/>','<path d="M0 0L999999 0Z"/>','<g>'.repeat(16)+'</g>'.repeat(16),
    '<rect id="'+'a'.repeat(34000)+'"/>', '<g>'
  ];
  const html=shapes.map((shape,i)=>{
    const source=`<svg viewBox="0 0 32 32">${i?square:''}${shape}</svg>`;
    return `<img style="display:block" width="32" height="32" src="data:image/svg+xml;base64,${Buffer.from(source).toString('base64')}">`;
  }).join('');
  const extra=html.slice(0,html.indexOf('>')+1).replace('display:block','display:block;background:#f0f0f0');
  writeFileSync(path('page.html'),`<body style="margin:0;background:white;height:320px">${html}${extra}</body>`);
  const bin=resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  run(bin,['--html-file',path('page.html'),'--width','64','--height','320','--dump-rgba',path('frame.rgba')]);
  const data=readFileSync(path('frame.rgba'));
  const rgb=(x,y)=>Array.from(data.subarray((64*y+x)*4,(64*y+x)*4+3));
  const left=rgb(4,3),right=rgb(24,3);
  assert.deepEqual(rgb(24,22),[255,255,255]);
  assert.deepEqual(rgb(24,310),[240,240,240]);
  assert.ok(rgb(24,28)[2]>rgb(24,28)[0]);
  assert.ok(left[0]>left[2] && right[0]<right[2],JSON.stringify({left,right}));
  assert.ok([29,30,31,32].some(n=>{const green=rgb(12,n-12)[1];return green>0 && green<230;}));
  for(let i=1;i<shapes.length;i++) {
    const [r,g,b]=rgb(16,32*i+16);
    assert.ok(r===g && g===b,`unexpected paint for case ${i}`);
  }
});

test('Pango shapes proportional, monospace, weighted and multiline mixed runs', t => {
  if (process.platform !== 'linux') return t.skip('Linux system text only');
  const out = mkdtempSync(join(tmpdir(),'emoon-font-'));
  const path = name => join(out,name);
  writeFileSync(path('page.html'),`<link rel="stylesheet" href="style.css"><body><div>iiiiii</div><div>WWWWWW</div><div class="mono">iiiiii</div><div class="mono">WWWWWW</div><div style="font-weight:700">WWWWWW</div><div style="white-space:pre;height:64px">日本語 ABC\ncode 123</div></body>`);
  writeFileSync(path('style.css'),'body{margin:0;background:white;color:black}div{height:32px;font-family:sans-serif;font-size:18px;line-height:32px}.mono{font-family:monospace}');
  const bin = resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  run(bin,['--html-file',path('page.html'),'--width','240','--height','240','--dump-rgba',path('frame.rgba')]);
  const data = readFileSync(path('frame.rgba'));
  const rows = Array.from({length:7},(_,row)=>{
    let right=0, ink=0, partial=0;
    for(let i=0;i<32*240;i++) {
      const coverage = 255-data[4*(row*32*240+i)];
      if (!coverage) continue;
      ink+=coverage;
      right=Math.max(right,i%240);
      if (coverage<255) partial++;
    }
    return {right,ink,partial};
  });
  if (!rows[0].partial) return t.skip('Bitmap fallback; no antialiased font available');
  assert.ok(rows[1].right>rows[0].right*1.5);
  assert.ok(Math.abs(rows[2].right-rows[3].right)<9);
  assert.ok(rows[4].ink>rows[1].ink);
  assert.ok(rows.every(row=>row.ink>0));

  // Verify that the intrinsic widths used by flex layout are shaped too,
  // not simply a constant advance multiplied by the character count.
  const labels=['iiiiii','WWWWWW','iiiiii','WWWWWW','日本語','a b c d e f g h'];
  writeFileSync(path('page.html'),'<link rel="stylesheet" href="style.css"><body><section>'+labels.map((text,i)=>
    `<div data-vrt-id="r${i}" class="${i===2||i===3?'mono':i===5?'wrap':''}">${text}</div>`).join('')+'</section></body>');
  writeFileSync(path('style.css'),'body{margin:0}section{display:flex;flex-direction:column;align-items:flex-start}div{font-family:sans-serif;font-size:18px;line-height:32px}.mono{font-family:monospace}.wrap{width:60px}');
  run(bin,['--html-file',path('page.html'),'--width','240','--height','400','--dump-rgba',path('frame.rgba'),'--dump-layout',path('layout.json')]);
  const boxes=json(path('layout.json'));
  assert.ok(boxes[1].width>boxes[0].width*1.5);
  assert.equal(boxes[2].width,boxes[3].width);
  for (let i=0;i<4;i++) assert.ok(Math.abs(boxes[i].width-rows[i].right)<9);
  assert.ok(boxes[4].width>0);
  assert.ok(boxes[5].height>=64);
});

test('cyclic variables use scoped fallbacks without poisoning sibling overrides', () => {
  const out = mkdtempSync(join(tmpdir(),'emoon-vars-'));
  const path = name => join(out,name);
  writeFileSync(path('page.html'),'<link rel="stylesheet" href="style.css"><body><div></div><div class="ok"></div><div style="--a:var(--a,red)"></div><div class="other"></div></body>');
  writeFileSync(path('style.css'),`body{margin:0;--a:var(--b);--b:var(--a);--safe:#00ff00}
    div{height:20px;background:var(--a,var(--safe))}.ok{--a:#112233}.other{--b:#ff0000}`);
  const bin = resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  run(bin,['--html-file',path('page.html'),'--width','100','--height','100','--dump-rgba',path('frame.rgba')]);
  const data = readFileSync(path('frame.rgba'));
  assert.deepEqual([10,30,50,70].map(y=>data.readUInt32BE(y*400)),[0x00ff00ff,0x112233ff,0x00ff00ff,0x00ff00ff]);
});

test('alpha composition and simple media use identical pixels with and without diagnostics', () => {
  const out = mkdtempSync(join(tmpdir(),'emoon-alpha-'));
  const path = name => join(out,name);
  writeFileSync(path('page.html'),'<link rel="stylesheet" href="style.css"><body><div data-vrt-id="overlay"></div></body>');
  writeFileSync(path('style.css'),`body{margin:0;background:#00f}div{height:40px;background:rgba(255,0,0,0.5)}
    @media(prefers-color-scheme:dark){body{background:#0f0}}`);
  const bin = resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  for (const scheme of ['light','dark']) {
    const frames = [[],['--dump-layout',path('layout.json')]].map(extra=>{
      run(bin,['--html-file',path('page.html'),'--width','100','--height','100','--dump-rgba',path('frame.rgba'),...extra],{env:{...process.env,EMOON_COLOR_SCHEME:scheme}});
      return readFileSync(path('frame.rgba'));
    });
    assert.deepEqual(frames[0],frames[1]);
    assert.equal(frames[0].readUInt32BE(0),scheme==='dark'?0x807f00ff:0x80007fff);
  }
});

test('media, scoped variables and light-dark select the same preference', () => {
  const out = mkdtempSync(join(tmpdir(),'emoon-scheme-'));
  const path = name => join(out,name);
  writeFileSync(path('page.html'),'<link rel="stylesheet" href="style.css"><body><div></div></body>');
  writeFileSync(path('style.css'),`body{margin:0;background:light-dark(#fff,#111)}
    div{width:22px;height:100px;background:var(--panel,red)}
    @media screen and (min-width:90px) and (prefers-color-scheme:dark){body{--panel:#222}}
    @media (prefers-color-scheme:light) and (max-width:120px){body{--panel:#eee}}
    @media (min-width:101px) and (prefers-color-scheme:dark){body{--panel:red}}`);
  const bin = resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  const frames = {};
  for (const scheme of ['light','dark']) {
    run(bin,['--html-file',path('page.html'),'--width','100','--height','100','--dump-rgba',path('frame.rgba')],{env:{...process.env,EMOON_COLOR_SCHEME:scheme}});
    const data = readFileSync(path('frame.rgba'));
    frames[scheme] = {width:100,height:100,data};
    assert.deepEqual([10,80].map(x=>data.readUInt32BE((2000+x)*4)),scheme==='dark'?[0x222222ff,0x111111ff]:[0xeeeeeeff,0xffffffff]);
  }
  assert.ok(checkTheme(frames.dark,frames.dark,'dark').ok);
  assert.ok(!checkTheme(frames.dark,frames.light,'dark').ok);
});

test('headless layout and pixels describe the same colored box', () => {
  const out = mkdtempSync(join(tmpdir(),'emoon-static-'));
  const path = name => join(out,name);
  writeFileSync(path('page.html'),'<html><head><link rel="stylesheet" href="style.css"></head><body><div data-vrt-id="card" class="box">test</div></body></html>');
  writeFileSync(path('style.css'),'body {margin:0} .box { width:80px; height:40px; background-color:#123456 }');
  const bin = resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  run(bin,['--html-file',path('page.html'),'--width','96','--height','64','--dump-rgba',path('frame.rgba'),'--dump-layout',path('layout.json')]);
  const card = json(path('layout.json')).find(item=>item.id==='card');
  assert.equal(card.width,80);
  assert.equal(card.height,40);
  const frame = readFileSync(path('frame.rgba'));
  assert.equal(frame.length,96*64*4);
  const i = ((card.y+30)*96+card.x+60)*4;
  assert.deepEqual([...frame.subarray(i,i+4)],[18,52,86,255]);
});

test('absolute sibling inside nested display:contents does not swallow a flex item', () => {
  const out = mkdtempSync(join(tmpdir(),'emoon-flex-'));
  const path = name => join(out,name);
  writeFileSync(path('page.html'),`<html><body style="margin:0">
    <div style="display:flex;flex-direction:column;width:200px;height:120px;position:relative"><div style="display:contents"><div style="display:contents"><span style="position:absolute;width:100%;height:100%"></span><div style="display:contents"><div style="flex:1 1 0%;background:red" data-vrt-id="card">card</div></div></div></div></div></body></html>`);
  const bin = resolve(process.env.EMOON_BIN || '_build/native/release/build/cmd/emoon/emoon.exe');
  run(bin,['--html-file',path('page.html'),'--width','200','--height','120','--dump-rgba',path('frame.rgba'),'--dump-layout',path('layout.json')]);
  assert.deepEqual(json(path('layout.json')), [{id:'card',x:0,y:0,width:200,height:120,text:'card'}]);
});
