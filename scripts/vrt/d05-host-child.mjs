// Pure, unit-testable verification helpers for D05 Host child identity and exit outcomes.

const HOST_ENTRY_SUFFIXES = [
  '/dsh-desktop-host/lib/index.js',
  '/desktop-host/lib/index.js',
]

export function isHostEntryArg(arg) {
  return typeof arg === 'string' && HOST_ENTRY_SUFFIXES.some(s => arg.endsWith(s))
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

function validateChildExitRecord(record) {
  const errors = []
  if (!isPlainObject(record)) {
    return { ok: false, errors: ['child exit record must be a plain object'] }
  }
  if (!Object.hasOwn(record, 'pid') || !Number.isInteger(record.pid) || record.pid <= 0) {
    errors.push('child exit record requires positive integer pid')
  }
  if (!Object.hasOwn(record, 'ppid') || !Number.isInteger(record.ppid) || record.ppid <= 0) {
    errors.push('child exit record requires positive integer ppid')
  }
  if (!Object.hasOwn(record, 'exitCode') ||
      (record.exitCode !== null && !Number.isInteger(record.exitCode))) {
    errors.push('child exit record requires explicit exitCode (integer or null)')
  }
  if (!Object.hasOwn(record, 'signal') ||
      (record.signal !== null && (typeof record.signal !== 'string' || record.signal.length === 0))) {
    errors.push('child exit record requires explicit signal (non-empty string or null)')
  }
  if (!Object.hasOwn(record, 'shutdownComplete') || typeof record.shutdownComplete !== 'boolean') {
    errors.push('child exit record requires explicit boolean shutdownComplete')
  }
  if (errors.length === 0 && record.exitCode === null && record.signal === null) {
    errors.push('child exit record cannot have both exitCode=null and signal=null')
  }
  return { ok: errors.length === 0, errors }
}

/**
 * Parse a structured `emoon: child_exit {...}` diagnostic line emitted when
 * `EMOON_TEST_CHILD_EXIT=1` is active in the test harness.
 * Strictly rejects missing fields (ppid, signal, exitCode, shutdownComplete) or invalid types.
 */
export function parseChildExitLine(line) {
  const prefix = 'emoon: child_exit '
  if (typeof line !== 'string' || !line.startsWith(prefix)) return null
  try {
    const parsed = JSON.parse(line.slice(prefix.length))
    if (!validateChildExitRecord(parsed).ok) return null
    return {
      pid: parsed.pid,
      ppid: parsed.ppid,
      exitCode: parsed.exitCode,
      signal: parsed.signal,
      shutdownComplete: parsed.shutdownComplete,
    }
  } catch {
    return null
  }
}

/**
 * Verify that exactly one live Desktop Host child belongs to the launched parent
 * process and matches the expected helper binary SHA-256 and compatibility flag.
 */
export function verifyHostChildSnapshot({
  phase,
  expectedParentPid,
  expectedParentSha256 = '',
  expectedHostSha256,
  expectedHostFlag = '',
  candidates,
}) {
  if (!expectedHostSha256) {
    throw Error(`Missing expectedHostSha256 at ${phase}`)
  }
  const matchingEntries = (candidates ?? []).filter(c =>
    Array.isArray(c.cmdline) && c.cmdline.some(isHostEntryArg),
  )
  const linked = Number.isInteger(expectedParentPid) && expectedParentPid > 0
    ? matchingEntries.filter(c => c.ppid === expectedParentPid)
    : matchingEntries

  if (linked.length === 0) {
    const detail = matchingEntries.length > 0
      ? `found ${matchingEntries.length} unrelated host process(es) with ppid=${matchingEntries.map(c => c.ppid).join(',')}, expected ppid=${expectedParentPid}`
      : 'no live Desktop Host child process found matching desktop-host/lib/index.js'
    throw Error(`Host child linkage failed at ${phase}: ${detail}`)
  }
  if (linked.length > 1) {
    throw Error(`Ambiguous Desktop Host children at ${phase}: found ${linked.length} matching children for ppid=${expectedParentPid}`)
  }

  const target = linked[0]
  const hostEntry = target.cmdline.find(isHostEntryArg)
  const hasCompatFlag = expectedHostFlag ? target.cmdline.includes(expectedHostFlag) : true
  const proof = {
    phase,
    parentPid: target.ppid,
    parentExe: target.parentExe ?? '',
    parentSha256: target.parentSha256 ?? '',
    hostPid: target.pid,
    hostExe: target.exe ?? '',
    hostExeSha256: target.exeSha256 ?? '',
    hostEntry,
    hasCompatFlag,
  }

  if (proof.hostExeSha256 !== expectedHostSha256) {
    throw Error(`Host helper SHA-256 mismatch at ${phase}: got ${proof.hostExeSha256}, expected ${expectedHostSha256}`)
  }
  if (proof.parentSha256 === expectedHostSha256) {
    throw Error(`Parent Main process unexpectedly running helper binary at ${phase}`)
  }
  if (expectedParentSha256 && proof.parentSha256 !== expectedParentSha256) {
    throw Error(`Parent executable SHA-256 mismatch at ${phase}: got ${proof.parentSha256}, expected ${expectedParentSha256}`)
  }
  if (!hasCompatFlag) {
    throw Error(`Host cmdline missing expected flag ${expectedHostFlag} at ${phase}`)
  }
  return proof
}

/**
 * Verify parent/child identity consistency across startup -> conversation -> restart.
 */
export function verifyHostChildLifecycle({ startupProof, conversationProof, restartProof }) {
  if (!startupProof || !conversationProof) {
    throw Error('Missing startup or conversation host proof')
  }
  if (startupProof.parentPid !== conversationProof.parentPid) {
    throw Error(`Parent PID changed between startup (${startupProof.parentPid}) and conversation (${conversationProof.parentPid})`)
  }
  if (startupProof.hostPid !== conversationProof.hostPid) {
    throw Error(`Host PID changed between startup (${startupProof.hostPid}) and conversation (${conversationProof.hostPid})`)
  }
  if (startupProof.hostExeSha256 !== conversationProof.hostExeSha256) {
    throw Error('Host helper SHA-256 changed between startup and conversation')
  }
  if (restartProof) {
    if (restartProof.parentPid === startupProof.parentPid) {
      throw Error(`Restart reused previous parent PID (${restartProof.parentPid})`)
    }
    if (restartProof.hostExeSha256 !== startupProof.hostExeSha256) {
      throw Error('Host helper SHA-256 changed after restart')
    }
    if (startupProof.parentSha256 && restartProof.parentSha256 &&
        restartProof.parentSha256 !== startupProof.parentSha256) {
      throw Error('Parent executable SHA-256 changed after restart')
    }
  }
  return true
}

/**
 * Evaluate quit outcome for both parent and (when required) Desktop Host child.
 * Rejects abnormal child exit, missing/malformed ppid or signal, parent-only success,
 * abnormal exit after shutdown-complete ACK, forced kill signals, wrong-process mismatches,
 * and duplicate or conflicting child exit notifications.
 */
export function evaluateQuitOutcome({
  parentExitCode,
  parentSignal,
  liveDescendants,
  requireHostChildExit = false,
  expectedParentPid = null,
  expectedHostPid = null,
  hostChildExit = null,
  hostChildExits = null,
}) {
  const failures = []
  if (parentSignal !== null) {
    failures.push(`parent signal must be null (got ${String(parentSignal)})`)
  }
  if (parentExitCode !== 0) {
    failures.push(`parent exited with code ${String(parentExitCode)}`)
  }
  if (!Number.isInteger(liveDescendants) || liveDescendants !== 0) {
    failures.push(`liveDescendants must be 0 (got ${String(liveDescendants)})`)
  }

  if (requireHostChildExit) {
    if (!Number.isInteger(expectedParentPid) || expectedParentPid <= 0) {
      failures.push(`expectedParentPid must be a positive integer (got ${String(expectedParentPid)})`)
    }
    if (!Number.isInteger(expectedHostPid) || expectedHostPid <= 0) {
      failures.push(`expectedHostPid must be a positive integer (got ${String(expectedHostPid)})`)
    }

    let records = []
    if (Array.isArray(hostChildExits)) {
      records = Number.isInteger(expectedHostPid) && expectedHostPid > 0
        ? hostChildExits.filter(r => r && r.pid === expectedHostPid)
        : hostChildExits
      if (records.length === 0 && hostChildExits.length > 0 && Number.isInteger(expectedHostPid)) {
        failures.push(`no host child exit notification matched expectedHostPid=${expectedHostPid} (observed pids: ${hostChildExits.map(r => r?.pid).join(',')})`)
      }
    } else if (hostChildExit !== null && hostChildExit !== undefined) {
      records = [hostChildExit]
    }

    if (records.length === 0) {
      if (!failures.some(f => f.includes('matched expectedHostPid'))) {
        failures.push('missing actual Host child exit notification (parent-only success is insufficient)')
      }
    } else if (records.length > 1) {
      failures.push(`duplicate or conflicting Host child exit notifications (${records.length} records for pid=${expectedHostPid})`)
    } else {
      const record = records[0]
      const valid = validateChildExitRecord(record)
      if (!valid.ok) {
        for (const err of valid.errors) failures.push(err)
      } else {
        if (Number.isInteger(expectedHostPid) && record.pid !== expectedHostPid) {
          failures.push(`host child exit PID mismatch: observed ${record.pid}, expected ${expectedHostPid}`)
        }
        if (Number.isInteger(expectedParentPid) && record.ppid !== expectedParentPid) {
          failures.push(`host child exit PPID mismatch: observed ${record.ppid}, expected ${expectedParentPid}`)
        }
        if (record.shutdownComplete !== true) {
          failures.push('missing Host shutdown-complete ACK before exit')
        }
        if (record.signal !== null) {
          failures.push(`host child terminated by signal ${record.signal}`)
        }
        if (record.exitCode !== 0) {
          failures.push(`host child exited with code ${record.exitCode}`)
        }
      }
    }
  }

  return { ok: failures.length === 0, failures }
}
