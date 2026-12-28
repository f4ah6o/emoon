const get = id => document.getElementById(id)
const tile = get('tile')
// A measuring copy can temporarily share its source's author ID.
const copy = tile.cloneNode(true)
copy.className = 'tile copy'
copy.textContent = 'Copy'
get('panel').appendChild(copy)
function resize() {
  tile.style.padding = window.innerWidth < 500 ? '16px 24px' : '10px 14px'
  copy.style.display = window.innerWidth < 410 ? 'none' : 'block'
}
resize()
window.addEventListener('resize', resize)

const observer = new ResizeObserver(entries => {
  for (const entry of entries) {
    const { x, y, width, height } = entry.contentRect
    if (entry.target === tile) {
      const info = get('insets')
      info.textContent = 'Inset ' + tile.clientLeft + ', ' + tile.clientTop + ' / ' +
        info.clientWidth + ' x ' + info.clientHeight
      get('bar').style.width = width + 'px'
      get('stats').textContent = 'Inner ' + width + ' x ' + height + ' at ' + x + ', ' + y
      get('boxes').textContent = 'Border ' + entry.borderBoxSize[0].inlineSize +
        ' / client ' + tile.clientWidth + ' x ' + tile.clientHeight
    } else {
      const size = entry.contentBoxSize[0].inlineSize
      get('copyBar').style.width = size + 'px'
      get('copyData').textContent = 'Copy content width ' + size + ' px'
    }
  }
})
observer.observe(tile)
observer.observe(copy)
