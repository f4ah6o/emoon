import assert from 'node:assert/strict'
import test from 'node:test'
import {chainEvidenceReady} from '../../../tests/acceptance/ipc_chain_readiness.mjs'

const report='CP42_CHAIN_RESULT {"count":409,"inputAt":408,"timerAt":8}\n'
const terminal='emoon: ipc preload-settled window=1 document=25 request=440 js_id=412 channel="ipc:chain-report" ok=true type=string\n'
test('green frame observed before the report must wait for its asynchronous log and terminal settlement', async () => {
  let log='emoon: ipc stage window=1 document=25 request=440 js_id=412 channel="ipc:chain-report" mode=live\n'
  const greenFrame=true
  assert.equal(greenFrame&&chainEvidenceReady(log,'25'),false)
  await new Promise(resolve=>setImmediate(()=>{log+=report;resolve()}))
  assert.equal(greenFrame&&chainEvidenceReady(log,'25'),false)
  await new Promise(resolve=>setImmediate(()=>{log+=terminal;resolve()}))
  assert.equal(greenFrame&&chainEvidenceReady(log,'25'),true)
})
test('partial, stale, failed or wrong-channel terminal logs cannot authorize chain evidence', () => {
  for(const log of [
    report.slice(0,-3)+terminal,
    report+terminal.replace('document=25','document=8'),
    report+terminal.replace('ok=true','ok=false'),
    report+terminal.replace('ipc:chain-report','ipc:chain'),
    terminal,
  ])assert.equal(chainEvidenceReady(log,'25'),false)
})
