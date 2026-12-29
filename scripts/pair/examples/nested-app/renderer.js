const get = id => document.getElementById(id)
const panel = get('panel')
const tile = get('tile')
const mark = get('mark')

let outer = 0
let inner = 0
function counts() {
  get('events').textContent = 'Events ' + outer + ' / ' + inner
}
panel.addEventListener('scroll', () => { outer++; counts() })
tile.addEventListener('scroll', () => { inner++; counts() })

function point(el) {
  const r = el.getBoundingClientRect()
  return r.left + ', ' + r.top
}

function measure() {
  const live = point(tile) + ' / ' + point(mark)
  const copy = tile.cloneNode(true)
  copy.className = 'tile copy'
  get('surface').appendChild(copy)
  copy.scrollTo(7, 9)
  const source = point(tile) + ' / ' + point(mark)
  const mirror = point(copy) + ' / ' + point(copy.querySelector('.mark'))
  const extent = copy.scrollWidth + ' x ' + copy.scrollHeight
  const offsets = panel.scrollLeft + ', ' + panel.scrollTop + ' / ' + tile.scrollLeft + ', ' + tile.scrollTop
  copy.remove()
  get('live').textContent = 'Live ' + live
  get('source').textContent = 'Original ' + source
  get('mirror').textContent = 'Copy ' + mirror
  get('extent').textContent = 'Copy content ' + extent
  get('positions').textContent = 'Offsets ' + offsets
}

function move(x, y, left, top) {
  panel.scrollTo(x, y)
  tile.scrollTo(left, top)
  measure()
}

get('shift').addEventListener('click', () => move(16, 48, 8, 10))
get('edge').addEventListener('click', () => move(999, 999, 999, 999))
get('home').addEventListener('click', () => move(0, 0, 0, 0))
get('read').addEventListener('click', measure)

// Distinguish the running renderer from a pre-script initial frame.
get('live').textContent = 'Ready'
