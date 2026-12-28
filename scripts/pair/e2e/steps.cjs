// Process completed steps in the Playwright reporter, never in the test.
// Preserve top-level assertion order but omit values, labels, source, call
// locations and failed matcher messages. Nested retries are not new tests.
'use strict'
const { appendFileSync } = require('node:fs')
const { join } = require('node:path')
const { createHash } = require('node:crypto')

module.exports = class AssertionReporter {
  printsToStdio() { return false }
  onTestEnd(test, result) {
    const steps = []
    function visit(nodes) {
      for (const step of nodes ?? []) {
        if (step.category !== 'expect') { visit(step.steps); continue }
        const name = /^expect(?:\.[a-z]+|\(locator\))*\.(to[A-Z][A-Za-z]+)\b/.exec(step.title)?.[1] ?? 'custom'
        // Include positions in the digest to distinguish consecutive equal
        // matchers. Use no absolute paths so the two profiles are comparable.
        steps.push([name, step.location?.line, step.location?.column])
      }
    }
    visit(result.steps)
    appendFileSync(join(process.env.HOME, 'steps.ndjson'), JSON.stringify({
      name: 'assertions', id: test.id, worker: result.workerIndex, retry: result.retry, count: steps.length,
      hash: createHash('sha256').update(JSON.stringify(steps)).digest('hex'),
    }) + '\n', { mode: 0o600 })
  }
}
