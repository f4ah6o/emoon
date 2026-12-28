const note = document.getElementById('status')
const mouse = window.matchMedia('(hover: hover) and (pointer: fine)')
for (const row of document.querySelectorAll('section')) {
  row.addEventListener('pointerenter', event => {
    if (mouse.matches && event.pointerType === 'mouse' && row.matches(':hover')) {
      note.textContent = 'Preview ' + row.textContent
    }
  })
}
document.getElementById('shelf').addEventListener('mouseleave', () => {
  note.textContent = 'Ready'
})
