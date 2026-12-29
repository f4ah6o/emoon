const get = (id) => document.getElementById(id)
const clip = get('clip')

function measure(action) {
  // Read immediately, including the clamp after the text gets narrower.
  const x = clip.scrollLeft
  const matches = get('label').offsetWidth === get('sample').offsetWidth
  const range = clip.scrollWidth > clip.clientWidth ? 'wide' : 'fits'
  get('status').textContent = `${matches ? 'Equal' : 'Different'} ${range} at ${x}`
  get('phase').textContent = action
}

for (const action of ['pan', 'plain', 'code']) {
  get(action).addEventListener('click', () => {
    if (action === 'pan') {
      clip.scrollLeft = 32
    } else {
      get('direct').className = clip.className = action
    }
    measure(action)
  })
}
measure('open')
