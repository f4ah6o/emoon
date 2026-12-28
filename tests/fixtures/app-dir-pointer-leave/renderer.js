const target = document.getElementById('target')
const status = document.getElementById('status')
let enters = 0, leaves = 0, moves = 0, x = 0, y = 0
function report(event) {
  x = event.clientX
  y = event.clientY
  status.textContent = [target.matches(':hover') ? 'inside' : 'outside', enters, leaves, moves, x, y].join(':')
}
target.addEventListener('pointerenter', event => { enters++; report(event) })
target.addEventListener('pointerleave', event => { leaves++; report(event) })
target.addEventListener('pointermove', event => { moves++; report(event) })

status.textContent = 'outside:0:0:0:0:0' // listeners installed; initial frame is not ready
