#!/usr/bin/env node
// Validates a DSH heme smoke log. Exits 0 only when a single rendered layout
// contains the visible DSH UI, the DSH Host WebSocket round-trip markers are
// present, and no boot-failed marker appears anywhere in the log.
import { readFileSync, writeFileSync } from 'node:fs';
import { evaluateSmokeLog } from './macos_recording/recording_checks.mjs';

const args = process.argv.slice(2);
let logPath = '';
let outPath = '';
let quiet = false;
for (let i = 0; i < args.length; i += 1) {
  if (args[i] === '--log') logPath = args[++i];
  else if (args[i] === '--out') outPath = args[++i];
  else if (args[i] === '--quiet') quiet = true;
  else throw new Error('Unknown argument: ' + args[i]);
}
if (!logPath) throw new Error('Usage: check_dsh_smoke.mjs --log <file> [--out <json>] [--quiet]');
const result = evaluateSmokeLog(readFileSync(logPath, 'utf8'));
if (outPath) writeFileSync(outPath, JSON.stringify(result, null, 2) + '\n');
if (!quiet) console.log(JSON.stringify(result));
process.exit(result.ok ? 0 : 1);
