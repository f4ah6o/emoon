// Offline review of trusted, synthetic VRT runs. Embed PNGs, never raw DOM or logs.
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import assert from 'node:assert/strict';

const [before, after, repeat, oldBin, newBin, output] = process.argv.slice(2);
assert(output, 'before-after.mjs BEFORE_DIR AFTER_PREFIX REPEAT_PREFIX OLD_BIN NEW_BIN OUTPUT.html');
const read = path => JSON.parse(readFileSync(join(path, 'report.json'), 'utf8'));
const hash = f => createHash('sha256').update(readFileSync(f)).digest('hex');
const esc = x => String(x).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
const fmt = n => Number(n.toFixed(3));
const names = ['新規セッション','ワークスペース','下書き入力','Markdown','コード','ツール詳細','設定・一般','プラグイン','ダーク'];
const desktop = ['Welcome','APIキー入力欄','Workspace・下書き入力'];
const modes = {static:'静的',web:'Web',desktop:'Desktop'};
const rows = [], details = [], repeats = [], worse = [];
let passed = 0, previous = 0, targets = 0, identical = 0, missing = 0, errors = 0;
function figure(dir, file, label) {
  const data = readFileSync(join(dir,file+'.png'));
  assert.equal(data.subarray(1,4).toString(),'PNG');
  return `<figure><figcaption>${label}</figcaption><img loading="lazy" alt="${label}" src="data:image/png;base64,${data.toString('base64')}"></figure>`;
}
function scores(r) {
  return r.metrics && r.layout ? [r.metrics.diffRatio*100,r.metrics.mae,r.layout.maxDelta,r.layout.missing] : [];
}
function offsets(r) {
  if (!r.layout) return '未計測';
  const lines = r.layout.rows.filter(x=>x.required && x.offsets).map(x=>{
    const {x:dx,y,width,height}=x.offsets;
    return `${esc(x.region)} (${esc(x.id)}) : ${[dx,y,width,height].map(fmt).join(' / ')}`;
  });
  return lines.join('<br>') || '領域別の記録なし';
}
for (const [mode,label] of Object.entries(modes)) {
  const desk = mode==='desktop', titles = desk ? desktop : names;
  for (const [i,title] of titles.entries()) {
    const id = (desk?'D0':'W0')+(i+1), key = mode+'-'+id;
    const a = join(before,desk?'desktop-fixed':mode,id), b = join(after+'-'+mode,id);
    const p=read(a), r=read(b), ref=mode==='static'?'replay':'reference';
    for (const item of [p,r]) {
      assert.equal(item.caseId,id); assert.equal(item.mode,mode);
      assert.equal(item.versions.dsh,r.versions.dsh);
    }
    const same = hash(join(a,ref+'.png'))===hash(join(b,ref+'.png'));
    identical += Number(same);
    const old=scores(p), now=scores(r);
    assert.equal(now.length,4);
    const ok=r.status==='pass' && r.operations.every(o=>o.ok);
    passed+=Number(ok); previous+=Number(p.status==='pass'); targets+=Number(ok && r.targetMet);
    errors+=Number(!old.length); missing+=now[3];
    if (now[0]>old[0]) worse.push(label+' '+id);
    rows.push(`<tr><td><a href="#${key}">${label} ${id}　${title}</a></td>`+now.map((v,j)=>`<td class="${v>old[j]?'warn':''}">${old.length?fmt(old[j]):'—'} → <b>${fmt(v)}</b></td>`).join('')+`<td>${ok?'合格':'未達'} / ${ok&&r.targetMet?'合格':'未達'}</td></tr>`);
    const ops=r.operations.map(o=>`${o.ok?'✓':'×'} ${esc(o.name)}`).join(' · ');
    const theme=r.theme?.regions.map(t=>`${esc(t.name)} 基準 ${t.expected.join(',')} / 実測 ${t.actual.join(',')}`).join('　');
    details.push(`<section id="${key}"><h2>${label} ${id}　${title}　<a href="#top">一覧へ ↑</a></h2><p>${ops}</p>${theme?`<p>背景 RGB：${theme}</p>`:''}<div class="grid">${figure(b,ref,same?'基準（前後同一）':'改善後の基準')}${old.length?figure(a,'candidate','改善前'):'<p>改善前：操作未成立。画像評価なし。</p>'}${figure(b,'candidate','改善後')}${figure(b,'diff','改善後と基準の差分')}</div><details><summary>領域別の符号付き矩形差（候補 − 基準：x / y / 幅 / 高さ、CSS px）</summary><div class="grid"><p>改善前<br>${offsets(p)}</p><p>改善後<br>${offsets(r)}</p></div></details></section>`);
    if (!desk && ['W01','W03','W09'].includes(id)) {
      const runs=[r,...[2,3].map(n=>read(join(`${repeat}-${mode}-${n}-${id}`,id)))];
      for(const run of runs){assert.equal(run.caseId,id);assert.equal(run.mode,mode);assert.equal(run.status,'pass');assert(run.operations.every(o=>o.ok));}
      repeats.push(`<tr><td>${label} ${id}</td>`+now.map((_,j)=>{
        const vals=runs.map(t=>scores(t)[j]);
        return `<td>${vals.map(fmt).join(' / ')}　(Δ ${fmt(Math.max(...vals)-Math.min(...vals))})</td>`;
      }).join('')+'</tr>');
    }
  }
}
const head='<tr><th>画面</th><th>差画素率 %</th><th>RGB MAE</th><th>最大矩形差 px</th><th>必須欠落</th>';
const versions=read(join(after+'-web','W01')).versions;
const report=`<!doctype html><html lang="ja"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>emoon × DSH ｜描画互換性比較</title><style>body{margin:3vw auto;padding:0 2vw;max-width:1440px;color:#152942;background:#f5f8fc;font:15px/1.7 system-ui}section,article{padding:1.5em;background:white;border-radius:14px;margin:18px 0;overflow:auto}h1{font-size:2em}h2{font-size:1.2em}h2 a{float:right;font-size:.8em}a{color:#075ca8}table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums;white-space:nowrap}td,th{border-bottom:1px solid #dae2ec;padding:7px;text-align:right}th,td:first-child{text-align:left}th{background:#eaf2fc;text-align:right}th:first-child{text-align:left}b{color:#006657}.warn b{color:#b4440b}.grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px}figure{margin:0}img{max-width:100%;border:1px solid #ddd;cursor:zoom-in}figure:has(img:hover:active){grid-column:1/-1}summary{cursor:pointer;color:#075ca8}code{overflow-wrap:anywhere}@media(max-width:700px){.grid{grid-template-columns:1fr}}</style><body id="top"><h1>emoon × DSH　描画互換性比較</h1>
<article><h2>初期合格 ${previous} → ${passed} / 21　｜　最終目標 ${targets} / 21　｜　改善後の必須欠落 ${missing}</h2>
<p>差画素率は白背景に合成後、RGB のいずれかが16を超えて異なる画素の割合。初期基準は15%・MAE 15・矩形差10px未満、最終目標は3%・3・2px未満。いずれも必須欠落なし、操作成功が条件。基準画像の SHA-256 は前後 ${identical}/21 件で一致。</p>
<p>改善前 → 改善後。差画素率が増えた画面：${worse.join('、')||'なし'}。改善前に測定不能 ${errors} 件。静的は Chromium の再生画像、Web は動作中の Chromium、Desktop は Electron が基準。静的の操作は Chromium 側のみ。基準で非表示の要素は対象外。改善前の動的比較は主に個別対象のみで、後から追加した共通領域の前後差は算出できない。</p><table>${head}<th>初期 / 最終（後）</th></tr>${rows.join('')}</table></article>
<article><h2>反復測定 ｜ 1回目 / 2回目 / 3回目（最大 − 最小）</h2><table>${head}</tr>${repeats.join('')}</table><p>小数第3位まで表示。初回は上の一括測定、残りは独立した単独実行。判定は丸め前。</p></article>
<article><h2>測定条件・制限</h2><p>Linux x64 / Node ${esc(versions.node)} / Playwright ${esc(versions.tools.playwright)} / Electron 44.11.5 / DSH 0.3.0-rc.2、${esc(versions.dsh)}（dirty。クリーンな upstream とは断定できない）。隔離したテストデータで Web は1280×820、Desktop D01・D02 は600×700、D03 は1280×820。Chromium 日本語と emoon 英語の差を含む。</p>
<p>Web W07 は改善前にショートカットで一般設定を確認できず、改善後はアカウントメニュー経由で確認。別試験のショートカットは未達。同じ操作の前後比較ではない。W03 と D03 は実キー入力で下書きを確認。SVG は静的な形状、ローカル参照、単一アルファマスクなどの部分対応で、PNG マスクや繰り返しには非対応。比較対象外の機能を保証しない。</p>
<p>emoon ${esc(versions.emoon)} + 作業差分。実行ファイル SHA-256<br>前 <code>${hash(oldBin)}</code><br>後 <code>${hash(newBin)}</code></p></article>${details.join('')}</body></html>`;
writeFileSync(output,report,{flag:'wx'});
console.log({previous,passed,targets,errors,identical,missing,worse});
