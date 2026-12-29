const status = document.getElementById('status')
const button = document.getElementById('button')
const caption = document.getElementById('caption')
const flexLabel = document.getElementById('flexLabel')
const gridLabel = document.getElementById('gridLabel')
const clip = document.getElementById('clip')
const sizes = [
  ['Wrapped', 196, 77],
  ['Wide', 232, 214],
  ['Narrow', 128, 77],
]
let phase = 0

button.addEventListener('click', () => {
  phase = (phase + 1) % sizes.length
  const [name, width, label] = sizes[phase]
  button.style.width = caption.style.width = width + 'px'
  flexLabel.style.width = gridLabel.style.width = label + 'px'
  clip.scrollTop = phase === 2 ? 500 : phase * 20
  status.textContent = name
})
status.textContent = sizes[0][0]
