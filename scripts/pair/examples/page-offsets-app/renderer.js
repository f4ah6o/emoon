const get = id => document.getElementById(id)
const root = document.scrollingElement
let documents = 0
let windows = 0
function count() {
  get('events').textContent = 'Events ' + documents + ' / ' + windows
}
document.addEventListener('scroll', () => { documents++; count() })
window.addEventListener('scroll', () => { windows++; count() })

function measure() {
  const offsets = 'Root ' + root.scrollLeft + ', ' + root.scrollTop
  const aliases = 'Window ' + window.scrollX + ', ' + window.scrollY + ' / ' + window.pageXOffset + ', ' + window.pageYOffset
  const dimensions = 'Client ' + root.clientWidth + ' x ' + root.clientHeight + ' / extent ' + root.scrollWidth + ' x ' + root.scrollHeight
  const rect = get('flag').getBoundingClientRect()
  const fixed = get('panel').getBoundingClientRect()
  const body = 'Body ' + document.body.scrollLeft + ', ' + document.body.scrollTop
  get('root').textContent = offsets
  get('aliases').textContent = aliases
  get('dimensions').textContent = dimensions
  get('position').textContent = 'Flag ' + rect.left + ', ' + rect.top + ' / fixed ' + fixed.left + ', ' + fixed.top
  get('body').textContent = body
}

get('end').addEventListener('click', () => { window.scrollTo({ left: 999, top: 999 }); measure() })
get('read').addEventListener('click', measure)
get('back').addEventListener('click', () => { window.scrollBy(-32, -48); measure() })
get('sweep').addEventListener('click', () => {
  root.scrollLeft = 999
  root.scrollTop = 999
  window.scrollBy({ left: -60, top: -70 })
  measure()
})
get('middle').addEventListener('click', () => { root.scroll(50, 100); measure() })
get('home').addEventListener('click', () => { window.scrollTo(-300, -700); measure() })

document.getElementById('events').textContent = 'Events 0 / 0'
