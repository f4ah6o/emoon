import { readFileSync, renameSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const host = '@deepseek-ai/dsh-desktop-host';
const cli = '@deepseek-ai/dsh';
const manifest = dir => JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'));

export function placeRuntime(raw, output, version) {
  const modules = join(output, 'node_modules');
  const shared = [];
  for (const [name, dir, entry] of [
    [host, join(raw, 'node_modules', host), 'lib/index.js'],
    [cli, join(raw, 'node_modules', cli), 'lib/bin.js'],
  ]) {
    const pkg = manifest(dir);
    if (pkg.name !== name || pkg.version !== version || !statSync(join(dir, entry)).isFile()) {
      throw new Error(`Expected ${name}@${version} with ${entry} in ${dir}`);
    }
  }
  renameSync(raw, output);
  for (const name of readdirSync(join(modules, '@deepseek-ai'))) {
    shared.push(`@deepseek-ai/${name}`);
  }
  return shared;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { DSH_UPSTREAM_DIR, DSH_RUNTIME_RAW_DIR, DSH_STAGED_DIR, DSH_RUNTIME_NODE_VERSION } = process.env;
  const app = join(DSH_UPSTREAM_DIR, 'apps/desktop');
  const output = join(DSH_STAGED_DIR, 'resources/app/dsh');
  const { createDevelopmentProjectMetadata } = await import(join(app, 'src/project-manager.ts'));
  const { DESKTOP_HOST_PROTOCOL_VERSION } = await import(join(app, 'src/host-protocol.ts'));
  const { writeDesktopRuntime, verifyDesktopRuntime } = await import(join(app, 'src/runtime-tree.ts'));
  const release = {
    schemaVersion: 1,
    version: manifest(app).version,
    hostProtocolVersion: DESKTOP_HOST_PROTOCOL_VERSION,
    nodeVersion: DSH_RUNTIME_NODE_VERSION || process.versions.node,
    pnpmVersion: manifest(join(app, 'node_modules/pnpm')).version,
  };
  const shared = placeRuntime(DSH_RUNTIME_RAW_DIR, output, release.version);
  createDevelopmentProjectMetadata(output, release);
  writeDesktopRuntime(output, release, shared);
  await verifyDesktopRuntime(output, release.version);
}
