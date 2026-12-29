for (const key of document.querySelectorAll('button')) {
  key.addEventListener('click', () => {
    document.getElementById('picked').textContent = key.parentElement.id + ' / ' + key.textContent
  })
}

document.addEventListener('wheel', event => {
  document.getElementById('wheel').textContent = 'Wheel ' + event.deltaY + ' / ' + event.deltaMode
})

document.getElementById('picked').textContent = 'No selection'
