import { globSync, mkdirSync, readFileSync, symlinkSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';

const { DSH_UPSTREAM_DIR: root, DSH_WORK_DIR } = process.env;
const app = join(root, 'apps/desktop');
const { selectDesktopPackageClosure } = await import(join(app, 'scripts/prepare-package-set.ts'));
const yaml = createRequire(join(app, 'package.json'))('js-yaml');
const workspace = yaml.load(readFileSync(join(root, 'pnpm-workspace.yaml'), 'utf8'));
const available = new Map();
for (const file of globSync(workspace.packages.map(p => p + '/package.json'), { cwd: root })) {
  const manifest = JSON.parse(readFileSync(join(root, file), 'utf8'));
  available.set(manifest.name, { manifest, directory: dirname(join(root, file)) });
}

const platform = process.env.DSH_RUNTIME_PLATFORM || process.platform;
const arch = process.env.DSH_RUNTIME_ARCH || process.arch;
if (!['darwin', 'linux', 'win32'].includes(platform) || !['arm64', 'x64'].includes(arch)) {
  throw new Error(`Unsupported DSH runtime target: ${platform}/${arch}`);
}
const selected = selectDesktopPackageClosure(available, { platform, arch });
const raw = join(DSH_WORK_DIR, 'dsh-host-raw');
mkdirSync(raw, { recursive: true });
writeFileSync(join(raw, 'package.json'), JSON.stringify({ private: true }));
for (const { manifest, directory } of selected) {
  const dest = join(raw, 'node_modules', manifest.name);
  mkdirSync(dirname(dest), { recursive: true });
  symlinkSync(directory, dest, 'dir');
}
console.log('Selected Desktop workspace packages:', selected.length);
