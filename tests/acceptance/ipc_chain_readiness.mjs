// Frame capture is synchronous, while the child process pipe callbacks
// update the diagnostic log asynchronously. A green frame alone is not
// yet proof that this report and its terminal settlement are observable.
export function chainEvidenceReady(log, document) {
  const report = /^CP42_CHAIN_RESULT \{[^\r\n]*\}\r?$/m.test(log)
  const terminal = [...log.matchAll(/^emoon: ipc preload-settled window=1 document=(\d+) request=\d+ js_id=\d+ channel="ipc:chain-report" ok=true type=string\r?$/gm)]
    .some(m => m[1] === document)
  return report && terminal
}
