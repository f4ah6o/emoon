#!/usr/bin/env node
// Precompute emoon's ESM transform for staged app modules.
// The runtime loader (cmd/emoon/heme_main_vfs.mbt) reads sidecar files from
// <app>/.emoon-esm-cache/<relative path>.{n,e} and skips the expensive
// JavaScript transform on startup. Sources themselves are never modified.
//
// By default every ESM file in the app tree is cached. Pass --manifest FILE
// (one app-relative path per line) to cache only the modules the app is known
// to load at startup; modules missing from the cache fall back to the live
// transform, so a stale manifest only costs speed, never correctness.
import { existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join, relative, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

export const CACHE_DIR_NAME = '.emoon-esm-cache'
export const CACHE_HEADER = '/*emoon-esm-cache-v1*/\n'
export const CACHE_URL = 'file:///__emoon_esm_cache_url__'

export function loadTransform(mbtPath = new URL('../heme_renderer/heme_renderer.mbt', import.meta.url)) {
  const lines = readFileSync(mbtPath, 'utf8').split('\n')
  const start = lines.findIndex((l) => l.startsWith('pub fn esm_transform_js()'))
  if (start < 0) throw new Error('esm_transform_js not found in heme_renderer.mbt')
  const body = []
  for (let i = start + 1; i < lines.length; i++) {
    const l = lines[i]
    if (l.startsWith('}')) break
    const m = /^\s*#\|\s?(.*)$/.exec(l)
    if (m) body.push(m[1])
  }
  return new Function(body.join('\n') + '\nreturn transformEsm;')()
}

export function isEsmFile(absPath, pkgTypeCache = new Map()) {
  if (absPath.endsWith('.mjs')) return true
  if (absPath.endsWith('.cjs') || absPath.endsWith('.json')) return false
  let cur = dirname(absPath)
  const visited = []
  while (true) {
    if (pkgTypeCache.has(cur)) {
      const v = pkgTypeCache.get(cur)
      for (const d of visited) pkgTypeCache.set(d, v)
      return v
    }
    visited.push(cur)
    const pkgPath = join(cur, 'package.json')
    let exists = false
    try { exists = lstatSync(pkgPath).isFile() } catch {}
    if (exists) {
      let isMod = false
      try { isMod = JSON.parse(readFileSync(pkgPath, 'utf8')).type === 'module' } catch {}
      for (const d of visited) pkgTypeCache.set(d, isMod)
      return isMod
    }
    const parent = dirname(cur)
    if (parent === cur) {
      for (const d of visited) pkgTypeCache.set(d, false)
      return false
    }
    cur = parent
  }
}

export function readManifest(file) {
  return readFileSync(file, 'utf8')
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith('#'))
}

export function precompileEsm(appDir, { log = false, manifest = null } = {}) {
  const root = resolve(appDir)
  const cacheDir = join(root, CACHE_DIR_NAME)
  rmSync(cacheDir, { recursive: true, force: true })
  const transform = loadTransform()
  const pkgTypeCache = new Map()
  const stats = { scanned: 0, esm: 0, cached: 0, sameVariant: 0, skipped: 0, missing: 0, sourceBytes: 0, cacheBytes: 0, errors: [] }
  const t0 = Date.now()
  const processFile = (abs) => {
    if (!/\.(?:js|mjs)$/.test(abs)) return
    if (!isEsmFile(abs, pkgTypeCache)) return
    stats.esm++
    const src = readFileSync(abs, 'utf8')
    stats.sourceBytes += src.length
    let nested, entry
    try {
      nested = transform(src, CACHE_URL, false, false)
      entry = transform(src, CACHE_URL, false, true)
    } catch (err) {
      stats.errors.push(`${relative(root, abs)}: ${err && err.message ? err.message : err}`)
      return
    }
    const rel = relative(root, abs)
    const outBase = join(cacheDir, rel)
    mkdirSync(dirname(outBase), { recursive: true })
    const nestedBody = CACHE_HEADER + nested
    writeFileSync(outBase + '.n', nestedBody)
    stats.cacheBytes += nestedBody.length
    stats.cached++
    if (entry !== nested) {
      const entryBody = CACHE_HEADER + entry
      writeFileSync(outBase + '.e', entryBody)
      stats.cacheBytes += entryBody.length
    } else {
      stats.sameVariant++
    }
  }
  if (manifest) {
    for (const rel of manifest) {
      if (!rel || rel.startsWith('/') || rel.split('/').includes('..')) { stats.missing++; continue }
      const abs = join(root, rel)
      stats.scanned++
      if (!existsSync(abs)) { stats.missing++; continue }
      processFile(abs)
    }
  } else {
    const walk = (dir) => {
      for (const ent of readdirSync(dir, { withFileTypes: true })) {
        if (ent.isDirectory()) {
          if (dir === root && ent.name === CACHE_DIR_NAME) continue
          walk(join(dir, ent.name))
          continue
        }
        if (!ent.isFile()) { stats.skipped++; continue }
        const abs = join(dir, ent.name)
        stats.scanned++
        processFile(abs)
      }
    }
    walk(root)
  }
  stats.ms = Date.now() - t0
  if (log) console.error(`[precompile-esm] ${JSON.stringify({ ...stats, errors: stats.errors.slice(0, 5), errorCount: stats.errors.length })}`)
  return stats
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  const argv = process.argv.slice(2)
  const appDir = argv[0]
  let manifest = null
  for (let i = 1; i < argv.length; i++) {
    if (argv[i] === '--manifest' && argv[i + 1]) manifest = readManifest(argv[++i])
    else if (argv[i] === '--all') manifest = null
  }
  if (!appDir) {
    console.error('Usage: node scripts/precompile_esm.mjs <app-dir> [--manifest FILE | --all]')
    process.exit(2)
  }
  const stats = precompileEsm(appDir, { log: true, manifest })
  if (stats.errors.length) process.exitCode = 1
}