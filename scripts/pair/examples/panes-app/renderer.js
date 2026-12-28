const byId = (id) => document.getElementById(id)
const list = byId('inner')
const status = byId('status')
byId('guard').addEventListener('wheel', (e) => {
  e.preventDefault()
  status.textContent = 'Locked'
}, { passive: false })
list.addEventListener('scroll', () => {
  status.textContent = 'List ' + list.scrollTop + ' / ' + (list.scrollHeight - list.clientHeight)
})
byId('read').addEventListener('click', () => {
  status.textContent = 'Opened at ' + list.scrollTop
})
byId('jump').addEventListener('click', () => list.scrollTo({ top: list.scrollHeight }))
byId('reset').addEventListener('click', () => {
  byId('outer').scrollTop = 0
  list.scrollTop = 0
  byId('shelf').scrollLeft = 0
})
