import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { placeRuntime } from './stage_runtime.mjs';

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), 'dsh-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const raw = join(root, 'host');
  const modules = join(raw, 'node_modules');
  function pkg(dir, name, version = '1.0.0', dependencies = {}) {
    mkdirSync(join(dir, 'lib'), { recursive: true });
    writeFileSync(join(dir, 'package.json'), JSON.stringify({ name, version, dependencies }));
    writeFileSync(join(dir, 'lib', name.endsWith('/dsh') ? 'bin.js' : 'index.js'), '');
  }
  pkg(raw, 'assembly');
  pkg(join(modules, '@deepseek-ai/dsh-desktop-host'), '@deepseek-ai/dsh-desktop-host');
  pkg(join(modules, '@deepseek-ai/dsh'), '@deepseek-ai/dsh');
  return { raw, modules, pkg, output: join(root, 'out'), mat: join(root, 'mat') };
}

test('hoisted workspace dependency and nested version survive staging without source links', t => {
  const { raw, modules, pkg, output, mat } = fixture(t);
  const cordis = join(modules, '@deepseek-ai/cordis');
  pkg(cordis, '@deepseek-ai/cordis', '1.0.0', { '@deepseek-ai/cosmokit': 'workspace:~' });
  pkg(join(modules, '@deepseek-ai/cosmokit'), '@deepseek-ai/cosmokit');
  pkg(join(modules, 'dep'), 'dep');
  pkg(join(cordis, 'node_modules/dep'), 'dep', '2.0.0');
  mkdirSync(join(modules, '@deepseek-ai/dsh/node_modules/@deepseek-ai'), { recursive: true });
  symlinkSync(cordis, join(modules, '@deepseek-ai/dsh/node_modules/@deepseek-ai/cordis'), 'dir');
  execFileSync(process.execPath, [fileURLToPath(new URL('./materialize_staged_app.mjs', import.meta.url)),
    '--src', raw, '--dst', mat]);
  rmSync(raw, { recursive: true });
  const shared = placeRuntime(mat, output, '1.0.0');
  assert.ok(shared.includes('@deepseek-ai/cosmokit'));
  const from = name => createRequire(join(output, 'node_modules/@deepseek-ai', name, 'lib/index.js'));
  assert.equal(from('cordis')('@deepseek-ai/cosmokit/package.json').version, '1.0.0');
  assert.equal(from('cordis')('dep/package.json').version, '2.0.0');
  assert.equal(from('dsh-desktop-host')('dep/package.json').version, '1.0.0');
});

test('mismatched CLI is rejected before moving the graph', t => {
  const { raw, modules, pkg, output } = fixture(t);
  pkg(join(modules, '@deepseek-ai/dsh'), '@deepseek-ai/dsh', '2.0.0');
  assert.throws(() => placeRuntime(raw, output, '1.0.0'), /dsh@1\.0\.0/);
});

test('workspace selection retains peer-only roots and excludes build tools', t => {
  const { raw, modules, pkg, mat } = fixture(t);
  const boot = join(modules, '@deepseek-ai/boot');
  pkg(boot, '@deepseek-ai/boot');
  writeFileSync(join(boot, 'package.json'), JSON.stringify({
    name: '@deepseek-ai/boot', version: '1.0.0',
    peerDependencies: { '@deepseek-ai/group': 'workspace:~' },
    devDependencies: { electron: '*' },
  }));
  pkg(join(modules, '@deepseek-ai/group'), '@deepseek-ai/group');
  pkg(join(boot, 'node_modules/electron'), 'electron');
  execFileSync(process.execPath, [fileURLToPath(new URL('./materialize_staged_app.mjs', import.meta.url)),
    '--workspace-roots', '--src', raw, '--dst', mat]);
  const require = createRequire(join(mat, 'node_modules/@deepseek-ai/boot/lib/index.js'));
  assert.equal(require('@deepseek-ai/group/package.json').version, '1.0.0');
  assert.throws(() => require.resolve('electron/package.json'), { code: 'MODULE_NOT_FOUND' });
});
