const byId = (id) => document.getElementById(id)

function measure() {
  const symbol = byId('ghost').getBoundingClientRect()
  const shape = byId('inside').getBoundingClientRect()
  byId('note').textContent = `Boxes ${symbol.width}/${symbol.height} and ${shape.width}/${shape.height}`
}

let changed = false
byId('frame').addEventListener('click', () => {
  changed = !changed
  byId('item').setAttribute('href', changed ? '#disc' : '#tile')
  byId('status').textContent = changed ? 'Changed' : 'Ready'
  measure()
})
measure()
