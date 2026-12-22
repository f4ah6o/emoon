#!/usr/bin/env node
/**
 * Resolve on-disk producer/deliverable files for a pre-pinned adoption manifest.
 *
 * Every expectedArtifacts entry must pin sha256 and bytes. A file is bound only
 * when its actual sha256 AND bytes match the pinned values:
 *   1. first by its exact workspace-relative path (dist/dsh, lib/libnode.a, ...)
 *   2. for absent producer paths only, by content under the producer root, which lets
 *      producer uploads use a suffixed report filename while still proving the
 *      exact same bytes were delivered.
 * A same-named file with different bytes is reported as a rebuild/mismatch and
 * never silently accepted. Symlinks are not hashed or bound.
 */

import { createHash } from 'node:crypto'
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join, relative, resolve, sep } from 'node:path'
import { pathToFileURL } from 'node:url'
import { normalizeArtifactPath } from './integration_evidence.mjs'

const HEX_64 = /^[0-9a-f]{64}$/

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

function listRegularFiles(root) {
  const out = []
  const walk = dir => {
    let entries
    try {
      entries = readdirSync(dir, { withFileTypes: true })
    } catch {
      return
    }
    for (const entry of entries) {
      const p = join(dir, entry.name)
      if (entry.isSymbolicLink()) continue
      if (entry.isDirectory()) walk(p)
      else if (entry.isFile()) out.push(p)
    }
  }
  if (existsSync(root)) walk(root)
  return out
}

function hashFileCached(filePath, cache) {
  let entry = cache.get(filePath)
  if (!entry) {
    const data = readFileSync(filePath)
    entry = {
      sha256: createHash('sha256').update(data).digest('hex'),
      bytes: data.length,
    }
    cache.set(filePath, entry)
  }
  return entry
}

function normalizeRootList(roots, repo) {
  const value = roots?.[repo]
  if (typeof value === 'string' && value.trim()) return [value]
  if (Array.isArray(value)) return value.filter(v => typeof v === 'string' && v.trim())
  return []
}

export function resolveArtifactBindings({ manifest, roots = {} } = {}) {
  const errors = []
  const bindings = {}
  const missing = []
  const mismatched = []
  if (!isPlainObject(manifest)) {
    return { ok: false, bindings, missing, mismatched, errors: ['manifest must be a plain object'] }
  }
  if (!isPlainObject(manifest.expectedArtifacts)) {
    return { ok: false, bindings, missing, mismatched, errors: ['manifest.expectedArtifacts must be a plain object'] }
  }

  for (const [repo, map] of Object.entries(manifest.expectedArtifacts)) {
    if (!isPlainObject(map)) {
      errors.push(`expectedArtifacts['${repo}'] must be a plain object`)
      continue
    }
    bindings[repo] = {}
    const repoRoots = normalizeRootList(roots, repo).map(r => resolve(r))
    const filesByRoot = repoRoots.map(root => ({
      root,
      files: listRegularFiles(root).map(f => ({
        path: f,
        rel: normalizeArtifactPath(relative(root, f).split(sep).join('/')),
      })),
    }))
    const cache = new Map()

    for (const [rawName, spec] of Object.entries(map)) {
      const normName = normalizeArtifactPath(rawName)
      if (!isPlainObject(spec) || !HEX_64.test(String(spec.sha256)) || !Number.isInteger(spec.bytes) || spec.bytes < 0) {
        errors.push(`expectedArtifacts['${repo}']['${rawName}'] must pin sha256 and non-negative bytes`)
        continue
      }
      const expectedSha = spec.sha256
      const expectedBytes = spec.bytes
      let bound = null
      const nameMismatches = []

      // 1. exact relative path match
      for (const { files } of filesByRoot) {
        const candidate = files.find(f => f.rel === normName)
        if (!candidate) continue
        const h = hashFileCached(candidate.path, cache)
        if (h.sha256 === expectedSha && h.bytes === expectedBytes) {
          bound = candidate.path
        } else {
          nameMismatches.push({
            repo,
            name: rawName,
            path: candidate.path,
            expectedSha256: expectedSha,
            expectedBytes,
            actualSha256: h.sha256,
            actualBytes: h.bytes,
          })
        }
        break
      }

      // 2. content match anywhere under the repo artifact roots (renamed upload
      //    of the exact same bytes, e.g. sdk-manifest-<profile>.json)
      // A renamed upload is only a fallback for an absent canonical file.
      if (repo !== 'f4ah6o/emoon' && !bound && nameMismatches.length === 0) {
        for (const { files } of filesByRoot) {
          for (const f of files) {
            const h = hashFileCached(f.path, cache)
            if (h.sha256 === expectedSha && h.bytes === expectedBytes) {
              bound = f.path
              break
            }
          }
          if (bound) break
        }
      }

      if (bound) {
        bindings[repo][rawName] = bound
      } else if (nameMismatches.length > 0) {
        mismatched.push(...nameMismatches)
      } else {
        missing.push({
          repo,
          name: rawName,
          expectedSha256: expectedSha,
          expectedBytes,
        })
      }
    }
  }

  return {
    ok: errors.length === 0 && missing.length === 0 && mismatched.length === 0,
    bindings,
    missing,
    mismatched,
    errors,
  }
}

export function formatBindingLines(bindings) {
  const lines = []
  for (const [repo, map] of Object.entries(bindings)) {
    for (const [name, filePath] of Object.entries(map)) {
      lines.push(`${repo}:${name}=${filePath}`)
    }
  }
  return lines
}

function runCli(argv) {
  let manifestPath = ''
  let outPath = ''
  let lines = false
  const roots = {}
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--manifest') {
      manifestPath = argv[++i] ?? ''
    } else if (a === '--root') {
      const spec = argv[++i] ?? ''
      const eq = spec.indexOf('=')
      if (eq <= 0) {
        console.error(`Invalid --root format (expected <owner/repo>=<dir>): ${spec}`)
        process.exit(2)
      }
      const repo = spec.slice(0, eq).trim()
      const dir = spec.slice(eq + 1).trim()
      if (!/^[^/\s]+\/[^/\s]+$/.test(repo) || !dir) {
        console.error(`Invalid --root binding: ${spec}`)
        process.exit(2)
      }
      roots[repo] ??= []
      roots[repo].push(resolve(dir))
    } else if (a === '--out') {
      outPath = argv[++i] ?? ''
    } else if (a === '--lines') {
      lines = true
    } else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  if (!manifestPath) {
    console.error('Usage: adoption_artifact_bindings.mjs --manifest <manifest.json> --root <owner/repo>=<dir>... [--out <json>] [--lines]')
    process.exit(2)
  }
  const manifest = JSON.parse(readFileSync(resolve(manifestPath), 'utf8'))
  const res = resolveArtifactBindings({ manifest, roots })
  if (outPath) writeFileSync(resolve(outPath), JSON.stringify(res, null, 2) + '\n')
  if (lines) {
    for (const line of formatBindingLines(res.bindings)) console.log(line)
  } else {
    console.log(JSON.stringify(res, null, 2))
  }
  process.exit(res.ok ? 0 : 1)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
