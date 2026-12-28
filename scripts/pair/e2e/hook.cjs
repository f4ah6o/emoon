// Node --require entry point. Install solely in the selected Playwright test
// workers. Never load into the Electron app, main, preload or renderer.
'use strict'
const path = require('node:path')
const { createRequire } = require('node:module')
const { appendFileSync } = require('node:fs')
const worker = process.argv[1]
if (worker?.endsWith('/worker/workerProcessEntry.js') && process.env.PAIR_EMOON) {
  const local = createRequire(path.join(process.cwd(), 'package.json'))
  const runner = createRequire(local.resolve('@playwright/test'))
  const pw = runner('playwright')
  const bin = process.env.PAIR_EMOON
  pw._electron.launch = async options => {
    const { launch } = await import('./driver.mjs')
    const start = performance.now()
    const app = await launch(bin, options, text => {
      if (process.env.PAIR_DEBUG === '1') process.stderr.write(text)
    })
    if (process.env.PAIR_EVIDENCE) {
      const record = (name) => appendFileSync(process.env.PAIR_EVIDENCE, JSON.stringify({
        worker: Number(process.env.TEST_WORKER_INDEX), name,
        ms: Math.round(performance.now() - start),
      }) + '\n')
      record('transport')
      app.once('window', page => page.once('load', () => record('loaded')))
    }
    return app
  }
}
