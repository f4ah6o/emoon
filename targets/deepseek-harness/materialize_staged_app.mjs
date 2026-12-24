#!/usr/bin/env node
/**
 * Materialize a pnpm-deployed application tree into a symlink-free directory
 * suitable for emoon-pack without expanding cyclic workspace symlinks.
 *
 * Strategy:
 * 1. BFS all reachable packages from `<src>/node_modules` (including nested
 *    `node_modules` and pnpm `.pnpm/<pkg>/node_modules` sibling dirs), tracked
 *    by realpath so cycles (e.g. mutual workspace deps) are visited once.
 * 2. Hoist each unique package name once into `<dst>/node_modules/<pkg>`.
 * 3. For any package dependency whose resolved realpath differs from the
 *    hoisted top-level realpath (version conflict), materialize it under
 *    `<pkg>/node_modules/<dep>` with an ancestor cycle guard.
 * 4. Copy every regular file byte-for-byte with mode preserved, emitting zero
 *    symlinks and zero modifications to upstream source/built files.
 * 5. Skip dangling symlinks (such as platform-specific optional dependencies
 *    like macOS-only packages on Linux).
 */

import {
  chmodSync,
  copyFileSync,
  existsSync,
  lstatSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  statSync,
} from 'node:fs';
import { dirname, join, resolve } from 'node:path';

function parseArgs(argv) {
  let src = '';
  let dst = '';
  let workspaceRoots = false;
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--workspace-roots') {
      workspaceRoots = true;
    } else if (argv[i] === '--src' && i + 1 < argv.length) {
      src = argv[++i];
    } else if (argv[i] === '--dst' && i + 1 < argv.length) {
      dst = argv[++i];
    } else {
      throw new Error(`Unknown or incomplete argument: ${argv[i]}`);
    }
  }
  if (!src || !dst) {
    throw new Error('Usage: materialize_staged_app.mjs --src <raw_app_dir> --dst <out_app_dir>');
  }
  return { workspaceRoots, src: resolve(src), dst: resolve(dst) };
}

function scanNodeModules(nmDir) {
  if (!existsSync(nmDir)) return [];
  let st;
  try {
    st = statSync(nmDir);
  } catch {
    return [];
  }
  if (!st.isDirectory()) return [];
  const results = [];
  for (const name of readdirSync(nmDir).sort()) {
    if (name.startsWith('.')) continue;
    const full = join(nmDir, name);
    if (name.startsWith('@')) {
      let scopeStat;
      try {
        scopeStat = statSync(full);
      } catch {
        continue;
      }
      if (!scopeStat.isDirectory()) continue;
      for (const sub of readdirSync(full).sort()) {
        if (sub.startsWith('.')) continue;
        results.push({ pkgName: `${name}/${sub}`, entryPath: join(full, sub) });
      }
    } else {
      results.push({ pkgName: name, entryPath: full });
    }
  }
  return results;
}

let skippedDanglingSymlinks = 0;

function resolvePackageDir(entryPath) {
  let real;
  try {
    real = realpathSync(entryPath);
  } catch (err) {
    if (err && err.code === 'ENOENT') {
      skippedDanglingSymlinks += 1;
      return null;
    }
    throw err;
  }
  const st = statSync(real);
  if (!st.isDirectory()) return null;
  return real;
}

function collectDirectDeps(pkgName, realDir) {
  const deps = new Map();
  if (workspaceRoots && topLevel.get(pkgName) === realDir && workspaceNames.has(pkgName)) {
    // Workspace node_modules also contains build tools. Selected workspace
    // peers already have a single root identity, including cyclic references.
    const pkg = JSON.parse(readFileSync(join(realDir, 'package.json'), 'utf8'));
    const optional = pkg.optionalDependencies ?? {};
    for (const name of Object.keys({ ...pkg.dependencies, ...pkg.peerDependencies, ...optional })) {
      if (workspaceNames.has(name)) continue;
      const entry = join(realDir, 'node_modules', name);
      if (!existsSync(entry)) {
        if (name in optional || pkg.peerDependenciesMeta?.[name]?.optional) continue;
        if (name in (pkg.peerDependencies ?? {})) {
          requiredPeers.push({ pkgName, name });
          continue;
        }
        throw new Error(`Missing production dependency ${name} of ${pkgName}`);
      }
      deps.set(name, realpathSync(entry));
    }
    return deps;
  }
  const addFrom = (nmDir, skipSelf) => {
    for (const { pkgName: depName, entryPath } of scanNodeModules(nmDir)) {
      if (skipSelf && depName === pkgName) continue;
      if (deps.has(depName)) continue;
      const depReal = resolvePackageDir(entryPath);
      if (depReal) deps.set(depName, depReal);
    }
  };
  addFrom(join(realDir, 'node_modules'), false);
  if (realDir.includes('/.pnpm/')) {
    const siblingNm = pkgName.startsWith('@')
      ? dirname(dirname(realDir))
      : dirname(realDir);
    addFrom(siblingNm, true);
  }
  return deps;
}

let copiedFiles = 0;

function copyTree(srcDir, dstDir, skipRootNodeModules, dirAncestors = new Set()) {
  mkdirSync(dstDir, { recursive: true });
  const realSrc = realpathSync(srcDir);
  if (dirAncestors.has(realSrc)) return;
  const nextAncestors = new Set(dirAncestors);
  nextAncestors.add(realSrc);

  for (const name of readdirSync(srcDir).sort()) {
    if (skipRootNodeModules && name === 'node_modules') continue;
    const srcPath = join(srcDir, name);
    const dstPath = join(dstDir, name);
    const lst = lstatSync(srcPath);
    if (lst.isSymbolicLink()) {
      let target;
      try {
        target = realpathSync(srcPath);
      } catch (err) {
        if (err && err.code === 'ENOENT') {
          skippedDanglingSymlinks += 1;
          continue;
        }
        throw err;
      }
      const tst = statSync(target);
      if (tst.isFile()) {
        copyFileSync(target, dstPath);
        chmodSync(dstPath, tst.mode & 0o777);
        copiedFiles += 1;
      } else if (tst.isDirectory()) {
        if (!nextAncestors.has(target)) {
          copyTree(target, dstPath, false, nextAncestors);
        }
      }
    } else if (lst.isDirectory()) {
      copyTree(srcPath, dstPath, false, nextAncestors);
    } else if (lst.isFile()) {
      copyFileSync(srcPath, dstPath);
      chmodSync(dstPath, lst.mode & 0o777);
      copiedFiles += 1;
    }
  }
}

const { workspaceRoots, src, dst } = parseArgs(process.argv.slice(2));
if (!existsSync(join(src, 'package.json')) && !existsSync(join(src, 'desktop-runtime.json'))) {
  throw new Error(`Missing package.json or desktop-runtime.json in ${src}`);
}

const topLevel = new Map();
const depsByReal = new Map();
const queue = [];

for (const { pkgName, entryPath } of scanNodeModules(join(src, 'node_modules'))) {
  const realDir = resolvePackageDir(entryPath);
  if (!realDir) continue;
  if (!topLevel.has(pkgName)) topLevel.set(pkgName, realDir);
  queue.push({ pkgName, realDir });
}

const requiredPeers = [];
const workspaceNames = new Set(topLevel.keys());
while (queue.length > 0) {
  const { pkgName, realDir } = queue.shift();
  if (!topLevel.has(pkgName)) topLevel.set(pkgName, realDir);
  if (depsByReal.has(realDir)) continue;
  const deps = collectDirectDeps(pkgName, realDir);
  depsByReal.set(realDir, deps);
  for (const [depName, depReal] of deps.entries()) {
    if (!topLevel.has(depName)) topLevel.set(depName, depReal);
    if (!depsByReal.has(depReal)) {
      queue.push({ pkgName: depName, realDir: depReal });
    }
  }
}

for (const { pkgName, name } of requiredPeers) {
  if (!topLevel.has(name)) throw new Error(`Missing peer ${name} of ${pkgName}`);
}

rmSync(dst, { recursive: true, force: true });
copyTree(src, dst, true);

let nestedOverrides = 0;

function materializePackage(pkgName, realDir, destPkgDir, ancestors) {
  copyTree(realDir, destPkgDir, true);
  const deps = depsByReal.get(realDir);
  if (!deps) return;
  const nextAncestors = new Set(ancestors);
  nextAncestors.add(realDir);
  for (const [depName, depReal] of deps.entries()) {
    if (topLevel.get(depName) === depReal) continue;
    if (nextAncestors.has(depReal)) continue;
    nestedOverrides += 1;
    const nestedDest = join(destPkgDir, 'node_modules', ...depName.split('/'));
    materializePackage(depName, depReal, nestedDest, nextAncestors);
  }
}

for (const [pkgName, realDir] of topLevel.entries()) {
  const destPkgDir = join(dst, 'node_modules', ...pkgName.split('/'));
  materializePackage(pkgName, realDir, destPkgDir, new Set());
}

console.log(
  JSON.stringify(
    {
      status: 'PASS',
      src,
      dst,
      topLevelPackages: topLevel.size,
      nestedOverrides,
      copiedFiles,
      skippedDanglingSymlinks,
    },
    null,
    2,
  ),
);
