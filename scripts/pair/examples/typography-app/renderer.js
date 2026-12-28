const rows = [
  ['tag', 'release 1.0.0'],
  ['title', '開発ツールと設定'],
  ['label', 'Recent documents'],
  ['label', 'Chapter 3の図表'],
  ['label', 'Cafe\u0301 window'],
  ['tight', 'Plot timeline'],
  ['label plain', 'Reading preferences'],
]

const labels = document.getElementById('labels')
for (const variant of ['direct', 'nested']) {
  const section = document.createElement('section')
  rows.forEach(([style, text], index) => {
    const row = document.createElement('div')
    const label = document.createElement('span')
    label.id = variant + index
    label.className = style
    label.textContent = text
    if (variant === 'nested') {
      const slot = document.createElement('span')
      slot.className = 'slot'
      const wrapper = document.createElement('span')
      wrapper.appendChild(label)
      slot.appendChild(wrapper)
      row.appendChild(slot)
    } else {
      row.appendChild(label)
    }
    section.appendChild(row)
  })
  labels.appendChild(section)
}

function resize() {
  const narrow = window.innerWidth < 620
  labels.className = narrow ? 'narrow' : ''
  document.getElementById('mode').textContent = narrow ? 'Compact' : 'Standard'
}
resize()
window.addEventListener('resize', resize)
