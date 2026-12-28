const byId = id => document.getElementById(id)
const card = byId('card')
const observer = new ResizeObserver(([entry]) => {
  const rect = card.getBoundingClientRect()
  const border = entry.borderBoxSize[0]
  const content = entry.contentBoxSize[0]
  byId('paint').textContent = 'Bounds ' + rect.width + ' x ' + rect.height
  byId('client').textContent = 'Client ' + card.clientWidth + ' x ' + card.clientHeight
  byId('offset').textContent = 'Offset ' + card.offsetWidth + ' x ' + card.offsetHeight
  byId('border').textContent = 'Border ' + border.inlineSize + ' x ' + border.blockSize
  byId('content').textContent = 'Content ' + content.inlineSize + ' x ' + content.blockSize
  // Query a clone with the same ID before it participates in a live frame.
  const clone = card.cloneNode(true)
  clone.style.visibility = 'hidden'
  document.body.appendChild(clone)
  const size = clone.clientWidth + ' x ' + clone.clientHeight
  clone.remove()
  byId('copy').textContent = 'Copy ' + size
})
observer.observe(card)
