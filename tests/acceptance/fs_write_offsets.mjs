#!/usr/bin/env node
// Verifies Node.js fs.writeSync / FileHandle positional and sequential write
// semantics. Runs under Node.js and heme's ELECTRON_RUN_AS_NODE=1 mode.
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'emoon-fs-write-'));
const reset = (name, content) => { const p = path.join(dir, name); fs.writeFileSync(p, content); return p; };
const results = {};

{
  const p = reset('case1.txt', 'abcdef'); const fd = fs.openSync(p, 'r+');
  const n = fs.writeSync(fd, Buffer.from('XYZ'), 1, 1, 3); fs.closeSync(fd);
  results.writeSync_buffer_offset_length_position = { written: n, content: fs.readFileSync(p, 'utf8') };
}
{
  const p = reset('case2.txt', 'abcdef'); const fh = await fsp.open(p, 'r+');
  const buf = Buffer.alloc(2); const rr = await fh.read(buf, 0, 2, null);
  const wr = await fh.write('Z', null); await fh.close();
  results.filehandle_sequential_read_then_write = { read: buf.toString(), bytesRead: rr.bytesRead, written: wr.bytesWritten, content: fs.readFileSync(p, 'utf8') };
}
{
  const p = reset('case3.txt', 'abcdef'); const fh = await fsp.open(p, 'r+');
  const buf = Buffer.alloc(2); await fh.read(buf, 0, 2, null);
  await fh.write('Q', 5); await fh.write('R'); await fh.close();
  results.filehandle_positional_does_not_move = { content: fs.readFileSync(p, 'utf8') };
}
{
  const p = reset('case4.txt', 'abcdef'); const fd = fs.openSync(p, 'r+');
  const n = fs.writeSync(fd, 'YZ', 2, 'utf8'); fs.closeSync(fd);
  results.writeSync_string_positional = { written: n, content: fs.readFileSync(p, 'utf8') };
}
{
  const p = reset('case5.txt', 'abcdef'); const fh = await fsp.open(p, 'r+');
  const wr = await fh.write(Buffer.from('X12345Y'), 2, 2, 1); await fh.close();
  results.filehandle_slice_positional = { written: wr.bytesWritten, content: fs.readFileSync(p, 'utf8') };
}
{
  const p = reset('case6.txt', ''); const fd = fs.openSync(p, 'w+');
  const n1 = fs.writeSync(fd, 'ab'); const n2 = fs.writeSync(fd, 'cd'); fs.closeSync(fd);
  results.writeSync_string_sequential = { written: [n1, n2], content: fs.readFileSync(p, 'utf8') };
}
{
  const p = reset('case7.txt', 'abc'); const fh = await fsp.open(p, 'a');
  const wr = await fh.write('de'); await fh.close();
  results.filehandle_append = { written: wr.bytesWritten, content: fs.readFileSync(p, 'utf8') };
}
{
  const p = reset('case8.txt', 'abcdef'); const fd = fs.openSync(p, 'r+');
  const n = fs.writeSync(fd, Buffer.from('XYZ'), 0, 1, 3); fs.closeSync(fd);
  results.writeSync_buffer_first_byte = { written: n, content: fs.readFileSync(p, 'utf8') };
}
fs.rmSync(dir, { recursive: true, force: true });

const expected = {
  writeSync_buffer_offset_length_position: { written: 1, content: 'abcYef' },
  filehandle_sequential_read_then_write: { read: 'ab', bytesRead: 2, written: 1, content: 'abZdef' },
  filehandle_positional_does_not_move: { content: 'abRdeQ' },
  writeSync_string_positional: { written: 2, content: 'abYZef' },
  filehandle_slice_positional: { written: 2, content: 'a23def' },
  writeSync_string_sequential: { written: [2, 2], content: 'abcd' },
  filehandle_append: { written: 2, content: 'abcde' },
  writeSync_buffer_first_byte: { written: 1, content: 'abcXef' },
};
const actual = JSON.stringify(results);
const want = JSON.stringify(expected);
if (actual !== want) {
  console.error('fs write semantics FAIL');
  console.error('actual  ', JSON.stringify(results, null, 2));
  console.error('expected', JSON.stringify(expected, null, 2));
  process.exit(1);
}
console.log('fs write semantics PASS:', actual);
