import { existsSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
const esc = s => String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
const percent = ratio => (ratio*100).toFixed(2)+'%';
function section(dest,r) {
  const id = r.caseId;
  const layout = r.layout;
  const tiles = [[r.mode==='static'?'replay':'reference',r.mode==='desktop'?'Electron':'Chromium'],['candidate','emoon'],['diff','vlmkit']];
  return `<section><h2>${id} · ${r.mode} <mark class="${r.status}">${r.status}</mark></h2>
  <p>${r.metrics ? `RGB 差分 ${percent(r.metrics.diffRatio)}　MAE ${r.metrics.mae.toFixed(2)}　vlmkit ${percent(r.vlmkit.diffRatio)}` : '計測不能'}
  ${r.replay ? `　<a href="${id}/reference.png">実画面</a>と静的再現の差 ${percent(r.replay.diffRatio)}` : ''}　<a href="${id}/report.json">JSON</a></p>
  <p>${r.failures.map(esc).join(' · ')}</p><div>${tiles.map(([name,title])=>{
    const path = `${id}/${name}.png`;
    return `<figure><figcaption>${title}</figcaption>${existsSync(join(dest,path)) ? `<a href="${path}"><img src="${path}" alt="${title}"></a>` : '未取得'}</figure>`;
  }).join('')}</div>
  ${layout ? `<details><summary>必須要素 ${layout.required} 件中 ${layout.missing} 件欠落 · 最大ずれ ${layout.maxDelta.toFixed(1)}px</summary>
  <table><tr><th>ID・領域</th><th>最大差</th><th>emoon − 基準（x, y, 幅, 高さ）px</th><th>テキスト</th></tr>${layout.rows.filter(row=>row.required).map(row=>`<tr><td>${esc(row.id)} ${esc(row.region||'')}</td><td>${row.missing?'欠落':row.delta.toFixed(1)+'px'}</td><td>${row.offsets?Object.values(row.offsets).map(v=>v.toFixed(2)).join(', '):'—'}</td><td>${row.missingText?'欠落: ':''}${esc(row.text)}</td></tr>`).join('')}</table></details>` : ''}</section>`;
}
export function summary(dest,reports) {
  const v = reports[0].versions;
  writeFileSync(join(dest,'summary.html'),`<!doctype html><html lang="ja"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>DSH · emoon 画面比較</title>
  <style>body{font:15px/1.6 system-ui;margin:3%;background:#f3f6fa;color:#172642}section{padding:2%;margin:2% 0;background:white;border-radius:12px}div{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(320px,100%),1fr));gap:12px}figure{margin:0}img{width:100%;border:1px solid #dde2eb}mark{font-size:14px;border-radius:6px;padding:4px 10px;background:#ffe6b6}.error{background:#ffcccc}.pass{background:#b8edd2}td,th{text-align:left;padding:6px;border-bottom:1px solid #ccc}p{overflow-wrap:anywhere}a{color:#245cc7}summary{cursor:pointer}</style>
  <h1>DSH · emoon 画面比較</h1><p>DSH ${esc(v.dsh)}${String(v.dshModified)==='true'?' (変更あり)':''} / emoon ${esc(v.emoon.slice(0,8))}${v.emoonModified?' (変更あり)':''} · RGB 最大差 &gt; 16、マスクなし。画像を選択すると原寸表示。</p>${reports.map(r=>section(dest,r)).join('')}</html>`);
}
