const panel = document.getElementById('panel')
const row = document.getElementById('row')
const result = document.getElementById('result')
const indicator = document.getElementById('position')
const observed = document.getElementById('observed')
let count = 0
let received = 0
let completed = 0
let acknowledged = false
let height = 110
let failed = false

new ResizeObserver(([entry]) => {
  observed.textContent = 'Height ' + entry.contentRect.height
}).observe(row)

function report() {
  if (failed) result.textContent = 'Failed'
  else if (acknowledged && received === count && completed === count) {
    panel.scrollTop = 1000
    indicator.textContent = 'Top ' + panel.scrollTop
    result.textContent = 'Received ' + received
  }
}

window.sizes.listen((index, step) => {
  if (index !== ++received || completed !== index - 1) failed = true
  height += step
  row.style.height = height + 'px'
  if (step < 0 && (row.offsetHeight !== height || panel.scrollTop !== height - 80)) failed = true
  // Publication can wait, but the microtasks of each event must run
  // before a subsequent event reads the updated layout.
  Promise.resolve().then(() => {
    completed = index
    report()
  })
})

for (const [id, length, step] of [['grow', 16, 4], ['shrink', 12, -5], ['single', 1, 8]]) {
  document.getElementById(id).addEventListener('click', () => {
    count = length
    received = 0
    completed = 0
    acknowledged = false
    result.textContent = 'Waiting'
    window.sizes.change(count, step).then(reply => {
      acknowledged = reply === count
      report()
    })
  })
}
result.textContent = 'Ready'
