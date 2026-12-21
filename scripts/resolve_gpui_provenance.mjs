#!/usr/bin/env node
/**
 * Resolve f4ah6o/gpui provenance strictly from actual MoonBit module resolution
 * (`moon tree`) rather than assuming a sibling directory's HEAD was compiled.
 */

import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, realpathSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { collectGitState } from './integration_evidence.mjs'

export function parseGpuiDeclaredVersion(moonModText) {
  const m = /"f4ah6o\/gpui@([^"]+)"/.exec(String(moonModText ?? ''))
  return m ? m[1] : null
}

export function parseMoonTreeGpuiLine(moonTreeText) {
  const lines = String(moonTreeText ?? '').split(/\r?\n/)
  for (const line of lines) {
    // Match direct dependency line:
    // ├─ f4ah6o/gpui -> f4ah6o/gpui@0.10.11 (local /path/to/gpui.mbt) [workspace member]
    // └─ f4ah6o/gpui -> f4ah6o/gpui@0.10.10
    const m = /f4ah6o\/gpui\s*->\s*f4ah6o\/gpui@([^\s]+)(?:\s+\(local\s+([^)]+)\)(?:\s+\[workspace member\])?)?/.exec(line)
    if (!m) continue
    const resolvedVersion = m[1]
    const localPath = m[2] ? m[2].trim() : null
    return {
      found: true,
      resolvedVersion,
      resolvedSource: localPath ? 'local' : 'registry',
      resolvedPath: localPath,
      rawLine: line.trim(),
    }
  }
  return {
    found: false,
    resolvedVersion: null,
    resolvedSource: 'unknown',
    resolvedPath: null,
    rawLine: null,
  }
}

export function evaluateGpuiProvenance({
  moonModText = '',
  moonTreeText = '',
  expectedLocalDir = null,
  expectedSha = null,
  requireLocal = true,
  gitCollector = collectGitState,
} = {}) {
  const errors = []
  const declaredVersion = parseGpuiDeclaredVersion(moonModText)
  const tree = parseMoonTreeGpuiLine(moonTreeText)
  let resolvedSha = null
  let dirty = null
  let diffDigest = null
  let canonicalResolvedPath = null

  if (!tree.found) {
    errors.push('f4ah6o/gpui dependency not found in moon tree output')
  } else if (requireLocal && tree.resolvedSource !== 'local') {
    errors.push(`f4ah6o/gpui resolved from ${tree.resolvedSource} (${tree.resolvedVersion}), expected local workspace member`)
  }

  if (tree.resolvedPath) {
    if (!existsSync(tree.resolvedPath)) {
      errors.push(`resolved local gpui path does not exist: ${tree.resolvedPath}`)
    } else {
      try {
        canonicalResolvedPath = realpathSync(tree.resolvedPath)
      } catch {
        canonicalResolvedPath = resolve(tree.resolvedPath)
      }
      if (expectedLocalDir) {
        let canonicalExpected = resolve(expectedLocalDir)
        try { canonicalExpected = realpathSync(expectedLocalDir) } catch {}
        if (canonicalResolvedPath !== canonicalExpected) {
          errors.push(`resolved local gpui path mismatch: got '${canonicalResolvedPath}', expected '${canonicalExpected}'`)
        }
      }
      try {
        const gs = gitCollector(canonicalResolvedPath)
        resolvedSha = gs.sourceSha
        dirty = gs.dirty
        diffDigest = gs.diffDigest
        if (dirty) {
          errors.push(`resolved local gpui checkout is dirty: ${canonicalResolvedPath}`)
        }
        if (expectedSha && resolvedSha !== expectedSha) {
          errors.push(`resolved local gpui SHA mismatch: got ${resolvedSha}, expected ${expectedSha}`)
        }
      } catch (err) {
        errors.push(`failed to read git state from resolved local gpui path '${canonicalResolvedPath}': ${err.message}`)
      }
    }
  }

  return {
    ok: errors.length === 0,
    declaredVersion,
    resolvedVersion: tree.resolvedVersion,
    resolvedSource: tree.resolvedSource,
    resolvedPath: canonicalResolvedPath ?? tree.resolvedPath,
    expectedSha,
    resolvedSha,
    dirty,
    diffDigest,
    rawLine: tree.rawLine,
    errors,
  }
}

function runCli(argv) {
  let emoonDir = process.cwd()
  let expectedLocalDir = null
  let expectedSha = null
  let requireLocal = true
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (a === '--emoon-dir') emoonDir = resolve(argv[++i] ?? '')
    else if (a === '--expected-local-dir') expectedLocalDir = resolve(argv[++i] ?? '')
    else if (a === '--expected-sha') expectedSha = argv[++i] ?? ''
    else if (a === '--allow-registry') requireLocal = false
    else {
      console.error(`Unknown argument: ${a}`)
      process.exit(2)
    }
  }
  const moonModText = readFileSync(resolve(emoonDir, 'moon.mod'), 'utf8')
  const moonTreeText = execFileSync('moon', ['tree'], { cwd: emoonDir, encoding: 'utf8' })
  const res = evaluateGpuiProvenance({
    moonModText,
    moonTreeText,
    expectedLocalDir,
    expectedSha,
    requireLocal,
  })
  console.log(JSON.stringify(res, null, 2))
  process.exit(res.ok ? 0 : 1)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  runCli(process.argv.slice(2))
}
