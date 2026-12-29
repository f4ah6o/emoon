const get = id => document.getElementById(id)
const plain = get('plain')
const clip = get('clip')
const boxes = [plain, clip]

function dimensions(node, key) {
  return node[key + 'Width'] + 'x' + node[key + 'Height']
}

function measure(action) {
  const extent = boxes.map(el => dimensions(el, 'scroll')).join(' / ')
  const outer = boxes.map(el => dimensions(el, 'offset')).join(' / ')
  const inner = boxes.map(el => dimensions(el, 'client')).join(' / ')
  const child = boxes.map(el => {
    const rect = el.firstElementChild.getBoundingClientRect()
    return rect.width + 'x' + rect.height + ' at ' + rect.left + ',' + rect.top
  }).join(' / ')
  const offsets = boxes.map(el => el.scrollLeft + ',' + el.scrollTop).join(' / ')
  get('phase').textContent = 'Action ' + action
  get('outer').textContent = 'Border ' + outer
  get('inner').textContent = 'Client ' + inner
  get('extent').textContent = 'Content ' + extent
  get('child').textContent = 'Child ' + child
  get('offsets').textContent = 'Scroll ' + offsets
}

function size(el, width, height) {
  el.style.width = width + 'px'
  el.style.height = height + 'px'
}

for (const id of ['grow', 'tight', 'shrink', 'reset', 'add', 'remove', 'read']) {
  get(id).addEventListener('click', () => {
    for (const el of boxes) {
      if (id === 'grow') size(el.firstElementChild, 198, 130)
      if (id === 'tight') size(el, 96, 48)
      if (id === 'shrink') size(el.firstElementChild, 60, 30)
      if (id === 'reset') el.style.cssText = ''
      if (id === 'add') el.appendChild(document.createElement('aside'))
      if (id === 'remove') el.querySelector('aside')?.remove()
    }
    if (id === 'tight') clip.scrollTo(48, 46)
    measure(id)
  })
}
measure('start')
