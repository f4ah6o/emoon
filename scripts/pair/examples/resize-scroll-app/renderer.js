const get = id => document.getElementById(id)
const root = document.scrollingElement
const panel = get('panel')
const plate = get('plate')
const sheet = get('sheet')
let outer = 0
let inner = 0
function count() { get('events').textContent = 'Events ' + outer + ' / ' + inner }
document.addEventListener('scroll', () => { outer++; count() })
panel.addEventListener('scroll', () => { inner++; count() })

function resize(name) {
  plate.className = name
  sheet.className = name
}

function move(n) {
  panel.scrollTo(n, n)
  window.scrollTo(n, n)
}

function offsets() {
  return panel.scrollLeft + ', ' + panel.scrollTop + ' / ' + window.scrollX + ', ' + window.scrollY
}

function read(prior) {
  const offset = offsets()
  const size = panel.scrollWidth + ' x ' + panel.scrollHeight + ' / ' + root.scrollWidth + ' x ' + root.scrollHeight
  const a = plate.getBoundingClientRect()
  const b = get('flag').getBoundingClientRect()
  const rect = a.left + ', ' + a.top + ' / ' + b.left + ', ' + b.top
  get('prior').textContent = 'Prior ' + prior
  get('offset').textContent = 'Offsets ' + offset
  get('size').textContent = 'Extents ' + size
  get('rect').textContent = 'Rectangles ' + rect
}

get('grow').addEventListener('click', () => {
  move(999)
  const before = offsets()
  resize('large')
  read(before)
})
get('end').addEventListener('click', () => { move(999); read('-') })
get('shrink').addEventListener('click', () => { resize(''); read('-') })
get('replace').addEventListener('click', () => {
  resize('small')
  const before = offsets()
  resize('large')
  read(before)
})
get('read').addEventListener('click', () => read('-'))
get('reset').addEventListener('click', () => { resize(''); move(0); read('-') })
get('unread').addEventListener('click', () => { move(999); resize('large'); read('-') })

document.getElementById('events').textContent = 'Events 0 / 0'
