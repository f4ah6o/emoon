const note = document.getElementById('status')
const badge = document.querySelector('.badge')
let size
function placeBadge() {
  if (!size) return
  badge.style.left = (window.innerWidth - size.inlineSize) / 2 + 'px'
  badge.style.visibility = 'visible'
}
new ResizeObserver(([entry]) => {
  size = entry.borderBoxSize[0]
  placeBadge()
}).observe(badge, { box: 'border-box' })
// Reposition the count when the footer has actually resized.
new ResizeObserver(placeBadge).observe(document.querySelector('footer'))
badge.addEventListener('pointerenter', () => { note.textContent = 'Item count' })
badge.addEventListener('pointerleave', () => { note.textContent = 'Ready' })

const mouse = window.matchMedia('(hover: hover) and (pointer: fine)')
let dismiss
for (const row of document.querySelectorAll('section')) {
  row.addEventListener('pointerenter', event => {
    if (mouse.matches && event.pointerType === 'mouse' && row.matches(':hover')) {
      dismiss?.()
      // Query the live, unobserved row. Clipping affects hit testing only.
      const { top, height, right } = row.getBoundingClientRect()
      // A popover created during a resize must acquire a size even if the
      // pointer stays still and the app schedules no timers.
      const box = document.createElement('span')
      box.className = 'preview'
      box.textContent = row.textContent
      document.body.appendChild(box)
      const observer = new ResizeObserver(([entry]) => {
        const { inlineSize, blockSize } = entry.borderBoxSize[0]
        box.style.left = right - inlineSize - 12 + 'px'
        box.style.top = top + (height - blockSize) / 2 + 'px'
        box.style.visibility = 'visible'
        note.textContent = 'Preview ' + row.textContent + ' at ' + top + ' / ' + height
      })
      observer.observe(box, { box: 'border-box' })
      dismiss = () => {
        observer.disconnect()
        box.remove()
      }
    }
  })
}
document.getElementById('shelf').addEventListener('mouseleave', () => {
  dismiss?.()
  dismiss = undefined
  note.textContent = 'Ready'
})
