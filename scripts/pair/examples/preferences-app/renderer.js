// A component can insert a block wrapper under a paragraph using the DOM API.
// Re-parsing that subtree as literal HTML would implicitly close the paragraph.
const slot = document.createElement('div')
slot.className = 'slot'
const label = document.createElement('span')
label.id = 'description'
label.textContent = 'Choose a line length for your books.'
slot.appendChild(label)
document.getElementById('intro').appendChild(slot)

const lengthField = document.getElementById('length')
lengthField.value = '72'
document.getElementById('reset').addEventListener('click', () => {
  lengthField.value = lengthField.getAttribute('value')
  document.getElementById('sample').textContent = 'Default length'
})
