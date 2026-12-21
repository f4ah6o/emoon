// Pure, unit-testable verification helpers for D05 Host child identity and exit outcomes.

const HOST_ENTRY_SUFFIXES = [
  '/dsh-desktop-host/lib/index.js',
  '/desktop-host/lib/index.js',
]

export function isHostEntryArg(arg) {
  return typeof arg === 'string' && HOST_ENTRY_SUFFIXES.some(s => arg.endsWith(s))
}

/**
 * Parse a structured `emoon: child_exit {...}` diagnostic line emitted when
 * `EMOON_TEST_CHILD_EXIT=1` is active in the test harness.
 */
export function parseChildExitLine(line) {
  const prefix = 'emoon: child_exit '
  if (typeof line !== 'string' || !line.startsWith(prefix)) return null
  try {
    const parsed = JSON.parse(line.slice(prefix.length))
    if (!parsed || typeof parsed !== 'object') return null
    if (!Number.isInteger(parsed.pid) || parsed.pid <= 0) return null
    return {
      pid: parsed.pid,
      ppid: Number.isInteger(parsed.ppid) ? parsed.ppid : null,
      exitCode: parsed.exitCode === null || Number.isInteger(parsed.exitCode) ? parsed.exitCode : null,
      signal: typeof parsed.signal === 'string' ? parsed.signal : null,
      shutdownComplete: parsed.shutdownComplete === true,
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
 * Rejects abnormal child exit, parent-only success without child exit notification,
 * abnormal exit after shutdown-complete ACK, forced kill signals, and wrong-process mismatches.
 */
export function evaluateQuitOutcome({
  parentExitCode,
  parentSignal,
  liveDescendants,
  requireHostChildExit = false,
  expectedParentPid = null,
  expectedHostPid = null,
  hostChildExit = null,
}) {
  const failures = []
  if (parentSignal !== null && parentSignal !== undefined) {
    failures.push(`parent terminated by signal ${parentSignal}`)
  }
  if (parentExitCode !== 0) {
    failures.push(`parent exited with code ${parentExitCode}`)
  }
  if (liveDescendants !== 0) {
    failures.push(`${liveDescendants} live descendant(s) remained after quit`)
  }

  if (requireHostChildExit) {
    if (!hostChildExit) {
      failures.push('missing actual Host child exit notification (parent-only success is insufficient)')
    } else {
      if (Number.isInteger(expectedHostPid) && hostChildExit.pid !== expectedHostPid) {
        failures.push(`host child exit PID mismatch: observed ${hostChildExit.pid}, expected ${expectedHostPid}`)
      }
      if (Number.isInteger(expectedParentPid) &&
          Number.isInteger(hostChildExit.ppid) &&
          hostChildExit.ppid !== expectedParentPid) {
        failures.push(`host child exit PPID mismatch: observed ${hostChildExit.ppid}, expected ${expectedParentPid}`)
      }
      if (hostChildExit.shutdownComplete !== true) {
        failures.push('missing Host shutdown-complete ACK before exit')
      }
      if (hostChildExit.signal !== null && hostChildExit.signal !== undefined) {
        failures.push(`host child terminated by signal ${hostChildExit.signal}`)
      }
      if (hostChildExit.exitCode !== 0) {
        failures.push(`host child exited with code ${hostChildExit.exitCode}`)
      }
    }
  }

  return { ok: failures.length === 0, failures }
}
