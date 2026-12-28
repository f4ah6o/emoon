// Report actual DOM text rather than the layout-only caret placeholder.
const line = document.getElementById('line')
const status = document.getElementById('editStatus')
let count = 0
function report() { status.textContent = count + ':' + JSON.stringify(line.textContent) }
line.addEventListener('input', () => { count++; report() })
report()
