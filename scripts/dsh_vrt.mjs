#!/usr/bin/env node
import { parseArgs } from 'node:util';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { PNG, compare, image, json, layout, measure, root, run, save } from './vrt/compare.mjs';
import { summary } from './vrt/summary.mjs';

const ALLOWED_DSH_COMMITS = new Map([
  ['a686108f3112a8d6156d2bfc9f24d56c4c7793ac', 'legacy-rc2'],
  ['a686108', 'legacy-rc2'],
  ['5cbf6b8d614020bb10f4c1343b0f26c61a40767f', 'baseline-rc2'],
  ['5cbf6b8', 'baseline-rc2'],
  ['9e7a0955611d0ce6ad198b8b750cbb90ee1d120b', 'rc4'],
  ['9e7a095', 'rc4'],
]);

function validateDshBuild(env) {
  const commit = String(env?.DSH_CLIENT_COMMIT_HASH ?? '').trim();
  const label = ALLOWED_DSH_COMMITS.get(commit);
  if (!label) {
    const allowed = [...new Set(ALLOWED_DSH_COMMITS.keys())].filter(k => k.length > 7).join(', ');
    throw Error(`Unsupported DSH build commit '${commit || '<missing>'}'; allowed: ${allowed}`);
  }
  return { commit, label };
}

const {values:v} = parseArgs({options:Object.fromEntries(['mode','case','dsh-root','emoon-bin','out'].map(k=>[k,{type:'string'}]))});
const {mode} = v;
const desktop = mode === 'desktop';
if (!['static','web','desktop'].includes(mode) || !v['dsh-root'] || !v['emoon-bin'] || !v.out || !(v.case === 'all' || (desktop ? /^D0[1-4]$/ : /^W0[1-9]$/).test(v.case))) {
  throw Error('Usage: node scripts/dsh_vrt.mjs --mode static|web|desktop --case W01|D01|all --dsh-root DIR --emoon-bin FILE --out NEW_DIR');
}
process.umask(0o077);
for (const key of Object.keys(process.env)) {
  if (/^(DSH_|.*(?:TOKEN|SECRET|API_KEY|PASSWORD)$)/i.test(key)) delete process.env[key];
}
const dshRoot = resolve(v['dsh-root']), emoonBin = resolve(v['emoon-bin']), dest = resolve(v.out);
const dsh = json(join(dshRoot,'.dsh-build/client-build-environment.json')).environment;
const dshBuild = validateDshBuild(dsh);
const browsers = join(root,'scripts/vrt/.browsers');
if (existsSync(browsers)) process.env.PLAYWRIGHT_BROWSERS_PATH ??= browsers;
const versions = {node:process.version,platform:process.platform,arch:process.arch,emoon:run('git',['rev-parse','HEAD']).trim(),
  emoonModified:!!run('git',['status','--porcelain']).trim(),dsh:dshBuild.commit,dshProfile:dshBuild.label,dshModified:dsh.DSH_CLIENT_GIT_DIRTY,
  tools:json(join(root,'scripts/vrt/package.json')).dependencies};
const ids = v.case==='all' ? Array.from({length:desktop?4:9},(_,i)=>`${desktop?'D':'W'}0${i+1}`) : [v.case];
mkdirSync(dest);
const reports = [];
for (const caseId of ids) {
  const out = join(dest,caseId), file = name => join(out,name);
  mkdirSync(out);
  const args = {caseId,out,dshRoot,emoonBin,width:1280,height:820};
  const r = {schema:1,caseId,mode,versions,status:'error',targetMet:false,operations:[],failures:[]};
  let session;
  try {
    if (desktop) {
      const {desktop:execute} = await import('./vrt/desktop.mjs');
      const result = await execute(args);
      r.operations = result.operations;
      r.layout = result.layout;
    } else {
      const {capture} = await import('./vrt/capture.mjs');
      session = await capture(args);
      r.operations = session.operations ?? [];
      if (mode==='static') {
        const expected = json(file('layout-reference.json'));
        const replay = layout(expected,json(file('layout-replay.json')));
        r.replay = measure(image(file('reference.png')),image(file('replay.png')));
        r.replay.maxDelta = replay.maxDelta;
        r.replay.missing = replay.missing;
        if (r.replay.diffRatio>0.01 || replay.maxDelta>1 || replay.missing) throw Error('Static replay diverged; candidate not scored');
        const html = file('snapshot.html');
        const cmd = ['--html-file',html,'--width',String(args.width),'--height',String(args.height),
          '--dump-rgba',file('raw.rgba'),'--dump-layout',file('layout-candidate.json')];
        if (!readFileSync(html,'utf8').includes('styles.css')) cmd.push('--css-file',file('styles.css'));
        const log = run(emoonBin,cmd,{env:{...process.env,EMOON_COLOR_SCHEME:caseId==='W09'?'dark':'light'}});
        writeFileSync(file('render.log'),log);
        const data = readFileSync(file('raw.rgba'));
        if (data.length !== args.width*args.height*4) throw Error('Invalid RGBA size');
        writeFileSync(file('candidate.png'),PNG.sync.write({width:args.width,height:args.height,data}));
        r.layout = layout(expected,json(file('layout-candidate.json')));
      } else {
        const {dynamic} = await import('./vrt/dynamic.mjs');
        // First-use selection and drafts are persisted by the server. Give
        // each client a fresh copy of the same scenario, not a used profile.
        await session.close();
        session = null;
        const {launch} = await import('./vrt/capture-server.mjs');
        session = await launch(dshRoot,caseId);
        const result = await dynamic({...args,url:session.url}).catch(error=>{
          r.operations.push({name:`emoon ${caseId} ready`,ok:false});
          throw error;
        });
        r.operations.push(...result.operations);
        r.layout = result.layout;
      }
    }
    const base = mode==='static'?'replay':'reference';
    const {width,height} = image(file(base+'.png'));
    r.viewport = {width,height};
    Object.assign(r,compare(out,base,'candidate'));
    if (['W01','W09','D03','D04'].includes(caseId)) {
      const {checkTheme} = await import('./vrt/theme.mjs');
      r.theme = checkTheme(image(file(base+'.png')),image(file('candidate.png')),caseId==='W09'?'dark':'light');
      if (!r.theme.ok) r.failures.push('Background theme mismatch');
    }
    if (r.metrics.diffRatio >= 0.15) r.failures.push('RGB diff ≥ 15%');
    if (r.metrics.mae >= 15) r.failures.push('MAE ≥ 15');
    if (r.layout?.missing) r.failures.push(`${r.layout.missing} required elements missing`);
    if (r.layout?.maxDelta >= 10) r.failures.push('Geometry error ≥ 10px');
    if (!r.operations.length || r.operations.some(op=>op.ok!==true)) r.failures.push('Interaction checks incomplete');
    if (!r.layout) r.failures.push('Required geometry not verified');
    r.status = r.failures.length ? 'unmet' : 'pass';
  } catch (error) {
    r.failures.push(error.message.replace(/https?:\/\/\S+/g,'[url]').slice(0,600));
  } finally {
    try { await session?.close(); } catch { r.status='error'; r.failures.push('Test server teardown failed'); }
  }
  r.targetMet = r.status==='pass' && r.metrics.diffRatio<0.03 && r.metrics.mae<3 && r.layout.maxDelta<2;
  save(file('report.json'),r);
  reports.push(r);
  summary(dest,reports);
  console.log(caseId,r.status,r.failures.join('; '));
}
process.exitCode = reports.some(r=>r.status==='error') ? 2 : reports.some(r=>r.status!=='pass') ? 1 : 0;
