#!/usr/bin/env node
// Stage an opt-in Node.mbt child runtime helper + emoon-child-runtime.json
// inside a staged DSH distribution tree for Config B single-file packing.
import { createHash } from 'node:crypto';
import { chmodSync, copyFileSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';

const { values } = parseArgs({
  options: {
    'staged-dir': { type: 'string' },
    'node-mbt': { type: 'string' },
    'prepend-arg': { type: 'string', multiple: true, default: ['--node-mbt-compat=dsh'] },
  },
});

if (!values['staged-dir'] || !values['node-mbt']) {
  console.error('Usage: stage_child_runtime.mjs --staged-dir <dir> --node-mbt <binary>');
  process.exit(2);
}

const stagedDir = resolve(values['staged-dir']);
const nodeMbtSrc = resolve(values['node-mbt']);
const st = statSync(nodeMbtSrc);
if (!st.isFile()) {
  throw new Error(`Expected regular file for --node-mbt: ${nodeMbtSrc}`);
}

const runtimeDir = join(stagedDir, 'resources/runtime');
mkdirSync(runtimeDir, { recursive: true });
const helperDst = join(runtimeDir, 'node-mbt');
copyFileSync(nodeMbtSrc, helperDst);
chmodSync(helperDst, 0o755);

const helperSha256 = createHash('sha256').update(readFileSync(helperDst)).digest('hex');
const config = {
  schema: 1,
  helper: 'runtime/node-mbt',
  helperSha256,
  prependArgs: values['prepend-arg'],
  matchEntrySuffixes: [
    '/dsh-desktop-host/lib/index.js',
    '/desktop-host/lib/index.js',
  ],
  failClosed: true,
};

const configPath = join(stagedDir, 'resources/emoon-child-runtime.json');
writeFileSync(configPath, JSON.stringify(config, null, 2) + '\n');
console.log(JSON.stringify({
  stagedHelper: helperDst,
  helperBytes: st.size,
  helperSha256,
  configPath,
  prependArgs: config.prependArgs,
  matchEntrySuffixes: config.matchEntrySuffixes,
}, null, 2));
